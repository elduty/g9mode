# Custom modes: design

Status: approved in chat on 2026-12-14. Ticket: G9MODE-4.

## Why

`g9-mode` hard-codes three modes: photo, work and play. Their behaviour lives in the script, and only the RGB and brightness values come from the config, through fixed keys (`photo_rgb`, `work_brightness`, and so on). Other G9 owners will want different modes: another profile, a reading mode, no HDR mode at all, more than three. Each user should be able to define their own modes, with their own names, hotkeys and settings. The current three become ordinary user-defined modes. They ship as the README example, and the maintainer's values move to his dotfiles.

## Goals

- Any number of modes, each one a named section in the config file.
- Every setting in a mode is optional. A setting that is left out is not touched.
- Hotkeys come from the config, so the Hammerspoon module has no hard-coded modes.
- One parser reads the config, the bash script's. Hammerspoon asks the script; it does not parse the file itself.
- The whole config is validated before anything is sent to the monitor or to macOS.

## Non-goals

- Monitor picture mode or other OSD settings with no DDC code.
- More than one display, and per-Mac modes.
- A GUI, and a mode editor.
- Keeping the old config keys working. Nobody else uses the repo yet, and the maintainer's dotfiles are migrated in the same change.

## Anti-goals

These would make it a failure even if it works:

- Sourcing the config file as shell, or evaluating anything in it.
- Applying half a mode because of an error that config validation could have caught.
- Silently ignoring a misspelt key or section.

## Approaches

1. **One INI-style section per mode** (chosen). `[name]` followed by `key = value` lines. It reads naturally, makes grouping a mode's settings obvious, and is easy to parse in bash without sourcing.
2. **One line per mode,** for example `photo: key=P hdr=off rgb=43,46,50 …`. It is compact, but long lines get hard to read and comment, and values with spaces need quoting rules.
3. **One file per mode** in `~/.config/g9-mode/modes/`. It is easy to add or remove a mode, but the setup is spread over many files, and hotkey clashes are harder to see.

For hotkeys, Hammerspoon could parse the config itself. That would mean a second parser in Lua with its own validation, and the two would drift. Instead, `g9-mode list` prints the modes and their keys, and the Lua module binds what it gets (chosen).

## The config

`${XDG_CONFIG_HOME:-$HOME/.config}/g9-mode/config`:

```ini
# Modes for g9-mode. Each [section] is a mode: `g9-mode photo`.
[photo]
key = P
hdr = off
refresh = 120
profile = G9-Photo.icc
rgb = 43 46 50
brightness = 24
local_dimming = off

[work]
key = W
hdr = off
refresh = 120
profile = G9-Work.icc
rgb = 42 46 50
brightness = 35
local_dimming = off

[play]
key = G
hdr = on
refresh = 120
local_dimming = high
```

