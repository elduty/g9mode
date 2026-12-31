-- Tests for hammerspoon/g9-mode.lua: parsing `g9-mode list`, binding one
-- hotkey per mode, and switching with the front app. Hammerspoon's `hs` is
-- stubbed; every call is recorded, and the tests fire the watchers and timers.
-- Usage: lua5.4 tests/g9-mode-lua.test.lua   (from the repo root)

local pass, fail = 0, 0
local function check(name, cond)
  if cond then pass = pass + 1; print("  PASS: " .. name)
  else fail = fail + 1; print("  FAIL: " .. name) end
end

local rec
-- A watcher stub: rec.watch[kind] calls everything started for that kind.
local function watcher(kind, extra)
  local w = extra or {}
  w.new = function(fn)
    local o = {}
    function o:start()
      local before = rec.watch[kind]
      rec.watch[kind] = before and function(...) before(...); fn(...) end or fn
      return self
    end
    function o:stop() rec.watch[kind] = nil; return self end
    return o
  end
  return w
end
local function screen(name)
  return {
    name = function() return name end,
    fullFrame = function() return { x = 0, y = 0, w = 5120, h = 1440 } end,
  }
end
local G9, MAC = screen("G9"), screen("Built-in Display")

local function fresh(script_exists)
  rec = { binds = {}, alerts = {}, tasks = {}, timers = {}, watch = {}, screens = { G9, MAC } }
  hs = {
    fs = { attributes = function(path) if script_exists then return { mode = "file", ino = rec.ino or 1 } end return nil end,
      symlinkAttributes = function(path) if rec.lock and path:match("/g9%-mode/lock$") then return { mode = "link" } end return nil end },
    task = {
      new = function(path, cb, args)
        local t = { path = path, cb = cb, args = args, terminated = false }
        function t:start() return true end
        function t:terminate() self.terminated = true end
        table.insert(rec.tasks, t)
        return t
      end,
    },
    timer = {
      doAfter = function(sec, fn)
        local tm = { sec = sec, fn = fn, stopped = false }
        function tm:stop() self.stopped = true end
        table.insert(rec.timers, tm)
        return tm
      end,
      doEvery = function(sec, fn)
        local tm = { sec = sec, fn = fn }
        function tm:stop() if rec.every == self then rec.every = nil end end
        rec.every = tm
        return tm
      end,
    },
    hotkey = { bind = function(mods, key, fn) table.insert(rec.binds, { mods = mods, key = key, fn = fn }) end },
    alert = { show = function(msg, secs) table.insert(rec.alerts, msg) end },
    application = { watcher = watcher("app", { activated = "activated", launched = "launched" }),
      frontmostApplication = function() return rec.front end },
    spaces = { watcher = watcher("space") },
    caffeinate = { watcher = watcher("wake", { systemDidWake = "wake", systemWillSleep = "sleep" }) },
    screen = { watcher = watcher("screen"), allScreens = function() return rec.screens end,
      mainScreen = function() return rec.main or G9 end },
    pathwatcher = { new = function(path, fn)
      local o = {}
      function o:start() rec.watch.state = fn; rec.watched = path; return self end
      return o
    end },
    menubar = { new = function()
      if rec.no_menu then return nil end
      rec.menu = {}
      local o = {}
      function o:setTitle(t) rec.menu.title = t; return self end
      function o:setMenu(fn) rec.menu.items = fn; return self end
      return o
    end },
    uielement = { watcher = { windowResized = "resized", windowMoved = "moved", focusedWindowChanged = "focused" } },
  }
  -- Load as a module (hs.task present, so it calls M.load(); start fresh tables).
  return dofile("hammerspoon/g9-mode.lua")
end
local function alerted(text)
  for _, a in ipairs(rec.alerts) do if a:find(text, 1, true) then return true end end
  return false
end

