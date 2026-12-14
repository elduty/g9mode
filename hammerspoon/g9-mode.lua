-- Hotkeys for the Neo G9 display modes. At load, runs `~/.local/bin/g9-mode
-- list` and binds ctrl+alt+cmd+<key> for every mode in the config that has a
-- key. Pressing one runs `g9-mode <mode>` and shows its one-line result.
-- Edited the config? Reload the Hammerspoon config to pick it up.
local M = {}

M.script = (os.getenv("HOME") or "") .. "/.local/bin/g9-mode"
M.mods = { "ctrl", "alt", "cmd" }
M.timeout = 5

-- parse(output): `g9-mode list` lines (name<TAB>key<TAB>summary) to an array
-- of {name=, key=}; nil and an error for a line that doesn't parse.
function M.parse(output)
  local modes = {}
  for line in (output or ""):gmatch("[^\n]+") do
    local name, key = line:match("^([%w_-]+)\t([%w]?)\t")
    if not name then return nil, "unexpected line from g9-mode list: " .. line end
    table.insert(modes, { name = name, key = key })
  end
  return modes
end

-- run(mode): apply a mode and show its result.
function M.run(mode)
  local task = hs.task.new(M.script, function(code, out, err)
    -- Strip both streams first, then use whichever has text.
    local o = (out or ""):gsub("%s+$", "")
    local e = (err or ""):gsub("%s+$", "")
    local msg = (o ~= "" and o) or (e ~= "" and e) or ("g9-mode " .. mode .. " exited " .. code)
    hs.alert.show(msg, code == 0 and 3 or 8)
  end, { mode })
  if not task or not task:start() then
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
        hs.hotkey.bind(M.mods, m.key, function() M.run(name) end)
      end
    end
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
