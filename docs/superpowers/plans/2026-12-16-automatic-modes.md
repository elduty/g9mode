# Automatic modes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The display mode follows the front app, by `apps` rules in the g9mode config, and never overrides a mode picked by hand.

**Architecture:** `bin/g9-mode` parses the rules, applies modes one at a time under a lock, and records each switch in a state file. `hammerspoon/g9-mode.lua` watches the front app, picks the mode, and runs `g9-mode --auto <change> <mode>`. `<change>` is a counter from the state file, so a decision made on old state changes nothing.

**Tech Stack:** bash (macOS bash 3.2: no associative arrays, no `${var,,}`), Lua 5.4 in Hammerspoon, shellcheck.

**Spec:** `docs/superpowers/specs/2026-12-16-automatic-modes-design.md`

## Global Constraints

- The config and the state file are parsed line by line, **never sourced or evaluated**. The whole config is validated before any `betterdisplaycli` call.
- A config without `apps` sends exactly the same `betterdisplaycli` commands as today, and Hammerspoon starts no watchers for it. Every existing `expect_log` case passes unchanged.
- State file: `${XDG_STATE_HOME:-~/.local/state}/g9-mode/state`, lines `mode = `, `by = hand|auto`, `change = `, and optionally `brightness = `.
- A missing or damaged state file means: mode unknown, not picked by hand, `change` 0.
- Exit codes of `--auto`: 0 applied; 3 nothing changed and nothing printed; anything else is a failure.
- Delay before an automatic switch: 2 seconds.
- Case is ignored for ASCII letters only (`LC_ALL=C tr 'A-Z' 'a-z'` in bash, `string.lower` in Lua), so both sides agree.
- `shellcheck -S warning` is clean. The repo is public: no internal names or addresses.
- Commits use this clone's no-reply identity. Messages go through `git commit -F` and start with the task's ticket ID.

## Calls made here that the spec leaves open

- **A failed monitor write during `--auto`** (DDC) exits 1 after the state is written. `g9-mode <mode>` keeps exiting 0. Hammerspoon stays silent on 0, so the spec's "a failure shows an alert once" needs a non-zero exit.
- **"The G9 isn't connected"** means that `get -identifiers` works but lists no display with the configured name. If that command itself fails, BetterDisplay isn't running: that is a failure, exit 1.
- **An unwritable state folder:** `g9-mode <mode>` still applies the mode, without the lock, and warns. `--auto` exits 1 before changing anything, because an unrecorded switch would be repeated at every app change.
- **The lock** is a symbolic link whose target is the holder's process number, because creating one is atomic and macOS has no `flock` command. A holder counts as alive only if `ps` shows a `g9-mode` command under that number, so a number reused after a restart doesn't block switching.
- **Waiting by hand** ends after 30 seconds with an error that names the lock.
- **An app named by a rule's name in one mode and by its bundle ID in another** can't be detected from the config. The mode that comes first in the file wins.

## Review Focus

