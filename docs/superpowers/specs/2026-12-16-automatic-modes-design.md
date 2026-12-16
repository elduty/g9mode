# Automatic modes: design

Status: draft, waiting for approval. Ticket: G9MODE-16. Amends `2026-12-14-custom-modes-design.md`.

## Why

A mode changes only when someone presses its hotkey or runs `g9-mode <mode>`. That is easy to forget, so photos get edited in the work mode and the desktop stays in the photo mode afterwards. The front app usually says which mode is right, and Hammerspoon, which already binds the hotkeys, can see it.

## Goals

- The mode follows the front app, by rules in the g9mode config.
- A mode picked by hand is never overridden.
- A brightness lowered by hand in the everyday mode survives a trip to another mode.
- A config without rules switches exactly as it does today.

Not goals: detecting HDR films (G9MODE-20), a menu bar item (G9MODE-17), switching by time of day, and reapplying a mode's settings after sleep.

## Behaviour

With the maintainer's rules:

| In front | Mode |
| --- | --- |
| Lightroom | `photo` |
| Plex, full screen | `photo` (G9MODE-20 changes this to `hdr` for HDR films) |
| Plex in a window, or any other app | `work` |
| A mode picked by hand, other than `work` | that mode, until automatic switching resumes |

- **Delay.** A switch happens once the front app and its full-screen state have been unchanged for 2 seconds. Passing through an app does nothing.
- **No needless switches.** If the rules give the mode that is already on, nothing is sent to the monitor.
- **Picking by hand pauses automatic switching.** A hotkey and `g9-mode <mode>` in a terminal both count.
- **It resumes** when:
  - the fallback mode (`work` above) is picked by hand;
  - the Mac wakes from sleep;
  - Hammerspoon loads, which covers a restart.
- **Picking `work` by hand** applies it at once and leaves it on until the next app or full-screen change, even if Lightroom is in front.
- **Brightness.** Leaving the fallback mode remembers the monitor's brightness at that moment. An automatic return restores it. Picking the fallback mode by hand uses the config's value and forgets the remembered one.
- **Other screens.** Focusing a window on another screen changes nothing, so chatting on the MacBook's screen doesn't end a film on the G9.
- **No G9 connected:** nothing happens and nothing is reported. The rules are checked again when it connects.
- **Messages.** An automatic switch that works is silent. A failure shows an alert once, then stays quiet until a switch has worked again. Hotkeys show their result as today.

## Configuration

One new key, `apps`:

```ini
[photo]
key = P
apps = Adobe Lightroom Classic, Plex (full screen)

[work]
key = W
apps = everything else
```

- The value is a comma-separated list of app names as the menu bar shows them, or bundle IDs. Names are compared exactly, ignoring case.
- `(full screen)` after a name limits that rule to when the app's front window is full screen. A full-screen rule beats a plain rule for the same app.
- `everything else` marks the fallback mode and stands alone in its list.
- The config is rejected, naming the line, for an empty item, the same rule twice (in one mode or two), an unknown word in brackets, `everything else` mixed with app names, or more than one fallback.
- It is also rejected if any mode has `apps` and none is the fallback, because nothing would then end a mode or resume switching.

## How it works

Hammerspoon decides when and which mode; `g9-mode` applies it and records it.

### `g9-mode`

- `g9-mode list` gains a fourth tab-separated field: the mode's rules, normalised, or empty.
- `g9-mode --auto <change> <mode>` applies a mode for Hammerspoon. `<change>` is the number in the state file that Hammerspoon based its decision on, or 0 if there was none. It differs from `g9-mode <mode>` in what it records and in restoring the remembered brightness. It also exits 3, changing nothing and printing nothing, when the G9 isn't connected, another switch is running, or the state file's number is no longer `<change>`.
- After applying a mode, both forms write `${XDG_STATE_HOME:-~/.local/state}/g9-mode/state`:

  ```
  mode = hdr
  by = hand
  change = 41
  brightness = 22
  ```

  - `by` is `hand` or `auto`. `change` goes up by one every time a mode is applied.
  - `brightness` is the fallback mode's remembered value. It is read before leaving that mode, kept while in others, and left out if it was never read or the read failed.
