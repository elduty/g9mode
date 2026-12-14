# Custom modes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace g9-mode's fixed photo/work/play modes with user-defined modes, read from INI-style sections in the config. Hammerspoon binds hotkeys from `g9-mode list`.

**Architecture:** `bin/g9-mode` gets one parser, `load_modes`. It validates the whole config into parallel arrays indexed by mode, then `apply_mode` applies one mode in the spec's fixed order. `list` prints the modes for Hammerspoon. `hammerspoon/g9-mode.lua` runs `list` as an `hs.task` with a 5 s timeout and binds a key for each mode.

**Tech Stack:** bash (must run on macOS bash 3.2: no associative arrays, no `${var,,}`), Lua 5.4 for Hammerspoon, shellcheck.

**Spec:** `docs/superpowers/specs/2026-12-14-custom-modes-design.md`

## Global Constraints

- The config is parsed line by line and **never sourced or evaluated**.
- The whole config is validated before any `betterdisplaycli` call; an error exits 1 naming the line and the problem.
- `status` does not read the config.
- Mode names match `[a-z0-9][a-z0-9_-]*`; `status`, `list`, `help` and anything starting with `-` are reserved.
- Keys: `key` (one char `A`–`Z`/`0`–`9`, stored upper case, unique), `hdr` (`on`/`off`), `refresh` (24–240), `profile` (a bare name with no `/` and not `.`/`..`, or an absolute path; not allowed with `hdr = on`), `rgb` (3 × 0–100), `brightness` (0–100), `local_dimming` (`off`/`auto`/`low`/`high` → 0xE7 = 0/1/2/3).
- Any control character in a value is an error.
- Apply order: one BetterDisplay call for HDR and refresh (whichever are set), then the settle pause `G9_SETTLE` (default 2) only if `hdr` is set, then the profile (`-colorProfileURL=file://… -protectSDRProfile=on`), then the DDC writes RGB (0x16, 0x18, 0x1A), brightness (0x10) and local dimming (0xE7).
- HDR, refresh and profile failures die. DDC failures are all attempted, listed in one "set … by hand (DDC failed)" message, and the mode exits 0.
- Commits use this clone's no-reply identity. Messages go through `git commit -F` and start with `G9MODE-4: `.

## Review Focus

1. **A config that's valid apart from one mode:** a broken `[play]` must also stop `g9-mode photo` (whole-file validation). Task 1 tests it.
2. **Section and key names that differ only in case:** `[Photo]` is an invalid name, and `KEY = p` is an unknown key, because keys are lower case. The hotkey *value* `p` is accepted and stored as `P`. Task 1 tests it.
3. **A mode that sets nothing:** `[empty]` with no keys is valid; applying it makes no CLI calls and prints `empty: nothing to set.` Task 2 tests it.
4. **Hammerspoon `list` output with a mode that has no key:** the line is `name<TAB><TAB>summary`, and no hotkey is bound for it. Task 3 tests it.
5. **CRLF and a missing final newline in the config:** both parse. Task 1 tests it.

---

### Task 1: Parser, validation and `list`

**Files:**
- Modify: `bin/g9-mode` (replace `load_config` and the fixed keys with `load_modes`; add the `list` command; update the usage text)
- Test: `tests/g9-mode.sh` (replace the "config: …" sections with a "modes: parsing" section)

**Interfaces:**
- Produces, in `bin/g9-mode`:
  - `load_modes`: reads `$CONFIG` and fills the parallel arrays `MODE_NAME[]`, `MODE_KEY[]`, `MODE_HDR[]`, `MODE_REFRESH[]`, `MODE_PROFILE[]`, `MODE_RGB[]` (`"R G B"` or empty), `MODE_BRIGHT[]` and `MODE_LD[]` (`off|auto|low|high` or empty). The globals use empty strings for unset keys. It dies on any error.
  - `mode_index <name>`: prints the index, or returns 1 if the name is unknown.
  - `mode_summary <i>`: prints one line such as `HDR off, 120Hz, G9-Photo.icc, RGB 43/46/50, brightness 24, Local Dimming Off`.
