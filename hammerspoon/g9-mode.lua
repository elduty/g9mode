-- Hotkeys for the Neo G9 display modes. At load, runs `~/.local/bin/g9-mode
-- list` and binds the hotkey (ctrl+alt+cmd+P by default, or the mode's own
-- combination) for every mode in the config that has one. Pressing one runs `g9-mode <mode>` and shows its one-line result.
-- If modes have `apps` rules, it also follows the front app: 2 seconds after it
-- changes, or enters or leaves full screen, it runs `g9-mode --auto`. A mode
-- picked by hand stays until the `everything else` mode is picked by hand, the
-- Mac wakes, or this module loads.
-- For a `Plex (HDR video)` rule it reads Plex's own log on this Mac, only while
-- Plex is full screen in front. For Safari's `(full screen video)` and `(HDR
-- video)` rules it asks Safari's front tab, only while Safari is full screen in
-- front.
-- A menu bar item shows the mode that is on, warns when the display no longer
-- matches it (`g9-mode check`), and lists the modes to pick from.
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
M.plex_log = HOME .. "/Library/Logs/Plex/Plex.log"
M.osascript = "/usr/bin/osascript"
local MODIFIERS = { ctrl = true, alt = true, shift = true, cmd = true }
M.timeout = 5
-- Seconds the front app must stay the same before a switch, and seconds a
-- switch may take (the script itself waits up to 30 for another one).
M.delay = 2
M.switch_timeout = 60
-- How often Plex's log is read while Plex is full screen in front.
M.film_every = 2
-- Seconds Safari may take to answer.
M.safari_timeout = 5
-- How often a check is put off for a switch started in a terminal. After that
-- the script decides; it can tell a lock that was left behind.
M.lock_waits = 5
-- Seconds before the display is compared with the mode: after a switch, and
-- after waking or connecting, when the monitor needs longer. And how long that
-- may take.
M.look_delay = 3
M.wake_delay = 10
M.look_timeout = 90

-- Automatic switching, set by M.start; nil when no mode has rules.
local auto
-- The menu bar item, set by M.show_menu: {item=, change=, found=, note=, away=}.
-- found: the lines of `g9-mode check`; note: why it couldn't tell; away: no mode
-- to show, as the G9 isn't connected.
local menu

local function read_state() return M.parse_state(M.read(M.state_file)) end

-- parse_rules(field): the fourth `list` field to an array of {app=, full=, hdr=,
-- video=} with the names in lower case, and whether it is the fallback. The
-- script has trimmed the names, joined them with ", " and normalised "(full
-- screen)", "(full screen video)" and "(HDR video)".
local function parse_rules(field)
  if field == "everything else" then return {}, true end
  local rules = {}
  for item in field:gmatch("[^,]+") do
    item = item:gsub("^ ", "")
    local full, video = item:match("^(.*) %(full screen%)$"), item:match("^(.*) %(full screen video%)$")
    local hdr = item:match("^(.*) %(HDR video%)$")
    table.insert(rules, { app = (full or video or hdr or item):lower(),
      full = full ~= nil, hdr = hdr ~= nil, video = video ~= nil })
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

-- find_rule(modes, app, full, hdr, video): the name of the first mode with such
-- a rule for the app, or nil.
local function find_rule(modes, app, full, hdr, video)
  local name, bundle = app.name:lower(), app.bundle:lower()
  for _, mode in ipairs(modes) do
    for _, rule in ipairs(mode.rules) do
      if rule.full == full and rule.hdr == hdr and rule.video == (video or false) and (rule.app == name or rule.app == bundle) then return mode.name end
    end
  end
end

-- pick(modes, app): the name of the mode for an app {name=, bundle=, full=,
-- hdr=, video=}, or nil. HDR video rules go first, then full-screen video rules,
-- then full-screen rules; then the order of the config.
function M.pick(modes, app)
  local found = app.full and app.hdr and find_rule(modes, app, false, true, false)
    or app.full and app.video and find_rule(modes, app, false, false, true)
    or app.full and find_rule(modes, app, true, false, false)
    or find_rule(modes, app, false, false, false)
  if found then return found end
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

-- film_line(line): what a line of Plex's log says about the film: true for one in
-- HDR, false for one in SDR or the end of one, nil for nothing. The player gives
-- the colours as matrix/primaries/transfer curve, when the film loads and when
-- its video output starts, and a line whenever a film is unloaded:
--   [MPVEngine/mpv] vf: [in] 3840x2160 videotoolbox[p010] bt.2020-ncl/bt.2020/pq/...
--   [MPVEngine/mpv] cplayer: EOF code: 4
local function film_line(line)
  local said = line:match("%[MPVEngine/mpv%] (.*)")
  if not said then return nil end
  if said:find("^cplayer: EOF code:") then return false end
  local text = said:match("^vf: %[in%] (.*)") or said:match("^vo/libmpv: reconfig to (.*)")
  local curve = text and text:match(" [%w.-]+/[%w.-]+/([%w.-]+)/")
  if not curve then return nil end
  return curve == "pq" or curve == "hlg"
end

-- read_film(pid): whether Plex plays an HDR film, from what its log has gained
-- since the last time. Without a log, or when it says nothing, it doesn't.
local function read_film(pid)
  local film = auto.film
  -- A Plex that was started again plays nothing yet.
  if film.pid ~= pid then
    if film.pid then film.hdr = false end
    film.pid = pid
  end
  local f = io.open(M.plex_log, "rb")
  if not f then
    film.hdr, film.pos = false, 0
    return false
  end
  -- Another file, or a smaller one, is a new log; the film goes on.
  local file = (hs.fs.attributes(M.plex_log) or {}).ino
  if file ~= film.file or f:seek("end") < film.pos then film.pos = 0 end
  film.file = file
  f:seek("set", film.pos)
  -- A last line that isn't complete is left for the next time.
  local text = (f:read("a") or ""):match("^.*\n") or ""
  f:close()
  film.pos = film.pos + #text
  for line in text:gmatch("[^\n]+") do
    local hdr = film_line(line)
    if hdr ~= nil then film.hdr = hdr end
  end
  return film.hdr
end

-- The script run in Safari's front tab, every M.film_every seconds while Safari
-- is full screen in front. It answers "none" when nothing full screen is or
-- holds a video (an <iframe> counts: an embedded player's video can't be seen
-- from the page), "hdr" when YouTube's format list has an HDR format (it lists
-- them even while the screen is SDR), "unknown" when YouTube's player hasn't
-- loaded that list yet, and "sdr" otherwise.
M.safari_page = "(function(){var f=document.fullscreenElement||document.webkitFullscreenElement;"
  .. "if(!f)return 'none';var t=f.tagName;"
  .. "if(t!=='VIDEO'&&t!=='IFRAME'&&!f.querySelector('video'))return 'none';"
  .. "if(!/(^|\\.)youtube\\.com$/.test(location.hostname))return 'sdr';"
  .. "try{var p=document.getElementById('movie_player'),r=p&&p.getPlayerResponse&&p.getPlayerResponse(),"
  .. "a=r&&r.streamingData&&r.streamingData.adaptiveFormats;if(!a||!a.length)return 'unknown';"
  .. "for(var i=0;i<a.length;i++){var c=a[i].colorInfo&&a[i].colorInfo.transferCharacteristics||'';"
  .. "if(/SMPTEST2084|ARIB_STD_B67/.test(c))return 'hdr';}return 'sdr';}catch(e){return 'unknown';}})()"

-- safari_call(): the JXA that runs M.safari_page in Safari's front tab, with
-- the page script as a string literal (backslashes first, then quotes).
local function safari_call()
  local page = M.safari_page:gsub("\\", "\\\\"):gsub('"', '\\"')
  return 'var s = Application("Safari"); s.doJavaScript("' .. page .. '", { in: s.windows[0].currentTab() })'
end

-- safari_cause(text): what to tell about a failed call to Safari.
function M.safari_cause(text)
  if text:find("Allow JavaScript from Apple Events", 1, true) then
    return "turn on Safari's Develop → Allow JavaScript from Apple Events (it lets apps allowed to control Safari run script in any tab)"
  elseif text:find("-1743", 1, true) or text:find("Not authorized", 1, true) then
    return "allow Hammerspoon to control Safari in System Settings → Privacy & Security → Automation"
  end
  return text
end

local schedule

-- take_safari(ok, answer, text): one answer from Safari's front tab. A missed
-- answer ("unknown", or a call that failed) keeps the last one of this
-- full-screen session; with none yet, "unknown" is an SDR video and a failure
-- says nothing, so "none". A failure is shown once per load. When what Safari
-- shows changes, or on the session's first answer, a check is due.
local function take_safari(ok, answer, text)
  local page, now = auto.page, nil
  local first = not page.answered
  page.answered = true
  if ok and (answer == "none" or answer == "sdr" or answer == "hdr") then
    page.last = answer ~= "none" and answer or nil
    now = answer
  elseif ok and answer == "unknown" then
    now = page.last or "sdr"
  else
    if not page.warned then
      page.warned = true
      local why = ok and ("unexpected answer: " .. tostring(answer)) or (text ~= "" and text or "no answer")
      hs.alert.show("g9-mode: can't read Safari: " .. M.safari_cause(why), 8)
    end
    now = page.last or "none"
  end
  if first or now ~= (page.answer or "none") then
    page.answer = now
    schedule(false)
  end
end

-- end_safari(): the full-screen session in Safari is over; answers to calls
-- made during it no longer count.
local function end_safari()
  local page = auto.page
  page.answer, page.last, page.answered, page.session = nil, nil, false, page.session + 1
end

-- ask_safari(): ask Safari's front tab in the background, so a busy Safari
-- never blocks Hammerspoon. One call at a time; one that takes longer than
-- M.safari_timeout seconds is stopped and counts as no answer. An answer that
-- comes after its full-screen session ended doesn't count.
local function ask_safari()
  local page = auto.page
  if page.task then return end
  local session, task, timer = page.session, nil, nil
  local function done()
    if page.task ~= task then return false end
    page.task = nil
    if timer then timer:stop() end
    return page.session == session
  end
  task = hs.task.new(M.osascript, function(code, out, err)
    if done() then
      take_safari(code == 0, ((out or ""):gsub("^%s+", ""):gsub("%s+$", "")), ((err or ""):gsub("%s+$", "")))
    end
  end, { "-l", "JavaScript", "-e", safari_call() })
  if not task then return end
  page.task = task
  timer = hs.timer.doAfter(M.safari_timeout, function()
    timer = nil
    local counts = done()
    task:terminate()
    if counts then take_safari(false, nil, "Safari didn't answer in " .. M.safari_timeout .. " s") end
  end)
  if not task:start() and done() then take_safari(false, nil, "could not start " .. M.osascript) end
end

-- What is in front while the screen is locked. Not something to switch for.
local LOCK_SCREEN = { ["com.apple.loginwindow"] = true, ["com.apple.ScreenSaver.Engine"] = true }

-- front(): the app in front as {name=, bundle=, full=, hdr=, video=, reader=,
-- pid=}, or nil if there is none, the screen is locked, or it is on another
-- screen than the G9. If no screen has the G9's name, every screen counts.
-- reader is "safari" for Safari in full screen with a video or HDR video rule,
-- with video and hdr from its front tab; "plex" (with pid) for another app in
-- full screen with an HDR video rule, with hdr from Plex's log.
local function front()
  local app = hs.application.frontmostApplication()
  if not app or LOCK_SCREEN[app:bundleID() or ""] then
    end_safari()
    return nil
  end
  local win = app:focusedWindow()
  local screen = win and win:screen() or hs.screen.mainScreen()
  if auto.g9_there() and not (screen and screen:name() == auto.display) then
    end_safari()
    return nil
  end
  -- Some names, such as WhatsApp's, start with an invisible U+200E.
  local name = (app:name() or ""):gsub("\u{200E}", "")
  local full = win ~= nil and (win:isFullScreen() or (screen ~= nil and fills(win, screen)))
  local found = { name = name, bundle = app:bundleID() or "", full = full, hdr = false, video = false }
  local safari = found.bundle:lower() == "com.apple.safari"
  local hdr_rule = full and find_rule(auto.modes, found, false, true, false)
  if safari and full and (hdr_rule or find_rule(auto.modes, found, false, false, true)) then
    found.reader = "safari"
    local answer = auto.page.answer or "none"
    found.video, found.hdr = answer ~= "none", answer == "hdr"
    -- Until Safari first answers, nothing is known: no switch yet.
    found.waiting = not auto.page.answered
    ask_safari()
    return found
  end
  end_safari()
  if hdr_rule and not safari then
    found.reader, found.pid = "plex", app:pid()
    found.hdr = read_film(found.pid)
  end
  return found
end

-- context(app): what has to change for another check to matter.
local function context(app)
  return (app.bundle ~= "" and app.bundle or app.name) .. (app.full and " full" or "")
    .. (app.video and " video" or "") .. (app.hdr and " hdr" or "")
end

local check

-- schedule(forced): check the rules once nothing has changed for M.delay
-- seconds. A forced check runs even if the same app is still in front.
function schedule(forced)
  auto.forced = auto.forced or forced
  if auto.timer then auto.timer:stop() end
  auto.timer = hs.timer.doAfter(M.delay, function()
    auto.timer = nil
    check()
  end)
end

-- watch_reader(app): from now on, read Plex's log or ask Safari's front tab, as
-- app.reader says, and check when the answer changes; nil stops that.
local function watch_reader(app)
  if auto.reader then auto.reader:stop() end
  auto.reader = nil
  if not app then return end
  if app.reader == "plex" then
    local pid = app.pid
    auto.reader = hs.timer.doEvery(M.film_every, function()
      local was = auto.film.hdr
      if read_film(pid) ~= was then schedule(false) end
    end)
  elseif app.reader == "safari" then
    auto.reader = hs.timer.doEvery(M.film_every, ask_safari)
  end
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

local switched

-- switch(mode, change): run `g9-mode --auto`. It exits 3 when it changed
-- nothing on purpose.
local function switch(mode, change)
  local task, ended
  auto.connected = false
  task = hs.task.new(M.script, function(code, out, err)
    if not ended() then return end
    switched()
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
  watch_reader(app)
  if not app or app.waiting then return end
  local now = context(app)
  if now == auto.context and not auto.forced then return end
  auto.context, auto.forced = now, false
  local state = read_state()
  if paused(state) then return end
  local mode = M.pick(auto.modes, app)
  if mode and mode ~= state.mode then switch(mode, state.change) end
end

-- resume(): end a pause: whatever was picked by hand up to now no longer counts.
local function resume()
  auto.ignored = read_state().change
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
  auto.film = { hdr = false, pos = 0 }
  auto.page = { warned = false, answered = false, session = 0 }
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

-- update_title(): show the mode from the state file. What was found for another
-- switch is dropped. Returns whether there was one.
local function update_title()
  local state = read_state()
  local new = state.change ~= menu.change
  if new then menu.change, menu.found, menu.note, menu.away = state.change, nil, nil, false end
  menu.item:setTitle((not menu.away and state.mode or "G9") .. (menu.found and " ⚠" or ""))
  return new
end

local look

-- look_in(sec): compare the display with the mode after that many seconds.
local function look_in(sec)
  if menu.timer then menu.timer:stop() end
  menu.timer = hs.timer.doAfter(sec, function()
    menu.timer = nil
    look()
  end)
end

-- look(): run `g9-mode check` and show what it found. Not during a switch: the
-- end of that one looks again.
function look()
  if menu.looking or (auto and auto.running > 0) then return end
  menu.looking = true
  local over, timer, task = false, nil, nil
  local change = read_state().change
  local function done(code, out, err)
    if over then return end
    over, menu.looking = true, false
    if timer then timer:stop() end
    if read_state().change ~= change then
      update_title()
      look_in(M.look_delay)
      return
    end
    out, err = (out or ""):gsub("%s+$", ""), (err or ""):gsub("%s+$", "")
    -- Exit 3 without a reason: a switch was running.
    if code == 3 and out == "" then return end
    menu.found, menu.note, menu.away = nil, nil, code == 3
    if code == 4 then
      menu.found = out
    elseif code == 3 then
      menu.note = out
    elseif code ~= 0 then
      menu.note = "Couldn't check: " .. (err ~= "" and err:gsub("^g9%-mode: ", "") or ("exit " .. code))
    end
    update_title()
  end
  task = hs.task.new(M.script, done, { "check" })
  if not task or not task:start() then
    done(1, "", "could not start " .. M.script)
    return
  end
  timer = hs.timer.doAfter(M.look_timeout, function()
    task:terminate()
    done(1, "", "no answer after " .. M.look_timeout .. " s")
  end)
end

-- switched(): a switch ended.
function switched()
  if not menu then return end
  update_title()
  look_in(M.look_delay)
end

-- run(mode): apply a mode and show its result. `restore` sets the one that is on
-- again, which is not a pick.
function M.run(mode)
  local ended = auto and (mode == "restore" and started() or picked())
  local task = hs.task.new(M.script, function(code, out, err)
    -- Strip both streams first, then use whichever has text.
    local o = (out or ""):gsub("%s+$", "")
    local e = (err or ""):gsub("%s+$", "")
    local msg = (o ~= "" and o) or (e ~= "" and e) or ("g9-mode " .. mode .. " exited " .. code)
    hs.alert.show(msg, code == 0 and 3 or 8)
    if auto and code == 0 then auto.failing = false end
    if ended then ended() end
    switched()
  end, { mode })
  if not task or not task:start() then
    if ended then ended() end
    hs.alert.show("g9-mode: could not start " .. M.script, 8)
  end
end

local SYMBOLS = { ctrl = "⌃", alt = "⌥", shift = "⇧", cmd = "⌘" }

-- menu_items(modes): what the menu shows when it opens. It can't change while it
-- is open, so the look started here shows in the title, and the next time.
local function menu_items(modes)
  local state = read_state()
  update_title()
  look()
  local items = {}
  local function add(title, fn, checked)
    table.insert(items, { title = title, fn = fn, disabled = fn == nil, checked = checked or false })
  end
  local function line() table.insert(items, { title = "-" }) end
  for text in (menu.found or menu.note or ""):gmatch("[^\n]+") do add(text) end
  if menu.found then add("Put " .. state.mode .. " back", function() M.run("restore") end) end
  if #items > 0 then line() end
  for _, mode in ipairs(modes) do
    local keys = ""
    for _, m in ipairs(mode.mods) do keys = keys .. SYMBOLS[m] end
    if mode.key ~= "" then keys = "   " .. keys .. mode.key end
    add(mode.name .. keys, function() M.run(mode.name) end, mode.name == state.mode)
  end
  if auto then
    line()
    if paused(state) then
      add("Automatic switching: paused by your pick")
      add("Resume automatic switching", resume)
    else
      add("Automatic switching: on")
    end
  end
  return items
end

-- show_menu(modes): add the menu bar item, and keep it up to date.
function M.show_menu(modes)
  local item = hs.menubar.new()
  if not item then return end
  menu = { item = item, looking = false, away = false }
  item:setMenu(function() return menu_items(modes) end)
  -- Kept, as Lua would otherwise collect them and they would stop. The state
  -- folder also changes with the lock, which is no news.
  menu.files = hs.pathwatcher.new(M.state_file:match("^(.*)/"), function()
    if read_state().change ~= menu.change then switched() end
  end)
  menu.files:start()
  menu.wake = hs.caffeinate.watcher.new(function(event)
    if event == hs.caffeinate.watcher.systemDidWake then look_in(M.wake_delay) end
  end)
  menu.wake:start()
  menu.screens = hs.screen.watcher.new(function() look_in(M.wake_delay) end)
  menu.screens:start()
  switched()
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
    M.show_menu(modes)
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