- The file is written to a temporary name and renamed, so a reader never sees half of it. If it can't be written, the mode still counts as applied and a warning is printed.
- **One switch at a time, whoever starts it.** A lock next to the state file is held from before the file is read until after it is written. `g9-mode <mode>` waits for the lock; `--auto` doesn't wait. So a mode picked in a terminal during an automatic switch is applied after it and wins, and an automatic switch never overrides a pick made after Hammerspoon's decision. A lock left by a process that is no longer running is removed.
- The file is parsed, never sourced. A missing or damaged file means that the mode is unknown and not picked by hand.
- G9MODE-17 reads the current mode from the same file.

### `hammerspoon/g9-mode.lua`

- It starts watching only if some mode has rules.
- It checks the rules when the front app changes, the Space changes (entering or leaving full screen does this), the front window enters or leaves full screen, the G9 connects, the Mac wakes, and the module loads. Each event restarts the 2-second timer.
- When the timer fires, it finds the mode for the front app, reads the state file, and runs `g9-mode --auto <change> <mode>` unless:
  - automatic switching is paused: `by = hand` and the mode isn't the fallback;
  - the mode is already on;
  - the front window is on another screen.
- **Resuming after wake or load.** It remembers the state file's `change` number at that moment and ignores a pause with that number. A later pick by hand has a new number, so it pauses again. Nothing is written to the file.
- Events during a switch lead to one more check when it ends, which reads the state file again. Exit 3 isn't a failure and shows nothing. Hotkeys work as today; one pressed during an automatic switch runs when that switch ends.
- A screen change caused by the switch itself does not trigger a check. Only the G9 appearing does.
- A window counts as full screen if macOS says so or if it fills the whole screen, because some players don't use macOS full screen.
- The G9's screen is the one whose name matches the `display` file. If no screen has that name, windows on every screen count.

## Approaches

- **Rules in the g9mode config, watching in Hammerspoon: chosen.** The rules sit next to the modes they name, mistakes are reported with a line number, and other G9 owners get them too. It costs changes in both the script and the module.
- **Rules in a separate Hammerspoon script.** Less to build, but the modes and their rules would live in two files in two languages, and every user would write their own.
- **A background app of our own.** It wouldn't need Hammerspoon for switching, but it adds something to install, start at login and keep running, for what Hammerspoon already does.

For the pause, a record in a file was chosen over a variable in Hammerspoon, so that a mode picked in a terminal counts too and G9MODE-17 can read it.

## Tests

- `tests/g9-mode.sh`:
  - every `apps` form and every error above;
  - the fourth `list` field;
  - the state file after hand and automatic switches, when it is missing or damaged, and when it can't be written;
  - brightness remembered, restored, forgotten, and unreadable;
  - exit 3 without a G9, while another switch holds the lock, and when `change` has moved on;
  - a pick by hand waiting for a running switch, and a lock left by a dead process;
  - a config without `apps` sends the same commands to BetterDisplay as before.
- `tests/g9-mode-lua.test.lua`, with stubbed watchers and timers:
  - app and full-screen rules and which one wins;
  - the delay restarting;
  - pause, and each way of resuming;
  - a pick by hand after a resume pausing again;
  - another screen, and no G9;
  - events during a switch;
  - one alert for repeated failures;
  - no watchers without rules.

## To check on the Mac

These can't be tested with stubs, and the first three come before the build:

1. The names macOS gives Lightroom and Plex.
2. Whether Plex uses macOS full screen.
3. Whether a brightness changed with the keyboard, and one changed in the monitor's own menu, both show in `g9-mode status`.
4. Whether changing the mode during a full-screen film flickers or leaves full screen.
5. Whether switching between `photo` and `work`, which both have HDR off, blanks the screen.

## Documentation

README: the `apps` key, the pause and how it ends, the brightness rule, and the state file. The `g9-mode` header comment covers `--auto` and the state file.