- The test fixture `example_modes` (a shell function in `tests/g9-mode.sh`) writes the spec's three-mode example config.

- [ ] **Step 1: Write the failing tests.** In `tests/g9-mode.sh`:
  - Replace `setup`'s old `config "photo_rgb=…"` line with a call to `example_modes`.
  - Add `example_modes()`, which writes exactly the spec's `[photo]`, `[work]` and `[play]` sections.
  - Add the cases below. Each checks the exit code and that the CLI log is empty (`expect_log "<name> sends nothing"`).

  | Case | Expected |
  |---|---|
  | `run list` with `example_modes` | exit 0; `$OUT` equals exactly the three lines `photo\tP\t…`, `work\tW\t…`, `play\tG\t…` (compare the first two fields with `cut -f1,2`) |
  | unknown key `color = red` in `[photo]` | exit 1; `$OUT` has `line 3`, `color` and `known:` |
  | key before any section | exit 1; `$OUT` has `outside a section` |
  | `rgb = 43 46` / `rgb = 43 46 101` / `brightness = 101` / `refresh = 23` / `refresh = 241` / `hdr = maybe` / `local_dimming = max` / `key = PP` / `key = !` | exit 1 each; `$OUT` names the key |
  | duplicate `[photo]` | exit 1; `$OUT` has `duplicate mode` |
  | two modes with `key = P` | exit 1; `$OUT` has `duplicate key` |
  | `[status]`, `[list]`, `[help]`, `[-x]`, `[Photo]` | exit 1 each |
  | `profile = a/b.icc`, `profile = ..`, `profile = .` | exit 1 each |
  | `[play]` with `hdr = on` and `profile = X.icc` | exit 1; `$OUT` has `profile` and `hdr` |
  | a value with a literal tab (`printf 'brightness = 2\t4'`) | exit 1; `$OUT` has `control character` |
  | `key = p` | accepted; `list` shows `P` |
  | CRLF lines and no final newline | parse; `list` exits 0 |
  | valid `[photo]` plus broken `[play]`, then `run photo` | exit 1 (whole-file validation, Review Focus 1) |
  | no config file, `run list` | exit 1; `$OUT` has `no modes` and `README` |

- [ ] **Step 2: Run the tests.** `bash tests/g9-mode.sh`. Expected: the new cases FAIL, because `list` is unknown and the old keys are accepted.

- [ ] **Step 3: Implement `load_modes`, `mode_index`, `mode_summary` and `list` in `bin/g9-mode`.**
  - Read the file with `while IFS= read -r line || [[ -n "$line" ]]`, strip `\r`, trim, and skip blank and `#` lines.
  - Detect a control character with `[[ "$value" == *[[:cntrl:]]* ]]`, before trimming.
  - Store the hotkey upper-cased with `tr '[:lower:]' '[:upper:]'`. Bash 3.2 has no `${^^}`.
  - Keep the existing `level` helper for the 0–100 checks.
  - `list` prints `printf '%s\t%s\t%s\n' "$name" "$key" "$(mode_summary "$i")"` for each mode, in file order.
  - Usage: `g9-mode <mode>|list|status`, followed by the defined mode names when a config exists.

- [ ] **Step 4: Run the tests.** `bash tests/g9-mode.sh`. Expected: the parsing cases PASS. The old photo/work/play cases may still fail until Task 2; note their names.

- [ ] **Step 5: Commit.** `git add bin/g9-mode tests/g9-mode.sh`, message `G9MODE-4: parse user-defined modes from config sections, add list`.

### Task 2: Applying a mode

**Files:**
- Modify: `bin/g9-mode` (replace `sdr_mode` and the `photo|work|play` case with `apply_mode`; `status` never calls `load_modes`)
- Test: `tests/g9-mode.sh` (port the photo, work, play, failures and status sections to `example_modes`)

**Interfaces:**
- Consumes: `load_modes`, `mode_index` and `mode_summary` from Task 1.
- Produces: `apply_mode <i>`, which runs the calls in the Global Constraints order and prints `<name>: <summary>.` on success. When a DDC write fails, it prints `<name>: <summary>. Monitor: set <what> by hand (DDC failed)`.

