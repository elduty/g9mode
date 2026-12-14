# First-run setup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One command takes any Mac to a working g9-mode, and a Mac whose BetterDisplay settings drift says so on the next mode switch.

**Architecture:** The new `g9-mode setup` command in `bin/g9-mode` owns every check and fix. A new `install.sh` at the g9mode repo root installs the apps, creates the links and calls setup. The dotfiles install calls the same setup. The BetterDisplay identifiers parsing and the settings read are shared by setup, mode switches and `status`.

**Tech Stack:** bash 3.2-compatible shell (macOS's `/bin/bash`), awk, the BetterDisplay CLI, `defaults`, `osascript`, `pgrep`, `open`. Tests are bash with every external tool stubbed on PATH.

**Spec:** `docs/superpowers/specs/2026-12-14-first-run-setup-design.md`

## Global Constraints

- bash 3.2: no associative arrays, no `${var,,}`, no `mapfile`, no `|&`. An empty array under `set -u` needs `${a[@]+"${a[@]}"}`.
- Defaults domain `pro.betterdisplay.BetterDisplay`; keys `allowCombinedBrightness@Display:<tagID>` and `allowSoftwareAdjustments@Display:<tagID>`; off is `0` or `false`.
- The G9 is the entry with `deviceType` `Display` whose `productName` or `originalName` starts with `LS49AG95`.
- Waits: quit 10 s, relaunch 15 s, install.sh's first CLI answer 15 s. Each is a 1 s `sleep` poll, overridable for tests by `G9_QUIT_WAIT`, `G9_CLI_WAIT` and `G9_START_WAIT`.
- Setup's line prefixes are exactly `ok:`, `fixed:`, `todo:`, `failed:`. The closing heading is `Still to do by hand:`. Exit 0 unless some line was `failed:`.
- Warning text, verbatim: `Warning: BetterDisplay Combined brightness or software adjustments are on for this display; run 'g9-mode setup'.`
- Never overwrite an existing `display` file, an existing `config`, a real file, or a working link at a link target.
- The repo is public: no internal hostnames, IPs or personal details in code, tests or docs. Commits use this clone's no-reply identity.
- Shellcheck at `-S warning` must pass on every shell file (CI finds them by shebang).
- One PR per ticket, in order:
  - PR 1, G9MODE-11: Tasks 1–3;
  - PR 2, G9MODE-12: Task 4;
  - PR 3, G9MODE-13: Task 5;
  - PR 4, G9MODE-14: Task 6, in the dotfiles repo, once PRs 1–3 are merged.

  PR titles carry only their own ticket ID. g9mode PRs merge fast-forward only, so the public history keeps the no-reply author.

## Review Focus

1. **A display name with a space** (the README's own example, `Odyssey G95NA`). Lookup, `-name=` and the defaults key must all work. Pinned in Task 1.
2. **Identifiers output with keys in another order, or a DisplayGroup entry before the G9.** The parser groups by object and never relies on order. Pinned in Task 1.
3. **`defaults read` printing `true`/`false` instead of `1`/`0`.** Both are accepted. Pinned in Task 2.
4. **An existing config with a mode named `setup`.** `setup` becomes a command name, so the config fails to load with an error naming the line, like `status` does today. Pinned in Task 1.
5. **An init.lua that already requires the module as `require "g9-mode"` or `require('g9-mode')`.** install.sh adds no second line. Pinned in Task 5.

---

### Task 1: BetterDisplay lookup, and setup's CLI and display-file steps

**Files:**
- Modify: `bin/g9-mode`. Add `setup` to the command dispatch before the display file is read, and to the reserved names in `load_modes` (`status|list|help|setup`). Update `usage` and the header comment.
- Create: `tests/g9-mode-setup.sh`, with its own harness copied from `tests/g9-mode.sh` (`ok`/`bad`/`check`/`has`). Stubs: `uname`, `betterdisplaycli`, `defaults`, `osascript`, `pgrep`, `open`, `sleep`.
  - Each stub logs its argv to its own log.
  - The `betterdisplaycli` stub prints `$G9T_IDENTIFIERS` (a file) for `get -identifiers`. It exits with `$G9T_BD_RC` for calls containing `-identifiers`, and with `$G9T_DDC_RC` for calls containing `ardware`.
- Modify: `.gitea/workflows/test.yml`, adding a "Setup tests" step: `bash tests/g9-mode-setup.sh`.

**Interfaces:**
- Produces, in `bin/g9-mode`:
  - `find_cli` sets `CLI` or returns 1. It's moved from the inline block, which keeps calling it.
  - `displays_tsv` reads identifiers text on stdin and prints one line per object: `deviceType<TAB>name<TAB>tagID<TAB>productName<TAB>originalName`. A missing field is empty.
  - `tag_for <name>` prints the tagID of the entry whose `name` equals `<name>`, or returns 1. It calls `"$CLI" get -identifiers` itself.
  - `say <prefix> <text>` prints `<prefix> <text>` and sets `SETUP_FAILED=1` when the prefix is `failed:`. It appends `todo:` texts to `SETUP_TODO` (an array).

- [ ] **Step 1: Write the failing tests** in `tests/g9-mode-setup.sh`:
  - `setup: no betterdisplaycli` → output has `failed:` and `brew install waydabber/betterdisplay/betterdisplaycli`, rc 1, no `defaults` calls.
  - `setup: CLI does not answer` (`G9T_BD_RC=1`) → `failed:` and `Settings → Integration`, rc 1.
  - `setup: writes the display file`: identifiers with a DisplayGroup first, then the G9 (`"name" : "LS49AG95"`, `"productName" : "LS49AG95"`, `"tagID" : "3"`, keys in shuffled order), and no `display` file. The file then holds exactly `LS49AG95`, and the output has `fixed:`.
  - `setup: G9 renamed in BetterDisplay`: name `Odyssey G95NA`, originalName `LS49AG95`. The file holds `Odyssey G95NA`.
  - `setup: no G9` (one display, productName `DELL U2720Q`) → `failed:` listing `DELL U2720Q`, rc 1, no `display` file.
  - `setup: two G9s` → `failed:` with `several`, rc 1.
  - `setup: existing display file matches` → `ok:`, and the file is unchanged byte for byte.
  - `setup: existing display file matches nothing` → `failed:` with the displays' names, rc 1, and the file is unchanged.
  - `a mode named setup is rejected`: config `[setup]` → `g9-mode list` exits 1, and the output has `'setup' is a command`.
- [ ] **Step 2: Run and see them fail.** `bash tests/g9-mode-setup.sh`. Expected: FAIL. `setup` is an unknown mode, so you get usage and rc 2.
- [ ] **Step 3: Implement `find_cli`, `displays_tsv`, `tag_for`, `say` and the steps 1–2 part of `setup_cmd`** in `bin/g9-mode`. `displays_tsv` is awk: start a record at `{`, capture `"key" : "value"` pairs, and print at `}`. setup stops at the first `failed:`, printing the closing list.
- [ ] **Step 4: Run.** `bash tests/g9-mode-setup.sh && bash tests/g9-mode.sh`. Expected: all PASS.
- [ ] **Step 5: Commit.** `G9MODE-11: g9-mode setup — BetterDisplay CLI and display file`

### Task 2: setup's BetterDisplay settings step

**Files:**
- Modify: `bin/g9-mode`
- Test: `tests/g9-mode-setup.sh`

**Interfaces:**
- Consumes: `tag_for`, `say`.
- Produces: `bd_setting <key> <tag>` prints `off`, `on`, `unset` or `unknown`. `<key>` is `allowCombinedBrightness` or `allowSoftwareAdjustments`.
  - `0`/`false` → `off`.
  - Any other value → `on`.
  - `defaults read` exits non-zero and its stderr contains `does not exist` → `unset`.
  - Any other failure → `unknown`. setup reports `failed:` for it, without quitting anything. A broken `defaults` must not restart BetterDisplay on every run.

- [ ] **Step 1: Write the failing tests.** The `defaults` stub answers reads from `$G9T_DEFAULTS` (lines `key=value`; a missing key exits 1) and logs writes. The `pgrep` stub exits 0 for the first `$G9T_RUNNING_POLLS` calls, then 1.
  - `settings already off` (`0` and `false`) → `ok:`, and no `osascript`, `open` or `defaults write` call.
  - `combined on` → the osascript log has `quit app "BetterDisplay"`. The defaults log has exactly these two lines, in order:
    - `write pro.betterdisplay.BetterDisplay allowCombinedBrightness@Display:3 -bool false`
    - `write pro.betterdisplay.BetterDisplay allowSoftwareAdjustments@Display:3 -bool false`

    Then `open -a BetterDisplay`, and `fixed:`.
  - `never set` → treated as on: written and `fixed:`.
  - `tag of the named display`: two displays, with the G9 at tagID `7` → the keys end `@Display:7`.
  - `defaults read fails for another reason`: the stub exits 1 with a different stderr → `failed:`, no `osascript`, no write, rc 1.
  - `write fails` (the stub exits 1 on `write`) → `failed:` naming the key, `open -a BetterDisplay` still runs (the app is never left quit), rc 1.
  - `quit times out` (`G9T_RUNNING_POLLS=99`, `G9_QUIT_WAIT=2`) → `failed:`, no `defaults write`, no `open`, rc 1.
  - `relaunch never answers`: the CLI fails after `open` (stub switches on a flag file that the `open` stub creates), with `G9_CLI_WAIT=2` → `failed:`, rc 1.
- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement `bd_setting` and the settings step** in `setup_cmd`.
- [ ] **Step 4: Run both test files.** Expected: all PASS.
- [ ] **Step 5: Commit.** `G9MODE-11: g9-mode setup — BetterDisplay Combined brightness and software adjustments off`

### Task 3: setup's config, DDC and hotkey steps; closing list; README line

**Files:**
- Modify: `bin/g9-mode`, `README.md`. The Use section gets a `g9-mode setup` bullet. The Configure section's mode-name rule adds that `status`, `list`, `help` and `setup` are commands, so a config with a `[setup]` mode now fails to load, with an error naming the line: rename it.
- Test: `tests/g9-mode-setup.sh`

**Interfaces:**
- Consumes: `say`, `SETUP_TODO`, `SETUP_FAILED`.
- Produces: `setup_cmd` complete. The Hammerspoon app path is `${G9_APPLICATIONS:-/Applications}/Hammerspoon.app`.

- [ ] **Step 1: Write the failing tests.**
  - `starter config written`: no config → `fixed:` and `reload Hammerspoon`. After that, `g9-mode list` exits 0 and prints exactly `sdr<TAB>ctrl+alt+cmd+S<TAB>HDR off, 120Hz` and `hdr<TAB>ctrl+alt+cmd+H<TAB>HDR on, 120Hz`. Take the exact summary strings from `mode_summary`.
  - `existing config untouched`: the README example config → `ok:`, byte-for-byte unchanged.
  - `DDC answers` → `ok:`. `DDC fails` (`G9T_DDC_RC=1`) → `todo:` with `firmware`, rc stays 0.
  - `hotkeys wired`: the app dir, `~/.hammerspoon/g9-mode.lua` and an init.lua with `require("g9-mode")` → `ok:`. With each one missing → `todo:` naming it and `./install.sh`.
  - `closing list`: the output ends with `Still to do by hand:`, then the `todo:` texts, then `Hammerspoon's Accessibility permission` and `calibrate`.
  - `second run changes nothing`: run setup twice on a fixed-up home. The second run has no `fixed:`, no `defaults write`, no `osascript`.
- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement** the config step (the starter text from the spec, with a comment line pointing to the README's Configure section), the DDC step (`get -name=<display> -hardwareBrightness`), the hotkey step and the closing list.
- [ ] **Step 4: Run both test files and `shellcheck -S warning bin/g9-mode tests/*.sh`.** Expected: all PASS, no shellcheck output.
- [ ] **Step 5: Commit.** `G9MODE-11: g9-mode setup — starter config, DDC and hotkey checks`. Push and open PR 1.

### Task 4: Warning on mode switches; status line (PR 2, G9MODE-12)

**Files:**
- Modify: `bin/g9-mode` (`apply_mode` call site and `status`)
- Test: `tests/g9-mode.sh`. Add `defaults` to its stubs, reading `$G9T_DEFAULTS` as in Task 2, with an identifiers file carrying `"name" : "Odyssey G95NA"` and `"tagID" : "3"`. Existing `expect_log` cases still compare only the betterdisplaycli log. The new `get -identifiers` call lands in that log, so update the expected lines and keep them exact.

**Interfaces:**
- Consumes: `tag_for`, `bd_setting`.
- Produces: `bd_warning` prints the warning line or nothing, and always returns 0.

- [ ] **Step 1: Write the failing tests.**
  - `warning when combined on` → `g9-mode work` output's last line is the warning, verbatim. rc 0.
  - `warning when never set` → the same.
  - `no warning when both off`.
  - `no warning when the lookup fails`: identifiers without the display → no warning, and rc and the first line are unchanged.
  - `warning after a mode with failed DDC`: the first line has `set ... by hand`, and the second is the warning.
  - `status line`: both off → `BetterDisplay: combined brightness off, software adjustments off`; combined on and adjustments unset → `BetterDisplay: combined brightness on, software adjustments not set`; lookup failing → `BetterDisplay: unknown`.
- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement `bd_warning`** and call it after `apply_mode`. Add the status line.
- [ ] **Step 4: Run all three test suites and shellcheck.** Expected: all PASS.
- [ ] **Step 5: Commit.** `G9MODE-12: warn on mode switches when BetterDisplay's software brightness settings are on`. Push and open PR 2.

### Task 5: install.sh and the README (PR 3, G9MODE-13)

**Files:**
- Create: `install.sh` (repo root, executable, `#!/usr/bin/env bash`). It finds its repo from `$0` and runs `"$REPO/bin/g9-mode" setup`.
- Create: `tests/install.sh`. It copies `install.sh` plus a stub `bin/g9-mode` (which logs `setup` and exits `$G9T_SETUP_RC`) and a placeholder `hammerspoon/g9-mode.lua` into a temp repo. Stubs: `uname`, `brew`, `betterdisplaycli`, `pgrep`, `open`, `osascript`, `sleep`.
- Modify: `.gitea/workflows/test.yml` (add `bash tests/install.sh`).
- Modify: `README.md`.
  - Requirements: only macOS, the BetterDisplay Pro licence, and the firmware patches. Drop the Combined brightness line.
  - Install: `git clone … && cd g9mode && ./install.sh`, plus "re-run it any time", and that setup's closing list names what's left.
  - Configure: the `display` paragraph says setup writes it.
- Modify: `bin/g9-mode` header comment. Drop the "turn off Combined brightness" paragraph and point to `g9-mode setup`.

**Interfaces:**
- Consumes: `g9-mode setup`'s exit code.
- Produces: nothing other tasks call.

- [ ] **Step 1: Write the failing tests.**
  - `fresh Mac with brew`: the brew log has `install --cask betterdisplay`, `install --cask hammerspoon`, `install waydabber/betterdisplay/betterdisplaycli`. Both links are created, pointing into the temp repo. init.lua holds exactly one `require("g9-mode")`. The setup stub ran once. rc equals `G9T_SETUP_RC` (test 0 and 1).
  - `no brew` → prints the three names, still links and runs setup.
  - `failed brew install` → message containing `continuing`, carries on.
  - `re-run`: init.lua is unchanged, and there's no brew install when `brew list` succeeds.
  - `existing require forms`: init.lua with `require "g9-mode"`, then `require('g9-mode')` → not appended.
  - `dangling link replaced` (a link to a deleted path) → now points into the repo, with a note.
  - `working link kept` (a link to another existing file) → unchanged and reported. `real file kept` → unchanged and reported. In both cases setup still runs from `$REPO/bin/g9-mode`.
  - `waits for the CLI`: the betterdisplaycli stub fails until its 3rd call, BetterDisplay isn't running at start, `G9_START_WAIT=5` → the open log has `-a BetterDisplay` before setup ran, and the sleep log shows the waits.
  - `CLI never answers` (the stub always fails, `G9_START_WAIT=2`) → setup still runs once, and rc is setup's.
  - `Hammerspoon not running` → `open -a Hammerspoon` after setup. `Hammerspoon running` → `quit app "Hammerspoon"`, then `open -a Hammerspoon`, both after setup.
  - `not macOS` (`uname` → Linux) → exits 1 with `macOS only` and does nothing.
- [ ] **Step 2: Run and see them fail.** `bash tests/install.sh` → FAIL, because there's no install.sh.
- [ ] **Step 3: Implement `install.sh`**, the README and the header comment.
- [ ] **Step 4: Run all four suites and shellcheck.** Expected: all PASS.
- [ ] **Step 5: Commit.** `G9MODE-13: install.sh — apps, links and setup in one command`. Push and open PR 3.

### Task 6: dotfiles runs setup (PR 4, G9MODE-14, dotfiles repo)

Start after PRs 1–3 are merged. It runs in both install modes; no mode gate.

**Files:**
- Modify: `install.sh`. Remove `configure_g9_display_macos`, and add `configure_g9_mode_macos`. That runs `"$HOME/.local/bin/g9-mode" setup`, prints its output, and on non-zero prints `error "g9-mode setup reported problems (above), continuing..."` and returns 0. Call it in the macOS block where `configure_g9_display_macos` was.
- Modify: `tests/desk-display.sh`. Replace the "install.sh: display name" section.
- Modify: `vendor/g9mode` (the submodule) → g9mode's main at that time.

- [ ] **Step 1: Write the failing tests** in `tests/desk-display.sh`. A stub `$HOME/.local/bin/g9-mode` logs its args and exits `$RC`.
  - `runs g9-mode setup` → log is `setup`, and rc 0.
  - `a failing setup is not fatal` (RC=1) → rc 0, output has `continuing`.
  - `main runs it in the macOS block, after install_desk_display_macos` (line order in `mac_block`).
  - `configure_g9_display_macos is gone` (`grep -c` = 0 in install.sh).
- [ ] **Step 2: Run and see them fail.** `bash tests/desk-display.sh`.
- [ ] **Step 3: Implement**, then `git -C vendor/g9mode fetch && git -C vendor/g9mode checkout origin/main`.
- [ ] **Step 4: Run** `bash tests/desk-display.sh` and the repo's other suites. Expected: all PASS. The "committed config" section still passes against the new g9-mode.
- [ ] **Step 5: Commit.** `G9MODE-14: install.sh runs g9-mode setup; g9mode at <sha7>`. Push and open PR 4.
