-- Hotkeys for the Neo G9 display modes. At load, runs `~/.local/bin/g9-mode
-- list` and binds the hotkey (ctrl+alt+cmd+P by default, or the mode's own
-- combination) for every mode in the config that has one. Pressing one runs `g9-mode <mode>` and shows its one-line result.
-- If modes have `apps` rules, it also follows the front app: 2 seconds after it
-- changes, or enters or leaves full screen, it runs `g9-mode --auto`. A mode
-- picked by hand stays until the `everything else` mode is picked by hand, the
-- Mac wakes, or this module loads.
-- Edited the config? Reload the Hammerspoon config to pick it up.
local M = {}

local HOME = os.getenv("HOME") or ""
-- xdg(var, default): an XDG folder; an empty variable counts as unset.
local function xdg(var, default)
  local v = os.getenv(var)
  return (v and v ~= "") and v or (HOME .. default)
end
M.script = HOME .. "/.local/bin/g9-mode"
M.state_file = xdg("XDG_STATE_HOME", "/.local/state") .. "/g9-mode/state"
M.lock_file = xdg("XDG_STATE_HOME", "/.local/state") .. "/g9-mode/lock"
M.display_file = xdg("XDG_CONFIG_HOME", "/.config") .. "/g9-mode/display"
local MODIFIERS = { ctrl = true, alt = true, shift = true, cmd = true }
M.timeout = 5
-- Seconds the front app must stay the same before a switch, and seconds a
-- switch may take (the script itself waits up to 30 for another one).
M.delay = 2
M.switch_timeout = 60
-- How often a check is put off for a switch started in a terminal. After that
-- the script decides; it can tell a lock that was left behind.
M.lock_waits = 5

-- Automatic switching, set by M.start; nil when no mode has rules.
local auto

-- parse_rules(field): the fourth `list` field to an array of {app=, full=} with
-- the names in lower case, and whether it is the fallback. The script has
-- trimmed the names, joined them with ", " and normalised "(full screen)".
local function parse_rules(field)
  if field == "everything else" then return {}, true end
  local rules = {}
  for item in field:gmatch("[^,]+") do
    item = item:gsub("^ ", "")
    local app = item:match("^(.*) %(full screen%)$")
    table.insert(rules, { app = (app or item):lower(), full = app ~= nil })
  end
  return rules, false
end

-- parse(output): `g9-mode list` lines (name<TAB>combination<TAB>summary<TAB>
-- apps) to an array of {name=, key=, mods=, rules=, fallback=}; key is "" for a
-- mode without a hotkey. nil and an error for a line that doesn't parse.
function M.parse(output)
  local modes = {}
  for line in (output or ""):gmatch("[^\n]+") do
    local name, combo = line:match("^([%w_-]+)\t([%w+]*)\t")
    if not name then return nil, "unexpected line from g9-mode list: " .. line end
    local rules, fallback = parse_rules(line:match("^[^\t]*\t[^\t]*\t[^\t]*\t(.*)$") or "")
    local mode = { name = name, key = "", mods = {}, rules = rules, fallback = fallback }
    if combo ~= "" then
      local parts = {}
      for part in combo:gmatch("[^+]+") do table.insert(parts, part) end
      mode.key = table.remove(parts)
      if #parts == 0 or not mode.key:match("^%w$") then
        return nil, "unexpected hotkey from g9-mode list: " .. combo
      end
      for _, m in ipairs(parts) do
        if not MODIFIERS[m] then return nil, "unknown modifier from g9-mode list: " .. m end
        table.insert(mode.mods, m)
      end
    end
    table.insert(modes, mode)
  end
  return modes
end

-- parse_state(text): the state file's {mode=, by=, change=, brightness=}. A
-- missing or damaged one gives {change = 0}, as in the script.
function M.parse_state(text)
  local v = {}
  for line in (text or ""):gmatch("[^\n]+") do
    local key, value = line:match("^(%S+) = (.*)$")
    if key then v[key] = value end
  end
  local function whole(s, digits) return s and #s <= digits and s:match("^%d+$") and math.tointeger(tonumber(s, 10)) or nil end
  local mode = v.mode and v.mode:match("^[a-z0-9][a-z0-9_-]*$")
  local by = (v.by == "hand" or v.by == "auto") and v.by or nil
  local change, brightness = whole(v.change, 15), whole(v.brightness, 3)
  if not (mode and by and change) then return { change = 0 } end
  if brightness and brightness > 100 then brightness = nil end
  return { mode = mode, by = by, change = change, brightness = brightness }
end

-- read(path): a file's contents, or nil.
function M.read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local text = f:read("a")
  f:close()
  return text
end

-- pick(modes, app): the name of the mode for an app {name=, bundle=, full=}, or
-- nil. Full-screen rules go first; then the order of the config.
function M.pick(modes, app)
  local name, bundle = app.name:lower(), app.bundle:lower()
  for _, full in ipairs(app.full and { true, false } or { false }) do
    for _, mode in ipairs(modes) do
      for _, rule in ipairs(mode.rules) do
        if rule.full == full and (rule.app == name or rule.app == bundle) then return mode.name end
      end
    end
  end
  for _, mode in ipairs(modes) do
    if mode.fallback then return mode.name end
  end