- [ ] **Step 1: Port and add tests.** With `example_modes`, the CLI logs for `photo`, `work` and `play` must stay **byte-identical** to today's tests, and so must the failure cases (HDR/refresh failure stops before the profile; a DDC-only or 0xE7-only failure still exits 0 and says "by hand"). Then remove:
  - the test for "work falls back to the Photo profile";
  - all `local_dimming=off` / patched-flag tests;
  - the "config: missing" tests.

  Add:
  - `[reading]` with only `brightness = 15`: the log is exactly `set -name=Odyssey G95NA -ddc -vcp=0x10 -value=15`, no settle, exit 0.
  - `[empty]` with no keys: the log is empty, and `$OUT` is `empty: nothing to set.`
  - A fourth mode `[film]` with `key = F`, `hdr = on`, `refresh = 24`, `local_dimming = auto`: the log is `set -name=… -hdr=on -refreshRate=24Hz`, then `set -name=… -ddc -vcp=0xE7 -value=1`.
  - `[photo]` whose profile file is missing: exit 1, and the log is empty, because the check comes before any call.
  - `profile = /abs/path/X.icc` with that file created under `$ROOT`: the URL is `file:///abs…`.
  - `run status` with a config holding garbage: exit 0, and the four status reads are logged.
  - `run nosuchmode`: exit 2 with usage.

- [ ] **Step 2: Run the tests.** `bash tests/g9-mode.sh`. Expected: the new and ported cases FAIL, because modes are still hard-coded.

- [ ] **Step 3: Implement `apply_mode <i>`.**
  - Build the HDR and refresh arguments, and make one `bd set` call when either is set. `refresh` becomes `-refreshRate=<N>Hz`.
  - Run `sleep "$SETTLE"` only if `MODE_HDR[i]` is non-empty.
  - Resolve the profile: a bare name becomes `$PROFILES/<name>`. Test `-f` before the first `bd` call.
  - Map `local_dimming` to a value with a `case`: off=0, auto=1, low=2, high=3.
  - Dispatch on the argument: `status` → status code (no `load_modes`); `list` → Task 1; `help` or none → usage; otherwise `load_modes`, then `mode_index`, or `usage` with exit 2.

- [ ] **Step 4: Run all tests and shellcheck.** Run `bash tests/g9-mode.sh`; expected: 0 failed. Then run `shellcheck bin/g9-mode`; expected: no output.

- [ ] **Step 5: Mutation-check the parser and the apply order,** on md5-verified copies; restore with `cp`, never `git checkout`. Each of these must make the suite fail:
  - accepting unknown keys;
  - skipping the duplicate-key check;
  - applying the profile before HDR;
  - settling when `hdr` is unset;
  - mapping `low` to 3;
  - `status` calling `load_modes`.

- [ ] **Step 6: Commit.** `git add bin/g9-mode tests/g9-mode.sh`, message `G9MODE-4: apply user-defined modes; photo/work/play become config`.

### Task 3: Hammerspoon binds hotkeys from `list`

**Files:**
- Modify: `hammerspoon/g9-mode.lua`
- Create: `tests/g9-mode-lua.test.lua`
- Modify: `.gitea/workflows/test.yml` (install `lua5.4` and run the Lua test)

**Interfaces:**
- Consumes: the `g9-mode list` output format from Task 1 (`name\tkey\tsummary`).
- Produces: in `hammerspoon/g9-mode.lua`, `local M = {}` with:
  - `M.parse(output) -> modes`: an array of `{name=, key=}`, or `nil, err` for a line that doesn't parse.
  - `M.load()`: starts the task and binds keys on completion.
  - `M.run(mode)`: today's run-and-alert, generalised.
  - The module ends with `M.load()` when running inside Hammerspoon (`if hs and hs.task then M.load() end`), and returns `M`.

