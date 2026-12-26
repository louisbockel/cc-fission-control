-- ============================================================
--  Mekanism Fission Control Room  (CC: Tweaked)   -  English / Deutsch: "reactor lang de"
--  Watchdog + overview + detail screens for reactor, boiler, turbine + event log
--
--  One Advanced Computer, everything on one network via Wired Modem + Networking Cable:
--    reactor (Logic Adapter or Port), Boiler Valve, Turbine Valve, up to 5 Advanced Monitors.
--
--  Assign monitors:  "reactor setup"  (runs automatically on first start)
--    For each role tap the monitor you want; key S in the terminal = skip role.
--    Saved in "reactor.cfg".
--
--  Keyboard (terminal):  x = SCRAM, s = START, - / + = burn -1/+1, [ / ] = burn -10/+10,
--                        r = start ramp (type target), a = auto mode, q = stop ramp/auto, k = ACK alarm,
--                        1 (or t) = test warning, 2 = test ALERT, 3 (or Shift+T) = test ALARM (siren
--                        until ACK, no SCRAM). On a remote the test runs on the reactor computer, so
--                        every station rings. Levels: see ALARM.
--  Ramp: raises the burn rate step by step towards a target, watches the water/coolant
--        trend and temperature after every step and adapts the step size (see RAMP).
--  Auto: measures fissile fuel production (ME Bridge, Advanced Peripherals), probes the safe
--        limit via ramp and holds min(margin x limit, fuelFactor x production) (see AUTO).
--  Waste: measures nuclear waste in ME and the processing rate. On a backlog Auto caps the
--        burn rate at the processing rate and the ramp holds on a critical backlog (see WASTE).
--  Feed: tops up sodium from ME into a reactor port between FEED.low and FEED.high (see FEED).
--  Remote: with an Ender Modem the reactor computer broadcasts its state (signed, HMAC-SHA256).
--        A second computer runs "reactor remote" and shows the same screens, plays the alarms
--        and sends signed commands back. Only the reactor computer controls and protects (see NET).
--        The key lives ONLY in the file "reactor.key" (one line, min. 16 chars, same on every
--        computer). Without it the reactor runs normally with the remote link off.
--  Radiation: Environment Detectors (Advanced Peripherals) anywhere on the wired network. LOW
--        (10 uSv/h) = warning, MEDIUM (1 mSv/h) = SCRAM + siren + list of all detectors; START is
--        refused while it lasts. Name the detectors with "reactor radnames" (see RADIATION).
--  Alarms: speaker siren until ACK for critical events, chime for warnings, chat box messages
--        (Advanced Peripherals) for both (see ALARM). ACK: button on the overview or key k.
-- ============================================================

-- ------------------------------------------------------------
-- Language: "en" or "de". Switch with  reactor lang de  /  reactor lang en  (saved in reactor.lang,
-- then the script starts normally). The German texts are in the LANG_DE block at the end of this
-- file; at start-up they replace the English text literals of this script's own source.
-- ------------------------------------------------------------
local LANG      = "en"           -- default if reactor.lang does not exist
local LANG_FILE = "reactor.lang"