end

-- fills(win, screen): the window covers the whole screen. Some players do that
-- without macOS full screen.
local function fills(win, screen)
  local w, s = win:frame(), screen:fullFrame()
  for _, k in ipairs({ "x", "y", "w", "h" }) do
    if math.abs(w[k] - s[k]) > 1 then return false end
  end
  return true
end

-- What is in front while the screen is locked. Not something to switch for.
local LOCK_SCREEN = { ["com.apple.loginwindow"] = true, ["com.apple.ScreenSaver.Engine"] = true }

-- front(): the app in front as {name=, bundle=, full=}, or nil if there is none,
-- the screen is locked, or it is on another screen than the G9. If no screen has
-- the G9's name, every screen counts.
local function front()
  local app = hs.application.frontmostApplication()
  if not app or LOCK_SCREEN[app:bundleID() or ""] then return nil end
  local win = app:focusedWindow()
  local screen = win and win:screen() or hs.screen.mainScreen()
  if auto.g9_there() and not (screen and screen:name() == auto.display) then return nil end
  -- Some names, such as WhatsApp's, start with an invisible U+200E.
  local name = (app:name() or ""):gsub("\u{200E}", "")
  local full = win ~= nil and (win:isFullScreen() or (screen ~= nil and fills(win, screen)))
  return { name = name, bundle = app:bundleID() or "", full = full }
end

-- context(app): what has to change for another check to matter.
local function context(app)
  return (app.bundle ~= "" and app.bundle or app.name) .. (app.full and " full" or "")
end

local check

-- schedule(forced): check the rules once nothing has changed for M.delay
-- seconds. A forced check runs even if the same app is still in front.
local function schedule(forced)
  auto.forced = auto.forced or forced
  if auto.timer then auto.timer:stop() end
  auto.timer = hs.timer.doAfter(M.delay, function()
    auto.timer = nil
    check()
  end)
end

-- started(on_timeout): note that a switch runs. Returns a function for its end,
-- which is true only the first time; after M.switch_timeout it is called here.
local function started(on_timeout)
  local over, timer = false, nil
  auto.running = auto.running + 1
  local function ended()
    if over then return false end
    over = true
    timer:stop()
    auto.running = auto.running - 1
    if auto.running == 0 and auto.pending then
      auto.pending = false
      schedule(false)
    end
    return true
  end
  timer = hs.timer.doAfter(M.switch_timeout, function()
    if ended() and on_timeout then on_timeout() end
  end)
  return ended
end

-- failed(msg): an automatic switch failed. Only the first failure is shown,
-- until a switch has worked again. It is not tried again until something in
-- front changes, as a try can blank the screen.
local function failed(msg)
  if auto.failing then return end
  auto.failing = true
  hs.alert.show("g9-mode: automatic switch failed: " .. msg, 8)
end

-- switch(mode, change): run `g9-mode --auto`. It exits 3 when it changed
-- nothing on purpose.
local function switch(mode, change)
  local task, ended
  auto.connected = false
  task = hs.task.new(M.script, function(code, out, err)
    if not ended() then return end
    if code == 0 then
      auto.failing = false
    elseif code ~= 3 then
      local e, o = (err or ""):gsub("%s+$", ""), (out or ""):gsub("%s+$", "")
      failed((e ~= "" and e) or (o ~= "" and o) or (mode .. " exited " .. code))
    elseif auto.connected then
      schedule(true)
    end
  end, { "--auto", tostring(change), mode })
  ended = started(function()
    -- The script releases its lock when it is stopped (it traps TERM).
    task:terminate()
    failed(mode .. " took more than " .. M.switch_timeout .. " s")
  end)
  if not task or not task:start() then
    ended()
    failed("could not start " .. M.script)
  end
end

-- paused(state): a mode picked by hand is on, other than the fallback, and
-- neither a wake nor a load came after it.
local function paused(state)
  if state.by ~= "hand" or state.change == auto.ignored then return false end
  for _, mode in ipairs(auto.modes) do
    if mode.name == state.mode then return not mode.fallback end
  end
  return false
end

-- check(): switch if the rules ask for another mode than the one that is on.
function check()
  if auto.running > 0 then
    auto.pending = true
    return
  end
  if hs.fs.symlinkAttributes(M.lock_file) and auto.waits < M.lock_waits then
    auto.waits = auto.waits + 1
    schedule(false)
    return
  end
  auto.waits = 0
  local app = front()
  if not app then return end
  local now = context(app)
  if now == auto.context and not auto.forced then return end
  auto.context, auto.forced = now, false
  local state = M.parse_state(M.read(M.state_file))
  if paused(state) then return end
  local mode = M.pick(auto.modes, app)
  if mode and mode ~= state.mode then switch(mode, state.change) end
end

