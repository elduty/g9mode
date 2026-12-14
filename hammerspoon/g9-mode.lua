-- Hotkeys for the Neo G9 display modes. Each runs ~/.local/bin/g9-mode and
-- shows its one-line result, which includes the monitor steps to do by hand.
--   ctrl+alt+cmd+P  Photo   (HDR off, G9-Photo.icc)
--   ctrl+alt+cmd+W  Work    (HDR off, G9-Work.icc or G9-Photo.icc)
--   ctrl+alt+cmd+G  Play    (HDR on, games and films)
local script = os.getenv("HOME") .. "/.local/bin/g9-mode"
local mods = { "ctrl", "alt", "cmd" }

local function run(mode)
  local task = hs.task.new(script, function(code, out, err)
    -- Strip both streams first, then use whichever has text.
    local o = (out or ""):gsub("%s+$", "")
    local e = (err or ""):gsub("%s+$", "")
    local msg = (o ~= "" and o) or (e ~= "" and e) or ("g9-mode " .. mode .. " exited " .. code)
    hs.alert.show(msg, code == 0 and 3 or 8)
  end, { mode })
  if not task or not task:start() then
    hs.alert.show("g9-mode: could not start " .. script, 8)
  end
end

hs.hotkey.bind(mods, "P", function() run("photo") end)
hs.hotkey.bind(mods, "W", function() run("work") end)
hs.hotkey.bind(mods, "G", function() run("play") end)