- [ ] **Step 1: Write the failing Lua test** `tests/g9-mode-lua.test.lua`:
  - Stub `hs` with `hs.task.new(path, cb, args)`, which records the call and returns an object whose `start()` returns true, plus `hs.timer.doAfter(sec, fn)`, `hs.hotkey.bind(mods, key, fn)` and `hs.alert.show(msg, secs)`. Each records its call.
  - Load the module with `dofile("hammerspoon/g9-mode.lua")`.
  - Assertions:
    - `parse("photo\tP\tx\nwork\tW\ty\nnokey\t\tz\n")` returns 3 modes, with `nokey` having key `""` (Review Focus 4).
    - `parse("garbage\n")` returns `nil` and an error.
    - Calling `load()` and then the task callback with `(0, "photo\tP\tx\nnokey\t\tz\n", "")` binds exactly one hotkey, `{ctrl, alt, cmd}` + `P`.
    - A callback with exit code 1 and stderr `bad config` binds nothing and shows an alert containing `bad config`.
    - Firing the timer before the callback calls `terminate()` on the task, shows an alert with `timed out` and binds nothing.
    - With a nonexistent script path (stub `hs.fs.attributes` returning nil), `load()` shows an alert with `not found` and binds nothing.
  - Print `N passed, M failed`, and exit non-zero on failure.

- [ ] **Step 2: Run it.** `lua5.4 tests/g9-mode-lua.test.lua` (or `docker run --rm -v "$PWD":/w -w /w nickblah/lua:5.4 lua tests/g9-mode-lua.test.lua` where Lua isn't installed). Expected: FAIL, because `parse` and `load` don't exist yet.

- [ ] **Step 3: Implement the module.**
  - Guard each failure branch with a `done` flag, so a late callback after the timeout does nothing.
  - Timeout: 5 seconds.
  - Script path: `os.getenv("HOME") .. "/.local/bin/g9-mode"`.
  - Remove the three hard-coded binds.

- [ ] **Step 4: Run the Lua test.** Expected: 0 failed. Add a CI step `Lua tests`: `apt-get install -y -qq lua5.4` (when `lua5.4` is missing), then `lua5.4 tests/g9-mode-lua.test.lua`.

- [ ] **Step 5: Commit.** `git add hammerspoon/g9-mode.lua tests/g9-mode-lua.test.lua .gitea/workflows/test.yml`, message `G9MODE-4: Hammerspoon binds one hotkey per mode from g9-mode list`.

### Task 4: Documentation

**Files:**
- Modify: `README.md` (Configure and Use sections), the header comment in `bin/g9-mode`, and `firmware/README.md` (its last Test line about `local_dimming=patched`)

- [ ] **Step 1: Update the docs.**
  - **README:**
    - Configure shows the spec's three-mode example and the key table.
    - Use explains `list` and `status`, says hotkeys are ctrl+alt+cmd+`key`, and that you reload Hammerspoon after editing the config.
    - The steps for finding your RGB and brightness stay.
  - **Header comment in `bin/g9-mode`:** it matches.
  - **`firmware/README.md`:** "set `local_dimming = off|high` in your modes" replaces `local_dimming=patched`.
  - **Privacy:** no private data, as before.

- [ ] **Step 2: Verify.** Run `grep -n "photo_rgb\|local_dimming=patched\|photo|work|play" README.md firmware/README.md bin/g9-mode`. Expected: no output. Then run the full test command set (`bash tests/g9-mode.sh`, `python3 -B tests/patch_ld.test.py`, the Lua test); expected: all pass.

- [ ] **Step 3: Commit.** `git add README.md firmware/README.md bin/g9-mode`, message `G9MODE-4: document custom modes`.

## After this merges (dotfiles, separate PR)

One dotfiles PR does both changes:
- rewrites `.config/g9-mode/config` to the three sections with the maintainer's values (photo 43 46 50 / 24, work 42 46 50 / 35, play: hdr on, local dimming high);
- moves `vendor/g9mode` to the new main.

Update `tests/desk-display.sh`'s check that runs the vendored script against the committed config. Then pull on the Macs and press the three hotkeys.