The `display` file (the monitor's BetterDisplay name) is unchanged.

### Syntax

- Blank lines are ignored, and so are lines whose first non-blank character is `#`. A comment after a value is not allowed, as today.
- `[name]` starts a mode. A name is `[a-z0-9][a-z0-9_-]*` and must be unique. The names `status`, `list`, `help` and anything starting with `-` are reserved.
- `key = value` lines belong to the current mode. Spaces around `=` and at the ends of a line are trimmed, and CRLF is accepted. A key before any section is an error.
- A value with a control character in it (a tab, for example) is an error. That keeps `g9-mode list` output, which is tab-separated, unambiguous.

### Keys, all optional

| Key | Values | Effect |
|---|---|---|
| `key` | one character, `A`–`Z` or `0`–`9` (stored upper case) | the hotkey, pressed with ctrl+alt+cmd. Two modes may not share a key. Without it, the mode is command-line only |
| `hdr` | `on` / `off` | macOS HDR for the display |
| `refresh` | an integer, 24–240 | refresh rate in Hz |
| `profile` | a bare file name (no `/`, not `.` or `..`), looked up in `~/Library/ColorSync/Profiles`, or an absolute path starting with `/` | the ICC profile, assigned with protectSDRProfile. Not allowed with `hdr = on`, because macOS ignores ICC profiles in HDR |
| `rgb` | three integers, 0–100 | monitor RGB gains (VCP 0x16/0x18/0x1A) |
| `brightness` | an integer, 0–100 | monitor brightness (VCP 0x10) |
| `local_dimming` | `off` / `auto` / `low` / `high` | VCP 0xE7 = 0/1/2/3. Needs the firmware patch in `firmware/`; on stock firmware the write fails and the mode says to set it in the OSD |

Any other key is an error that names the line, the mode and the known keys.

### Validation

The whole file is parsed and checked before anything is done, for every command that uses modes (`<name>`, `list`, `help`):

- syntax;
- the value ranges in the table;
- duplicate mode names and duplicate hotkeys;
- `profile` together with `hdr = on`.

When the command applies a mode, the profile file must also exist; that check applies only to the mode being run. An error exits 1 before any CLI call, naming the line and the problem.

`status` does not read the config, only the `display` file, so a broken config never blocks it. Applying a mode or `list` without a config file says that no modes are defined and points to the README.

## Commands

- `g9-mode <name>` applies a mode, in this order:
  1. HDR and refresh together in one BetterDisplay call, whichever of them are set.
  2. If HDR changed, the existing settle pause (`G9_SETTLE`, default 2 s), because macOS reselects the profile when HDR changes.
  3. The profile, if set.
  4. The DDC writes, in this order: RGB, brightness, local dimming.

  A failed HDR, refresh or profile step stops the mode with an error, as today. DDC writes are all attempted. Any that fail are listed in one "set … by hand (DDC failed)" message, and the mode still exits 0, as today. The one-line result names the mode and what it set, for example `photo: HDR off, 120Hz, G9-Photo.icc, RGB 43/46/50, brightness 24, Local Dimming Off.`
- `g9-mode list` prints one line per mode, in file order: `<name>\t<key or empty>\t<one-line summary>`. Hammerspoon uses the first two fields.
- `g9-mode status` is unchanged: HDR, refresh, profile, and brightness and RGB when DDC answers.
- `g9-mode` with no argument, or `help`, prints usage and the defined modes.

## Hammerspoon

`hammerspoon/g9-mode.lua` runs `~/.local/bin/g9-mode list` once when it loads (Hammerspoon start or a config reload), as an `hs.task`. When it answers, the module binds ctrl+alt+cmd+key for each mode that has a key. A timer kills the task if it hasn't answered in 5 seconds. An alert explains each failure, and no keys are bound: the script missing or not executable, a non-zero exit (with its error output), the timeout, and output lines that don't parse. To pick up an edited config, reload Hammerspoon. The pop-up behaviour after a key press is unchanged.

## Migration

- The README replaces the old key list with the section format and the three example modes above.
- The maintainer's dotfiles `.config/g9-mode/config` is rewritten to the new format in a dotfiles PR after this merges. Dotfiles pins g9mode to a commit, so the same PR moves the submodule pointer forward. A Mac therefore gets the new script and the new config in the same pull. There is no window where the old config meets the new parser.

## Tests

The current photo, work and play tests are ported to a fixture config holding the three example modes, so the CLI calls they expect stay the same. New tests cover:

- a mode with only some keys, which sends only those calls;
- a fourth custom mode;
- `list` output;
- every validation error: an unknown key, a bad value, a duplicate name or key, a reserved name, a key outside a section, a profile together with `hdr = on`, a control character in a value, and a relative profile with `/` or `..`;
- `status` working with a broken config;
- a missing profile file;
- comments and CRLF.

The Lua module's binding logic gets a test with a stubbed `hs` and `list` output, run in the `nickblah/lua` container. It covers the bindings, a non-zero exit, the timeout and unparseable lines. Mutation-check the new parser and the binding loop.

## Left to the builder

- The exact wording of messages and of the usage text.
- How the bash parser stores modes; bash 3.2 has no associative arrays, so parallel arrays or name-prefixed variables.
- Whether `list` adds the summary column (recommended, for `help`).