if not __REACTOR_LANG_DONE then
  local argv = { ... }
  if argv[1] == "lang" then
    if argv[2] ~= "en" and argv[2] ~= "de" then print("Usage: reactor lang en|de") return end
    local f = fs.open(LANG_FILE, "w"); f.writeLine(argv[2]); f.close()
    print("Language: " .. argv[2])
    table.remove(argv, 1); table.remove(argv, 1)
  end
  local lang = LANG
  if fs.exists(LANG_FILE) then
    local f = fs.open(LANG_FILE, "r"); lang = (f.readLine() or LANG):gsub("%s", ""); f.close()
  end
  if lang ~= "en" then
    local path = shell and shell.getRunningProgram()
    local f = path and fs.open(path, "r")
    local src = f and f.readAll()
    if f then f.close() end
    if src then src = src:gsub("\r\n", "\n"):gsub("\r", "\n") end   -- pastebin/Windows line endings
    local map = {}
    if lang ~= "en" and src then
      local block = src:match("%-%-%[==%[LANG_" .. lang:upper() .. "[ \t]*\n(.-)%]==%]")
      for line in (block or ""):gmatch("[^\n]+") do
        local en, tr = line:match("^(.-)|||(.*)$")
        if en then map[en] = tr end
      end
      if not block then
        print(("No texts for language '%s' in %s (%d bytes, marker %s) - using English"):format(
          lang, tostring(path), #src, src:find("LANG_" .. lang:upper(), 1, true) and "found" or "missing"))
      end
    end
    if src then
      -- replace every "..." literal whose text is in the map (comments and [[long strings]] are skipped)
      local out, last, i, n = {}, 1, 1, #src
      while true do
        i = src:find("[%-%[\"']", i)
        if not i then break end
        local c = src:sub(i, i)
        if c == "-" then
          if src:sub(i + 1, i + 1) == "-" then
            local eq = src:match("^%-%-%[(=*)%[", i)
            if eq then i = (src:find("]" .. eq .. "]", i + 4 + #eq, true) or n) + #eq + 2
            else i = (src:find("\n", i, true) or n) + 1 end
          else i = i + 1 end
        elseif c == "[" then
          local eq = src:match("^%[(=*)%[", i)
          if eq then i = (src:find("]" .. eq .. "]", i + 2 + #eq, true) or n) + #eq + 2 else i = i + 1 end
        else
          local j = i + 1
          while j <= n do
            local d = src:sub(j, j)
            if d == "\\" then j = j + 2 elseif d == c then break else j = j + 1 end
          end
          local tr = c == '"' and map[src:sub(i + 1, j - 1)]
          if tr then out[#out + 1] = src:sub(last, i); out[#out + 1] = tr; last = j end
          i = j + 1
        end
      end
      out[#out + 1] = src:sub(last)
      local fn, err = load(table.concat(out), "@" .. path, "t", _ENV)
      if fn then
        __REACTOR_LANG_DONE = true
        return fn(table.unpack(argv))
      end
      print("Translation failed (" .. tostring(err) .. "), using English")
    end
  end
end

local LIMITS = {
  maxDamage        = 0,     -- %   ; any damage -> SCRAM
  maxTemp          = 1000,  -- K   ; damage starts at 1200 K
  minCoolantTicks  = 1.5,   -- cold coolant in the reactor must last this many ticks of consumption
  maxHeated        = 0.90,  -- hot sodium in the reactor
  maxWaste         = 0.80,  -- waste tank
  minWaterTicks    = 1.5,   -- boiler water must last this many ticks (sodium mode only)
  maxTurbineEnergy = 0.98,  -- turbine energy buffer; set to 1.1 when using "Dumping Excess"
  maxDataLoss      = 5,     -- s; a critical value missing this long (cable, chunk, not formed) -> SCRAM
}
local INTERVAL   = 0.5            -- seconds between samples
local HISTORY    = 300            -- samples kept for graphs (300 x 0.5 s = 2.5 min)
local TEMP_SCALE = 1200           -- K, top of the temperature graphs
local BTN_H      = 3              -- button height in rows
local CFG_FILE   = "reactor.cfg"  -- monitor assignment
local LOG_FILE   = "reactor.log"  -- log file
local LOG_KEEP   = 200            -- log entries kept in memory / on the monitor
-- Ramp controller: raise burn rate adaptively
local RAMP = {
  startStep    = 1.0,   -- mB/t, first step
  minStep      = 0.1,   -- mB/t, smallest step
  maxStep      = 10,    -- mB/t, largest step
  grow         = 1.25,  -- step x grow after a calm step
  shrink       = 0.5,   -- step x shrink after a "too fast" step
  critShrink   = 0.25,  -- step x critShrink after a backoff
  holdMin      = 10,    -- s, observe at least this long after every step
  holdMax      = 180,   -- s, never wait longer than this for "calm"
  stableFor    = 4,     -- s, "calm" this long -> next step, step size grows
  safeFor      = 20,    -- s, "safe but not calm" this long -> next step, same step size
  safeHorizon  = 120,   -- s, a buffer may reach its limit no sooner than this
  critHorizon  = 30,    -- s, forecast below this -> step back
  calmHorizon  = 480,   -- s, "calm" only if no buffer reaches its limit within this time
  trendWindow  = 12,    -- s, time window for trend calculation
  tempWarn     = 0.85,  -- fraction of LIMITS.maxTemp: hold
  tempCrit     = 0.93,  -- fraction of LIMITS.maxTemp: step back
  tempSlopeMax = 2,     -- K/s, rising faster counts as not calm
  maxReverts   = 3,     -- after this many backoffs the ramp stays at the last safe value
  bufferMargin = 2,     -- buffer must keep at least x times the watchdog limit (ticks)
}

-- Auto mode: probe the safe limit and follow fuel production
local AUTO = {
  margin      = 0.90,     -- operating point = margin x safe limit found
  fuelFactor  = 0.95,     -- at most this share of the measured fuel production
  reserve     = 100000,   -- mB fissile fuel in ME; below this only 80 % of production (rebuild stock)
  fuelWindow  = 300,      -- s, time window for the production measurement
  fuelMinSpan = 120,      -- s, measure this long before using the value
  interval    = 60,       -- s between setpoint adjustments
  deadband    = 0.5,      -- mB/t, smaller changes are ignored
  reprobe     = 3600,     -- s, when safety is the limit: re-probe this often
  probeHeadroom = 1.25,   -- while probing go at most to production x this factor
  fuelName    = "mekanism:fissile_fuel",
}

-- Waste backlog: nuclear waste in ME (1 mB waste per mB fuel)
local WASTE = {
  name        = "mekanism:nuclear_waste",
  capacity    = 14 * 2048 * 1000, -- mB: 14 cells x 2048 B (nil = unknown -> softStock/hardStock)
  softFrac    = 0.50,     -- from this fill level: burn at most processing x factor
  hardFrac    = 0.85,     -- from this fill level: burn = processing x 0.8 (reduce backlog)
  softStock   = 2000000,  -- mB, replaces softFrac while capacity is unknown
  hardStock   = 8000000,  -- mB, replaces hardFrac while capacity is unknown
  reactorSoft = 0.25,     -- waste tank in the reactor: ME doesn't take it fast enough -> like soft
  reactorHard = 0.50,     -- ... -> like hard (watchdog SCRAM comes at LIMITS.maxWaste)
  factor      = 0.95,
  hysteresis  = 0.90,     -- backlog counts as cleared only below threshold x hysteresis
  window      = 300,      -- s, time window for the processing rate
  minSpan     = 120,      -- s, measure this long before using the rate
}

-- Sodium top-up from ME (ME Bridge + Applied Mekanistics) into a reactor port in Input mode
local FEED = {
  enabled    = true,
  name       = "mekanism:sodium",
  target     = nil,        -- peripheral name of the port, e.g. "fissionReactorPort_0"; nil = first port found
  low        = 0.50,       -- start feeding when cold coolant drops below this fill level
  high       = 0.80,       -- stop feeding at this fill level (leave room for returning sodium!)
  maxPerCall = 20000000,   -- mB per transfer (one transfer per sample)
}

-- Runback: without a running ramp, a critical forecast lowers the burn rate step by step
local RUNBACK = {
  factor   = 0.90,  -- burn x factor per runback
  interval = 10,    -- s between two runbacks
}

-- Start like control rods that are pulled slowly instead of yanked out:
-- - after any SCRAM (script, button, RESA, GUI) the burn rate drops to RESTART.burn at once
-- - every START begins at no more than RESTART.burn
-- - then the script takes over: mode "auto" (finds the safe maximum and follows fuel production),
--   "ramp" (back to the rate before the SCRAM) or "none" (stays at RESTART.burn)
local RESTART = {
  enabled  = true,
  burn     = 10,      -- mB/t
  mode     = "auto",  -- "auto" | "ramp" | "none"
}

-- Alarms: three levels
--   warn  (small, e.g. ramp backs off)          -> warnFile once
--   major (start, problems that can get serious) -> majorFile, majorRepeats times
--   crit  (SCRAM of any kind incl. RESA, radiation, data loss) -> sirenFile until ACK
local ALARM = {
  speaker         = true,
  chat            = true,
  chatPrefix      = "&6Reactor",  -- & color codes allowed (&6 = gold)
  chatBrackets    = "&8",         -- color of the [ ] around the prefix
  chatColors      = {             -- Minecraft color names for the label of each level
    crit = "red", major = "gold", warn = "yellow", info = "aqua",
  },
  chatCooldown    = 60,     -- s, same warning/alert at most once per this time (ALARMs are always sent)
  chatPlayer      = nil,    -- your Minecraft name, e.g. "Louis": only you get the messages (nil = everyone)
  chatRange       = nil,    -- blocks around the chat box (nil = no limit; server config may still limit)
  volume          = 3,
  -- "pack":  sounds from the resource pack reactor_alarms.zip - clean, longer range (alarm ~140 blocks).
  --         Players without the pack hear nothing, so make the pack mandatory (server resource pack).
  -- "dfpwm": the .dfpwm files below - works without any pack, but gritty (CC re-encodes all audio).
  soundMode       = "pack",
  packSounds      = {               -- sound ids from the pack and their length in s
    crit  = { name = "reactor:alarm", length = 32.37 },
    major = { name = "reactor:alert", length = 5.80 },
    warn  = { name = "reactor:warn",  length = 1.25 },
  },
  sirenFile       = "alarm.dfpwm",   -- crit: loops until ACK (DFPWM, 48 kHz mono); nil = built-in tone
  majorFile       = "caution.dfpwm", -- major: played majorRepeats times
  majorRepeats    = 2,               -- dam dam dam, dam dam dam
  warnFile        = "warn.dfpwm",    -- warn: played once
  startAlert      = true,            -- reactor start (START button, remote, GUI) = major alert
  sirenSound      = nil,     -- alternatively a Minecraft sound id, e.g. "minecraft:block.bell.use"
  audioVolume     = 3.0,     -- 0..3; range is about 16 blocks x volume (3 = ~48 blocks)
  sirenInstrument = "bit",   -- fallback note siren if no file/sound is set
  warnInstrument  = "bell",
}

-- Remote link over Ender Modem (unlimited range) or Wireless Modem
local NET = {
  enabled     = true,
  protocol    = "fission_control",
  keyFile     = "reactor.key", -- REQUIRED for the remote link: first line = shared secret, same on all computers
  keyMinLen   = 16,            -- shorter keys are refused
  interval    = 1,             -- s between state broadcasts (reactor computer)
  linkTimeout = 6,             -- s without state -> remote shows NO LINK + alarm
  maxSkew     = 30,            -- s, signed messages older than this are rejected
  logBatch    = 30,            -- max. new log entries per state message
}

-- Radiation: Environment Detectors (Advanced Peripherals + Mekanism), any number on the wired network.
-- Values in Sv/h, same as the Mekanism Geiger Counter. Background is 100 nSv/h.
local RADIATION = {
  enabled   = true,
  warn      = 10e-6,  -- Sv/h (Mekanism LOW, 10 uSv/h): warning naming the detector
  scram     = 1e-3,   -- Sv/h (Mekanism MEDIUM, 1 mSv/h): SCRAM + siren + list of all detectors;
                      --   START is refused while any detector is at or above this
  clearFrac = 0.8,    -- level counts as gone below clearFrac x threshold (no flapping)
  labelFile = "reactor.rad",  -- names for the detectors, set with "reactor radnames"
}

-- consumption per tick per mB/t burn rate (Mekanism default config)
local SODIUM_PER_BURN = 200000    -- hot sodium / cold sodium
local WATER_PER_BURN  = 20000     -- water (water cooling) / steam in the boiler

-- Text size per monitor role (0.5 = small/most content ... 5 = huge). Big monitors (up to 8x6 blocks)
-- with 0.5 show more detail; use 1 or 1.5 there if you want to read them from further away.
local TEXT_SCALE = { main = 0.5, log = 0.5, reactor = 0.5, boiler = 0.5, turbine = 0.5 }

local ROLES = {
  { id = "main",    name = "OVERVIEW" },
  { id = "log",     name = "EVENT LOG" },
  { id = "reactor", name = "REACTOR DETAIL" },
  { id = "boiler",  name = "BOILER DETAIL" },
  { id = "turbine", name = "TURBINE DETAIL" },
}

-- ------------------------------------------------------------
-- Peripherals
-- ------------------------------------------------------------
-- Returns the peripheral NAME. Calls go through peripheral.call so methods that Mekanism
-- only offers once the multiblock is formed are still found.
local function find(...)
  local names = peripheral.getNames()
  for _, t in ipairs({ ... }) do
    for _, name in ipairs(names) do
      if peripheral.hasType(name, t) then return name end
    end
  end
  for _, t in ipairs({ ... }) do
    for _, name in ipairs(names) do
      if name:find(t, 1, true) then return name end
    end
  end
end

local reactor = find("fissionReactorLogicAdapter", "fissionReactorPort", "fissionReactor")
local boiler  = find("boilerValve")
local turbine = find("turbineValve")
local meBridge = find("me_bridge", "meBridge")
-- all speakers on the network play the alarm (more speakers = more coverage)
local function allOfType(t)
  local out = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, t) then out[#out + 1] = name end
  end
  return out
end
local speakers = allOfType("speaker")
local speaker  = speakers[1]
local chatBox  = find("chat_box", "chatBox")
local dfpwm    = require("cc.audio.dfpwm")
local feedPort = FEED.target or find("fissionReactorPort")

-- Key only from the file (never in the script, so the script can be shared/pasted safely)
NET.key, NET.keyProblem = nil, nil
if not fs.exists(NET.keyFile) then
  NET.keyProblem = ("%s missing"):format(NET.keyFile)
else
  local f = fs.open(NET.keyFile, "r")
  local k = f.readLine()
  f.close()
  k = k and k:gsub("^%s+", ""):gsub("%s+$", "")
  if not k or #k == 0 then
    NET.keyProblem = ("%s is empty"):format(NET.keyFile)
  elseif #k < NET.keyMinLen then
    NET.keyProblem = ("key in %s too short (%d chars, min. %d)"):format(NET.keyFile, #k, NET.keyMinLen)
  else
    NET.key = k
  end
end

-- Remote mode: "reactor remote", or automatically when no reactor is on this network
local ARGS = { ... }
local function wirelessModems()
  local out = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "modem") and peripheral.call(name, "isWireless") then out[#out + 1] = name end
  end
  return out
end
local function hasArg(x) for _, a in ipairs(ARGS) do if a == x then return true end end return false end
local REMOTE = NET.enabled and (hasArg("remote") or (not reactor and #wirelessModems() > 0))
-- remote never talks to Mekanism or the ME system directly
if REMOTE then reactor, boiler, turbine, meBridge, feedPort = nil, nil, nil, nil, nil end

if not reactor and not REMOTE then
  print("No fission reactor found. Peripherals:")
  for _, name in ipairs(peripheral.getNames()) do
    print(("  %s  (type: %s)"):format(name, table.concat({ peripheral.getType(name) }, ", ")))
  end
  return
end

-- Reads a value; missing method/peripheral/not formed -> nil instead of crashing
local function get(name, method, ...)
  if not name then return nil end
  local ok, v = pcall(peripheral.call, name, method, ...)
  if ok then return v end
end

-- Reads many values at once. Mekanism methods run on the server main thread and cost
-- ~1 tick each; ~50 calls in sequence would take ~2.5 s. In parallel they share one tick.
-- specs: { { key, peripheralName, method }, ... }  ->  { key = value, ... }
local function batchRead(specs)
  local out, tasks = {}, {}
  for _, sp in ipairs(specs) do
    local key, name, method = sp[1], sp[2], sp[3]
    if name then
      tasks[#tasks + 1] = function()
        local ok, v = pcall(peripheral.call, name, method)
        if ok then out[key] = v end
      end
    end
  end
  if #tasks > 0 then parallel.waitForAll(table.unpack(tasks)) end
  return out
end

-- Runs an action; returns ok, error text
local function call(name, method, ...)
  if not name then return false, "not connected" end
  return pcall(peripheral.call, name, method, ...)
end

-- ------------------------------------------------------------
-- Drawing helpers
-- ------------------------------------------------------------
local B = colors.toBlit

local function si(n, digits)
  if not n then return "n/a" end
  local units = { "", "k", "M", "G", "T", "P" }
  local i = 1
  while math.abs(n) >= 1000 and i < #units do n = n / 1000; i = i + 1 end
  return ("%." .. (digits or 1) .. "f%s"):format(n, units[i])
end

local function pct(f) return f and ("%5.1f%%"):format(f * 100) or "  n/a" end

local function fill(w, x, y, width, bg)
  if width <= 0 then return end
  w.setCursorPos(x, y)
  w.blit((" "):rep(width), B(colors.white):rep(width), B(bg):rep(width))
end

local function text(w, x, y, str, fg, bg)
  w.setCursorPos(x, y)
  if bg then w.setBackgroundColor(bg) end
  w.setTextColor(fg or colors.white)
  w.write(str)
end

local function header(w, W, title, bg, right)
  fill(w, 1, 1, W, bg or colors.gray)
  text(w, 2, 1, title, colors.white, bg or colors.gray)
  if right then text(w, W - #right, 1, right, colors.white, bg or colors.gray) end
end

local function level(v, warn, crit, higherIsBad)
  if not v then return colors.gray end
  if higherIsBad then
    if v >= crit then return colors.red elseif v >= warn then return colors.orange end
  else
    if v <= crit then return colors.red elseif v <= warn then return colors.orange end
  end
  return colors.lime
end

-- Bar: label | ████░░░░ | value
local function bar(w, x, y, width, label, frac, color, valueText)
  local labelW, valueW = 12, 10
  local barW = width - labelW - valueW
  text(w, x, y, (label .. (" "):rep(labelW)):sub(1, labelW), colors.lightGray, colors.black)
  if barW > 0 then
    local filled = frac and math.floor(math.max(0, math.min(1, frac)) * barW + 0.5) or 0
    fill(w, x + labelW, y, filled, color)
    fill(w, x + labelW + filled, y, barW - filled, colors.gray)
  end
  text(w, x + labelW + math.max(barW, 0) + 1, y, valueText or pct(frac), colors.white, colors.black)
end

-- Key/value row
local function kv(w, x, y, width, key, value, color)
  text(w, x, y, key, colors.lightGray, colors.black)
  value = tostring(value)
  text(w, x + width - #value, y, value, color or colors.white, colors.black)
end

-- History graph as columns; optional limit line
local function graph(w, x, y, width, height, title, data, maxV, color, limit, valueText)
  if width < 4 or height < 3 then return end
  fill(w, x, y, width, colors.gray)
  text(w, x + 1, y, title:sub(1, width - 2), colors.white, colors.gray)
  if valueText and #valueText + #title + 3 <= width then
    text(w, x + width - #valueText - 1, y, valueText, colors.yellow, colors.gray)
  end

  local ph = height - 1
  local scale = maxV
  if not scale or scale <= 0 then
    scale = 0
    for _, v in ipairs(data) do if v > scale then scale = v end end
    scale = scale > 0 and scale * 1.1 or 1
  end
  local limitRow = limit and (ph - math.floor(limit / scale * ph + 0.5)) or nil
  local offset = math.max(0, width - #data)
  local first = math.max(1, #data - width + 1)

  for row = 1, ph do
    local chars, fgs, bgs = {}, {}, {}
    local cellFromBottom = ph - row + 1
    for col = 1, width do
      local v = col > offset and data[first + col - offset - 1] or nil
      local bg = colors.black
      if v and (v / scale * ph) >= cellFromBottom - 0.5 then
        bg = (limit and v >= limit) and colors.red or color
      end
      local ch = (limitRow and row == limitRow and bg == colors.black) and "-" or " "
      chars[col], fgs[col], bgs[col] = ch, B(colors.red), B(bg)
    end
    w.setCursorPos(x, y + row)
    w.blit(table.concat(chars), table.concat(fgs), table.concat(bgs))
  end
end

-- ------------------------------------------------------------
-- State, log
-- ------------------------------------------------------------
local hist = {}
local function push(key, v)
  local list = hist[key]
  if not list then list = {}; hist[key] = list end
  list[#list + 1] = v or 0
  if #list > HISTORY then table.remove(list, 1) end
end
local function H_(key) return hist[key] or {} end

local lastEvent, lastEventColor = "Ready", colors.lightGray
local log = {}           -- { {time=, msg=, color=, seq=}, ... }, newest last
local logSeq = 0         -- running number, used to send only new entries to the remote
local onLogChanged       -- set later

local function event(msg, color)
  color = color or colors.lightGray
  local t = os.date("%d.%m. %H:%M:%S")
  lastEvent = ("[%s] %s"):format(os.date("%H:%M:%S"), msg)
  lastEventColor = color
  logSeq = logSeq + 1
  log[#log + 1] = { time = t, msg = msg, color = color, seq = logSeq }
  if #log > LOG_KEEP then table.remove(log, 1) end
  local f = fs.open(LOG_FILE, "a")
  if f then f.writeLine(t .. "  " .. msg); f.close() end
  if onLogChanged then onLogChanged() end
end

local function loadLog()
  if not fs.exists(LOG_FILE) then return end
  local f = fs.open(LOG_FILE, "r")
  local lines = {}
  local line = f.readLine()
  while line do lines[#lines + 1] = line; line = f.readLine() end
  f.close()
  for i = math.max(1, #lines - LOG_KEEP + 1), #lines do
    local t, m = lines[i]:match("^(%S+ %S+)  (.*)$")
    if t then
      local c = colors.lightGray
      if m:find("SCRAM") then c = colors.red
      elseif m:find("gestartet") or m:find("jetzt aktiv") or m:find("started") or m:find("now active") then c = colors.lime
      elseif m:find("Burn Rate") or m:find("dump mode") then c = colors.lightBlue end
      log[#log + 1] = { time = t, msg = m, color = c }
    end
  end
end

-- ------------------------------------------------------------
-- Alarms
-- ------------------------------------------------------------
local alarm = { active = false, lastChat = {} }

-- Speaker / chat box may be connected after program start: search again every 10 s
local alarmRescan = -100
local function alarmPeripherals()
  if os.clock() - alarmRescan < 10 then return end
  alarmRescan = os.clock()
  local list = allOfType("speaker")
  if #list ~= #speakers then
    event(("Speakers on network: %d"):format(#list), colors.lime)
  end
  speakers, speaker = list, list[1]
  if not chatBox then
    chatBox = find("chat_box", "chatBox")
    if chatBox then event("Chat box found: " .. chatBox, colors.lime) end
  end
end

local chatErrAt = -100
-- Colored message as Minecraft JSON text: bold label in the level color, message in white
local CHAT_LABEL = { crit = "ALARM ", major = "ALERT ", warn = "Warning ", info = "" }
-- lines (optional): extra rows { {text, color}, ... }, each on its own chat line
local function chatJson(msg, level, lines)
  -- in a JSON text array the first element styles all others: keep it empty and unstyled
  local parts = { "" }
  if CHAT_LABEL[level] ~= "" then
    parts[#parts + 1] = { text = CHAT_LABEL[level], color = ALARM.chatColors[level] or "white", bold = true }
  end
  parts[#parts + 1] = { text = msg, color = level == "info" and (ALARM.chatColors.info or "white") or "white" }
  for _, l in ipairs(lines or {}) do
    parts[#parts + 1] = { text = "\n  " .. l[1], color = l[2] or "gray" }
  end
  return textutils.serializeJSON(parts)
end

-- Tries, in order: formatted (AP 0.8+ options table), formatted (older AP), plain text
local function chatSend(msg, level, lines)
  local json = chatJson(msg, level, lines)
  local plain = (CHAT_LABEL[level] or "") .. msg
  for _, l in ipairs(lines or {}) do plain = plain .. "\n  " .. l[1] end
  local opts = { prefix = ALARM.chatPrefix, bracketsColor = ALARM.chatBrackets,
                 player = ALARM.chatPlayer, range = ALARM.chatRange }
  local tries = {
    function() return peripheral.call(chatBox, "sendFormattedMessage", json, opts) end,
    function() return peripheral.call(chatBox, "sendFormattedMessage", json, ALARM.chatPrefix, "[]", ALARM.chatBrackets) end,
    function() return peripheral.call(chatBox, "sendMessage", plain, opts) end,
    function() return peripheral.call(chatBox, "sendMessage", plain, ALARM.chatPrefix) end,
  }
  local first = alarm.chatTry or 1
  local lastErr
  for i = first, #tries do
    local ok, res, err = pcall(tries[i])
    if ok and res then alarm.chatTry = i; return true end
    -- only a wrong signature moves on to the next variant; cooldown etc. is a real error
    local e = tostring((not ok and res) or err or "message not sent")
    lastErr = e
    if not e:find("bad argument") and not e:find("No such method") then return false, e end
  end
  return false, lastErr
end

local function chat(msg, key, level, lines)
  if not ALARM.chat then return end
  alarmPeripherals()
  if not chatBox then
    -- optional: without a chat box (e.g. on the remote) just say it once
    if not alarm.noChatLogged then
      alarm.noChatLogged = true
      event("No chat box on this computer: chat messages off (alarms still sound)", colors.lightGray)
    end
    return
  end
  local now = os.clock()
  -- anti-spam: the same warning/alert at most once per chatCooldown. An ALARM is always sent;
  -- only the identical text within 5 s is dropped (e.g. one event reported twice)
  if level == "crit" then key, msg = "crit:" .. msg, msg end
  key = key or msg
  local cd = level == "crit" and 5 or ALARM.chatCooldown
  if alarm.lastChat[key] and now - alarm.lastChat[key] < cd then return end
  alarm.lastChat[key] = now
  alarm.chatQueue = alarm.chatQueue or {}
  -- the chat box only accepts one message per short cooldown: queue behind earlier ones
  if #alarm.chatQueue > 0 then
    if #alarm.chatQueue < 10 then table.insert(alarm.chatQueue, { msg, level or "info", lines }) end
    return
  end
  local ok, err = chatSend(msg, level or "info", lines)
  if not ok and tostring(err):lower():find("cooldown") then
    table.insert(alarm.chatQueue, { msg, level or "info", lines })   -- sent later by chatFlush
    return
  end
  -- e.g. a config restriction: log each new reason once
  if not ok and tostring(err) ~= alarm.lastChatErr then
    alarm.lastChatErr = tostring(err)
    event("Chat box: " .. tostring(err), colors.orange)
  elseif ok then
    alarm.lastChatErr = nil
  end
end

-- retries queued chat messages (called every sample)
local function chatFlush()
  local q = alarm.chatQueue
  if not q or #q == 0 or not chatBox then return end
  local ok, err = chatSend(q[1][1], q[1][2], q[1][3])
  if ok then table.remove(q, 1)
  elseif not tostring(err):lower():find("cooldown") then
    table.remove(q, 1)
    event("Chat box: " .. tostring(err), colors.orange)
  end
end

-- level "crit": siren until ACK + chat; "warn": chime + chat. logIt = false if already logged.
-- level: "warn" | "major" | "crit" (see ALARM). Sounds are played by audioLoop;
-- the remote follows through the sequence counters in the state.
local function raise(level, msg, key, logIt, lines)
  if level == "crit" then
    alarm.active, alarm.msg = true, msg
    if logIt ~= false then event("ALARM: " .. msg, colors.red) end
  elseif level == "major" then
    if logIt ~= false then event("ALERT: " .. msg, colors.orange) end
    -- an alert raised while the alert sound is already playing does not start another round
    -- (e.g. "Reactor started" followed by a runback): the chat/log still show every message
    if not alarm.majorPlaying then alarm.majorPending = true end
    alarm.majorSeq = (alarm.majorSeq or 0) + 1
  else
    if logIt ~= false then event("Warning: " .. msg, colors.yellow) end
    alarm.warnPending = true
    alarm.warnSeq = (alarm.warnSeq or 0) + 1
  end
  chat(msg, key, level, lines)
end

-- reactor start: major alert (sound + chat)
local function startChime()
  if not ALARM.startAlert then return end
  raise("major", "Reactor started", "start" .. os.clock(), false)
end

local sendCmd   -- defined in the remote-link section
local function ack()
  if REMOTE then sendCmd("ack") end
  if alarm.active then
    alarm.active = false
    event("Alarm acknowledged", colors.lightGray)
  end
end

-- Plays a DFPWM file once on the speaker; false if file/speaker missing
-- abort(): optional, checked between chunks (a crit alarm interrupts a running major/warn sound)
local function playFile(path, abort)
  if not (path and speaker and fs.exists(path)) then return false end
  local targets = speakers
  local f = fs.open(path, "rb")
  local data = f.readAll()
  f.close()
  local decoder = dfpwm.make_decoder()
  for i = 1, #data, 16 * 1024 do
    if abort and abort() then
      for _, spk in ipairs(targets) do pcall(peripheral.call, spk, "stop") end
      return true
    end
    local buffer = decoder(data:sub(i, i + 16 * 1024 - 1))
    for _, spk in ipairs(targets) do
      while true do
        local ok, accepted = pcall(peripheral.call, spk, "playAudio", buffer, ALARM.audioVolume)
        if not ok then break end            -- speaker gone: skip it
        if accepted then break end
        os.pullEvent("speaker_audio_empty")
      end
    end
  end
  return true
end

-- Priority: crit (3) > major (2) > warn (1). A more important sound interrupts the running one at
-- once; a less important one waits and plays afterwards.
local RANK = { warn = 1, major = 2, crit = 3 }
local function pendingRank()
  if alarm.active then return 3 elseif alarm.majorPending then return 2 elseif alarm.warnPending then return 1 end
  return 0
end
-- abort test for a running sound of this level
local function preempt(level)
  if level == "crit" then return function() return not alarm.active end end   -- ACK
  return function() return pendingRank() > RANK[level] end
end

local function stopSpeakers()
  for _, spk in ipairs(speakers) do pcall(peripheral.call, spk, "stop") end
end

-- resource-pack sound; false if not usable (soundMode "dfpwm", or the speakers refuse the id)
local function playPack(level, abort)
  local ps = ALARM.soundMode == "pack" and ALARM.packSounds and ALARM.packSounds[level]
  if not ps or not speaker then return false end
  -- playSound returns false while the speaker is busy (e.g. a sound started this tick): retry briefly
  local todo, any, refused = {}, false, false
  for _, spk in ipairs(speakers) do todo[#todo + 1] = spk end
  for _ = 1, 20 do
    local again = {}
    for _, spk in ipairs(todo) do
      local ok, res = pcall(peripheral.call, spk, "playSound", ps.name, ALARM.volume)
      if not ok then
        refused = true
        if not alarm.packErr then
          alarm.packErr = true
          event("Speaker refused " .. ps.name .. " (" .. tostring(res) .. ") - using .dfpwm files", colors.orange)
        end
      elseif res == false then again[#again + 1] = spk
      else any = true end
    end
    todo = again
    if #todo == 0 or (refused and not any) then break end
    sleep(0.05)
  end
  if not any then return false end
  local t0 = os.clock()
  while os.clock() - t0 < ps.length do
    if abort and abort() then stopSpeakers() return true end
    sleep(0.05)
  end
  return true
end

local function playSiren()
  local abort = preempt("crit")
  if playPack("crit", abort) then return end
  -- stops right after ACK instead of finishing the whole file
  if ALARM.sirenFile and playFile(ALARM.sirenFile, abort) then return end
  if ALARM.sirenSound then
    for _, spk in ipairs(speakers) do pcall(peripheral.call, spk, "playSound", ALARM.sirenSound, ALARM.volume) end
    sleep(1)
    return
  end
  alarm.toggle = not alarm.toggle
  for _, spk in ipairs(speakers) do
    pcall(peripheral.call, spk, "playNote", ALARM.sirenInstrument, ALARM.volume, alarm.toggle and 18 or 10)
  end
  sleep(0.4)
end

local function playMajor()
  alarm.majorPlaying = true
  local function done() alarm.majorPlaying = false end
  local abort = preempt("major")
  for _ = 1, math.max(1, ALARM.majorRepeats or 1) do
    if abort() then return done() end
    if playPack("major", abort) then
      -- played from the resource pack
    elseif not (ALARM.majorFile and playFile(ALARM.majorFile, abort)) then
      -- fallback: three low bell strikes
      for _ = 1, 3 do
        if abort() then return done() end
        for _, spk in ipairs(speakers) do pcall(peripheral.call, spk, "playNote", "bell", ALARM.volume, 6) end
        sleep(0.9)
      end
      sleep(1)
    end
  end
  done()
end

local function playWarn()
  local abort = preempt("warn")
  if playPack("warn", abort) then return end
  if ALARM.warnFile and playFile(ALARM.warnFile, abort) then return end
  for _, spk in ipairs(speakers) do pcall(peripheral.call, spk, "playNote", ALARM.warnInstrument, ALARM.volume, 18) end
end

-- Own coroutine: sound must not block sampling. Always the most important pending sound first.
local function audioLoop()
  while true do
    if ALARM.speaker and speaker and alarm.active then
      playSiren()
    elseif ALARM.speaker and speaker and alarm.majorPending then
      alarm.majorPending = false
      playMajor()
    elseif ALARM.speaker and speaker and alarm.warnPending then
      alarm.warnPending = false
      playWarn()
    else
      if not (ALARM.speaker and speaker) then alarm.warnPending, alarm.majorPending = false, false end
      sleep(0.1)
    end
  end
end

local function sirenTick() alarmPeripherals() end

-- ------------------------------------------------------------
-- HMAC-SHA256 (pure Lua, bit32) for signed remote messages
-- ------------------------------------------------------------
local SHA_K = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local function sha256raw(msg)
  local band, bxor, bnot, rrot, rsh = bit32.band, bit32.bxor, bit32.bnot, bit32.rrotate, bit32.rshift
  local H = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
  local ml = #msg
  local bits = ml * 8
  local lenBytes = {}
  for i = 7, 0, -1 do lenBytes[#lenBytes + 1] = string.char(math.floor(bits / 2 ^ (8 * i)) % 256) end
  msg = msg .. "\128" .. string.rep("\0", (55 - ml) % 64) .. table.concat(lenBytes)
  local w = {}
  for chunk = 1, #msg, 64 do
    for i = 0, 15 do
      local a, b, c, d = msg:byte(chunk + i * 4, chunk + i * 4 + 3)
      w[i] = ((a * 256 + b) * 256 + c) * 256 + d
    end
    for i = 16, 63 do
      local s0 = bxor(rrot(w[i - 15], 7), rrot(w[i - 15], 18), rsh(w[i - 15], 3))
      local s1 = bxor(rrot(w[i - 2], 17), rrot(w[i - 2], 19), rsh(w[i - 2], 10))
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) % 4294967296
    end
    local a, b, c, d, e, f, g, h = H[1], H[2], H[3], H[4], H[5], H[6], H[7], H[8]
    for i = 0, 63 do
      local S1 = bxor(rrot(e, 6), rrot(e, 11), rrot(e, 25))
      local ch = bxor(band(e, f), band(bnot(e), g))
      local t1 = (h + S1 + ch + SHA_K[i + 1] + w[i]) % 4294967296
      local S0 = bxor(rrot(a, 2), rrot(a, 13), rrot(a, 22))
      local maj = bxor(band(a, b), band(a, c), band(b, c))
      local t2 = (S0 + maj) % 4294967296
      h, g, f, e, d, c, b, a = g, f, e, (d + t1) % 4294967296, c, b, a, (t1 + t2) % 4294967296
    end
    H[1] = (H[1] + a) % 4294967296; H[2] = (H[2] + b) % 4294967296
    H[3] = (H[3] + c) % 4294967296; H[4] = (H[4] + d) % 4294967296
    H[5] = (H[5] + e) % 4294967296; H[6] = (H[6] + f) % 4294967296
    H[7] = (H[7] + g) % 4294967296; H[8] = (H[8] + h) % 4294967296
  end
  local out = {}
  for i = 1, 8 do
    local v = H[i]
    out[i] = string.char(math.floor(v / 16777216) % 256, math.floor(v / 65536) % 256, math.floor(v / 256) % 256, v % 256)
  end
  return table.concat(out)
end

local function toHex(s)
  return (s:gsub(".", function(ch) return ("%02x"):format(ch:byte()) end))
end

local function hmacSha256(key, msg)
  if #key > 64 then key = sha256raw(key) end
  key = key .. string.rep("\0", 64 - #key)
  local ipad, opad = {}, {}
  for i = 1, 64 do
    local b = key:byte(i)
    ipad[i] = string.char(bit32.bxor(b, 0x36))
    opad[i] = string.char(bit32.bxor(b, 0x5c))
  end
  return toHex(sha256raw(table.concat(opad) .. sha256raw(table.concat(ipad) .. msg)))
end

-- ------------------------------------------------------------
-- Remote link: signed messages
-- ------------------------------------------------------------
-- Message on the air: { type = "state"|"cmd", data = <serialized payload>, mac = HMAC(key, type..data) }
-- Payload carries t = os.epoch("utc"); receivers reject old (maxSkew) and repeated (t <= last) messages.
local netLastT = {}
local serverId  -- remote: computer id of the reactor computer (learned from its state messages)

local function netOpen()
  for _, name in ipairs(wirelessModems()) do
    if not rednet.isOpen(name) then rednet.open(name) end
  end
  return rednet.isOpen()
end

local netSendT = 0
local function netPack(kind, payload)
  -- strictly increasing, so two messages in the same millisecond are not taken as a replay
  netSendT = math.max(os.epoch("utc"), netSendT + 1)
  payload.t = netSendT
  local data = textutils.serialize(payload, { compact = true })
  return { type = kind, data = data, mac = hmacSha256(NET.key, kind .. data) }
end

-- returns the payload table if signature, age and order are fine
local function netVerify(msg, kind, from)
  if type(msg) ~= "table" or msg.type ~= kind or type(msg.data) ~= "string" or type(msg.mac) ~= "string" then return nil end
  if hmacSha256(NET.key, kind .. msg.data) ~= msg.mac then return nil, "bad signature" end
  local payload = textutils.unserialize(msg.data)
  if type(payload) ~= "table" or type(payload.t) ~= "number" then return nil, "bad payload" end
  local now = os.epoch("utc")
  if math.abs(now - payload.t) > NET.maxSkew * 1000 then return nil, "too old" end
  local key = kind .. ":" .. tostring(from)
  if netLastT[key] and payload.t <= netLastT[key] then return nil, "replay" end
  netLastT[key] = payload.t
  return payload
end

function sendCmd(cmd, arg)   -- forward-declared above (used by ack)
  if not serverId then
    event("Remote: no link to reactor, command not sent", colors.orange)
    return false
  end
  rednet.send(serverId, netPack("cmd", { cmd = cmd, arg = arg }), NET.protocol)
  event("Remote: sent " .. cmd .. (arg ~= nil and (" " .. tostring(arg)) or ""), colors.lightBlue)
  return true
end

-- ------------------------------------------------------------
-- Actions
-- ------------------------------------------------------------
-- latched = operator/watchdog wants the reactor OFF. If it turns on anyway
-- (e.g. a Logic Adapter in Activation mode), the script shuts it down again.
local latched = false
local scramClock = -100 -- time of the last SCRAM (os.clock)
local prevActive  -- last known status, for "switched externally" messages
local rampStop    -- defined further down
local autoStop    -- defined further down
local autoActive  -- defined further down: is auto mode running?

-- what to restore after the next START (see RESTART)
local restart = { target = nil, auto = false, pending = false }

-- right after a SCRAM: remember the old rate / auto mode and drop to the safe start rate
local function safeRestartPrep(onStart)
  if REMOTE or not RESTART.enabled then return end
  if autoActive and autoActive() then restart.auto = true end
  local cur = get(reactor, "getBurnRate")
  if not cur or cur <= RESTART.burn then return end
  restart.target = math.max(restart.target or 0, cur)
  if call(reactor, "setBurnRate", RESTART.burn) then
    event(("Burn rate %.1f -> %.1f mB/t for a safe %s"):format(cur, RESTART.burn, onStart and "start-up" or "restart"),
      colors.lightBlue)
  end
end

-- Mekanism calls the method "getStatus" (true = active), not "isActive"
local function scram(reason)
  if REMOTE then return sendCmd("scram") end
  latched = true
  safeRestartPrep()
  if rampStop then rampStop("SCRAM", colors.red) end
  if autoStop then autoStop("SCRAM", colors.red) end
  if get(reactor, "getStatus") then
    local ok, err = call(reactor, "scram")
    if ok then
      prevActive = false; scramClock = os.clock(); event("SCRAM: " .. reason, colors.red)
      raise("crit", reason == "manual" and "SCRAM button pressed (control room)" or ("SCRAM: " .. reason),
        "scram", false)
    else
      event("SCRAM failed: " .. tostring(err), colors.orange)
      raise("crit", "SCRAM failed: " .. tostring(err), "scramfail", false)
    end
  elseif reason == "manual" then
    event("Reactor is already off", colors.lightGray)
  end
end

-- ------------------------------------------------------------
-- Radiation detectors
-- ------------------------------------------------------------
-- rad.list = { {name=, label=, v=Sv/h or nil}, ... } sorted high -> low; also mirrored to the remote
local rad = { list = {}, max = nil, maxLabel = nil, level = 0, detectors = {}, labels = {}, scanAt = -100, lost = {} }

local function fmtSv(v)
  if not v then return "n/a" end
  if v < 1e-6 then return ("%.0f nSv/h"):format(v * 1e9)
  elseif v < 1e-3 then return ("%.1f uSv/h"):format(v * 1e6)
  elseif v < 1 then return ("%.1f mSv/h"):format(v * 1e3) end
  return ("%.2f Sv/h"):format(v)
end

local function radLoadLabels()
  rad.labels = {}
  if not fs.exists(RADIATION.labelFile) then return end
  local f = fs.open(RADIATION.labelFile, "r")
  while true do
    local line = f.readLine()
    if not line then break end
    local name, label = line:match("^%s*([^=]-)%s*=%s*(.-)%s*$")
    if name and name ~= "" and label ~= "" then rad.labels[name] = label end
  end
  f.close()
end

local function radLabel(name) return rad.labels[name] or name end

local function radScan()
  if os.clock() - rad.scanAt < 10 then return end
  rad.scanAt = os.clock()
  local found = {}
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "environment_detector") or peripheral.hasType(n, "environmentDetector") then
      found[#found + 1] = n
    end
  end
  table.sort(found)
  rad.detectors = found
end

-- "Reactor hall 2.3 mSv/h, Waste line 40.0 uSv/h, ..." (highest first)
local function radSummary(maxItems)
  local parts = {}
  for _, d in ipairs(rad.list) do
    if #parts >= (maxItems or 6) then break end
    parts[#parts + 1] = d.label .. " " .. fmtSv(d.v)
  end
  return table.concat(parts, ", ")
end

-- called by sample() with the raw readings { [name] = value or nil }
local function radTick(readings)
  local list, max, maxLabel = {}, nil, nil
  for _, name in ipairs(rad.detectors) do
    local v = readings[name]
    local label = radLabel(name)
    if v == nil then
      if not rad.lost[name] then
        rad.lost[name] = true
        raise("warn", ("Radiation detector %s not responding"):format(label), "radlost" .. name)
      end
    else
      if rad.lost[name] then rad.lost[name] = nil; event(("Radiation detector %s back"):format(label), colors.lime) end
      if not max or v > max then max, maxLabel = v, label end
    end
    list[#list + 1] = { name = name, label = label, v = v }
  end
  table.sort(list, function(a, b) return (a.v or -1) > (b.v or -1) end)
  rad.list, rad.max, rad.maxLabel = list, max, maxLabel

  local R = RADIATION
  local lvl = rad.level
  if max then
    if max >= R.scram then lvl = 2
    elseif max >= R.warn then lvl = (lvl == 2 and max >= R.scram * R.clearFrac) and 2 or 1
    elseif lvl >= 1 and max >= R.warn * R.clearFrac then lvl = 1
    else lvl = 0 end
  end
  if lvl > rad.level then
    if lvl == 2 then
      local lines = {}
      for _, d in ipairs(rad.list) do
        if #lines >= 8 then break end
        local c = not d.v and "dark_gray" or (d.v >= R.scram and "red" or (d.v >= R.warn and "gold" or "green"))
        lines[#lines + 1] = { ("%-s: %s"):format(d.label, fmtSv(d.v)), c }
      end
      event(("Radiation detectors: %s"):format(radSummary()), colors.red)
      raise("crit", ("RADIATION %s at %s - investigate!"):format(fmtSv(max), maxLabel), "radcrit", nil, lines)
    else
      raise("major", ("Radiation %s at %s"):format(fmtSv(max), maxLabel), "radwarn")
    end
  elseif lvl < rad.level then
    event(("Radiation back to %s (max %s at %s)"):format(lvl == 1 and "LOW" or "background", fmtSv(max), maxLabel),
      colors.lime)
  end
  rad.level = lvl
end

-- "reactor radnames": give every detector a readable name (stored in reactor.rad)
local function radNames()
  radLoadLabels()
  rad.scanAt = -100
  radScan()
  print(("%d Environment Detector(s) found."):format(#rad.detectors))
  if #rad.detectors == 0 then return end
  print("Which is which: right-click the wired modem next to a detector,")
  print("the chat then shows its name (environment_detector_N).")
  print("Enter a name, empty = keep the current one.")
  for _, name in ipairs(rad.detectors) do
    local ok, v = pcall(peripheral.call, name, "getRadiationRaw")
    write(("%s (%s) [%s]: "):format(name, ok and fmtSv(v) or "n/a", rad.labels[name] or "-"))
    local inp = read()
    if inp and inp:gsub("%s", "") ~= "" then rad.labels[name] = inp:gsub("^%s+", ""):gsub("%s+$", "") end
  end
  local f = fs.open(RADIATION.labelFile, "w")
  for name, label in pairs(rad.labels) do f.writeLine(name .. "=" .. label) end
  f.close()
  print("Saved to " .. RADIATION.labelFile .. ". Restart reactor to use the names.")
end

-- A limit that is exceeded right now (fresh read): starting would only trip the watchdog again
local function startBlocker()
  local L = LIMITS
  local d = get(reactor, "getDamagePercent")
  if d and d > L.maxDamage then return ("Damage %d%% (limit %d%%)"):format(d, L.maxDamage) end
  local t = get(reactor, "getTemperature")
  if t and t > L.maxTemp then return ("Temperature %.0f K (limit %.0f K)"):format(t, L.maxTemp) end
  local h = get(reactor, "getHeatedCoolantFilledPercentage")
  if h and h > L.maxHeated then return ("Heated Coolant %.0f%% (limit %.0f%%)"):format(h * 100, L.maxHeated * 100) end
  local w = get(reactor, "getWasteFilledPercentage")
  if w and w > L.maxWaste then return ("Waste %.0f%% (limit %.0f%%)"):format(w * 100, L.maxWaste * 100) end
  local e = get(turbine, "getEnergyFilledPercentage")
  if e and e > L.maxTurbineEnergy then return ("Turbine buffer %.0f%% (limit %.0f%%)"):format(e * 100, L.maxTurbineEnergy * 100) end
  if RADIATION.enabled then
    for _, name in ipairs(rad.detectors) do
      local v = get(name, "getRadiationRaw")
      if v and v >= RADIATION.scram then
        return ("Radiation %s at %s (limit %s) - find the leak first"):format(fmtSv(v), radLabel(name), fmtSv(RADIATION.scram))
      end
    end
  end
end

local function start()
  if REMOTE then return sendCmd("start") end
  local why = startBlocker()
  if why then
    event("Cannot start: " .. why, colors.orange)
    raise("warn", "Start refused: " .. why, "startblock", false)
    return
  end
  latched = false
  if not get(reactor, "getStatus") then
    if get(reactor, "isFormed") == false then
      event("Cannot start: reactor is not formed", colors.orange)
      return
    end
    safeRestartPrep(true)   -- never start above RESTART.burn
    local ok, err = call(reactor, "activate")
    if ok then
      prevActive = true; event("Reactor started", colors.lime); startChime()
      if RESTART.enabled then restart.pending = true end
    else event("Start failed: " .. tostring(err), colors.orange) end
  end
end

-- fromRamp = true: change made by the ramp controller (no own log entry, no abort)
local function setBurn(new, fromRamp)
  if REMOTE then return sendCmd("burn", new) end
  if not fromRamp then restart.target, restart.auto, restart.pending = nil, false, false end
  if not fromRamp and rampStop then rampStop("manual burn change") end
  if not fromRamp and autoStop then autoStop("manual burn change") end
  local max = get(reactor, "getMaxBurnRate") or new
  new = math.max(0, math.min(max, new))
  new = math.floor(new * 10 + 0.5) / 10
  local ok = call(reactor, "setBurnRate", new)
  if ok and not fromRamp then
    event(("Burn Rate -> %.1f mB/t"):format(new), colors.lightBlue)
  end
  return ok, new
end

local function adjustBurn(delta)
  if REMOTE then return sendCmd("burnDelta", delta) end
  setBurn((get(reactor, "getBurnRate") or 0) + delta)
end

local DUMP_MODES = { "IDLE", "DUMPING_EXCESS", "DUMPING" }
local DUMP_LABEL = { IDLE = "Idle", DUMPING_EXCESS = "Dumping Excess", DUMPING = "Dumping" }

local function setDump(mode)
  if REMOTE then return sendCmd("dump", mode) end
  if not turbine then return end
  local ok = call(turbine, "setDumpingMode", mode)
  if not ok then
    -- Fallback: cycle until the mode matches
    for _ = 1, #DUMP_MODES do
      if get(turbine, "getDumpingMode") == mode then ok = true; break end
      call(turbine, "incrementDumpingMode")
    end
  end
  if ok then event("Turbine dump mode -> " .. (DUMP_LABEL[mode] or mode), colors.lightBlue)
  else event("Could not set dump mode", colors.orange) end
end

-- ------------------------------------------------------------
-- Ramp controller
-- ------------------------------------------------------------
-- Flow: set step -> observe (trend of coolant/boiler water and temperature)
--   calm          -> next step, step size x grow
--   too fast      -> hold until calm; next step x shrink
--   critical      -> take back the last step, step size x critShrink
--   maxReverts x critical -> ramp stays at the last safe value
local ramp = { active = false, status = "OFF" }
local trendData = {}

local function trendReset() trendData = {} end

local function trendPush(key, v, t)
  if v == nil then return end
  local list = trendData[key]
  if not list then list = {}; trendData[key] = list end
  list[#list + 1] = { t = t, v = v }
  while #list > 1 and t - list[1].t > RAMP.trendWindow do table.remove(list, 1) end
end

-- Slope in units per second (linear regression), nil if not enough data
local function slope(key)
  local list = trendData[key]
  if not list or #list < 4 then return nil end
  if list[#list].t - list[1].t < RAMP.trendWindow * 0.4 then return nil end
  local n, st, sv, stt, stv = #list, 0, 0, 0, 0
  for _, p in ipairs(list) do
    st, sv = st + p.t, sv + p.v
    stt, stv = stt + p.t * p.t, stv + p.t * p.v
  end
  local d = n * stt - st * st
  if d == 0 then return nil end
  return (n * stv - st * sv) / d
end

rampStop = function(reason, color)
  if REMOTE then if reason == "manual" then sendCmd("rampStop") end return end
  if not ramp.active then return end
  ramp.active = false
  ramp.status = "OFF"
  event("Ramp stopped: " .. reason, color or colors.orange)
end

local function rampNextStep(cur)
  local inc = math.min(ramp.step, ramp.target - cur)
  local _, new = setBurn(cur + inc, true)
  ramp.lastStep = (new or cur + inc) - cur
  ramp.holdStart = os.clock()
  ramp.fast, ramp.reverted, ramp.stableSince, ramp.safeSince = false, false, nil, nil
  trendReset()
  event(("Ramp: %.1f -> %.1f mB/t (step %.1f)"):format(cur, new or cur + inc, ramp.lastStep), colors.lightBlue)
end

-- fromAuto = true: triggered by auto mode (does not stop auto mode)
local function rampStart(target, fromAuto)
  if REMOTE then return sendCmd("ramp", target) end
  if not fromAuto then restart.pending, restart.target, restart.auto = false, nil, false end  -- operator decides
  if not fromAuto and autoStop then autoStop("manual ramp") end
  local max = get(reactor, "getMaxBurnRate") or target
  target = math.floor(math.max(0, math.min(max, target)) * 10 + 0.5) / 10
  local cur = get(reactor, "getBurnRate") or 0
  if ramp.active then rampStop("new target", colors.lightBlue) end
  if target <= cur then
    -- Ramping down is harmless: set directly
    setBurn(target, fromAuto)
    if fromAuto then event(("Auto: Burn Rate -> %.1f mB/t"):format(target), colors.lightBlue) end
    return
  end
  ramp = { active = true, target = target, step = RAMP.startStep, status = "START",
           reverts = 0, holdStart = os.clock(), lastStep = 0 }
  event(("Ramp started: target %.1f mB/t (current %.1f)"):format(target, cur), colors.lightBlue)
  trendReset()
  if not get(reactor, "getStatus") then
    -- Reactor off: start with a small value
    local first = math.min(RAMP.startStep, target)
    setBurn(first, true)
    ramp.lastStep = first
    start()
  else
    rampNextStep(cur)
  end
end

-- Trends are recorded whenever the reactor runs (used by ramp and runback)
local function trendsTick(s)
  if not s.active then return end
  local now = os.clock()
  trendPush("cool", s.coolAmt, now)
  trendPush("water", s.waterAmt, now)
  trendPush("temp", s.temp, now)
  trendPush("heatedT", s.heated, now)
end

-- Assessment shared by ramp and runback: forecasts, "critical" / "too fast" / "calm"
local function assess(s)
  local L = LIMITS

  -- Forecast: when does a buffer reach its watchdog limit at the current trend?
  local worstProj, worstName, worstRatio, ratioName
  local function check(name, key, amt, ticks, minTicks)
    if not amt or not ticks or ticks <= 0 then return end
    local ratio = ticks / minTicks
    if not worstRatio or ratio < worstRatio then worstRatio, ratioName = ratio, name end
    local sl = slope(key)
    if sl and sl < 0 then
      local minAmt = amt / ticks * minTicks
      local proj = (amt - minAmt) / -sl
      if not worstProj or proj < worstProj then worstProj, worstName = proj, name end
    end
  end
  check("Coolant", "cool", s.coolAmt, s.coolTicks, L.minCoolantTicks)
  if s.sodium then check("Boiler water", "water", s.waterAmt, s.waterTicks, L.minWaterTicks) end
  -- Heated coolant filling up in the reactor: time until the watchdog limit (maxHeated)
  local hSlope = slope("heatedT")
  if hSlope and hSlope > 0 and s.heated then
    local proj = (L.maxHeated - s.heated) / hSlope
    if not worstProj or proj < worstProj then worstProj, worstName = proj, "Heated coolant" end
  end
  local tSlope = slope("temp")
  local tProj = (tSlope and tSlope > 0 and s.temp) and (L.maxTemp * RAMP.tempCrit - s.temp) / tSlope or nil

  local temp = s.temp or 0
  local critReason
  if temp > L.maxTemp * RAMP.tempCrit then critReason = ("Temperature %.0f K"):format(temp)
  elseif s.heated and s.heated > L.maxHeated * 0.85 and not (hSlope and hSlope < 0) then
    critReason = ("Heated coolant %.0f%%"):format(s.heated * 100)   -- only while not already falling
  elseif worstRatio and worstRatio < RAMP.bufferMargin then
    critReason = ("%s lasts only %.1f ticks"):format(ratioName, worstRatio * (ratioName == "Coolant" and L.minCoolantTicks or L.minWaterTicks))
  elseif worstProj and worstProj < RAMP.critHorizon then critReason = ("%s at limit in %.0f s"):format(worstName, worstProj)
  end
  local fastReason
  if worstProj and worstProj < RAMP.safeHorizon then fastReason = ("%s: limit in %.0f s"):format(worstName, worstProj)
  elseif temp > L.maxTemp * RAMP.tempWarn then fastReason = ("Temperature %.0f K"):format(temp)
  elseif s.heated and s.heated > L.maxHeated * 0.7 and not (hSlope and hSlope < 0) then
    fastReason = ("Heated coolant %.0f%%"):format(s.heated * 100)
  elseif tProj and tProj < RAMP.safeHorizon then fastReason = ("Temperature rising %.1f K/s"):format(tSlope)
  elseif s.energy and s.energy > 0.95 and s.dump ~= "DUMPING_EXCESS" and s.dump ~= "DUMPING" then fastReason = "turbine buffer full"
  elseif s.wasteLevel == "CRITICAL" then fastReason = "waste backlog"
  end
  local haveData = slope("cool") ~= nil or slope("water") ~= nil or tSlope ~= nil or hSlope ~= nil
  local calm = haveData and not fastReason
    and (not worstProj or worstProj > RAMP.calmHorizon)
    and (not tSlope or tSlope < RAMP.tempSlopeMax)
  return { worstProj = worstProj, worstName = worstName, worstRatio = worstRatio, tSlope = tSlope,
           hSlope = hSlope, critReason = critReason, fastReason = fastReason, haveData = haveData, calm = calm }
end

local function rampTick(s, A)
  if not ramp.active then return end
  local now = os.clock()
  if not s.active then
    -- right after start the status may still read "off"
    if now - ramp.holdStart > 3 then rampStop("reactor is off") end
    return
  end
  local L = LIMITS
  local cur = s.burnSet or 0

  local worstProj, worstName, tSlope = A.worstProj, A.worstName, A.tSlope
  local critReason, fastReason, haveData, calm = A.critReason, A.fastReason, A.haveData, A.calm
  ramp.proj, ramp.projName, ramp.tSlope, ramp.ratio = A.worstProj, A.worstName, A.tSlope, A.worstRatio

  local elapsed = now - ramp.holdStart

  if critReason then
    ramp.status = "BACKOFF"
    if now - (ramp.lastRevert or -100) > 5 then
      ramp.reverts = ramp.reverts + 1
      local back = math.max(ramp.lastStep or 0, ramp.step, RAMP.minStep)
      local _, new = setBurn(math.max(0, cur - back), true)
      ramp.step = math.max(RAMP.minStep, ramp.step * RAMP.critShrink)
      ramp.lastRevert, ramp.reverted, ramp.holdStart, ramp.stableSince, ramp.lastStep = now, true, now, nil, 0
      ramp.safeSince = nil
      trendReset()
      event(("Ramp: critical (%s) -> back to %.1f mB/t, step now %.1f"):format(critReason, new or 0, ramp.step), colors.red)
      raise("warn", "Ramp backed off: " .. critReason, "rampcrit", false)
      if ramp.reverts >= RAMP.maxReverts then
        ramp.active = false
        ramp.status = "LIMIT"
        event(("Ramp stopped: limit reached, staying at %.1f mB/t"):format(new or 0), colors.orange)
        raise("warn", ("Ramp stopped at limit %.1f mB/t"):format(new or 0), "ramplimit", false)
      end
    end
    return
  end

  if fastReason then
    if not ramp.fast then event("Ramp: holding, " .. fastReason, colors.orange) end
    ramp.fast, ramp.stableSince, ramp.safeSince = true, nil, nil
    ramp.status = "HOLDING"
    ramp.reason = fastReason
    if elapsed > RAMP.holdMax then
      -- not getting calm anymore: this is the limit
      ramp.active = false
      ramp.status = "LIMIT"
      event(("Ramp stopped: %s for %.0f s, staying at %.1f mB/t"):format(fastReason, elapsed, cur), colors.orange)
    end
    return
  end

  -- show why it isn't moving on (yet)
  if not haveData then ramp.reason = "collecting samples"
  elseif worstProj and worstProj <= RAMP.calmHorizon then
    ramp.reason = ("%s: limit in %.0f s (slow)"):format(worstName, worstProj)
  elseif tSlope and tSlope >= RAMP.tempSlopeMax then
    ramp.reason = ("Temperature rising %.1f K/s"):format(tSlope)
  else ramp.reason = nil end
  if calm then ramp.stableSince = ramp.stableSince or now else ramp.stableSince = nil end
  -- "safe": enough samples and no hold condition (forecasts > safeHorizon)
  if haveData then ramp.safeSince = ramp.safeSince or now else ramp.safeSince = nil end
  ramp.status = calm and "STABLE" or "WATCHING"

  local ready = elapsed >= RAMP.holdMin and ramp.stableSince and (now - ramp.stableSince) >= RAMP.stableFor
  local safeReady = elapsed >= RAMP.holdMin and ramp.safeSince and (now - ramp.safeSince) >= RAMP.safeFor
  local timeout = elapsed >= RAMP.holdMax
  if not (ready or safeReady or timeout) then return end

  if cur >= ramp.target - 0.05 then
    ramp.active = false
    ramp.status = "DONE"
    event(("Ramp done: %.1f mB/t reached"):format(cur), colors.lime)
    return
  end
  if ramp.fast then
    ramp.step = math.max(RAMP.minStep, ramp.step * RAMP.shrink)
  elseif not ramp.reverted and ready then
    ramp.step = math.min(RAMP.maxStep, ramp.step * RAMP.grow)
  end
  rampNextStep(cur)
end

-- ------------------------------------------------------------
-- Auto mode
-- ------------------------------------------------------------
-- Phases: MEASURING (fuel production) -> PROBING (ramp to the safe limit)
--         -> HOLDING (setpoint = min(margin x limit, fuelFactor x production), every interval s)
local auto = { active = false, phase = "OFF" }
autoActive = function() return auto.active end
local fuelHist = {}

-- Reads the fuel stock in ME. meStatus explains why it fails.
local meStatus = "?"
local meRescan = -100
local function readMeFuel()
  if not meBridge then
    -- Bridge may have been connected after program start: search again every 10 s
    if os.clock() - meRescan > 10 then
      meRescan = os.clock()
      meBridge = find("me_bridge", "meBridge")
      if meBridge then event("ME Bridge found: " .. meBridge, colors.lime) end
    end
    if not meBridge then meStatus = "no ME Bridge on network"; return nil end
  end
  if get(meBridge, "isConnected") == false or get(meBridge, "isOnline") == false then
    meStatus = "bridge not connected to ME"
    return nil
  end
  local ok, r, err = pcall(peripheral.call, meBridge, "getChemical", { name = AUTO.fuelName })
  if ok and type(r) == "table" and (r.count or r.amount) then meStatus = "ok"; return r.count or r.amount end
  local ok2, list, err2 = pcall(peripheral.call, meBridge, "getChemicals")
  if ok2 and type(list) == "table" then
    for _, c in ipairs(list) do
      if c.name == AUTO.fuelName then meStatus = "ok"; return c.count or c.amount or 0 end
    end
    meStatus = ("ok, no fissile fuel in ME (%d chemicals)"):format(#list)
    return 0
  end
  meStatus = "error: " .. tostring((ok and err) or r or (ok2 and err2) or list or "unknown")
  return nil
end

-- Production in mB/t from stock trend (ME + reactor tank) plus average consumption
local function fuelProduction()
  if #fuelHist < 10 then return nil end
  local last = fuelHist[#fuelHist].t
  local pts = {}
  for _, p in ipairs(fuelHist) do if last - p.t <= AUTO.fuelWindow then pts[#pts + 1] = p end end
  if #pts < 10 or last - pts[1].t < AUTO.fuelMinSpan then return nil end
  local n, st, sv, stt, stv, burnSum = #pts, 0, 0, 0, 0, 0
  for _, p in ipairs(pts) do
    st, sv = st + p.t, sv + p.v
    stt, stv = stt + p.t * p.t, stv + p.t * p.v
    burnSum = burnSum + p.burn
  end
  local d = n * stt - st * st
  if d == 0 then return nil end
  local slopePerSec = (n * stv - st * sv) / d          -- mB/s stock change
  return math.max(0, slopePerSec / 20 + burnSum / n)   -- mB/t
end

autoStop = function(reason, color)
  if REMOTE then if reason == "manual" then sendCmd("autoStop") end return end
  if not auto.active then return end
  auto.active = false
  auto.phase = "OFF"
  if ramp.active then rampStop("auto stopped", colors.lightGray) end
  event("Auto stopped: " .. reason, color or colors.orange)
end

local function probeTarget()
  local max = get(reactor, "getMaxBurnRate") or 0
  local prod = fuelProduction()
  if prod and prod > 0 then return math.min(max, prod * AUTO.probeHeadroom) end
  return max
end

local function autoProbe(now)
  auto.phase = "PROBING"
  auto.probeTime = now
  local t = probeTarget()
  event(("Auto: probing safe limit (up to %.1f mB/t)"):format(t), colors.lightBlue)
  rampStart(t, true)
end

local function autoStart()
  if REMOTE then return sendCmd("auto") end
  restart.pending, restart.target, restart.auto = false, nil, false
  if ramp.active then rampStop("auto started", colors.lightGray) end
  local now = os.clock()
  auto = { active = true, phase = "MEASURING", start = now, lastAdjust = -1e9 }
  if meBridge then
    event(("Auto started: measuring fuel production for %d s"):format(AUTO.fuelMinSpan), colors.lightBlue)
  else
    event("Auto started without ME Bridge: safety limit only", colors.orange)
    autoProbe(now)
  end
end

-- ------------------------------------------------------------
-- Waste backlog
-- ------------------------------------------------------------
local waste = { level = "?", prevLevel = "?" }
local wasteHist = {}

local function readMeChemical(name)
  if not meBridge then return nil end
  local ok, r = pcall(peripheral.call, meBridge, "getChemical", { name = name })
  if ok and type(r) == "table" and (r.count or r.amount) then return r.count or r.amount end
  local ok2, list = pcall(peripheral.call, meBridge, "getChemicals")
  if ok2 and type(list) == "table" then
    for _, c in ipairs(list) do
      if c.name == name then return c.count or c.amount or 0 end
    end
    return 0
  end
  return nil
end

-- Processing in mB/t = average burn rate (= waste output) - stock increase
local function wasteProcessing()
  if #wasteHist < 10 then return nil end
  local last = wasteHist[#wasteHist].t
  local pts = {}
  for _, p in ipairs(wasteHist) do if last - p.t <= WASTE.window then pts[#pts + 1] = p end end
  if #pts < 10 or last - pts[1].t < WASTE.minSpan then return nil end
  local n, st, sv, stt, stv, burnSum = #pts, 0, 0, 0, 0, 0
  for _, p in ipairs(pts) do
    st, sv = st + p.t, sv + p.v
    stt, stv = stt + p.t * p.t, stv + p.t * p.v
    burnSum = burnSum + p.burn
  end
  local d = n * stt - st * st
  if d == 0 then return nil end
  local slopePerSec = (n * stv - st * sv) / d
  return math.max(0, burnSum / n - slopePerSec / 20), slopePerSec
end

local function wasteTick(s)
  local now = os.clock()
  s.meWaste = readMeChemical(WASTE.name)
  if s.meWaste then
    wasteHist[#wasteHist + 1] = { t = now, v = s.meWaste + (s.rWaste or 0), burn = s.burn or 0 }
    while #wasteHist > 1 and now - wasteHist[1].t > WASTE.window do table.remove(wasteHist, 1) end
  end
  waste.proc, waste.slope = wasteProcessing()
  waste.stock = s.meWaste

  local frac = (WASTE.capacity and s.meWaste) and s.meWaste / WASTE.capacity or nil
  waste.frac = frac
  local stock = s.meWaste or 0
  -- Hysteresis: once backlogged, it only clears 10 % below the threshold (no flapping)
  local hyst = WASTE.hysteresis or 0.9
  local kH = waste.level == "CRITICAL" and hyst or 1
  local kS = (waste.level == "BACKLOG" or waste.level == "CRITICAL") and hyst or 1
  local hard = (frac and frac >= WASTE.hardFrac * kH) or (not frac and s.meWaste and stock >= WASTE.hardStock * kH)
            or (s.waste and s.waste >= WASTE.reactorHard * kH)
  local soft = hard or (frac and frac >= WASTE.softFrac * kS) or (not frac and s.meWaste and stock >= WASTE.softStock * kS)
            or (s.waste and s.waste >= WASTE.reactorSoft * kS)
  if not s.meWaste and not s.waste then waste.level = "?"
  elseif hard then waste.level = "CRITICAL"
  elseif soft then waste.level = "BACKLOG"
  else waste.level = "OK" end

  -- Time until full (only with known capacity and rising stock)
  waste.eta = nil
  if WASTE.capacity and waste.slope and waste.slope > 0 and s.meWaste then
    waste.eta = (WASTE.capacity - s.meWaste) / waste.slope
  end

  if waste.level ~= waste.prevLevel and waste.prevLevel ~= "?" then
    local why = (s.waste and s.waste >= WASTE.reactorSoft) and (" (reactor tank %.0f%%)"):format(s.waste * 100) or ""
    if waste.level == "CRITICAL" then
      event("Waste backlog critical: processing can't keep up" .. why, colors.red)
      raise("major", "Waste backlog critical" .. why, "wastecrit", false)
    elseif waste.level == "BACKLOG" then
      event("Waste backing up: " .. si(s.meWaste) .. " mB in ME" .. why, colors.orange)
      raise("warn", "Waste backing up: " .. si(s.meWaste) .. " mB in ME" .. why, "wastesoft", false)
    elseif waste.level == "OK" then
      event("Waste backlog cleared", colors.lime)
    end
  end
  waste.prevLevel = waste.level
  s.wasteLevel = waste.level
end

local function autoTick(s)
  local now = os.clock()
  -- Always record fuel stock (even without auto) so the measurement is already running
  if s.meFuel then
    fuelHist[#fuelHist + 1] = { t = now, v = s.meFuel + (s.rFuel or 0), burn = s.burn or 0 }
    while #fuelHist > 1 and now - fuelHist[1].t > AUTO.fuelWindow do table.remove(fuelHist, 1) end
  end
  auto.prod = fuelProduction()
  if not auto.active then return end
  local cur = s.burnSet or 0

  if auto.phase == "MEASURING" then
    if auto.prod or now - auto.start > 2 * AUTO.fuelMinSpan then autoProbe(now) end
    return
  end

  if auto.phase == "PROBING" then
    if ramp.active then return end
    if ramp.status ~= "DONE" and ramp.status ~= "LIMIT" then
      autoStop("probing aborted")
      return
    end
    auto.limit = cur
    auto.limitIsMax = ramp.status == "DONE"
    auto.phase = "HOLDING"
    auto.lastAdjust = -1e9
    event(("Auto: safe limit %.1f mB/t%s"):format(cur, auto.limitIsMax and " (target reached, limit may be higher)" or ""), colors.lime)
    -- set the setpoint right below
  end

  -- HOLDING
  if ramp.active then return end
  if auto.rampedTo and ramp.status == "LIMIT" and cur < auto.rampedTo - 0.05 then
    auto.limit = math.min(auto.limit, cur)
    event(("Auto: limit dropped to %.1f mB/t"):format(cur), colors.orange)
  end
  auto.rampedTo = nil
  -- Waste backlog getting worse: don't wait for the next interval
  if waste.level ~= auto.lastWasteLevel then
    if waste.level == "BACKLOG" or waste.level == "CRITICAL" then auto.lastAdjust = -1e9 end
    auto.lastWasteLevel = waste.level
  end
  if now - auto.lastAdjust < AUTO.interval then return end
  auto.lastAdjust = now

  local set, by = auto.limit * AUTO.margin, "safety"
  if auto.prod then
    local f = auto.prod * ((s.meFuel or 0) < AUTO.reserve and 0.8 or AUTO.fuelFactor)
    if f < set then set, by = f, "Fuel" end
  end
  if waste.level == "BACKLOG" or waste.level == "CRITICAL" then
    local factor = waste.level == "CRITICAL" and 0.8 or WASTE.factor
    -- processing not measured: 20 % below the current value
    local w = waste.proc and waste.proc * factor or cur * 0.8
    if w < set then set, by = w, "Waste" end
  end
  set = math.floor(math.max(0, set) * 10 + 0.5) / 10
  auto.setpoint, auto.limitBy = set, by

  if math.abs(set - cur) >= AUTO.deadband then
    if set > cur then auto.rampedTo = set end
    rampStart(set, true)
  end

  if by == "safety" and now - auto.probeTime > AUTO.reprobe then autoProbe(now) end
end

-- Keypad on the reactor monitor
local keypad = { open = false, buf = "" }

local function keyPress(k)
  if k == "DEL" then
    keypad.buf = keypad.buf:sub(1, -2)
  elseif k == "CANCEL" then
    keypad.open, keypad.buf = false, ""
  elseif k == "OK" then
    local v = tonumber(keypad.buf)
    keypad.open, keypad.buf = false, ""
    if v then rampStart(v) else event("Ramp: invalid input", colors.orange) end
  elseif k == "." then
    if not keypad.buf:find(".", 1, true) then keypad.buf = keypad.buf .. "." end
  elseif #keypad.buf < 7 then
    keypad.buf = keypad.buf .. k
  end
end

-- ------------------------------------------------------------
-- Sampling + watchdog
-- ------------------------------------------------------------
-- ------------------------------------------------------------
-- Runback: critical forecast while no ramp is running -> lower burn rate
-- ------------------------------------------------------------
local runback = { last = -100 }
local function runbackTick(s, A)
  -- latched: the watchdog just SCRAMed in this sample, nothing to run back
  if not s.active or latched or ramp.active or not A.critReason then return end
  local now = os.clock()
  if now - runback.last < RUNBACK.interval then return end
  runback.last = now
  local cur = s.burnSet or 0
  if cur <= 0 then return end
  local _, new = setBurn(cur * RUNBACK.factor, true)
  trendReset()
  if auto.active and auto.limit then auto.limit = math.min(auto.limit, new or cur) end
  event(("Runback: %s -> burn %.1f -> %.1f mB/t"):format(A.critReason, cur, new or 0), colors.red)
  raise("major", "Runback: " .. A.critReason, "runback", false)
end

-- ------------------------------------------------------------
-- Data loss: a critical value missing for LIMITS.maxDataLoss s -> SCRAM / alarm
-- ------------------------------------------------------------
local dataSeen, dataAlarmed = {}, false
local function checkDataLoss(s)
  local now = os.clock()
  local keys = { { "temp", "reactor temperature" }, { "damage", "reactor damage" },
                 { "heated", "heated coolant" }, { "waste", "reactor waste" }, { "coolAmt", "cold coolant" } }
  if boiler and s.sodium then keys[#keys + 1] = { "waterAmt", "boiler water" } end
  if turbine then keys[#keys + 1] = { "energy", "turbine energy" } end
  local lost = {}
  for _, k in ipairs(keys) do
    if s[k[1]] ~= nil then dataSeen[k[1]] = now
    else
      dataSeen[k[1]] = dataSeen[k[1]] or now
      if now - dataSeen[k[1]] > LIMITS.maxDataLoss then lost[#lost + 1] = k[2] end
    end
  end
  s.dataLost = #lost > 0 and table.concat(lost, ", ") or nil
  if not s.dataLost then dataAlarmed = false; return end
  if s.active then
    scram("no data: " .. s.dataLost)
  elseif s.active == nil and not dataAlarmed then
    -- reactor itself unreachable: cannot SCRAM from here, only the hardware SCRAM protects now
    dataAlarmed = true
    if s.formed == false then
      raise("crit", "Reactor not formed (" .. s.dataLost .. ")", "unreach")
    else
      raise("crit", "Reactor unreachable (" .. s.dataLost .. ") - check cable/modem", "unreach")
    end
  end
end

-- ------------------------------------------------------------
-- Sodium feed from ME
-- ------------------------------------------------------------
local feed = { on = false, fails = 0 }
local function feedTick(s)
  s.feedOn = false
  if not FEED.enabled or not meBridge or not feedPort or not s.coolAmt then return end
  if s.coolName and s.coolName:find("water") then return end   -- water-cooled: nothing to do
  local cap = s._coolCap
  if type(cap) ~= "number" or cap <= 0 then
    cap = (s.coolant and s.coolant > 0) and s.coolAmt / s.coolant or nil
  end
  if not cap then return end
  local fill = s.coolAmt / cap
  if not feed.on and fill < FEED.low then
    feed.on = true
    event(("Sodium feed on (coolant %.0f%%)"):format(fill * 100), colors.lightBlue)
  elseif feed.on and fill >= FEED.high then
    feed.on = false
    event(("Sodium feed off (coolant %.0f%%)"):format(fill * 100), colors.lightBlue)
  end
  if not feed.on then return end
  s.feedOn = true
  local want = math.floor(math.min(FEED.maxPerCall, (FEED.high + 0.02) * cap - s.coolAmt))
  if want <= 0 then return end
  local ok, moved, err = pcall(peripheral.call, meBridge, "exportChemical", { name = FEED.name, count = want }, feedPort)
  if ok and type(moved) == "number" and moved > 0 then
    feed.fails = 0
  else
    feed.fails = feed.fails + 1
    if feed.fails == 5 then
      local why = (not ok and tostring(moved)) or tostring(err or "nothing moved (no sodium in ME?)")
      raise("major", "Sodium feed failing: " .. why, "feedfail")
    end
  end
end

local function sample()
  local specs = {
    -- Reactor
    { "formed", reactor, "isFormed" },
    { "bFormed", boiler, "isFormed" },
    { "tFormed", turbine, "isFormed" },
    { "active", reactor, "getStatus" },
    { "forceOff", reactor, "isForceDisabled" },
    { "damage", reactor, "getDamagePercent" },
    { "temp", reactor, "getTemperature" },
    { "burn", reactor, "getActualBurnRate" },
    { "burnSet", reactor, "getBurnRate" },
    { "burnMax", reactor, "getMaxBurnRate" },
    { "heating", reactor, "getHeatingRate" },
    { "boilEff", reactor, "getBoilEfficiency" },
    { "envLoss", reactor, "getEnvironmentalLoss" },
    { "assemb", reactor, "getFuelAssemblies" },
    { "surface", reactor, "getFuelSurfaceArea" },
    { "fuel", reactor, "getFuelFilledPercentage" },
    { "coolant", reactor, "getCoolantFilledPercentage" },
    { "heated", reactor, "getHeatedCoolantFilledPercentage" },
    { "waste", reactor, "getWasteFilledPercentage" },
    -- Boiler
    { "bTemp", boiler, "getTemperature" },
    { "boilRate", boiler, "getBoilRate" },
    { "boilMax", boiler, "getMaxBoilRate" },
    { "boilCap", boiler, "getBoilCapacity" },
    { "superh", boiler, "getSuperheaters" },
    { "bLoss", boiler, "getEnvironmentalLoss" },
    { "water", boiler, "getWaterFilledPercentage" },
    { "steam", boiler, "getSteamFilledPercentage" },
    { "bHot", boiler, "getHeatedCoolantFilledPercentage" },
    { "bCold", boiler, "getCooledCoolantFilledPercentage" },
    -- Turbine
    { "energy", turbine, "getEnergyFilledPercentage" },
    { "prod", turbine, "getProductionRate" },
    { "prodMax", turbine, "getMaxProduction" },
    { "flow", turbine, "getFlowRate" },
    { "flowMax", turbine, "getMaxFlowRate" },
    { "steamIn", turbine, "getLastSteamInputRate" },
    { "tSteam", turbine, "getSteamFilledPercentage" },
    { "waterOut", turbine, "getMaxWaterOutput" },
    { "dump", turbine, "getDumpingMode" },
    { "blades", turbine, "getBlades" },
    { "coils", turbine, "getCoils" },
    { "vents", turbine, "getVents" },
    { "conds", turbine, "getCondensers" },
    { "disp", turbine, "getDispersers" },
    -- amounts for the buffer calculation
    { "_cool", reactor, "getCoolant" },
    { "_rf",   reactor, "getFuel" },
    { "_rw",   reactor, "getWaste" },
    { "_coolCap", reactor, "getCoolantCapacity" },
    { "_wat",  boiler,  "getWater" },
  }
  if RADIATION.enabled then
    radScan()
    for _, n in ipairs(rad.detectors) do specs[#specs + 1] = { "_rad:" .. n, n, "getRadiationRaw" } end
  end
  local s = batchRead(specs)

  -- Right after a SCRAM the status may still read "active" -> check only after 2 s
  if latched and s.active and os.clock() - scramClock > 2 then
    call(reactor, "scram")
    scramClock = os.clock()
    s.active = false
    event("Reactor turned itself back on -> SCRAM again (Logic Adapter in Activation mode?)", colors.red)
    raise("crit", "Reactor turned itself back on after SCRAM", "relatch", false)
  end

  if prevActive ~= nil and s.active ~= nil and s.active ~= prevActive then
    if s.active then
      event("Reactor is now active", colors.lime); startChime()
      if RESTART.enabled then restart.pending = true end
    else
      event("Reactor is now off", colors.orange)
      safeRestartPrep()
      if rampStop then rampStop("reactor off", colors.orange) end
      if autoStop then autoStop("reactor off", colors.orange) end
      -- off without our SCRAM: hardware SCRAM, GUI or meltdown protection
      raise("crit", "SCRAM: redstone RESA or Mekanism GUI (reactor shut down outside this script)", "extoff", false)
    end
  end
  prevActive = s.active

  -- Absolute amounts: does the coolant / water last at the set burn rate?
  local cool = s._cool
  s.coolAmt  = type(cool) == "table" and cool.amount or nil
  s.coolName = type(cool) == "table" and cool.name or nil
  s.sodium   = s.coolName ~= nil and s.coolName:find("sodium") ~= nil
  local burnRef = math.max(s.burnSet or 0, s.burn or 0)
  if burnRef > 0 and s.coolAmt then
    s.coolNeed  = burnRef * (s.sodium and SODIUM_PER_BURN or WATER_PER_BURN)
    s.coolTicks = s.coolAmt / s.coolNeed
  end
  local rf = s._rf
  s.rFuel = type(rf) == "table" and rf.amount or nil
  s.meFuel = readMeFuel()
  local rw = s._rw
  s.rWaste = type(rw) == "table" and rw.amount or nil

  local wat = s._wat
  s.waterAmt = type(wat) == "table" and wat.amount or nil
  if s.sodium and burnRef > 0 and s.waterAmt then
    s.waterNeed  = burnRef * WATER_PER_BURN
    s.waterTicks = s.waterAmt / s.waterNeed
  end

  local L = LIMITS
  chatFlush()
  if RADIATION.enabled then
    local readings = {}
    for _, n in ipairs(rad.detectors) do readings[n] = s["_rad:" .. n] end
    radTick(readings)
    s.radMax = rad.max
    if rad.max and rad.max >= RADIATION.scram then
      scram(("Radiation %s at %s"):format(fmtSv(rad.max), rad.maxLabel))
    end
  end
  checkDataLoss(s)
  feedTick(s)
  if s.damage  and s.damage  > L.maxDamage        then scram(("Damage %d%%"):format(s.damage)) end
  if s.temp    and s.temp    > L.maxTemp          then scram(("Temperature %.0f K"):format(s.temp)) end
  if s.coolTicks and s.coolTicks < L.minCoolantTicks then
    scram(("Coolant lasts only %.1f ticks (%s mB)"):format(s.coolTicks, si(s.coolAmt)))
  end
  if s.heated  and s.heated  > L.maxHeated        then scram(("Heated Coolant %.0f%%"):format(s.heated * 100)) end
  if s.waste   and s.waste   > L.maxWaste         then scram(("Waste %.0f%%"):format(s.waste * 100)) end
  if s.waterTicks and s.waterTicks < L.minWaterTicks then
    scram(("Boiler water lasts only %.1f ticks (%s mB)"):format(s.waterTicks, si(s.waterAmt)))
  end
  if s.energy  and s.energy  > L.maxTurbineEnergy then scram(("Turbine buffer %.0f%%"):format(s.energy * 100)) end

  for _, k in ipairs({ "temp", "burn", "heating", "coolant", "heated", "waste", "fuel",
                       "bTemp", "boilRate", "water", "steam", "bHot",
                       "prod", "flow", "energy", "tSteam", "meFuel" }) do
    push(k, s[k])
  end
  wasteTick(s)
  trendsTick(s)
  local A = assess(s)
  rampTick(s, A)
  runbackTick(s, A)
  autoTick(s)
  if restart.pending and s.active then
    restart.pending = false
    local target = restart.target
    restart.target, restart.auto = nil, false
    if ramp.active or auto.active then
      -- operator already chose ramp/auto: leave it
    elseif RESTART.mode == "auto" then
      event(("Start: auto mode takes over from %.1f mB/t"):format(s.burn or RESTART.burn), colors.lightBlue)
      autoStart()
    elseif RESTART.mode == "ramp" and target then
      event(("Start: ramping back to %.1f mB/t"):format(target), colors.lightBlue)
      rampStart(target)
    end
  end
  s.auto = auto
  return s
end

-- ------------------------------------------------------------
-- Screens
-- ------------------------------------------------------------
local function addButton(list, w, x, y, width, height, label, bg, action)
  if width <= 0 then return end
  for r = 0, height - 1 do fill(w, x, y + r, width, bg) end
  local lx = x + math.max(0, math.floor((width - #label) / 2))
  text(w, lx, y + math.floor(height / 2), label:sub(1, width), colors.white, bg)
  list[#list + 1] = { x1 = x, x2 = x + width - 1, y1 = y, y2 = y + height - 1, action = action }
end

-- Button row across the full width
local function buttonRow(list, w, W, y, height, defs)
  local bw = math.floor((W - 1) / #defs) - 1
  for i, d in ipairs(defs) do
    addButton(list, w, 2 + (i - 1) * (bw + 1), y, bw, height, d[1], d[2], d[3])
  end
end

local linkDown = REMOTE   -- remote: true until the first state arrives
local function statusHeader(w, W, s, title)
  local bg = s.active and colors.green or colors.red
  local st = s.active and "ACTIVE" or (s.forceOff and "LOCKED" or "SCRAM / OFF")
  if s.formed == false then bg, st = colors.orange, "NOT FORMED" end
  if alarm.active then
    bg = (math.floor(os.clock() * 2) % 2 == 0) and colors.red or colors.orange
    st = "ALARM - press ACK"
  end
  if REMOTE and linkDown then bg, st = colors.purple, "NO LINK TO REACTOR" end
  header(w, W, title, bg, textutils.formatTime(os.time(), true))
  text(w, math.floor((W - #st) / 2) + 1, 1, st, colors.white, bg)
end

local function eventLine(w, W, H)
  text(w, 2, H, lastEvent:sub(1, W - 2), lastEventColor, colors.black)
end

local SCREENS = {}

-- ---------- Overview ----------
SCREENS.main = function(w, W, H, s, btn)
  statusHeader(w, W, s, "FISSION CONTROL")
  local L = LIMITS
  local wide = W >= 60
  local leftW = wide and math.floor(W * 0.45) or W
  local y = 3

  text(w, 2, y, ("Burn %s / %s mB/t  (max %s)"):format(
    s.burn and ("%.1f"):format(s.burn) or "n/a",
    s.burnSet and ("%.1f"):format(s.burnSet) or "n/a", si(s.burnMax)), colors.yellow, colors.black)
  y = y + 1
  text(w, 2, y, ("Turbine %s J/t   Flow %s mB/t"):format(si(s.prod), si(s.flow)), colors.yellow, colors.black)
  y = y + 1
  if auto.active then
    text(w, 2, y, ("Auto %s set %s limit %s fuel %s"):format(auto.phase,
      auto.setpoint and ("%.1f"):format(auto.setpoint) or "-", auto.limit and ("%.1f"):format(auto.limit) or "-",
      auto.prod and ("%.1f"):format(auto.prod) or "?"):sub(1, leftW - 2), colors.lightBlue, colors.black)
  elseif ramp.active or ramp.status == "DONE" or ramp.status == "LIMIT" then
    text(w, 2, y, ("Ramp %s  target %.1f  step %.1f"):format(ramp.status, ramp.target or 0, ramp.step or 0):sub(1, leftW - 2),
      ramp.status == "HOLDING" and colors.orange or (ramp.status == "BACKOFF" and colors.red or colors.lightBlue), colors.black)
  end
  y = y + 1

  local bars = {
    { "Temperature", s.temp and s.temp / TEMP_SCALE, level(s.temp, L.maxTemp * 0.8, L.maxTemp, true), s.temp and ("%5.0f K"):format(s.temp) },
    { "Damage",     s.damage and s.damage / 100, (s.damage or 0) > 0 and colors.red or colors.lime, s.damage and (s.damage .. "%") },
    { "Fuel",       s.fuel, level(s.fuel, 0.25, 0.05, false) },
    { "Coolant",    s.coolant, level(s.coolTicks, L.minCoolantTicks * 3, L.minCoolantTicks, false) },
    { "Heated",     s.heated, level(s.heated, L.maxHeated * 0.8, L.maxHeated, true) },
    { "Waste",      s.waste, (waste.level == "CRITICAL" and colors.red) or (waste.level == "BACKLOG" and colors.orange)
                    or level(s.waste, L.maxWaste * 0.75, L.maxWaste, true),
                    (waste.level == "CRITICAL" or waste.level == "BACKLOG") and waste.level or nil },
    { "Boiler H2O", s.water, level(s.waterTicks, L.minWaterTicks * 3, L.minWaterTicks, false) },
    { "Boiler Stm", s.steam, colors.lightBlue },
    { "Turbine E",  s.energy, level(s.energy, 0.9, L.maxTurbineEnergy, true) },
  }
  local function radColor(v)
    if not v then return colors.gray end
    if v >= RADIATION.scram then return colors.red elseif v >= RADIATION.warn then return colors.orange end
    return colors.lime
  end
  -- log scale: background (100 nSv/h) = empty, SCRAM limit = full
  local function radFrac(v)
    if not v or v <= 0 then return 0 end
    local lo, hi = math.log(1e-7, 10), math.log(RADIATION.scram, 10)
    return (math.log(v, 10) - lo) / (hi - lo)
  end
  if RADIATION.enabled and #rad.list > 0 then
    bars[#bars + 1] = { "Radiation", radFrac(rad.max), radColor(rad.max), fmtSv(rad.max) }
  end
  for _, b in ipairs(bars) do
    if y > H - BTN_H - 3 then break end
    bar(w, 2, y, leftW - 2, b[1], b[2], b[3], b[4])
    y = y + 1
  end
  -- every detector, highest first: shows where radiation comes from
  if RADIATION.enabled and #rad.list > 0 and y + 2 <= H - BTN_H - 3 then
    y = y + 1
    text(w, 2, y, "Radiation detectors", rad.level == 2 and colors.red or (rad.level == 1 and colors.orange or colors.lightGray),
      colors.black)
    y = y + 1
    for _, d in ipairs(rad.list) do
      if y > H - BTN_H - 3 then break end
      kv(w, 3, y, leftW - 3, d.label:sub(1, leftW - 16), fmtSv(d.v), radColor(d.v))
      y = y + 1
    end
  end

  local gx, gy, gw, gh
  if wide then
    gx, gy, gw = leftW + 2, 3, W - leftW - 2
    gh = math.floor((H - BTN_H - 6) / 2)
  else
    gx, gy, gw = 2, y + 1, W - 2
    gh = math.floor((H - y - BTN_H - 5) / 2)
  end
  if gh >= 4 then
    graph(w, gx, gy, gw, gh, "Temperature (K)", H_("temp"), TEMP_SCALE, colors.orange, L.maxTemp,
      s.temp and ("%.0f K"):format(s.temp))
    graph(w, gx, gy + gh + 1, gw, gh, "Turbine (J/t)", H_("prod"), nil, colors.cyan, nil, si(s.prod))
  end

  buttonRow(btn, w, W, H - BTN_H - 1, BTN_H, {
    { "SCRAM", colors.red,   function() scram("manual") end },
    { "START", colors.green, start },
    { "ACK",   alarm.active and colors.orange or colors.gray, ack },
    { "-10",   colors.gray,  function() adjustBurn(-10) end },
    { "-1",    colors.gray,  function() adjustBurn(-1) end },
    { "+1",    colors.gray,  function() adjustBurn(1) end },
    { "+10",   colors.gray,  function() adjustBurn(10) end },
  })
  eventLine(w, W, H)
end

-- ---------- Log ----------
SCREENS.log = function(w, W, H)
  header(w, W, "EVENT LOG", colors.gray, ("%d entries"):format(#log))
  local y = 3 -- newest first
  for i = #log, 1, -1 do
    if y > H then break end
    local e = log[i]
    text(w, 2, y, e.time, colors.gray, colors.black)
    text(w, #e.time + 4, y, e.msg:sub(1, math.max(0, W - #e.time - 4)), e.color, colors.black)
    y = y + 1
  end
end

-- ---------- Reactor detail ----------
SCREENS.reactor = function(w, W, H, s, btn)
  statusHeader(w, W, s, "REACTOR")
  local L = LIMITS
  local colW = math.floor((W - 3) / 2)
  local x2 = colW + 3
  local bottom = H - 2 * BTN_H - 4  -- last row above the buttons

  local y = 3
  local rows = {
    { "Burn (actual/set)", ("%s / %s mB/t"):format(s.burn and ("%.1f"):format(s.burn) or "n/a", s.burnSet and ("%.1f"):format(s.burnSet) or "n/a") },
    { "Max. Burn Rate",   si(s.burnMax) .. " mB/t" },
    { "Heating Rate",     si(s.heating) .. " J/t" },
    { "Boil Efficiency",  s.boilEff and ("%.1f%%"):format(s.boilEff * 100) or "n/a" },
    { "Env. Loss", si(s.envLoss) .. " K/t" },
    { "Fuel Assemblies",  s.assemb or "n/a" },
    { "Waste ME / Proc.", s.meWaste and ("%s / %s %s"):format(si(s.meWaste),
                              waste.proc and ("%.1f"):format(waste.proc) or "?", waste.level) or "n/a",
      ({ ["CRITICAL"] = colors.red, ["BACKLOG"] = colors.orange, ["OK"] = colors.lime })[waste.level] },
    { "Fuel Usage",   s.burn and (si(s.burn * 72) .. " ingots/h") or "n/a" },
    { "Steam Equivalent", s.burn and (si(s.burn * 20000) .. " mB/t") or "n/a" },
    { "Coolant",          s.coolAmt and (si(s.coolAmt) .. " mB" .. (s.sodium and " Sodium" or "") .. (s.feedOn and " +feed" or "")) or "n/a" },
    { "Coolant lasts",   s.coolTicks and ("%.1f Ticks"):format(s.coolTicks) or "n/a" },
  }
  for _, r in ipairs(rows) do
    if y > bottom then break end
    kv(w, 2, y, colW, r[1], r[2], r[3] or colors.yellow)
    y = y + 1
  end
  y = y + 1
  local bars = {
    { "Temperature", s.temp and s.temp / TEMP_SCALE, level(s.temp, L.maxTemp * 0.8, L.maxTemp, true), s.temp and ("%.0f K"):format(s.temp) },
    { "Damage",     s.damage and s.damage / 100, (s.damage or 0) > 0 and colors.red or colors.lime, s.damage and (s.damage .. "%") },
    { "Fuel",       s.fuel, level(s.fuel, 0.25, 0.05, false) },
    { "Coolant",    s.coolant, level(s.coolTicks, L.minCoolantTicks * 3, L.minCoolantTicks, false) },
    { "Heated",     s.heated, level(s.heated, L.maxHeated * 0.8, L.maxHeated, true) },
    { "Waste",      s.waste, (waste.level == "CRITICAL" and colors.red) or (waste.level == "BACKLOG" and colors.orange)
                    or level(s.waste, L.maxWaste * 0.75, L.maxWaste, true),
                    (waste.level == "CRITICAL" or waste.level == "BACKLOG") and waste.level or nil },
  }
  for _, b in ipairs(bars) do
    if y > bottom then break end
    bar(w, 2, y, colW, b[1], b[2], b[3], b[4])
    y = y + 1
  end

  -- Ramp panel
  y = y + 1
  if y + 4 <= bottom then
    local stColor = ({ ["STABLE"] = colors.lime, ["WATCHING"] = colors.yellow, ["HOLDING"] = colors.orange,
                       ["BACKOFF"] = colors.red, ["DONE"] = colors.lime, ["LIMIT"] = colors.orange })[ramp.status] or colors.gray
    fill(w, 2, y, colW, colors.gray)
    text(w, 3, y, auto.active and "RAMP / AUTO" or "RAMP", colors.white, colors.gray)
    text(w, 2 + colW - #ramp.status - 1, y, ramp.status, stColor, colors.gray)
    y = y + 1
    local held = REMOTE and ramp.heldSec or (ramp.holdStart and (os.clock() - ramp.holdStart) or nil)
    local prows = {
      { "Target / Step", ramp.target and ("%.1f / %.1f mB/t"):format(ramp.target, ramp.step or 0) or "-" },
      { "Hold Time",      (ramp.active and held) and ("%.0f s"):format(held) or "-" },
      { "Buffer Forecast", (ramp.active and ramp.proj and ramp.proj < 3600) and ("%s in %.0f s"):format(ramp.projName or "?", ramp.proj) or (ramp.active and "stable" or "-") },
      { "Reason",          ramp.reason or "-" },
      { "Auto",           auto.active and ("%s%s"):format(auto.phase,
                            auto.setpoint and (" %.1f (%s)"):format(auto.setpoint, auto.limitBy or "?") or "") or "off" },
      { "Fuel Prod / ME", s.meFuel and ("%s mB/t / %s mB"):format(auto.prod and ("%.1f"):format(auto.prod) or "?", si(s.meFuel)) or meStatus },
    }
    for _, r in ipairs(prows) do
      if y > bottom then break end
      kv(w, 2, y, colW, r[1], tostring(r[2]):sub(1, colW - 16), colors.yellow)
      y = y + 1
    end
  end

  -- Right side: keypad (when open) or graphs
  if keypad.open then
    local kx, ky, kw, kh = x2, 3, W - x2, bottom - 2
    for r = 0, kh do fill(w, kx, ky + r, kw, colors.black) end
    fill(w, kx, ky, kw, colors.gray)
    text(w, kx + 1, ky, "TARGET BURN RATE (mB/t)", colors.white, colors.gray)
    local maxTxt = "max " .. si(s.burnMax)
    text(w, kx + kw - #maxTxt - 1, ky, maxTxt, colors.lightGray, colors.gray)
    fill(w, kx, ky + 2, kw, colors.lightGray)
    local shown = keypad.buf .. "_"
    text(w, kx + math.floor((kw - #shown) / 2), ky + 2, shown, colors.black, colors.lightGray)
    local keys = { { "7", "8", "9", "DEL" }, { "4", "5", "6", "." }, { "1", "2", "3", "0" }, { "CANCEL", "OK" } }
    local gridTop = ky + 4
    local bh = math.max(1, math.min(BTN_H, math.floor((ky + kh - gridTop - 3) / 4)))
    for r, row in ipairs(keys) do
      local bw = math.floor((kw - (#row - 1)) / #row)
      for c, k in ipairs(row) do
        local bg = (k == "OK" and colors.green) or (k == "CANCEL" and colors.red) or (k == "DEL" and colors.orange) or colors.gray
        addButton(btn, w, kx + (c - 1) * (bw + 1), gridTop + (r - 1) * (bh + 1), bw, bh, k, bg, function() keyPress(k) end)
      end
    end
  else
  local gh = math.floor((bottom - 3 + 1) / 3) - 1
  if gh >= 3 then
    graph(w, x2, 3, W - x2, gh, "Temperature (K)", H_("temp"), TEMP_SCALE, colors.orange, L.maxTemp, s.temp and ("%.0f K"):format(s.temp))
    graph(w, x2, 3 + gh + 1, W - x2, gh, "Burn Rate (mB/t)", H_("burn"), nil, colors.yellow, nil, s.burn and ("%.1f"):format(s.burn))
    if meBridge then
      graph(w, x2, 3 + 2 * (gh + 1), W - x2, gh, "Fissile Fuel in ME (mB)", H_("meFuel"), nil, colors.lime, nil, si(s.meFuel))
    else
      graph(w, x2, 3 + 2 * (gh + 1), W - x2, gh, "Waste", H_("waste"), 1, colors.brown, L.maxWaste, pct(s.waste))
    end
  end
  end

  buttonRow(btn, w, W, H - 2 * BTN_H - 2, BTN_H, {
    { "SCRAM",    colors.red,    function() scram("manual") end },
    { "START",    colors.green,  start },
    { "RAMP",     ramp.active and colors.blue or colors.cyan, function() keypad.open, keypad.buf = true, "" end },
    { "AUTO",     auto.active and colors.blue or colors.cyan, autoStart },
    { "STOP",     colors.gray,   function() autoStop("manual"); rampStop("manual") end },
    { "0",        colors.gray,   function() setBurn(0) end },
  })
  buttonRow(btn, w, W, H - BTN_H - 1, BTN_H, {
    { "-10",  colors.gray, function() adjustBurn(-10) end },
    { "-1",   colors.gray, function() adjustBurn(-1) end },
    { "-0.1", colors.gray, function() adjustBurn(-0.1) end },
    { "+0.1", colors.gray, function() adjustBurn(0.1) end },
    { "+1",   colors.gray, function() adjustBurn(1) end },
    { "+10",  colors.gray, function() adjustBurn(10) end },
  })
  eventLine(w, W, H)
end

-- ---------- Boiler detail ----------
SCREENS.boiler = function(w, W, H, s)
  local ok = boiler ~= nil
  header(w, W, "BOILER", ok and colors.blue or colors.red, (not ok) and "NOT CONNECTED" or (s.bFormed == false and "NOT FORMED") or nil)
  if not ok then return end
  local L = LIMITS
  local colW = math.floor((W - 3) / 2)
  local x2 = colW + 3

  local y = 3
  local load = (s.boilRate and s.boilCap and s.boilCap > 0) and s.boilRate / s.boilCap or nil
  local rows = {
    { "Boil Rate",        si(s.boilRate) .. " mB/t" },
    { "Max. Seen",     si(s.boilMax) .. " mB/t" },
    { "Boil Capacity",  si(s.boilCap) .. " mB/t" },
    { "Load",       load and ("%.1f%%"):format(load * 100) or "n/a" },
    { "Superheaters",     s.superh or "n/a" },
    { "Temperature",       s.bTemp and ("%.0f K"):format(s.bTemp) or "n/a" },
    { "Env. Loss", si(s.bLoss) .. " K/t" },
    { "Water Lasts",    s.waterTicks and ("%.1f Ticks"):format(s.waterTicks) or "n/a" },
  }
  for _, r in ipairs(rows) do
    if y > H - 2 then break end
    kv(w, 2, y, colW, r[1], r[2], colors.yellow)
    y = y + 1
  end
  y = y + 1
  local bars = {
    { "Water",      s.water, level(s.waterTicks, L.minWaterTicks * 3, L.minWaterTicks, false) },
    { "Steam",       s.steam, colors.lightBlue },
    { "Hot Sodium",  s.bHot,  colors.orange },
    { "Cold Sodium", s.bCold, colors.cyan },
    { "Load",  load,    level(load, 0.85, 0.98, true) },
  }
  for _, b in ipairs(bars) do
    if y > H - 2 then break end
    bar(w, 2, y, colW, b[1], b[2], b[3], b[4])
    y = y + 1
  end

  local gh = math.floor((H - 2 - 3 + 1) / 3) - 1
  if gh >= 3 then
    graph(w, x2, 3, W - x2, gh, "Boil Rate (mB/t)", H_("boilRate"), s.boilCap, colors.lightBlue, nil, si(s.boilRate))
    graph(w, x2, 3 + gh + 1, W - x2, gh, "Water", H_("water"), 1, colors.blue, nil, pct(s.water))
    graph(w, x2, 3 + 2 * (gh + 1), W - x2, gh, "Temperature (K)", H_("bTemp"), nil, colors.orange, nil,
      s.bTemp and ("%.0f K"):format(s.bTemp))
  end
end

-- ---------- Turbine detail ----------
SCREENS.turbine = function(w, W, H, s, btn)
  local ok = turbine ~= nil
  header(w, W, "TURBINE", ok and colors.cyan or colors.red, (not ok) and "NOT CONNECTED" or (s.tFormed == false and "NOT FORMED") or nil)
  if not ok then return end
  local L = LIMITS
  local colW = math.floor((W - 3) / 2)
  local x2 = colW + 3
  local bottom = H - BTN_H - 3

  local y = 3
  local flowLoad = (s.flow and s.flowMax and s.flowMax > 0) and s.flow / s.flowMax or nil
  local rows = {
    { "Production",      si(s.prod) .. " J/t" },
    { "Max. Production", si(s.prodMax) .. " J/t" },
    { "Flow",            si(s.flow) .. " mB/t" },
    { "Max. Flow",       si(s.flowMax) .. " mB/t" },
    { "Steam Input",     si(s.steamIn) .. " mB/t" },
    { "Water Output",   si(s.waterOut) .. " mB/t max" },
    { "Blades / Coils",  ("%s / %s"):format(s.blades or "?", s.coils or "?") },
    { "Vents / Cond.",   ("%s / %s"):format(s.vents or "?", s.conds or "?") },
    { "Dispersers",       s.disp or "n/a" },
    { "Dump Mode",      DUMP_LABEL[s.dump or ""] or tostring(s.dump or "n/a") },
  }
  for _, r in ipairs(rows) do
    if y > bottom then break end
    kv(w, 2, y, colW, r[1], r[2], r[1] == "Dump Mode" and colors.lightBlue or colors.yellow)
    y = y + 1
  end
  y = y + 1
  local bars = {
    { "Energy",   s.energy, level(s.energy, 0.9, L.maxTurbineEnergy, true) },
    { "Steam",     s.tSteam, colors.lightBlue },
    { "Flow Load", flowLoad, colors.cyan },
  }
  for _, b in ipairs(bars) do
    if y > bottom then break end
    bar(w, 2, y, colW, b[1], b[2], b[3], b[4])
    y = y + 1
  end

  local gh = math.floor((bottom - 3 + 1) / 3) - 1
  if gh >= 3 then
    graph(w, x2, 3, W - x2, gh, "Production (J/t)", H_("prod"), s.prodMax, colors.cyan, nil, si(s.prod))
    graph(w, x2, 3 + gh + 1, W - x2, gh, "Flow (mB/t)", H_("flow"), s.flowMax, colors.lightBlue, nil, si(s.flow))
    graph(w, x2, 3 + 2 * (gh + 1), W - x2, gh, "Energy Buffer", H_("energy"), 1, colors.yellow, L.maxTurbineEnergy, pct(s.energy))
  end

  local function dumpBtn(mode, label)
    return { label, s.dump == mode and colors.blue or colors.gray, function() setDump(mode) end }
  end
  buttonRow(btn, w, W, H - BTN_H - 1, BTN_H, {
    dumpBtn("IDLE", "NORMAL"),
    dumpBtn("DUMPING_EXCESS", "DUMP EXCESS"),
    dumpBtn("DUMPING", "DUMP ALL"),
  })
  eventLine(w, W, H)
end

-- ------------------------------------------------------------
-- Monitor assignment
-- ------------------------------------------------------------
local function loadCfg()
  if not fs.exists(CFG_FILE) then return nil end
  local f = fs.open(CFG_FILE, "r")
  local data = textutils.unserialize(f.readAll())
  f.close()
  return data
end

local function saveCfg(cfg)
  local f = fs.open(CFG_FILE, "w")
  f.write(textutils.serialize(cfg))
  f.close()
end

local function setup()
  local mons = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "monitor") then mons[#mons + 1] = name end
  end
  local cfg, used = {}, {}
  -- drop touches that happened before the setup (they would be taken as the first answer)
  os.queueEvent("setup_flush")
  repeat local ev = os.pullEvent() until ev == "setup_flush"
  term.clear(); term.setCursorPos(1, 1)
  print(("Setup: %d monitor(s) found:"):format(#mons))
  for _, name in ipairs(mons) do
    local w, h = peripheral.call(name, "getSize")
    print(("  %-12s %3dx%-3d chars"):format(name, w, h))
  end
  print("(a side name like left/right AND a monitor_N for the same")
  print(" monitor = connected twice: remove one of the two links)")
  if #mons == 0 then
    print("No monitor - overview runs in the terminal.")
    saveCfg(cfg)
    return cfg
  end

  local function paint(roleName)
    for _, name in ipairs(mons) do
      local m = peripheral.wrap(name)
      m.setTextScale(1)
      m.setBackgroundColor(used[name] and colors.gray or colors.blue)
      m.clear()
      local mw, mh = m.getSize()
      local l1 = used[name] and ("= " .. used[name]) or ("For " .. roleName)
      local l2 = used[name] and "" or "tap here"
      m.setTextColor(colors.white)
      m.setCursorPos(math.max(1, math.floor((mw - #l1) / 2) + 1), math.max(1, math.floor(mh / 2))); m.write(l1)
      m.setCursorPos(math.max(1, math.floor((mw - #l2) / 2) + 1), math.floor(mh / 2) + 1); m.write(l2)
      m.setTextColor(colors.lightGray)
      m.setCursorPos(1, mh); m.write(name)
    end
  end

  for _, role in ipairs(ROLES) do
    paint(role.name)
    print(("> %s: tap a monitor, key S = skip"):format(role.name))
    while true do
      local ev, a = os.pullEvent()
      if ev == "monitor_touch" and not used[a] then
        cfg[role.id] = a
        used[a] = role.name
        print("  = " .. a)
        -- one click can arrive twice (monitor reachable under two names, or a long click):
        -- ignore everything for 0.6 s so it cannot answer the next role
        local tmr = os.startTimer(0.6)
        repeat local e2, id2 = os.pullEvent() until e2 == "timer" and id2 == tmr
        break
      elseif ev == "char" and (a == "s" or a == "S") then
        print("  (skipped)")
        break
      end
    end
  end
  for _, name in ipairs(mons) do
    local m = peripheral.wrap(name)
    m.setBackgroundColor(colors.black)
    m.clear()
  end
  saveCfg(cfg)
  print("Saved to " .. CFG_FILE)
  return cfg
end

local cfg = loadCfg()
if hasArg("radnames") then radNames() return end   -- "reactor radnames": name the radiation detectors
radLoadLabels()
if hasArg("setup") or not cfg then cfg = setup() end   -- "reactor setup" / "reactor remote setup"

-- Create screens
local screens = {}  -- { {id=, name=, out=, win=, buttons={}} }
local terminalScreen
for _, role in ipairs(ROLES) do
  local name = cfg[role.id]
  if name and peripheral.isPresent(name) then
    local m = peripheral.wrap(name)
    m.setTextScale(TEXT_SCALE[role.id] or 0.5)
    local W, H = m.getSize()
    screens[#screens + 1] = { id = role.id, name = name, out = m, win = window.create(m, 1, 1, W, H, false), buttons = {} }
  elseif name then
    print(("Monitor %s for %s missing - run 'reactor setup'"):format(name, role.name))
  end
end
-- Without an overview monitor the overview runs in the terminal
local hasMain = false
for _, sc in ipairs(screens) do if sc.id == "main" then hasMain = true end end
if not hasMain then
  local t = term.current()
  local W, H = t.getSize()
  terminalScreen = { id = "main", name = "term", out = t, win = window.create(t, 1, 1, W, H, false), buttons = {} }
  screens[#screens + 1] = terminalScreen
end

local lastSample = {}

-- loop, touch handler and remote commands run in parallel; two sample() at once would interleave
-- their watchdog/latch logic on stale reads. A second caller just gets the last result.
local sampling = false
local function sampleOnce()
  if sampling then return lastSample end
  sampling = true
  local ok, res = pcall(sample)
  sampling = false
  if not ok then error(res, 0) end
  return res
end

local function renderScreen(sc)
  local W, H = sc.out.getSize()
  sc.win.reposition(1, 1, W, H)
  sc.win.setVisible(false)
  sc.win.setBackgroundColor(colors.black)
  sc.win.clear()
  sc.buttons = {}
  local ok, err = pcall(SCREENS[sc.id], sc.win, W, H, lastSample, sc.buttons)
  if not ok then
    text(sc.win, 1, 2, ("Error: %s"):format(tostring(err)):sub(1, W), colors.red, colors.black)
  end
  sc.win.setVisible(true)
end

local function renderAll()
  for _, sc in ipairs(screens) do renderScreen(sc) end
end

onLogChanged = function()
  for _, sc in ipairs(screens) do
    if sc.id == "log" then renderScreen(sc) end
  end
end

-- ------------------------------------------------------------
-- Remote link: reactor side (broadcast state, run commands) / remote side (show state)
-- ------------------------------------------------------------
local HIST_KEYS = { "temp", "burn", "heating", "coolant", "heated", "waste", "fuel",
                    "bTemp", "boilRate", "water", "steam", "bHot",
                    "prod", "flow", "energy", "tSteam", "meFuel" }
local netReady = false
local netLogSent = 0
local lastBroadcast = -100
local netRejectAt = -100

local function scalars(tbl)
  local o = {}
  for k, v in pairs(tbl) do
    if type(v) ~= "table" and type(v) ~= "function" then o[k] = v end
  end
  return o
end

local function packState(s)
  local snap = {}
  for k, v in pairs(s) do
    if type(k) == "string" and k:sub(1, 1) ~= "_" and type(v) ~= "table" then snap[k] = v end
  end
  local entries = {}
  for _, e in ipairs(log) do
    if e.seq and e.seq > netLogSent and #entries < NET.logBatch then
      entries[#entries + 1] = { time = e.time, msg = e.msg, color = e.color }
      netLogSent = e.seq
    end
  end
  local r = scalars(ramp)
  r.heldSec = ramp.holdStart and (os.clock() - ramp.holdStart) or nil
  return {
    s = snap, ramp = r, auto = scalars(auto), waste = scalars(waste),
    alarm = { active = alarm.active, msg = alarm.msg, warnSeq = alarm.warnSeq or 0, majorSeq = alarm.majorSeq or 0 },
    has = { boiler = boiler ~= nil, turbine = turbine ~= nil, me = meBridge ~= nil },
    meStatus = meStatus, log = entries,
    rad = { list = rad.list, max = rad.max, maxLabel = rad.maxLabel, level = rad.level },
  }
end

local function broadcastState()
  if not netReady or os.clock() - lastBroadcast < NET.interval then return end
  lastBroadcast = os.clock()
  rednet.broadcast(netPack("state", packState(lastSample)), NET.protocol)
end

-- test alarm: on the reactor computer, so every remote/station gets it through the state
local function testAlarm(level)
  if REMOTE then return sendCmd("test", level) end
  if level == "crit" then
    raise("crit", "TEST ALARM - no action needed, press ACK", "test" .. os.clock())
  elseif level == "major" then
    raise("major", "Test alert from the control room", "test" .. os.clock())
  else
    raise("warn", "Test warning from the control room", "test" .. os.clock())
  end
end

local REMOTE_CMDS = {
  test      = function(v) testAlarm((v == "crit" or v == "major") and v or "warn") end,
  scram     = function() scram("manual") end,
  start     = function() start() end,
  ack       = function() ack() end,
  burn      = function(v) if tonumber(v) then setBurn(tonumber(v)) end end,
  burnDelta = function(v) if tonumber(v) then adjustBurn(tonumber(v)) end end,
  ramp      = function(v) if tonumber(v) then rampStart(tonumber(v)) end end,
  auto      = function() autoStart() end,
  autoStop  = function() autoStop("manual") end,
  rampStop  = function() rampStop("manual") end,
  dump      = function(v) if DUMP_LABEL[v] then setDump(v) end end,
}

-- Reactor side: receive and run signed commands
local function netServerLoop()
  while true do
    local id, msg = rednet.receive(NET.protocol)
    if type(msg) == "table" and msg.type == "cmd" then
      local p, why = netVerify(msg, "cmd", id)
      if p and REMOTE_CMDS[p.cmd] then
        event(("Remote command from #%d: %s%s"):format(id, p.cmd, p.arg ~= nil and (" " .. tostring(p.arg)) or ""),
          colors.lightBlue)
        REMOTE_CMDS[p.cmd](p.arg)
        lastSample = sampleOnce()
        renderAll()
      elseif os.clock() - netRejectAt > 10 then
        netRejectAt = os.clock()
        local reason = why or ("unknown command " .. tostring(p and p.cmd))
        event(("Remote: rejected command from #%d (%s)"):format(id, reason), colors.orange)
        raise("major", "Rejected remote command from #" .. id .. " (" .. reason .. ")", "netreject", false)
      end
    end
  end
end

-- Remote side: mirror the reactor's state
local function appendLog(e)
  log[#log + 1] = { time = e.time, msg = e.msg, color = e.color }
  if #log > LOG_KEEP then table.remove(log, 1) end
  local f = fs.open(LOG_FILE, "a")
  if f then f.writeLine(e.time .. "  " .. e.msg); f.close() end
  lastEvent = ("[%s] %s"):format(tostring(e.time):sub(-8), e.msg)
  lastEventColor = e.color or colors.lightGray
  if onLogChanged then onLogChanged() end
end

local function mirror(dst, src)
  for k, v in pairs(dst) do if type(v) ~= "function" then dst[k] = nil end end
  for k, v in pairs(src or {}) do dst[k] = v end
end

local function applyState(p)
  lastSample = p.s or {}
  mirror(ramp, p.ramp)
  mirror(auto, p.auto)
  mirror(waste, p.waste)
  local has = p.has or {}
  boiler   = has.boiler and "remote" or nil
  turbine  = has.turbine and "remote" or nil
  meBridge = has.me and "remote" or nil
  meStatus = p.meStatus or meStatus
  if type(p.rad) == "table" then
    rad.list, rad.max, rad.maxLabel, rad.level = p.rad.list or {}, p.rad.max, p.rad.maxLabel, p.rad.level or 0
  end
  if p.alarm then
    if p.alarm.active then alarm.msg = p.alarm.msg end
    alarm.active = p.alarm.active
    local ws = p.alarm.warnSeq or 0
    if alarm.remoteWarnSeq and ws > alarm.remoteWarnSeq then alarm.warnPending = true end
    alarm.remoteWarnSeq = ws
    local ms = p.alarm.majorSeq or 0
    if alarm.remoteMajorSeq and ms > alarm.remoteMajorSeq and not alarm.majorPlaying then alarm.majorPending = true end
    alarm.remoteMajorSeq = ms
  end
  for _, k in ipairs(HIST_KEYS) do push(k, lastSample[k]) end
  for _, e in ipairs(p.log or {}) do appendLog(e) end
end

local function remoteLoop()
  local lastState, startedAt, warnedNoLink = os.clock(), os.clock(), false
  while true do
    local id, msg = rednet.receive(NET.protocol, 0.5)
    if id and type(msg) == "table" and msg.type == "state" then
      local p, why = netVerify(msg, "state", id)
      if p then
        serverId, lastState = id, os.clock()
        if linkDown then
          linkDown = false
          event("Link to reactor computer #" .. id .. " established", colors.lime)
        end
        applyState(p)
      elseif why and os.clock() - netRejectAt > 10 then
        netRejectAt = os.clock()
        event(("Remote: rejected state from #%d (%s)"):format(id, why), colors.orange)
      end
    end
    if not linkDown and os.clock() - lastState > NET.linkTimeout then
      linkDown = true
      raise("major", "Link to reactor lost", "linklost")
    elseif linkDown and not serverId and not warnedNoLink and os.clock() - startedAt > 3 * NET.linkTimeout then
      warnedNoLink = true
      raise("warn", "No reactor computer heard - check Ender Modem, reactor.key and NET.protocol", "nolink")
    end
    sirenTick()
    renderAll()
  end
end

-- ------------------------------------------------------------
-- Main loops
-- ------------------------------------------------------------
loadLog()
event("Program started" .. (REMOTE and " (remote)" or ""), colors.lightBlue)
if NET.enabled and not NET.key then
  if REMOTE then
    print(("Remote mode needs a key: %s."):format(NET.keyProblem))
    print(("Create it with:  edit %s  (one line, min. %d chars, same on all computers)"):format(NET.keyFile, NET.keyMinLen))
    return
  end
  event(("Remote link off: %s"):format(NET.keyProblem), colors.orange)
elseif NET.enabled then
  netReady = netOpen()
  if not netReady then
    if REMOTE then print("Remote mode needs a Wireless or Ender Modem.") return end
    event("No wireless/ender modem: remote link off", colors.lightGray)
  else
    -- key fingerprint: first 6 hex chars of HMAC("fingerprint") - must match on both computers
    local fp = hmacSha256(NET.key, "fingerprint"):sub(1, 6)
    event(("Remote link on (%s), key from %s, fingerprint %s"):format(table.concat(wirelessModems(), ", "),
      NET.keyFile, fp), colors.lightBlue)
    if REMOTE then
      event("Remote mode: listening for the reactor computer", colors.lightBlue)
    else
      event(("Reactor mode: broadcasting state every %d s"):format(NET.interval), colors.lightBlue)
    end
  end
end
if not REMOTE then lastSample = sampleOnce() end

local function loop()
  while true do
    lastSample = sampleOnce()
    sirenTick()
    renderAll()
    broadcastState()
    sleep(INTERVAL)
  end
end

local function click(sc, x, y)
  for _, b in ipairs(sc.buttons) do
    if y >= b.y1 and y <= b.y2 and x >= b.x1 and x <= b.x2 then
      b.action()
      if not REMOTE then lastSample = sampleOnce() end
      renderAll()
      return
    end
  end
end

local function inputs()
  while true do
    local ev, a, b, c = os.pullEvent()
    if ev == "monitor_touch" then
      for _, sc in ipairs(screens) do
        if sc.name == a then click(sc, b, c) end
      end
    elseif ev == "mouse_click" and terminalScreen then
      click(terminalScreen, b, c)
    elseif ev == "char" then
      if a == "x" then scram("manual")
      elseif a == "s" then start()
      elseif a == "-" then adjustBurn(-1)
      elseif a == "+" then adjustBurn(1)
      elseif a == "[" then adjustBurn(-10)
      elseif a == "]" then adjustBurn(10)
      elseif a == "q" then autoStop("manual"); rampStop("manual")
      elseif a == "a" then autoStart()
      elseif a == "k" then ack()
      elseif a == "t" or a == "1" then testAlarm("warn")
      elseif a == "2" then testAlarm("major")
      elseif a == "T" or a == "3" then testAlarm("crit")
      elseif a == "r" and not terminalScreen then
        term.clear(); term.setCursorPos(1, 1)
        write("Target burn rate (mB/t), empty = cancel: ")
        local v = tonumber(read())
        if v then rampStart(v) end
        term.clear(); term.setCursorPos(1, 1)
        print("Keys: r = ramp, a = auto, q = stop ramp/auto, k = ACK, 1/2/3 = test warn/alert/ALARM, x = SCRAM, s = START")
      end
      renderAll()
    elseif ev == "monitor_resize" or ev == "term_resize" then
      renderAll()
    end
  end
end

if REMOTE then
  parallel.waitForAny(remoteLoop, inputs, audioLoop)
elseif netReady then
  parallel.waitForAny(loop, inputs, audioLoop, netServerLoop)
else
  parallel.waitForAny(loop, inputs, audioLoop)
end

--[==[LANG_DE
  %-12s %3dx%-3d chars|||  %-12s %3dx%-3d Zeichen
  (skipped)|||  (\252bersprungen)
 (reactor tank %.0f%%)||| (Reaktortank %.0f%%)
 (target reached, limit may be higher)||| (Ziel erreicht, Grenze evtl. h\246her)
 +feed||| +Nachf.
 Sodium||| Natrium
 established||| hergestellt
 ingots/h||| Barren/h
 mB in ME||| mB im ME
 monitor = connected twice: remove one of the two links)||| Monitor = doppelt angebunden: eine der beiden Verbindungen entfernen)
%d Environment Detector(s) found.|||%d Environment Detector(s) gefunden.
%d entries|||%d Eintr\228ge
%s at limit in %.0f s|||%s an der Grenze in %.0f s
%s is empty|||%s ist leer
%s lasts only %.1f ticks|||%s reicht nur %.1f Ticks
%s missing|||%s fehlt
%s: limit in %.0f s|||%s: Grenze in %.0f s
%s: limit in %.0f s (slow)|||%s: Grenze in %.0f s (langsam)
&6Reactor|||&6Reaktor
(a side name like left/right AND a monitor_N for the same|||(ein Seitenname wie left/right UND ein monitor_N f\252r denselben
) - check cable/modem|||) - Kabel/Modem pr\252fen
) - using .dfpwm files|||) - nutze .dfpwm-Dateien
. Restart reactor to use the names.|||. reactor neu starten, um die Namen zu verwenden.
> %s: tap a monitor, key S = skip|||> %s: Monitor antippen, Taste S = \252berspringen
ACK|||QUITT
ACTIVE|||AKTIV
ALARM - press ACK|||ALARM - QUITT dr\252cken
ALERT |||ACHTUNG 
ALERT: |||ACHTUNG: 
Alarm acknowledged|||Alarm quittiert
Auto|||Automatik
Auto %s set %s limit %s fuel %s|||Auto %s Soll %s Grenze %s Prod. %s
Auto started without ME Bridge: safety limit only|||Automatik ohne ME Bridge gestartet: nur Sicherheitsgrenze
Auto started: measuring fuel production for %d s|||Automatik gestartet: misst Spaltstoff-Produktion f\252r %d s
Auto stopped: |||Automatik gestoppt: 
Auto: Burn Rate -> %.1f mB/t|||Automatik: Brennrate -> %.1f mB/t
Auto: limit dropped to %.1f mB/t|||Automatik: Grenze gesunken auf %.1f mB/t
Auto: probing safe limit (up to %.1f mB/t)|||Automatik: lotet sichere Grenze aus (bis %.1f mB/t)
Auto: safe limit %.1f mB/t%s|||Automatik: sichere Grenze %.1f mB/t%s
BACKLOG|||STAU
BACKOFF|||ZUR\220CK
BOILER|||KESSEL
BOILER DETAIL|||KESSEL DETAIL
Blades / Coils|||Schaufeln / Spulen
Boil Capacity|||Siedekapazit\228t
Boil Efficiency|||Siedeeffizienz
Boil Rate|||Siederate
Boil Rate (mB/t)|||Siederate (mB/t)
Boiler H2O|||Kessel H2O
Boiler Stm|||Kesseldampf
Boiler water|||Kesselwasser
Boiler water lasts only %.1f ticks (%s mB)|||Kesselwasser reicht nur %.1f Ticks (%s mB)
Buffer Forecast|||Puffer-Prognose
Burn %s / %s mB/t  (max %s)|||Brennrate %s / %s mB/t  (max %s)
Burn (actual/set)|||Brennrate (ist/soll)
Burn Rate|||Brennrate
Burn Rate (mB/t)|||Brennrate (mB/t)
Burn Rate -> %.1f mB/t|||Brennrate -> %.1f mB/t
Burn rate %.1f -> %.1f mB/t for a safe %s|||Brennrate %.1f -> %.1f mB/t f\252r einen sicheren %s
CANCEL|||ABBRUCH
CRITICAL|||KRITISCH
Cannot start: |||Start nicht m\246glich: 
Cannot start: reactor is not formed|||Start nicht m\246glich: Reaktor ist nicht geformt
Chat box found: |||Chat-Box gefunden: 
Chat box: |||Chat-Box: 
Cold Sodium|||Natr. kalt
Coolant|||K\252hlmittel
Coolant lasts|||K\252hlmittel reicht
Coolant lasts only %.1f ticks (%s mB)|||K\252hlmittel reicht nur %.1f Ticks (%s mB)
Could not set dump mode|||Ablassmodus konnte nicht gesetzt werden
Create it with:  edit %s  (one line, min. %d chars, same on all computers)|||Anlegen mit:  edit %s  (eine Zeile, min. %d Zeichen, auf allen Computern gleich)
DONE|||FERTIG
DUMP ALL|||ALLES ABLASSEN
DUMP EXCESS|||\220BERSCHUSS
Damage|||Schaden
Damage %d%%|||Schaden %d%%
Damage %d%% (limit %d%%)|||Schaden %d%% (Grenze %d%%)
Dispersers|||Verteiler
Dump Mode|||Ablassmodus
Dumping|||Alles ablassen
Dumping Excess|||\220berschuss ablassen
EVENT LOG|||PROTOKOLL
Energy|||Energie
Energy Buffer|||Energiepuffer
Enter a name, empty = keep the current one.|||Namen eingeben, leer = bisherigen behalten.
Env. Loss|||Umgebungsverl.
Error: %s|||Fehler: %s
FISSION CONTROL|||LEITSTAND KERNREAKTOR
Fissile Fuel in ME (mB)|||Spaltstoff im ME (mB)
Flow|||Durchfluss
Flow (mB/t)|||Durchfluss (mB/t)
Flow Load|||Flusslast
For |||F\252r 
Fuel|||Brennstoff
Fuel Assemblies|||Brennelemente
Fuel Prod / ME|||Prod. / ME
Fuel Usage|||Brennstoffverbrauch
HOLDING|||HALTEN
Heated|||Heiss
Heated Coolant %.0f%%|||Heisses K\252hlmittel %.0f%%
Heated Coolant %.0f%% (limit %.0f%%)|||Heisses K\252hlmittel %.0f%% (Grenze %.0f%%)
Heated coolant|||Heisses K\252hlmittel
Heated coolant %.0f%%|||Heisses K\252hlmittel %.0f%%
Heating Rate|||Heizrate
Hold Time|||Haltezeit
Hot Sodium|||Natr. heiss
Idle|||Normal
Keys: r = ramp, a = auto, q = stop ramp/auto, k = ACK, 1/2/3 = test warn/alert/ALARM, x = SCRAM, s = START|||Tasten: r = Hochfahren, a = Automatik, q = Stopp, k = Quittieren, 1/2/3 = Test Warnung/ACHTUNG/ALARM, x = RESA, s = START
LIMIT|||GRENZE
LOCKED|||GESPERRT
Link to reactor computer #|||Verbindung zum Reaktor-Computer #
Link to reactor lost|||Verbindung zum Reaktor verloren
Load|||Last
ME Bridge found: |||ME Bridge gefunden: 
MEASURING|||MESSEN
Max. Burn Rate|||Max. Brennrate
Max. Flow|||Max. Durchfluss
Max. Production|||Max. Produktion
Max. Seen|||Max. gesehen
Monitor %s for %s missing - run 'reactor setup'|||Monitor %s f\252r %s fehlt - 'reactor setup' ausf\252hren
NO LINK TO REACTOR|||KEINE VERBINDUNG ZUM REAKTOR
NOT CONNECTED|||NICHT VERBUNDEN
NOT FORMED|||NICHT GEFORMT
No chat box on this computer: chat messages off (alarms still sound)|||Keine Chat-Box an diesem Computer: Chat-Meldungen aus (Alarme t\246nen trotzdem)
No fission reactor found. Peripherals:|||Kein Kernreaktor gefunden. Peripherals:
No monitor - overview runs in the terminal.|||Kein Monitor - \220bersicht l\228uft im Terminal.
No reactor computer heard - check Ender Modem, reactor.key and NET.protocol|||Kein Reaktor-Computer zu h\246ren - Ender Modem, reactor.key und NET.protocol pr\252fen
No wireless/ender modem: remote link off|||Kein Wireless/Ender Modem: Funk aus
OFF|||AUS
OVERVIEW|||\220BERSICHT
PROBING|||AUSLOTEN
Production|||Produktion
Production (J/t)|||Produktion (J/t)
Program started|||Programm gestartet
RADIATION %s at %s - investigate!|||STRAHLUNG %s bei %s - untersuchen!
RAMP|||HOCHFAHREN
RAMP / AUTO|||HOCHFAHREN / AUTOMATIK
REACTOR|||REAKTOR
REACTOR DETAIL|||REAKTOR DETAIL
Radiation|||Strahlung
Radiation %s at %s|||Strahlung %s bei %s
Radiation %s at %s (limit %s) - find the leak first|||Strahlung %s bei %s (Grenze %s) - zuerst das Leck finden
Radiation back to %s (max %s at %s)|||Strahlung zur\252ck auf %s (max %s bei %s)
Radiation detector %s back|||Strahlungsdetektor %s wieder da
Radiation detector %s not responding|||Strahlungsdetektor %s antwortet nicht
Radiation detectors|||Strahlungsdetektoren
Radiation detectors: %s|||Strahlungsdetektoren: %s
Ramp %s  target %.1f  step %.1f|||Hochfahren %s  Ziel %.1f  Schritt %.1f
Ramp backed off: |||Hochfahren: Schritt zur\252ck: 
Ramp done: %.1f mB/t reached|||Hochfahren fertig: %.1f mB/t erreicht
Ramp started: target %.1f mB/t (current %.1f)|||Hochfahren gestartet: Ziel %.1f mB/t (aktuell %.1f)
Ramp stopped at limit %.1f mB/t|||Hochfahren an der Grenze gestoppt bei %.1f mB/t
Ramp stopped: |||Hochfahren gestoppt: 
Ramp stopped: %s for %.0f s, staying at %.1f mB/t|||Hochfahren gestoppt: %s seit %.0f s, bleibt bei %.1f mB/t
Ramp stopped: limit reached, staying at %.1f mB/t|||Hochfahren gestoppt: Grenze erreicht, bleibt bei %.1f mB/t
Ramp: %.1f -> %.1f mB/t (step %.1f)|||Hochfahren: %.1f -> %.1f mB/t (Schritt %.1f)
Ramp: critical (%s) -> back to %.1f mB/t, step now %.1f|||Hochfahren: kritisch (%s) -> zur\252ck auf %.1f mB/t, Schritt jetzt %.1f
Ramp: holding, |||Hochfahren: h\228lt, 
Ramp: invalid input|||Hochfahren: ung\252ltige Eingabe
Reactor is already off|||Reaktor ist bereits aus
Reactor is now active|||Reaktor ist jetzt aktiv
Reactor is now off|||Reaktor ist jetzt aus
Reactor mode: broadcasting state every %d s|||Reaktor-Modus: sendet Zustand alle %d s
Reactor not formed (|||Reaktor nicht geformt (
Reactor started|||Reaktor gestartet
Reactor turned itself back on -> SCRAM again (Logic Adapter in Activation mode?)|||Reaktor hat sich wieder eingeschaltet -> erneut RESA (Logic Adapter im Activation-Modus?)
Reactor turned itself back on after SCRAM|||Reaktor hat sich nach RESA wieder eingeschaltet
Reactor unreachable (|||Reaktor nicht erreichbar (
Ready|||Bereit
Reason|||Grund
Rejected remote command from #|||Fernbefehl abgewiesen von #
Remote command from #%d: %s%s|||Fernbefehl von #%d: %s%s
Remote link off: %s|||Funk aus: %s
Remote link on (%s), key from %s, fingerprint %s|||Funk an (%s), Schl\252ssel aus %s, Fingerabdruck %s
Remote mode needs a Wireless or Ender Modem.|||Remote-Modus braucht ein Wireless oder Ender Modem.
Remote mode needs a key: %s.|||Remote-Modus braucht einen Schl\252ssel: %s.
Remote mode: listening for the reactor computer|||Remote-Modus: wartet auf den Reaktor-Computer
Remote: no link to reactor, command not sent|||Remote: keine Verbindung zum Reaktor, Befehl nicht gesendet
Remote: rejected command from #%d (%s)|||Remote: Befehl abgewiesen von #%d (%s)
Remote: rejected state from #%d (%s)|||Remote: Zustand abgewiesen von #%d (%s)
Remote: sent |||Remote: gesendet 
Runback: |||R\252cknahme: 
Runback: %s -> burn %.1f -> %.1f mB/t|||R\252cknahme: %s -> Brennrate %.1f -> %.1f mB/t
SCRAM|||RESA
SCRAM / OFF|||RESA / AUS
SCRAM button pressed (control room)|||RESA-Knopf gedr\252ckt (Leitstand)
SCRAM failed: |||RESA fehlgeschlagen: 
SCRAM: |||RESA: 
SCRAM: redstone RESA or Mekanism GUI (reactor shut down outside this script)|||RESA: Redstone-RESA oder Mekanism-GUI (Reaktor ausserhalb des Scripts abgeschaltet)
STABLE|||STABIL
STOP|||STOPP
Saved to |||Gespeichert in 
Setup: %d monitor(s) found:|||Setup: %d Monitor(e) gefunden:
Sodium feed failing: |||Natrium-Nachf\252llung versagt: 
Sodium feed off (coolant %.0f%%)|||Natrium-Nachf\252llung aus (K\252hlmittel %.0f%%)
Sodium feed on (coolant %.0f%%)|||Natrium-Nachf\252llung an (K\252hlmittel %.0f%%)
Speaker refused |||Speaker lehnt ab: 
Speakers on network: %d|||Speaker im Netz: %d
Start failed: |||Start fehlgeschlagen: 
Start refused: |||Start verweigert: 
Start: auto mode takes over from %.1f mB/t|||Start: Automatik \252bernimmt ab %.1f mB/t
Start: ramping back to %.1f mB/t|||Start: f\228hrt hoch auf %.1f mB/t
Steam|||Dampf
Steam Equivalent|||Dampf\228quivalent
Steam Input|||Dampfzufuhr
Superheaters|||\220berhitzer
TARGET BURN RATE (mB/t)|||ZIEL-BRENNRATE (mB/t)
TEST ALARM - no action needed, press ACK|||TESTALARM - nichts zu tun, QUITT dr\252cken
Target / Step|||Ziel / Schritt
Target burn rate (mB/t), empty = cancel: |||Ziel-Brennrate (mB/t), leer = abbrechen: 
Temperature|||Temperatur
Temperature %.0f K|||Temperatur %.0f K
Temperature %.0f K (limit %.0f K)|||Temperatur %.0f K (Grenze %.0f K)
Temperature (K)|||Temperatur (K)
Temperature rising %.1f K/s|||Temperatur steigt %.1f K/s
Test alert from the control room|||Test-ACHTUNG aus dem Leitstand
Test warning from the control room|||Testwarnung aus dem Leitstand
Turbine %s J/t   Flow %s mB/t|||Turbine %s J/t   Durchfluss %s mB/t
Turbine buffer %.0f%%|||Turbinenpuffer %.0f%%
Turbine buffer %.0f%% (limit %.0f%%)|||Turbinenpuffer %.0f%% (Grenze %.0f%%)
Turbine dump mode -> |||Turbinen-Ablassmodus -> 
Vents / Cond.|||Ausl\228sse / Kond.
WATCHING|||BEOBACHTEN
Warning |||Warnung 
Warning: |||Warnung: 
Waste|||Abfall
Waste %.0f%%|||Abfall %.0f%%
Waste %.0f%% (limit %.0f%%)|||Abfall %.0f%% (Grenze %.0f%%)
Waste ME / Proc.|||Abfall ME / Verarb.
Waste backing up: |||Abfall staut sich: 
Waste backlog cleared|||Abfallstau abgebaut
Waste backlog critical|||Abfallstau kritisch
Waste backlog critical: processing can't keep up|||Abfallstau kritisch: Verarbeitung kommt nicht nach
Water|||Wasser
Water Lasts|||Wasser reicht
Water Output|||Wasserausgabe
Which is which: right-click the wired modem next to a detector,|||Welcher ist welcher: Rechtsklick auf das Wired Modem neben einem Detektor,
auto started|||Automatik gestartet
auto stopped|||Automatik gestoppt
background|||Hintergrund
bad payload|||ung\252ltige Daten
bad signature|||falsche Signatur
boiler water|||Kesselwasser
bridge not connected to ME|||Bridge nicht mit ME verbunden
cold coolant|||K\252hlmittel
collecting samples|||sammelt Messwerte
dump mode|||Ablassmodus
error: |||Fehler: 
heated coolant|||heisses K\252hlmittel
key in %s too short (%d chars, min. %d)|||Schl\252ssel in %s zu kurz (%d Zeichen, min. %d)
manual|||manuell
manual burn change|||manuelle Brennraten\228nderung
manual ramp|||manuelles Hochfahren
message not sent|||Meldung nicht gesendet
new target|||neues Ziel
no ME Bridge on network|||keine ME Bridge im Netz
no data: |||keine Daten: 
not connected|||nicht verbunden
nothing moved (no sodium in ME?)|||nichts \252bertragen (kein Natrium im ME?)
off|||aus
ok, no fissile fuel in ME (%d chemicals)|||ok, kein Spaltstoff im ME (%d Chemikalien)
probing aborted|||Ausloten abgebrochen
reactor damage|||Reaktorschaden
reactor is off|||Reaktor ist aus
reactor off|||Reaktor aus
reactor temperature|||Reaktortemperatur
reactor waste|||Reaktorabfall
replay|||Wiederholung (Replay)
restart|||Wiederanlauf
safety|||Sicherheit
stable|||stabil
start-up|||Start
tap here|||hier tippen
the chat then shows its name (environment_detector_N).|||der Chat zeigt dann seinen Namen (environment_detector_N).
too old|||zu alt
turbine buffer full|||Turbinenpuffer voll
turbine energy|||Turbinenenergie
unknown|||unbekannt
unknown command |||unbekannter Befehl 
waste backlog|||Abfallstau
]==]