print("parse")
local M = fresh(true)
local modes = M.parse("photo\tctrl+alt+cmd+P\tx\nwork\tshift+cmd+W\ty\nnokey\t\tz\n")
check("parse returns three modes", modes and #modes == 3)
check("first mode is photo/P", modes and modes[1].name == "photo" and modes[1].key == "P")
check("photo has ctrl+alt+cmd", modes and table.concat(modes[1].mods, "+") == "ctrl+alt+cmd")
check("work has shift+cmd", modes and modes[2].key == "W" and table.concat(modes[2].mods, "+") == "shift+cmd")
check("a mode without a key has key ''", modes and modes[3].name == "nokey" and modes[3].key == "")
local bad, err = M.parse("garbage\n")
local bad2, err2 = M.parse("a\thyper+P\tx\n")
check("an unknown modifier does not parse", bad2 == nil and type(err2) == "string")
local bad3 = M.parse("a\tP\tx\n")
check("a key without modifiers does not parse", bad3 == nil)
check("a line without tabs does not parse", bad == nil and type(err) == "string")
local empty = M.parse("")
check("empty output parses to no modes", empty and #empty == 0)

print("load: success")
M = fresh(true)
check("loading starts one task", #rec.tasks == 1)
check("the task runs g9-mode list", rec.tasks[1].args[1] == "list")
check("the task runs ~/.local/bin/g9-mode", rec.tasks[1].path:sub(-#"/.local/bin/g9-mode") == "/.local/bin/g9-mode")
check("a 5 s timeout is armed", #rec.timers == 1 and rec.timers[1].sec == 5)
rec.tasks[1].cb(0, "photo\tctrl+alt+cmd+P\tx\nwork\tshift+cmd+W\ty\nnokey\t\tz\n", "")
check("exactly two hotkeys are bound", #rec.binds == 2)
check("bound to P", rec.binds[1] and rec.binds[1].key == "P")
local mods = rec.binds[1] and table.concat(rec.binds[1].mods, "+") or ""
check("with ctrl+alt+cmd", mods == "ctrl+alt+cmd")
check("work bound to shift+cmd+W", rec.binds[2] and rec.binds[2].key == "W" and table.concat(rec.binds[2].mods, "+") == "shift+cmd")
check("the timer is stopped on success", rec.timers[1].stopped)
-- Pressing the key runs the mode.
local before = #rec.tasks
rec.binds[1].fn()
check("pressing the key starts g9-mode photo", #rec.tasks == before + 1 and rec.tasks[#rec.tasks].args[1] == "photo")

print("load: failures")
M = fresh(true)
rec.tasks[1].cb(1, "", "g9-mode: bad config line 3")
check("a non-zero exit binds nothing", #rec.binds == 0)
check("a non-zero exit shows the error", alerted("bad config"))

M = fresh(true)
rec.timers[1].fn()
check("the timeout terminates the task", rec.tasks[1].terminated)
check("the timeout shows an alert", alerted("timed out"))
rec.tasks[1].cb(0, "photo\tctrl+alt+cmd+P\tx\n", "")
check("a late answer after the timeout binds nothing", #rec.binds == 0)

M = fresh(true)
rec.tasks[1].cb(0, "garbage\n", "")
check("unparseable output binds nothing", #rec.binds == 0)
check("unparseable output shows an alert", #rec.alerts == 1)

M = fresh(false)
check("a missing script starts no task", #rec.tasks == 0)
check("a missing script shows 'not found'", alerted("not found"))
check("a missing script binds nothing", #rec.binds == 0)

-- Automatic switching ------------------------------------------------------

local LIST = "photo\tctrl+alt+cmd+P\tx\tLightroom, Plex (full screen)\n"
  .. "hdr\tctrl+alt+cmd+H\tx\t\n"
  .. "work\tctrl+alt+cmd+W\tx\teverything else\n"
local files

-- An application stub; opts: full, fills (covers the screen without macOS full
-- screen), on (its screen), bundle, nowin.
local function app(name, opts)
  opts = opts or {}
  local on = opts.on or G9
  local win = {
    isFullScreen = function() return opts.full or false end,
    screen = function() return on end,
    frame = function()
      if opts.full or opts.fills then return { x = 0, y = 0.5, w = 5120, h = 1440 } end
      return { x = 0, y = 25, w = 5120, h = 1415 }
    end,
  }
  return {
    name = function() return name end,
    pid = function() return opts.pid or 1 end,
    bundleID = function() return opts.bundle or ("id." .. name) end,
    focusedWindow = function() if opts.nowin then return nil end return win end,
    newWatcher = function(_, fn)
      local w = {}
      function w:start(events) rec.watch.win = fn; rec.win_events = events; return self end
      function w:stop() rec.watch.win = nil end
      return w
    end,
  }
end
-- state(mode, by, change): what the state file says.
local function state(mode, by, change)
  files.state = ("mode = %s\nby = %s\nchange = %d\n"):format(mode, by, change)
end
-- autos(): how many automatic switches were started; last(): the latest task.
local function autos()
  local n = 0
  for _, t in ipairs(rec.tasks) do if t.args[1] == "--auto" then n = n + 1 end end
  return n
end
-- The calls to Safari run as osascript tasks; last() skips them.
local OSA = "/usr/bin/osascript"
local function last()
  for i = #rec.tasks, 1, -1 do if rec.tasks[i].path ~= OSA then return rec.tasks[i] end end
end
local function last_args() return table.concat(last().args, " ") end
-- wait(sec): run the timers of that length that are still armed.
local function wait(sec)
  for _, t in ipairs({ table.unpack(rec.timers) }) do
    if t.sec == (sec or 2) and not t.stopped and not t.fired then t.fired = true; t.fn() end
  end
end
local function armed()
  for _, t in ipairs(rec.timers) do if t.sec == 2 and not t.stopped and not t.fired then return true end end
  return false
end
-- go(a): bring an application to the front, without waiting.
local function go(a) rec.front = a; rec.watch.app(a.name(), "activated", a) end
-- settle(code, mode, by, change): end the running switch, and record it.
local function settle(code, mode, by, change)
  if mode then state(mode, by, change) end
  last().cb(code, "", code == 1 and "boom" or "")
end
local function press(key) for _, b in ipairs(rec.binds) do if b.key == key then b.fn() end end end
-- ready(list, first, mode, by, change): the module loaded, with an application
-- in front and a state; the check at load has not run yet.
local function ready(first, mode, by, change, list)
  local m = fresh(true)
  files = { display = "G9\n" }
  if mode then state(mode, by, change) end
  m.read = function(path) return files[path:match("[^/]+$")] end
  rec.front = first
  rec.tasks[1].cb(0, list or LIST, "")
  return m
end
local LR, WEB, MAIL = app("Lightroom"), app("Safari"), app("Mail")
local PLEX, FILM = app("Plex"), app("Plex", { full = true })
-- at_work(): work is on, Safari in front, nothing pending.
local function at_work() local m = ready(WEB, "work", "auto", 4); wait(); return m end

print("rules: parse")
M = fresh(true)
modes = M.parse(LIST)
check("a plain rule, in lower case", modes and modes[1].rules[1].app == "lightroom" and modes[1].rules[1].full == false)
check("a full-screen rule", modes and modes[1].rules[2].app == "plex" and modes[1].rules[2].full == true)
check("a mode without rules", modes and #modes[2].rules == 0 and not modes[2].fallback)
check("the fallback", modes and modes[3].fallback == true and #modes[3].rules == 0)
modes = M.parse("photo\tctrl+alt+cmd+P\tx\n")
check("three fields give no rules", modes and #modes[1].rules == 0 and modes[1].fallback == false)

print("rules: state file")
local st = M.parse_state("mode = hdr\nby = hand\nchange = 041\nbrightness = 22\nnew = 1\n")
check("a full state file", st.mode == "hdr" and st.by == "hand" and st.change == 41 and st.brightness == 22)
st = M.parse_state(nil)
check("no state file: change 0, no mode", st.change == 0 and st.mode == nil and st.by == nil)
st = M.parse_state("mode = hdr\nby = hand\nchange = x\n")
check("a damaged state file counts as none", st.change == 0 and st.mode == nil and st.by == nil)
st = M.parse_state("mode = hdr\nby = hand\nchange = 4\nbrightness = 900\n")
check("a bad brightness drops only itself", st.mode == "hdr" and st.brightness == nil)

print("rules: pick")
modes = M.parse("a\t\tx\tPlex, com.x.Y\nb\t\tx\tplex (full screen)\nc\t\tx\teverything else\n")
local function pick(name, bundle, full) return M.pick(modes, { name = name, bundle = bundle, full = full }) end
check("a name in another case", pick("PLEX", "", false) == "a")
check("a bundle ID", pick("Why", "com.x.y", false) == "a")
check("a full-screen rule beats a plain one in an earlier mode", pick("Plex", "", true) == "b")
check("a plain rule also counts in full screen", pick("Why", "com.x.Y", true) == "a")
check("the fallback for anything else", pick("Safari", "com.apple.Safari", true) == "c")
modes = M.parse("media-hdr\t\tx\tPlex (HDR video), Safari (HDR video)\n"
  .. "media-sdr\t\tx\tPlex (full screen), Safari (full screen video)\n"
  .. "work\t\tx\teverything else\n")
check("an HDR video rule is parsed", modes[1].rules[2].app == "safari" and modes[1].rules[2].hdr and not modes[1].rules[2].video)
check("a full-screen video rule is parsed", modes[2].rules[2].app == "safari" and modes[2].rules[2].video and not modes[2].rules[2].full)
local function web(full, video, hdr) return M.pick(modes, { name = "Safari", bundle = "com.apple.Safari", full = full, video = video, hdr = hdr }) end
check("Safari full screen with an HDR video", web(true, true, true) == "media-hdr")
check("Safari full screen with an SDR video", web(true, true, false) == "media-sdr")
check("a full-screen page without video", web(true, false, false) == "work")
check("a video in a window", web(false, true, false) == "work")
check("Plex still picks by full screen", M.pick(modes, { name = "Plex", bundle = "", full = true, hdr = false }) == "media-sdr")

print("automatic: start")
ready(LR, "work", "auto", 4, "photo\tctrl+alt+cmd+P\tx\t\nwork\tctrl+alt+cmd+W\tx\t\n")
check("no rules: the front app isn't watched", not (rec.watch.app or rec.watch.space or rec.watch.win))
check("no rules: no check is due", not armed())
press("P")
check("no rules: the hotkey still works", last_args() == "photo")

ready(LR, "work", "auto", 4)
check("loading waits before it switches", autos() == 0 and armed())
wait()
check("loading switches for the app in front", autos() == 1 and last_args() == "--auto 4 photo")
ready(LR); wait()
check("without a state file the change is 0", last_args() == "--auto 0 photo")

print("automatic: apps")
at_work()
check("the mode that is on is not applied again", autos() == 0)
go(LR); local first = rec.timers[#rec.timers]
go(MAIL)
check("another app restarts the delay", first.stopped)
wait()
check("an app that was passed through does nothing", autos() == 0)
go(LR); wait()
check("Lightroom switches to photo", autos() == 1 and last_args() == "--auto 4 photo")
settle(0, "photo", "auto", 5)
go(WEB); wait()
check("another app switches back", last_args() == "--auto 5 work")
at_work()
rec.front = LR; rec.watch.app("Lightroom", "launched", LR)
check("an app that only starts is no reason to check", not armed())
at_work(); go(app("\226\128\142Lightroom")); wait()
check("an invisible mark before the name is ignored", autos() == 1)
at_work(); go(app("Lightroom", { nowin = true })); wait()
check("an app without a window counts", autos() == 1)

print("automatic: full screen")
at_work(); go(PLEX); wait()
check("Plex in a window stays in work", autos() == 0)
rec.front = FILM; rec.watch.space(); wait()
check("Plex entering full screen switches to photo", last_args() == "--auto 4 photo")
settle(0, "photo", "auto", 5)
rec.front = PLEX; rec.watch.win(); wait()
check("Plex leaving full screen switches to work", last_args() == "--auto 5 work")
at_work(); go(app("Plex", { fills = true })); wait()
check("a window that fills the screen counts as full screen", autos() == 1)
local events = table.concat(rec.win_events or {}, " ")
check("the front app's windows are watched", events:find("resized") and events:find("moved") and events:find("focused"))

print("automatic: HDR films")
local FILMS = "photo\tctrl+alt+cmd+P\tx\tPlex (full screen)\n"
  .. "hdr\tctrl+alt+cmd+H\tx\tplex (HDR video)\n"
  .. "work\tctrl+alt+cmd+W\tx\teverything else\n"
local LOG = os.tmpname()
-- The lines are from a real log of Plex for Mac, December 2026.
local function line(tag, text) return "Dec 17, 2026 21:48:47.561 [0x17036b000] DEBUG - [" .. tag .. "] " .. text .. "\n" end
local function colours(trc)
  if trc == "bt.1886" then return "1920x1080 videotoolbox[nv12] bt.709/bt.709/bt.1886/limited/display CL=mpeg2/4/h264 crop=1920x1080+0+0" end
  return "3840x2160 videotoolbox[p010] bt.2020-ncl/bt.2020/" .. trc .. "/limited/display CL=uhd crop=3840x2160+0+0"
end
local function film(trc) return line("MPVEngine/mpv", "vf: [in] " .. colours(trc)) end
-- mpv gives a reason: 4 for a stop, as here, and 1 for the end of the film.
local function eof(code) return line("MPVEngine/mpv", "cplayer: EOF code: " .. code) end
local STOP = eof(4) .. line("MPVEngine", "Playback stopped externally.")
local function put(how, ...)
  local f = assert(io.open(LOG, how))
  f:write(...)
  f:close()
end
local function log(...) put("w", ...) end
local function more(...) put("a", ...) end
-- look(): the timer that reads the log; does nothing if it isn't running.
local function look() if rec.every then rec.every.fn() end end
-- films(front, mode, by, change): FILMS loaded, its first check done.
local function films(first, mode, by, change)
  local m = fresh(true)
  files = { display = "G9\n" }
  state(mode or "work", by or "auto", change or 4)
  m.read = function(path) return files[path:match("[^/]+$")] end
  m.plex_log = LOG
  rec.front = first
  rec.tasks[1].cb(0, FILMS, "")
  wait()
  return m
end

M = fresh(true)
check("the log is Plex's own", M.plex_log:sub(-#"/Library/Logs/Plex/Plex.log") == "/Library/Logs/Plex/Plex.log")
modes = M.parse(FILMS)
check("an HDR film rule is parsed", modes[2].rules[1].app == "plex" and modes[2].rules[1].hdr == true)
check("a full-screen rule is not one", modes[1].rules[1].hdr == false)
local function pick_film(full, hdr) return M.pick(modes, { name = "Plex", bundle = "", full = full, hdr = hdr }) end
check("an HDR film beats the full-screen rule of an earlier mode", pick_film(true, true) == "hdr")
check("full screen without one", pick_film(true, false) == "photo")
check("a window", pick_film(false, false) == "work")

log(film("pq")); films(FILM)
check("a film in HDR switches to hdr", last_args() == "--auto 4 hdr")
log(film("hlg")); films(FILM)
check("HLG is HDR too", last_args() == "--auto 4 hdr")
log(film("bt.1886")); films(FILM)
check("a film in SDR switches to photo", last_args() == "--auto 4 photo")
log(line("MPVEngine/mpv", "vo/libmpv: reconfig to " .. colours("pq"))); films(FILM)
check("the line of the video output counts too", last_args() == "--auto 4 hdr")
log(line("Other", "vf: [in] " .. colours("pq")), "title=HDR pq bt.2020/bt.2020/pq/\n"); films(FILM)
check("other lines don't count", last_args() == "--auto 4 photo")
log(film("pq"), film("bt.1886")); films(FILM)
check("the last film counts", last_args() == "--auto 4 photo")
log(film("pq"), STOP); films(FILM)
check("a film that was stopped doesn't", last_args() == "--auto 4 photo")
log(film("pq"), eof(1)); films(FILM)
check("nor does one that played to its end", last_args() == "--auto 4 photo")
log(film("pq"), line("MPVEngine/mpv", "ao/coreaudio: Stopping audio unit due to idle timeout"),
  line("MPVEngine/mpv", "mkv: cached range 0: 0.000000 <-> 55.931000 (bof=1, eof=0)")); films(FILM)
check("pausing keeps it, and so does reading ahead", last_args() == "--auto 4 hdr")
os.remove(LOG); films(FILM)
check("no log: photo", last_args() == "--auto 4 photo" and #rec.alerts == 0)
log(film("pq")); films(FILM, "hdr"); os.remove(LOG); look(); wait()
check("a log that goes away: photo", last_args() == "--auto 4 photo")
log(film("pq")); films(PLEX)
check("a window stays in work, and the log isn't read", autos() == 0 and not rec.every)

log("x\n"); films(FILM); settle(0, "photo", "auto", 5)
check("the log is read every 2 s", rec.every and rec.every.sec == 2)
look()
check("nothing new: no check is due", not armed())
more(film("pq")); look(); wait()
check("a film that starts in full screen", last_args() == "--auto 5 hdr")
settle(0, "hdr", "auto", 6); n = autos()
more(line("MPVEngine/mpv", "cache 1"), film("pq")); look()
check("the same again: no check is due", not armed())
more(STOP); look(); wait()
check("the film ends: photo", autos() == n + 1 and last_args() == "--auto 6 photo")

log(film("pq")); films(FILM, "hdr"); n = autos()
more(STOP); look(); more(film("pq")); look(); wait()
check("the next film in HDR at once: no switch", autos() == n)
local half = film("bt.1886")
more(half:sub(1, 90)); look()
check("half a line waits for the rest", not armed())
more(half:sub(91)); look(); wait()
check("and then counts", last_args() == "--auto 4 photo")

log(("x"):rep(500) .. "\n", film("pq")); films(FILM, "hdr"); n = autos()
log("new\n"); look(); wait()
check("a log that starts over keeps the film", autos() == n)
more(film("bt.1886")); look(); wait()
check("and is read from its start", last_args() == "--auto 4 photo")

log(("x"):rep(400) .. "\n"); films(FILM, "photo"); rec.ino = 2
log(film("pq"), ("x"):rep(500) .. "\n"); look(); wait()
check("a new log that is already longer is read from its start too", last_args() == "--auto 4 hdr")

log(film("pq")); films(FILM, "hdr"); go(WEB); wait()
check("another app: work, and the log isn't read any more", last_args() == "--auto 4 work" and not rec.every)
settle(0, "work", "auto", 5); more(STOP, film("bt.1886")); go(FILM); wait()
check("what was logged meanwhile counts", last_args() == "--auto 5 photo")
log(film("pq")); films(FILM, "hdr"); rec.front = app("x", { bundle = "com.apple.loginwindow" }); look(); wait()
check("the lock screen is no reason to switch", autos() == 0)
rec.front = app("x", { bundle = "com.apple.loginwindow" }); rec.watch.space(); wait()
check("and the log isn't read behind it", not rec.every)

log(film("pq")); films(FILM, "hdr"); press("P"); settle(0, "photo", "hand", 5); n = autos()
more(STOP); look(); wait(); more(film("pq")); look(); wait()
check("a mode picked by hand stays, whatever film starts", autos() == n)

log(film("pq")); films(FILM, "hdr"); n = autos()
rec.front = app("Plex", { full = true, pid = 2 }); rec.watch.app("Plex", "activated", rec.front); wait()
check("a Plex that was started again plays nothing yet", autos() == n + 1 and last_args() == "--auto 4 photo")

log(film("pq")); ready(FILM, "work", "auto", 4); wait()
check("without an HDR film rule the log isn't read", last_args() == "--auto 4 photo" and not rec.every)
os.remove(LOG)

print("automatic: Safari")
local SAFARI = "media-hdr\tctrl+alt+cmd+H\tx\tSafari (HDR video)\n"
  .. "media-sdr\tctrl+alt+cmd+F\tx\tSafari (full screen video)\n"
  .. "work\tctrl+alt+cmd+W\tx\teverything else\n"
local TAB = app("Safari", { full = true, bundle = "com.apple.Safari" })
local PAGE = app("Safari", { bundle = "com.apple.Safari" })
-- pending(): the calls to Safari that haven't ended; asked(): all of them.
local function pending()
  local list = {}
  for _, t in ipairs(rec.tasks) do
    if t.path == OSA and not t.answered and not t.terminated then table.insert(list, t) end
  end
  return list
end
local function asked()
  local n = 0
  for _, t in ipairs(rec.tasks) do if t.path == OSA then n = n + 1 end end
  return n
end
-- reply(r): Safari answers every pending call: {true, answer} or {false, error}.
local function reply(r)
  r = r or rec.osa
  for _, t in ipairs(pending()) do
    t.answered = true
    rec.osa_src = t.args[#t.args]
    if r[1] then t.cb(0, r[2] .. "\n", "") else t.cb(1, "", r[2] .. "\n") end
  end
end
-- ask(r): the poll runs, and Safari answers it.
local function ask(r) look(); reply(r) end
-- tab(answer, first): SAFARI loaded with work on, the first check done and
-- Safari's answer to it in, and the check that follows done.
local function tab(answer, first)
  local m = ready(first or TAB, "work", "auto", 4, SAFARI)
  rec.osa = answer
  wait(); reply(); wait()
  return m
end
local JS_OFF = { false, "execution error: Error: You must enable 'Allow JavaScript from Apple Events' in the Developer section of Safari Settings to use 'do JavaScript'. (8)" }
local NO_AUTOMATION = { false, "execution error: Not authorized to send Apple events to Safari. (-1743)" }

ready(TAB, "work", "auto", 4, SAFARI); wait()
check("Safari is asked in the background, through osascript", #pending() == 1 and pending()[1].args[1] == "-l" and pending()[1].args[2] == "JavaScript")
check("nothing switches before it answers", autos() == 0)
ready(TAB, "media-hdr", "auto", 4, SAFARI); wait()
check("nothing switches before Safari answers, whatever mode is on", autos() == 0)
reply({ true, "sdr" }); wait()
check("then its answer decides", autos() == 1 and last_args() == "--auto 4 media-sdr")
ready(TAB, "media-hdr", "auto", 4, SAFARI); wait(); reply({ false, "boom" }); wait()
check("a first answer that fails decides too: no video", last_args() == "--auto 4 work")
tab({ true, "hdr" })
check("an HDR video switches to media-hdr", last_args() == "--auto 4 media-hdr")
check("the page script is run in Safari's front tab", rec.osa_src ~= nil
  and rec.osa_src:find('Application("Safari")', 1, true) ~= nil and rec.osa_src:find("currentTab", 1, true) ~= nil)
check("the page script's backslashes survive the wrapper", rec.osa_src ~= nil and rec.osa_src:find("youtube\\\\.com", 1, true) ~= nil)
tab({ true, "sdr" })
check("an SDR video switches to media-sdr", last_args() == "--auto 4 media-sdr")
tab({ true, "none" })
check("a full-screen page without video stays in work", autos() == 0)
ask({ true, "unknown" }); wait()
check("then a video whose formats aren't loaded yet is SDR", last_args() == "--auto 4 media-sdr")
tab({ true, "hdr" }, PAGE)
check("Safari in a window isn't asked", asked() == 0 and not rec.every)

tab({ true, "hdr" }); settle(0, "media-hdr", "auto", 5)
check("Safari is asked every 2 s", rec.every ~= nil and rec.every.sec == 2)
ask({ true, "hdr" })
check("the same answer: no check is due", not armed())
ask({ true, "unknown" })
check("unknown keeps hdr", not armed())
ask({ false, "boom" })
check("a failed call keeps hdr", not armed())
look(); look()
check("one call at a time", #pending() == 1)
wait(5)
check("a Safari that doesn't answer is given up after 5 s", #pending() == 0 and not armed())
ask({ true, "sdr" }); wait()
check("then the next call counts: the next video in SDR switches", last_args() == "--auto 5 media-sdr")
settle(0, "media-sdr", "auto", 6)
ask({ true, "none" }); wait()
check("leaving the video goes back to work", last_args() == "--auto 6 work")

tab({ true, "hdr" }); settle(0, "media-hdr", "auto", 5)
look(); go(PAGE); wait(); settle(0, "work", "auto", 6)
check("Safari in a window stops the asking", not rec.every)
n = autos(); reply({ true, "hdr" })
check("an answer from a session that ended doesn't count", not armed() and autos() == n)
rec.osa = { true, "unknown" }; go(TAB); wait(); reply(); wait()
check("a new session forgets the last answer", last_args() == "--auto 6 media-sdr")

tab({ true, "hdr" }); settle(0, "media-hdr", "auto", 5)
look(); rec.front = app("x", { bundle = "com.apple.loginwindow" }); rec.watch.space(); wait()
n = autos(); reply({ true, "hdr" })
check("the lock screen ends the session: a late answer doesn't count", not armed() and autos() == n)
rec.osa = { true, "unknown" }; go(TAB); wait(); reply(); wait()
check("and the session after it starts afresh", last_args() == "--auto 5 media-sdr")
tab({ true, "hdr" }); settle(0, "media-hdr", "auto", 5)
look(); go(app("Mail", { on = MAC })); wait()
n = autos(); reply({ true, "hdr" })
check("an app on another screen ends the session: a late answer doesn't count", not armed() and autos() == n)
rec.osa = { true, "unknown" }; go(TAB); wait(); reply(); wait()
check("and the session after it starts afresh too", last_args() == "--auto 5 media-sdr")

tab({ true, "hdr" }); look(); wait(5)
check("a call given up says so", alerted("didn't answer") and #pending() == 0)
tab(JS_OFF)
check("a failure with no earlier answer counts as no video", autos() == 0)
check("the alert names the Safari setting", alerted("Allow JavaScript from Apple Events"))
ask(); ask()
check("one alert per load", #rec.alerts == 1)
tab(NO_AUTOMATION)
check("a missing Automation permission is named", alerted("Automation"))
tab({ false, "something odd" })
check("another error shows its text", alerted("something odd"))

log(film("pq"))
M = ready(TAB, "work", "auto", 4, SAFARI); M.plex_log = LOG; rec.osa = { true, "sdr" }; wait(); reply(); wait()
check("Plex's log doesn't count for Safari", last_args() == "--auto 4 media-sdr")
os.remove(LOG)

print("automatic: picked by hand")
ready(WEB, "hdr", "auto", 4); wait(); settle(0, "hdr", "hand", 5)
local n = autos()
go(LR); wait(); go(WEB); wait()
check("a mode picked by hand stays", autos() == n)
state("work", "hand", 6); go(LR); wait()
check("picking the fallback by hand resumes", autos() == n + 1 and last_args() == "--auto 6 photo")

ready(WEB, "hdr", "hand", 7); wait()
check("loading resumes", autos() == 1 and last_args() == "--auto 7 work")

ready(WEB, "work", "auto", 4); wait(); state("hdr", "hand", 7); go(MAIL); wait()
check("paused before the wake", autos() == 0)
rec.watch.wake("sleep")
check("going to sleep is no reason to check", not armed())
rec.watch.wake("wake"); wait()
check("waking resumes, with the same app in front", autos() == 1 and last_args() == "--auto 7 work")
settle(0, "work", "auto", 8); state("hdr", "hand", 9); go(LR); wait()
check("a new pick after a wake pauses again", autos() == 1)

at_work(); state("gone", "hand", 7); go(LR); wait()
check("a mode that isn't in the config doesn't pause", autos() == 1)

at_work(); go(LR); press("W")
check("a hotkey cancels a check that was due", not armed())
settle(0, "work", "hand", 5)
rec.watch.space(); wait()
check("work picked in Lightroom stays while nothing in front changes", autos() == 0)
go(WEB); wait(); go(LR); wait()
check("and ends when Lightroom comes back to the front", autos() == 1 and last_args() == "--auto 5 photo")

print("automatic: screens")
at_work(); go(LR); wait(); settle(0, "photo", "auto", 5)
n = autos(); go(app("Messages", { on = MAC })); wait()
check("a window on another screen changes nothing", autos() == n)
state("work", "hand", 6); go(LR); wait()
check("and the app on the G9 is still the last one seen", autos() == n)
at_work(); rec.main = MAC; go(app("Lightroom", { nowin = true })); wait()
check("no window: the screen with the keyboard counts", autos() == 0)
at_work(); rec.screens = { screen("Other"), MAC }; go(app("Lightroom", { on = MAC })); wait()
check("no screen with the G9's name: every screen counts", autos() == 1)
ready(app("Messages", { on = MAC }), "hdr", "hand", 7); wait()
check("loading with another screen in front does nothing yet", autos() == 0)
go(WEB); wait()
check("and resumes at the first app on the G9", autos() == 1)
ready(WEB, "work", "auto", 4); wait(); state("hdr", "hand", 7)
rec.front = app("Messages", { on = MAC }); rec.watch.wake("wake"); wait()
go(WEB); wait()
check("waking too, even if that app was in front before", autos() == 1)

at_work(); rec.front = LR; rec.screens = { MAC }; rec.watch.screen()
check("the G9 going away is no reason to check", not armed())
rec.screens = { G9, MAC }; rec.watch.screen(); wait()
check("the G9 coming back is", autos() == 1)
rec.screens = { MAC }; rec.watch.screen(); rec.screens = { G9, MAC }; rec.watch.screen()
check("not during a switch, which can cause it", not armed())
at_work(); rec.watch.screen()
check("a screen change with the G9 there all along is none", not armed())

at_work(); go(LR); wait()
rec.screens = { MAC }; rec.watch.screen()
settle(0, "photo", "auto", 5); state("work", "hand", 6)
rec.screens = { G9, MAC }; rec.watch.screen()
check("a G9 that a switch blanked is not new when it comes back", not armed())
rec.screens = { MAC }; rec.watch.screen(); rec.screens = { G9, MAC }; rec.watch.screen()
check("but it is the next time", armed())
ready(LR, "work", "auto", 4); rec.screens = { MAC }; rec.watch.screen(); wait()
rec.screens = { G9, MAC }; rec.watch.screen(); settle(3); wait()
check("the G9 connecting during a switch that found none: checked again", autos() == 2)

at_work(); go(LR); wait(); local early = last(); press("W")
rec.screens = { MAC }; rec.watch.screen(); rec.screens = { G9, MAC }; rec.watch.screen()
early.cb(3, "", ""); settle(0, "work", "hand", 5); wait()
check("blanked by a hotkey while an automatic switch gave up: the pick stays", autos() == 1)
ready(LR, "photo", "auto", 4); wait(); rec.screens = { MAC }; rec.watch.screen(); press("W")
rec.screens = { G9, MAC }; rec.watch.screen(); settle(0, "work", "hand", 5); wait()
check("the G9 connecting during a hotkey's switch: the pick stays", autos() == 0)

print("automatic: lock screen")
for _, id in ipairs({ "com.apple.loginwindow", "com.apple.ScreenSaver.Engine" }) do
  ready(LR, "photo", "auto", 4); wait(); state("work", "hand", 5)
  go(app("x", { bundle = id })); wait(); go(LR); wait()
  check(id .. " is not an app to switch for", autos() == 0)
end

print("automatic: a switch from a terminal")
ready(WEB, "hdr", "auto", 4); wait(); settle(0, "hdr", "hand", 5); n = autos()
rec.lock = true; go(LR); wait()
check("no check while it runs, but another one is due", autos() == n and armed())
rec.lock = false; state("work", "hand", 6); wait()
check("then the app in front counts", autos() == n + 1 and last_args() == "--auto 6 photo")
at_work(); rec.lock = true; go(LR)
for _ = 1, 20 do wait() end
check("a lock that stays is left to the script, which can clear it", autos() == 1 and not armed())

print("automatic: during a switch")
at_work(); go(LR); wait()
go(WEB); wait(); go(MAIL); wait()
check("no second switch while one runs", autos() == 1)
settle(0, "photo", "auto", 5)
check("a check follows when it ends", armed())
wait()
check("it reads the state again", autos() == 2 and last_args() == "--auto 5 work")
at_work(); go(LR); wait(); local running = last(); press("H")
check("a hotkey starts at once during a switch", last_args() == "hdr")
local hotkey = last()
go(WEB); running.cb(0, "", ""); wait()
check("no check until the last switch ends", autos() == 1 and not armed())
state("hdr", "hand", 6); hotkey.cb(0, "hdr: HDR on.", "")
check("the hotkey's result is shown", alerted("hdr: HDR on."))
wait()
check("the check after it respects the pick", autos() == 1)

print("automatic: results")
at_work(); go(LR); wait(); settle(0, "photo", "auto", 5)
check("a switch that works shows nothing", #rec.alerts == 0)
go(WEB); wait(); settle(3)
check("exit 3 shows nothing", #rec.alerts == 0)
at_work(); go(LR); wait(); last().cb(1, "photo: brightness 24.", "boom")
check("a failure shows the error", #rec.alerts == 1 and alerted("boom"))
rec.watch.win(); wait()
check("it is not tried again while nothing in front changes", autos() == 1)
go(WEB); wait(); go(LR); wait(); settle(1)
check("it is tried again later, without a second alert", autos() == 2 and #rec.alerts == 1)
go(WEB); wait(); go(LR); wait(); settle(0, "photo", "auto", 5)
go(WEB); wait(); settle(1)
check("a failure after a success is shown again", #rec.alerts == 2)

at_work(); go(LR); wait(); local hung = last()
wait(60)
check("a switch that hangs is stopped after 60 s", hung.terminated and #rec.alerts == 1)
go(MAIL); wait(); go(LR); wait()
check("and the next one can start", autos() == 2)
hung.cb(15, "", "late")
check("its late answer is ignored", #rec.alerts == 1)
go(FILM); wait()
check("and doesn't end the running one", autos() == 2)

-- Menu bar item ------------------------------------------------------------

-- looks(): how many times `g9-mode check` was started; look(): run the ones due.
local function looks()
  local n = 0
  for _, t in ipairs(rec.tasks) do if t.args[1] == "check" then n = n + 1 end end
  return n
end
local function look() wait(3); wait(10) end
-- found(code, out, err): end the running `g9-mode check`.
local function found(code, out, err)
  for i = #rec.tasks, 1, -1 do
    if rec.tasks[i].args[1] == "check" then return rec.tasks[i].cb(code, out or "", err or "") end
  end
end
-- menu(): the menu as text, one line per item; click(text): press an item.
local function menu()
  local lines = {}
  for _, i in ipairs(rec.menu.items()) do
    table.insert(lines, (i.checked and "* " or "") .. i.title .. ((i.disabled or i.title == "-") and "" or " >"))
  end
  return table.concat(lines, "\n")
end
local function click(text)
  for _, i in ipairs(rec.menu.items()) do if i.title:find(text, 1, true) and not i.disabled then i.fn(); return true end end
  return false
end
local DRIFT = "Brightness is 40, should be 24\nHDR is on, should be off\n"
-- on(mode, by): the module loaded with that mode on, and its first look done.
local function on(mode, by)
  local m = ready(mode == "photo" and LR or WEB, mode, by or "auto", 4); wait(); look(); found(0, mode .. ": everything matches.\n")
  return m
end

print("menu bar: title")
ready(WEB, "work", "auto", 4)
check("the mode that is on", rec.menu.title == "work")
ready(WEB)
check("no mode yet", rec.menu.title == "G9")
on("photo"); check("no warning when everything matches", rec.menu.title == "photo")
rec.watch.wake("wake"); look(); found(4, DRIFT)
check("a warning when something differs", rec.menu.title == "photo ⚠")
state("hdr", "hand", 5); rec.watch.state()
check("a switch in a terminal shows at once, without the old warning", rec.menu.title == "hdr")
check("the state folder is watched", rec.watched:match("/g9%-mode$"))
rec = nil; fresh(true); rec.no_menu = true; files = {}
check("no room for a menu bar item: hotkeys still work", pcall(rec.tasks[1].cb, 0, LIST, "") and #rec.binds == 3)

print("menu bar: menu")
on("photo")
check("the modes, with the current one marked", menu() ==
  "* photo   ⌃⌥⌘P >\nhdr   ⌃⌥⌘H >\nwork   ⌃⌥⌘W >\n-\nAutomatic switching: on")
rec.watch.wake("wake"); look(); found(4, DRIFT)
check("what differs comes first", menu():find(
  "Brightness is 40, should be 24\nHDR is on, should be off\nPut photo back >\n-\n* photo", 1, true) == 1)
check("picking a mode runs it", click("hdr") and last_args() == "hdr")
on("photo"); rec.watch.wake("wake"); look(); found(4, DRIFT); wait(); go(WEB)
check("putting it back isn't a new pick", click("Put photo back") and last_args() == "restore")
last().cb(0, "photo: brightness 24.", "")
check("its result is shown", alerted("photo: brightness 24."))
look(); found(0, "photo: everything matches.")
check("and checked", rec.menu.title == "photo")
wait()
check("a check that was due still happens", last_args() == "--auto 4 work")

ready(WEB, "hdr", "auto", 4); wait(); settle(0, "hdr", "hand", 5); rec.watch.state()
check("paused by a pick", menu():find("Automatic switching: paused by your pick\nResume automatic switching >", 1, true))
click("Resume"); wait()
check("resuming follows the app in front", last_args() == "--auto 5 work")
ready(LR, "work", "auto", 4, "photo\tctrl+alt+cmd+P\tx\t\nwork\t\tx\t\n")
check("without rules, nothing about automatic switching; a mode without a hotkey is there",
  menu() == "photo   ⌃⌥⌘P >\n* work >")

print("menu bar: when it looks")
ready(WEB, "work", "auto", 4); wait(3)
check("after loading", looks() == 1)
on("work"); go(LR); wait(); settle(0, "photo", "auto", 5); wait(3)
check("after an automatic switch", looks() == 2)
on("work"); press("H"); settle(0, "hdr", "hand", 5); wait(3)
check("after a hotkey", looks() == 2)
on("work"); rec.watch.state(); wait(3)
check("not when only the lock changed", looks() == 1)
state("hdr", "hand", 5); rec.watch.state(); wait(3)
check("after a switch in a terminal", looks() == 2)
on("work"); rec.watch.wake("wake"); wait(3)
check("waking gives the monitor more time", looks() == 1)
wait(10); check("and then it looks", looks() == 2)
on("work"); rec.watch.screen(); wait(10)
check("after a screen was connected or went away", looks() == 2)
on("work"); menu(); check("opening the menu looks", looks() == 2)
menu(); check("one look at a time", looks() == 2)
on("work"); go(LR); wait(); menu()
check("not during a switch", looks() == 1)

print("menu bar: results")
on("photo"); menu(); state("hdr", "hand", 5); found(4, DRIFT); 
check("a result for the mode before is dropped", not (rec.menu.title or ""):find("⚠"))
wait(3); check("and looked at again", looks() == 3)
on("photo"); menu(); found(1, "", "g9-mode: could not read the monitor's brightness\n")
check("a failed look is no warning", rec.menu.title == "photo")
check("but the menu says so", menu():find("Couldn't check: could not read the monitor's brightness\n", 1, true) == 1)
on("photo"); menu(); found(3, "The G9 isn't connected.\n")
check("no G9: no mode in the title", rec.menu.title == "G9")
check("no G9: the menu says so", menu():find("The G9 isn't connected.\n-\n", 1, true) == 1)
menu(); found(0, "photo: everything matches.")
check("and the mode comes back with it", rec.menu.title == "photo")
on("photo"); menu(); found(4, DRIFT); menu(); found(3, "")
check("a look during a switch changes nothing", rec.menu.title == "photo ⚠")
on("photo"); menu(); local slow = last(); wait(90)
check("a look that hangs is given up", slow.terminated)
slow.cb(4, DRIFT, "")
check("its late answer is ignored", rec.menu.title == "photo")
menu(); check("and the next one can start", looks() == 3)
check("looks never show an alert", #rec.alerts == 0)

print(string.format("\n%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