1. **`work` picked by hand in Lightroom, then a stray Space or window event:** nothing in front changed, so it stays in `work`. Task 3.
2. **The Mac loses power during a switch:** the lock left behind doesn't block later switches, even if its process number is in use again. Task 2.
3. **An app whose name starts with an invisible mark** (macOS reports WhatsApp's with U+200E): the name as typed in the config still matches. Task 3.
4. **A trailing comma in `apps`:** an error naming the line, not a rule that matches nothing. Task 1.
5. **A mode renamed in the config while the state file says it was picked by hand:** the unknown mode doesn't pause switching. Task 3.

## Tickets

One PR per task for tasks 1 to 3, merged in order. Task 4 is done on G9MODE-16.

---

### Task 1: The `apps` key and the fourth `list` field

**Files:**
- Modify: `bin/g9-mode` (`load_modes`, `KNOWN_KEYS`, the `list` command, the header comment)
- Test: `tests/g9-mode.sh`

**Interfaces:**
- `MODE_APPS[]`: the mode's normalised rules joined with `, `, or empty. Each rule is `Name`, `Name (full screen)` or the single value `everything else`. Names keep their case.
- `FALLBACK`: the index of the mode with `everything else`, or empty.
- `app_rules <value>`: prints the normalised list, or prints a reason and returns 1, like `hotkey`.
- `g9-mode list` prints `name<TAB>hotkey<TAB>summary<TAB>rules`; the last field is empty without rules.

- [ ] **Step 1: Write the failing tests** in a new "apps" section after "hotkey combinations". `FB` stands for the lines `"[w]" "apps = everything else"`.

  | Config | Expected |
  |---|---|
  | `[p]` `apps =  Adobe Lightroom Classic ,Plex ( Full Screen )`, FB | exit 0; fourth fields are exactly `Adobe Lightroom Classic, Plex (full screen)` and `everything else` |
  | `apps = Everything Else` | fourth field `everything else` |
  | `apps = com.adobe.LightroomClassicCC1`, FB | fourth field unchanged |
  | `apps = Plex, Plex (full screen)`, FB | accepted: two different rules |
  | a mode without `apps` | the line ends in a tab; update the existing "last line without a newline" case, which compares the whole line |
  | `rejects`: `apps =`, `apps = A,,B`, `apps = A,`, `apps = (full screen)` | `empty app name` |
  | `rejects`: `apps = Plex, plex` in one mode | `twice` and `line 2` |
  | `rejects`: `[a]` `apps = Plex`, `[b]` `apps = PLEX`, FB | `also [a]` and `line 4` |
  | `rejects`: `apps = Plex (window)` | `(window)` and `bundle ID` |
  | `rejects`: `apps = Plex, everything else`; `apps = everything else (full screen)` | `must stand alone` |
  | `rejects`: two modes with `everything else` | `duplicate` and `line 4` |
  | `rejects`: `[a]` `apps = Plex` and no fallback | `apps = everything else` |

- [ ] **Step 2: Run** `bash tests/g9-mode.sh`. Expected: the new cases FAIL with `unknown key 'apps'`.
- [ ] **Step 3: Implement.** Split on commas the way `hotkey` splits on `+` (append one separator, so a trailing one leaves an empty item). A name ending in `)` is split at its last `(`; the word inside, trimmed and lower-cased, must be `full screen`, otherwise the reason says to use the app's bundle ID if the brackets are part of its name. Compare rules lower-cased. The missing-fallback check runs after the last line and names the file, since no single line is wrong.
- [ ] **Step 4: Run** `bash tests/g9-mode.sh && bash tests/g9-mode-setup.sh && lua5.4 tests/g9-mode-lua.test.lua && shellcheck -S warning bin/g9-mode tests/g9-mode.sh`. Expected: 0 failed, no shellcheck output.
- [ ] **Step 5: Commit** `apps: name the apps that switch to a mode`.

---

### Task 2: State file, lock and `--auto`

**Files:**
- Modify: `bin/g9-mode` (argument handling, `apply_mode`, new functions, the header comment)
- Test: `tests/g9-mode.sh`

**Interfaces:**
- Consumes: `FALLBACK`, `MODE_BRIGHT[]`, `mode_index`, `bd`, `displays_tsv`, `level`.
- `read_state`: sets `ST_MODE`, `ST_BY`, `ST_CHANGE`, `ST_BRIGHT`. Valid values: a mode name by the config's pattern, `hand|auto`, 1 to 15 digits, 0 to 100. If any of the first three is missing or invalid, all are empty and `ST_CHANGE` is 0. A bad `brightness` drops only itself. Unknown lines are ignored.
- `write_state <mode> <by> <change> <brightness|"">`: writes a temporary file next to the state file and renames it; returns 1 on failure.
- `take_lock <wait|try>`: returns 0 with the lock held, 1 if another switch holds it, 2 if the folder can't be created or written. `drop_lock` removes the link only if it names this process.
- `apply_mode` sets the global `MON_OK` to 1, or to 0 if a monitor write failed. Its output is unchanged.
- `hw` and `pct` move above their first use.
- Test hooks: `G9_LOCK_WAIT` (seconds, default 30).

**Order for both forms,** after the existing macOS, CLI and display-name checks:

1. Take the lock (`wait` by hand, `try` for `--auto`).
2. `read_state`. `--auto`: exit 3 if `ST_CHANGE` isn't `<change>`.
3. `--auto`: read the identifiers; exit 3 if the display isn't listed, 1 if the command fails.
4. Work out the brightness (below).
5. `apply_mode`, then `write_state` with `ST_CHANGE + 1` (as `10#`, so a leading zero isn't octal).
6. Drop the lock. By hand: `bd_warning`, exit 0. `--auto`: no `bd_warning`; exit 1 if `MON_OK` is 0 or the state wasn't written.

**Brightness,** only when `FALLBACK` is set:

| From | To | Read | Apply | Record |
|---|---|---|---|---|
| fallback | another mode | `hw hardwareBrightness` before anything is sent | the config's | the value read; nothing if the read failed or isn't 0–100 |
| not the fallback | another mode | – | the config's | the remembered value, kept |
| not the fallback | fallback, `--auto` | – | the remembered value, if any, even if the mode has no `brightness` | nothing |
| any | fallback, by hand | – | the config's | nothing |

- [ ] **Step 1: Extend the test setup.** `setup` exports `XDG_STATE_HOME="$ROOT/state"` and removes it. Add:
  - `auto_modes`: `[photo]` `brightness = 24` `apps = Lightroom`; `[hdr]` `brightness = 100`; `[work]` `brightness = 35` `apps = everything else`.
  - `state <lines...>`: writes the state file. `state_is <name> <lines...>`: compares it exactly.
  - `reads_brightness <value>`: makes the stub print that value for `get … -hardwareBrightness`.
  - a `ps` stub that prints `$G9T_PS` and exits 1 if it is empty, default empty.

- [ ] **Step 2: Write the failing tests.**

  | Start | Run | Expected |
  |---|---|---|
  | no state file | `photo` | state is `mode = photo`, `by = hand`, `change = 1`; CLI log is the write and `get -identifiers` only |
  | no state file | `--auto 0 photo` | exit 0; `by = auto`, `change = 1` |
  | `work`, auto, 4; brightness reads `0.22` | `--auto 4 photo` | log: identifiers, the brightness read, then `-hardwareBrightness=24%`; state has `change = 5` and `brightness = 22` |
  | `photo`, auto, 5, brightness 22 | `--auto 5 work` | sends `-hardwareBrightness=22%`; the state has no `brightness` |
  | the same, `[work]` without `brightness` | `--auto 5 work` | still sends `22%` |
  | `photo`, auto, 5, brightness 22 | `work` | sends `35%`; the state has no `brightness` |
  | `photo`, auto, 5, brightness 22 | `hdr` | `brightness = 22` is kept |
  | `work`, auto, 4; the read fails, or prints `x` | `--auto 4 photo` | applied; the state has no `brightness` |
  | `photo`, hand, 7 | `--auto 6 work` | exit 3, no output, empty log, state unchanged |
  | another display name in the identifiers | `--auto 0 photo` | exit 3, no output, no state file |
  | `setup Darwin 3` (the CLI fails) | `--auto 0 photo` | exit 1 with a message |
  | `setup Darwin 0 4` (DDC fails) | `--auto 0 photo` | exit 1, output has `by hand`, state written |
  | the same | `photo` | exit 0, state written |
  | a failing HDR step | `hdr` with `hdr = on` | exit 1, state unchanged, lock gone |
  | state `change = 08` | `photo` | `change = 9` |
  | state empty; `by = maybe`; `change = x`; `$(touch $ROOT/pwned)` as the mode | `photo` | `change = 1`, and `$ROOT/pwned` doesn't exist |
  | state with `brightness = 900` | `--auto 5 work` | sends the config's `35%` |
  | a plain file where the state folder should be | `photo` | exit 0, mode applied, output has `Warning` |
  | the same | `--auto 0 photo` | exit 1, and no `set` call in the log |
  | lock held, `G9T_PS="bash /x/bin/g9-mode hdr"` | `--auto 0 photo` | exit 3, no output, the lock is still there |
  | the same; the `sleep` stub drops the lock and writes state `photo`, auto, 8 | `work` | exit 0; state `work`, hand, `change = 9` |
  | the same, `G9_LOCK_WAIT=0` | `work` | exit 1; the message names the lock; empty log |
  | lock held, `G9T_PS` empty | `--auto 0 photo` | exit 0, lock gone |
  | lock held, `G9T_PS="/usr/sbin/cfprefsd"` | `--auto 0 photo` | exit 0, lock gone |
  | – | `--auto`, `--auto 0`, `--auto x photo`, `--auto 0 nosuch`, `--auto 0 photo extra` | exit 2, empty log |

- [ ] **Step 3: Run** `bash tests/g9-mode.sh`. Expected: the new cases FAIL; every earlier case passes.
- [ ] **Step 4: Implement** to the interfaces above. `take_lock` uses `ln -s "$$" "$LOCK"`. Removing a dead lock needs care, because two waiters can both see it and the second could delete the first one's new lock:

  ```bash
  # Only the process that makes $LOCK.reap may remove a dead lock, and it looks
  # again first: the lock may have changed hands since it was found dead.
  if mkdir "$LOCK.reap" 2>/dev/null; then
      lock_alive || rm -f "$LOCK"
      rmdir "$LOCK.reap"
  fi
  ```

  Wait by comparing `SECONDS` with a deadline, sleeping 1 between tries, not by counting tries. `drop_lock` runs from an `EXIT` trap, with `INT`, `TERM` and `HUP` trapped to exit, so `die` inside `apply_mode` releases it too.
- [ ] **Step 5: Run** the same commands as Task 1, Step 4. Expected: 0 failed.
- [ ] **Step 6: Commit** `--auto: apply a mode for Hammerspoon, and record every switch`.

---

### Task 3: Watching in Hammerspoon, and the README

**Files:**
- Modify: `hammerspoon/g9-mode.lua`, `README.md`
- Test: `tests/g9-mode-lua.test.lua`

**Interfaces:**
- Consumes: the fourth `list` field; `--auto <change> <mode>` and its exit codes; the state file.
- `M.parse(output)`: each mode also gets `rules = {{app = <lower case>, full = <bool>}, ...}` and `fallback = <bool>`. A line with three fields still parses, with no rules.
- `M.parse_state(text)`: `{mode, by, change, brightness}` by the same rules as `read_state`; `{change = 0}` when damaged or nil.
- `M.read(path)`: the file's contents, or nil. Tests replace it.
- `M.pick(modes, app)`: the mode's name for `app = {name, bundle, full}`. A full-screen rule beats a plain one; within each, the first in the file wins; otherwise the fallback.
- `M.start(modes)`: starts the watchers, if any mode has rules. They are kept in `M.watchers`, or Lua would collect them.
- `M.delay = 2`, `M.switch_timeout = 60`.

**How a check works.** The front app's *context* is its bundle ID (or name) plus whether it is full screen.

- App, Space and window events ask for a normal check. Load, wake and the G9 appearing ask for a forced one. Either restarts the 2-second timer; a forced one stays forced until the timer fires.
- When the timer fires:
  1. If a switch is running, note that a check is pending, and stop.
  2. If the front window is on another screen, stop. The last context is kept.
  3. If the check isn't forced and the context equals the last one, stop. Otherwise remember the context.
  4. Read the state file. Stop if paused: `by` is `hand`, the mode is in the config and isn't the fallback, and `change` isn't the number noted at the last load or wake.
  5. Pick the mode. Stop if it is already on.
  6. Run `--auto`.
- **A hotkey** also cancels the timer and remembers the current context, so `work` picked in Lightroom stays until something in front changes.
- **When the last running switch ends** and a check is pending, the timer starts again.
- **Exit 0** clears the failure flag. **Exit 3** does nothing. Any other exit, or 60 seconds without an answer, forgets the last context, and shows one alert (8 seconds) unless the flag is already set.

**Which Hammerspoon parts to use:**

| For | Use |
|---|---|
| front app | `hs.application.watcher`, event `activated`; `hs.application.frontmostApplication()` |
| full screen, moving to another screen | `app:newWatcher` on the front app for `windowResized`, `windowMoved` and `focusedWindowChanged`, replaced when the app changes; `hs.spaces.watcher` |
| wake | `hs.caffeinate.watcher`, `systemDidWake` |
| the G9 appearing | `hs.screen.watcher`, comparing with whether it was there before. While a switch is running, only update that |
| is it full screen | `win:isFullScreen()`, or the window's frame equal to `screen:fullFrame()` within 1 point |
| which screen | `win:screen()`, or `hs.screen.mainScreen()` without a window |

Strip U+200E from app names. An empty `XDG_STATE_HOME` or `XDG_CONFIG_HOME` counts as unset, as in the script.

- [ ] **Step 1: Extend the `hs` stub** with the parts above. Each watcher records its callback, so a test can fire it; timers get a `fire` helper that does nothing once stopped. Add `front(name, bundle, full, screen)` and `state(text)` helpers, and `ready()`, which loads the module with `photo` (`Lightroom, Plex (full screen)`), `hdr` (no rules) and `work` (`everything else`).
- [ ] **Step 2: Write the failing tests.**

  | Group | Cases and expected result |
  |---|---|
  | parse | rules and fallback from the fourth field; three fields give no rules |
  | parse_state | a full file; missing; `change = x`; a bad `brightness` drops only itself |
  | pick | name in another case; bundle ID; full-screen rule only when full screen; full-screen rule in a later mode beats a plain one in an earlier mode; fallback; name with U+200E |
  | no rules | no watcher and no timer beyond today's |
  | load | one check after 2 s, forced; args are exactly `{"--auto", "4", "photo"}` for state `change = 4` |
  | delay | a second app event stops the first timer; only the last app is switched for |
  | already on | no task |
  | pause | `hdr` by hand: app events start no task |
  | resuming | state by hand, then each of: `work` by hand, wake, load → the next app change starts a task |
  | new pick after a resume | wake at `change = 7`, then state by hand with `change = 8` → paused |
  | unknown mode by hand | not paused |
  | `work` hotkey in Lightroom | the timer is cancelled; a later Space event with the same context starts no task; going to Safari and back starts `--auto … photo` |
  | full screen | Plex going full screen → `photo`; leaving it → `work`; a window that fills the screen without `isFullScreen` counts |
  | screens | a window on another screen starts no task and keeps the context; no screen matches the display file → windows on every screen count |
  | G9 | appearing → forced check; disappearing → none; appearing while a switch runs → none |
  | during a switch | two app events → no second task until it ends, then one check that reads the state again |
  | results | exit 0 and exit 3 show nothing; exit 1 twice shows one alert; 1, 0, 1 shows two |
  | timeout | after 60 s: the task is terminated, one alert, and a later event can switch again; the late answer is ignored |
  | hotkeys | pressed during an automatic switch: its task starts at once (the script's lock makes it wait) and its result is shown |

- [ ] **Step 3: Run** `lua5.4 tests/g9-mode-lua.test.lua`. Expected: the new cases FAIL; the old ones pass.
- [ ] **Step 4: Implement.**
- [ ] **Step 5: Run** all five test scripts from the README. Expected: 0 failed.
- [ ] **Step 6: Check the tests catch mistakes.** In a copy, one at a time: drop the context comparison, the pause, the `change` comparison after a wake, the full-screen priority, and the failure flag. Each must make at least one case fail.
- [ ] **Step 7: README.** Add `apps` to the settings table, and `apps` lines to the example's `photo` and `work`. Add a section "Automatic switching" that covers:
  - names as the menu bar shows them, or bundle IDs (`osascript -e 'id of app "Plex"'`), `(full screen)` and `everything else`;
  - a mode picked by hand stays until you pick the fallback mode, the Mac wakes, or Hammerspoon reloads;
  - the brightness rule;
  - the state file, and that a custom `XDG_STATE_HOME` must be set for Hammerspoon too;
  - Hammerspoon's Accessibility permission, which full-screen rules need.
- [ ] **Step 8: Commit** `Hammerspoon: switch modes with the front app`.

---

### Task 4: Turn it on, and check it on the Mac

**Files:** the maintainer's dotfiles: the g9mode submodule and `.config/g9-mode/config`, in one PR, because the old script rejects `apps`.

- [ ] **Step 1:** Get the first three answers from the spec's "To check on the Mac". If the keyboard's brightness doesn't show in `g9-mode status`, stop and go back to the spec: remembering it wouldn't work.
- [ ] **Step 2:** Add `apps` to `[photo]` and `[work]`, with the names from Step 1, and bump the submodule.
- [ ] **Step 3:** On the Mac, pull, reload Hammerspoon, and check:

  | Do | Expected |
  |---|---|
  | open Lightroom, wait | `photo` after about 2 s |
  | go to another app | `work`, at the brightness it had before |
  | Plex full screen, then in a window | `photo`, then `work`; the film stays full screen |
  | ⌃⌥⌘H, then change apps | stays in `hdr` |
  | ⌃⌥⌘W, then open Lightroom | `photo` again |
  | ⌃⌥⌘H, sleep, wake | follows the front app again |
  | unplug the G9, change apps, plug it back in | no alerts; switches after it reconnects |

- [ ] **Step 4:** Record whether switching between `photo` and `work` blanks the screen. If it does, decide with the maintainer whether the delay should be longer.