-- resume(): end a pause: whatever was picked by hand up to now no longer counts.
local function resume()
  auto.ignored = M.parse_state(M.read(M.state_file)).change
  schedule(true)
end

-- watch_windows(app): check when a window of the front app changes size, screen
-- or focus. An app that can't be watched still counts when it comes to the
-- front, and when the Space changes.
local function watch_windows(app)
  if auto.windows then auto.windows:stop() end
  auto.windows = nil
  if not app then return end
  local e = hs.uielement.watcher
  pcall(function()
    local w = app:newWatcher(function() schedule(false) end)
    w:start({ e.windowResized, e.windowMoved, e.focusedWindowChanged })
    auto.windows = w
  end)
end

-- start(modes): follow the front app, if any mode has rules.
function M.start(modes)
  local any = false
  for _, mode in ipairs(modes) do any = any or #mode.rules > 0 end
  if not any then return end
  auto = { modes = modes, running = 0, pending = false, forced = false, failing = false, waits = 0 }
  auto.display = (M.read(M.display_file) or ""):match("^[^\r\n]*")
  function auto.g9_there()
    for _, screen in ipairs(hs.screen.allScreens()) do
      if screen:name() == auto.display then return true end
    end
    return false
  end
  auto.present = auto.g9_there()
  -- Kept in M, as Lua would otherwise collect them and they would stop.
  M.watchers = {}
  local function watch(kind, fn)
    local w = kind.watcher.new(fn)
    w:start()
    table.insert(M.watchers, w)
  end
  watch(hs.application, function(_, event, app)
    if event ~= hs.application.watcher.activated then return end
    watch_windows(app)
    schedule(false)
  end)
  watch(hs.spaces, function() schedule(false) end)
  watch(hs.caffeinate, function(event)
    if event == hs.caffeinate.watcher.systemDidWake then resume() end
  end)
  -- A G9 that goes away during a switch was blanked by it, so its return is no
  -- reason to check. One that connects during a switch is, if that switch came
  -- too early to find it.
  watch(hs.screen, function()
    local there, was = auto.g9_there(), auto.present
    auto.present = there
    if was and not there then
      auto.blanked = auto.running > 0
    elseif there and not was then
      if auto.running > 0 then
        auto.connected = not auto.blanked
      elseif not auto.blanked then
        schedule(true)
      end
    end
  end)
  watch_windows(hs.application.frontmostApplication())
  resume()
end

-- picked(): a mode is being picked by hand, so drop a check that was due and
-- take the app in front as seen. Returns what `started` returns.
local function picked()
  if auto.timer then auto.timer:stop() end
  auto.timer, auto.pending, auto.forced = nil, false, false
  local app = front()
  if app then auto.context = context(app) end
  return started()
end

-- run(mode): apply a mode and show its result.
function M.run(mode)
  local ended = auto and picked()
  local task = hs.task.new(M.script, function(code, out, err)
    -- Strip both streams first, then use whichever has text.
    local o = (out or ""):gsub("%s+$", "")
    local e = (err or ""):gsub("%s+$", "")
    local msg = (o ~= "" and o) or (e ~= "" and e) or ("g9-mode " .. mode .. " exited " .. code)
    hs.alert.show(msg, code == 0 and 3 or 8)
    if auto and code == 0 then auto.failing = false end
    if ended then ended() end
  end, { mode })
  if not task or not task:start() then
    if ended then ended() end
    hs.alert.show("g9-mode: could not start " .. M.script, 8)
  end
end

-- load(): ask g9-mode for the modes and bind their hotkeys. Every failure
-- shows an alert and binds nothing.
function M.load()
  if not (hs.fs and hs.fs.attributes(M.script)) then
    hs.alert.show("g9-mode: " .. M.script .. " not found; no hotkeys bound", 8)
    return
  end
  local done, timer = false, nil
  local task = hs.task.new(M.script, function(code, out, err)
    if done then return end
    done = true
    if timer then timer:stop() end
    if code ~= 0 then
      local e = (err or ""):gsub("%s+$", "")
      hs.alert.show("g9-mode list failed; no hotkeys bound: " .. (e ~= "" and e or ("exit " .. code)), 8)
      return
    end
    local modes, perr = M.parse(out)
    if not modes then
      hs.alert.show("g9-mode: " .. perr .. "; no hotkeys bound", 8)
      return
    end
    for _, m in ipairs(modes) do
      if m.key ~= "" then
        local name = m.name
        hs.hotkey.bind(m.mods, m.key, function() M.run(name) end)
      end
    end
    M.start(modes)
  end, { "list" })
  if not task or not task:start() then
    hs.alert.show("g9-mode: could not start " .. M.script .. "; no hotkeys bound", 8)
    return
  end
  timer = hs.timer.doAfter(M.timeout, function()
    if done then return end
    done = true
    task:terminate()
    hs.alert.show("g9-mode list timed out after " .. M.timeout .. " s; no hotkeys bound", 8)
  end)
end

if hs and hs.task then M.load() end
return M
