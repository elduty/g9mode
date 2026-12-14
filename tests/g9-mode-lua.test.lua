-- Tests for hammerspoon/g9-mode.lua: parsing `g9-mode list` and binding one
-- hotkey per mode. Hammerspoon's `hs` is stubbed; every call is recorded.
-- Usage: lua5.4 tests/g9-mode-lua.test.lua   (from the repo root)

local pass, fail = 0, 0
local function check(name, cond)
  if cond then pass = pass + 1; print("  PASS: " .. name)
  else fail = fail + 1; print("  FAIL: " .. name) end
end

local rec
local function fresh(script_exists)
  rec = { binds = {}, alerts = {}, tasks = {}, timers = {} }
  hs = {
    fs = { attributes = function(path) if script_exists then return { mode = "file" } end return nil end },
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
    },
    hotkey = { bind = function(mods, key, fn) table.insert(rec.binds, { mods = mods, key = key, fn = fn }) end },
    alert = { show = function(msg, secs) table.insert(rec.alerts, msg) end },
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

print(string.format("\n%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
