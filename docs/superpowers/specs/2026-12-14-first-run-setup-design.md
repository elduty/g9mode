# First-run setup for everyone: design

Status: approved in chat on 2026-12-14. Ticket: G9MODE-10.

## Why

On the work Mac, BetterDisplay's Combined brightness was on for the G9. Its slider showed 68% for a backlight of 35, and nothing said anything was wrong. The README had a line saying to turn it off, and that line was missed.

That case points at a wider gap. The maintainer's dotfiles quietly do a lot of setup that a GitHub user does by hand from the README, and each manual step is a chance to end up with a G9 that misbehaves without any sign of it. The goal is that anyone who clones g9mode, the maintainer included, runs one command and ends with a working setup, plus a short list of the steps only a person can do.

## Goals

- One command, `./install.sh`, takes a fresh Mac with Homebrew to working hotkeys, apart from the steps that need a person.
- `g9-mode setup` puts BetterDisplay and the config into a state g9-mode works in. Running it again is safe and changes nothing once everything is right.
- A Mac whose BetterDisplay settings later go wrong says so on the next mode switch.
- The maintainer's dotfiles go through the same `g9-mode setup` as everyone else, so there is one tested path.

## Non-goals

- Automating the steps that need a person: buying and entering the BetterDisplay Pro licence, Hammerspoon's Accessibility permission, flashing firmware, calibrating and making ICC profiles.
- Changing any BetterDisplay setting other than the two below.
- Supporting monitors other than the Neo G9 49" (G95NA).

## Anti-goals

- Never overwrite a file the user wrote: an existing `display` file, an existing `config`, or a real file or a working link of their own at `~/.local/bin/g9-mode` or `~/.hammerspoon/g9-mode.lua`.
- Never quit BetterDisplay when nothing needs changing.
- Never let a failed check break a mode switch. The warning is advisory only.
- Never ship the maintainer's calibration (profiles, RGB, brightness) as the starter config.

## What was found

- BetterDisplay keeps the two settings in the `pro.betterdisplay.BetterDisplay` defaults domain, as `allowCombinedBrightness@Display:<tagID>` and `allowSoftwareAdjustments@Display:<tagID>` (booleans). They were read on a real Mac.
  - With **Combined brightness** on, the slider's upper half is the backlight and its lower half is software dimming, which scales down every pixel value.
  - **Software adjustments** are BetterDisplay's software gain, contrast and gamma, which also change pixel values.
  - Both change the picture an ICC profile was measured against.
- `<tagID>` is BetterDisplay's numeric ID for the display. It is assigned per installation and differs between Macs.
- `betterdisplaycli get -identifiers` prints one JSON object per display, joined by `},{` (so not a valid JSON array). Each object has `"name"`, `"originalName"`, `"productName"`, `"deviceType"` and `"tagID"`. On a real G95NA, `name`, `originalName` and `productName` were all `"LS49AG95"`, with `deviceType` `"Display"`. The list also holds a `"DisplayGroup"` entry, which has no `productName`.
- The CLI cannot change either setting. Its `combinedBrightness` parameter sets the level in combined mode and does not switch the mode.
- BetterDisplay saves its settings when it quits, so a `defaults write` made while it runs is lost. A write has to happen while it is not running.
- `betterdisplaycli` fails when BetterDisplay isn't running or CLI access (Settings → Integration) is off.

## Approaches

1. **One shared `g9-mode setup`, run by a g9mode `install.sh` and by the dotfiles install (chosen).** One tested path for everyone. Each installer keeps only the wiring that differs: Homebrew and links in g9mode, Homebrew and stow in dotfiles.
2. **Each installer does its own setup.** Rejected: the dotfiles already had a hard-coded `LS49AG95` that GitHub users never got. Two copies drift apart.
3. **g9-mode enforces the BetterDisplay settings on every mode switch.** Rejected: each hotkey would quit and relaunch BetterDisplay, which is slow and makes the screen flicker.
4. **Commit a full BetterDisplay export and import it.** Rejected: it holds the Pro licence (the repo is public), it overwrites every other BetterDisplay setting, and its keys carry one Mac's tagID.

The direction (setup run by both installers, plus a warning on mode switches) was decided in chat. That the logic lives in g9-mode and the dotfiles only call it was Claude's call.

## Decisions

### `g9-mode setup` (new command)

It runs these steps in order. Each step prints one line starting `ok:`, `fixed:`, `todo:` or `failed:`. It ends with a `Still to do by hand:` list, made of the `todo:` items plus the fixed list in "Manual steps" below.

1. **BetterDisplay CLI.** Find `betterdisplaycli` the way g9-mode already does. If it's missing: `failed:` with the brew command, and stop. Run `get -identifiers`. If that fails: `failed:` "start BetterDisplay and turn on CLI access in Settings → Integration", and stop.

   **Not set vs unknown (Claude's call):** if the tagID lookup fails, the state is unknown. Once a tagID is found, a `defaults read` that exits non-zero means not set. BetterDisplay has to be running for the lookup to work, so its defaults domain exists by then. A missing key really does mean never set.
2. **Display file.** If `display` exists and isn't empty:
   - `ok:` if an entry in the identifiers list has that `name`;
   - otherwise `failed:` "the name in <file> matches no display", listing the displays' names, and stop. The file is not changed.

   If it's missing or empty: find the entries with `deviceType` `Display` whose `productName` or `originalName` starts with `LS49AG95`.
   - Exactly one: write its `name` and report `fixed:`.
   - None: `failed:`, listing the displays' names and saying to put the G9's name in the file, and stop.
   - Several: the same, also saying that several displays matched.
3. **BetterDisplay settings.** Find the tagID of the entry whose `name` equals the display name. Read both keys with `defaults read pro.betterdisplay.BetterDisplay <key>`, accepting `0`/`false` as off.
   - Both off: `ok:`.
   - Otherwise:
     - Quit BetterDisplay (`osascript -e 'quit app "BetterDisplay"'`) and poll `pgrep -x BetterDisplay` until it's gone (up to 10 s). If it's still running, `failed:` and stop, with nothing written.
     - Write both keys with `defaults write … -bool false`.
     - Start it with `open -a BetterDisplay`, then poll `get -identifiers` until it answers (up to 15 s).
     - Report `fixed:`. If BetterDisplay doesn't answer within 15 s, report `failed:` and stop.
4. **Config.** If `config` doesn't exist, write the starter config (below) and report `fixed:`, adding "reload Hammerspoon's config to bind its hotkeys". If it exists, `ok:`. Its contents are not checked; a mode switch already reports errors with line numbers.
5. **DDC.** `get -hardwareBrightness` on the display.
   - Succeeds: `ok:`.
   - Fails: `todo:` "the monitor doesn't answer DDC: over DisplayPort it needs the firmware patch (see README)". This is not a failure, because modes still apply HDR, refresh and profile.
6. **Hotkeys.**
   - `ok:` if `/Applications/Hammerspoon.app` exists, `~/.hammerspoon/g9-mode.lua` exists, and `~/.hammerspoon/init.lua` has a line requiring `g9-mode`.
   - Otherwise `todo:` naming what's missing, and that `./install.sh` sets it up.

**Exit code.** 0 when no step reported `failed:`, otherwise 1. `todo:` items don't change it.

**Manual steps** (always in the closing list, since setup can't check them): Hammerspoon's Accessibility permission, and calibrating your own profiles and values.

**The starter config** carries a comment pointing to the README's Configure section. It has two modes that need no calibration and no firmware patch:

```ini
[sdr]
key = S
hdr = off
refresh = 120

[hdr]
key = H
hdr = on
refresh = 120
```

### Warning on mode switches

After a mode is applied (whether or not DDC succeeded), g9-mode finds the tagID and reads the two keys. If either isn't off (on, or never set), it prints one more line to stdout, which the Hammerspoon alert shows below the result:

`Warning: BetterDisplay Combined brightness or software adjustments are on for this display; run 'g9-mode setup'.`

If the lookup or the read fails, it prints no warning. The exit code doesn't change.

### `g9-mode status`

One more line:
- `BetterDisplay: combined brightness off, software adjustments off`;
- with `on` or `not set` for each, as it applies;
- or `BetterDisplay: unknown` when the lookup fails.

### g9mode `install.sh` (new)

It works from wherever the repo is cloned and is safe to re-run. It runs on macOS only.

1. **Homebrew present.** Install whatever is missing among `betterdisplay` and `hammerspoon` (casks) and `waydabber/betterdisplay/betterdisplaycli`. A failed install prints a message and carries on.
2. **No Homebrew.** Print the three things to install and carry on.
3. **Links.** Create `~/.local/bin/g9-mode` → `<repo>/bin/g9-mode` and `~/.hammerspoon/g9-mode.lua` → `<repo>/hammerspoon/g9-mode.lua`.
   - A link already pointing there is left alone.
   - A link to a path that no longer exists (a moved or deleted clone) is replaced, with a note.
   - A link to anything else that exists is left alone and reported, because it may point into the user's own dotfiles. So is a real file.
4. **Hammerspoon `require`.** Append `require("g9-mode")` to `~/.hammerspoon/init.lua` (creating it if needed) only when no line in it already requires `g9-mode`.
5. **Start BetterDisplay.** Setup needs it.
   - Start it if it's installed and not running.
   - Then poll `betterdisplaycli get -identifiers` until it answers (up to 15 s). A freshly started app doesn't answer at once.
   - If it never answers, carry on: setup's step 1 then reports what to fix.
6. **Setup.** Always run `<repo>/bin/g9-mode setup` directly, not through the link. A real file the user kept at the link path may be an older copy without `setup` (Claude's call).
7. **Hammerspoon, after setup (Claude's call).** Hammerspoon reads `g9-mode list` only when the module loads, so it has to load after setup has written the config and init.lua has the `require`.
   - Not running: start it.
   - Already running: quit it and start it again only if this run changed something Hammerspoon reads: it appended the `require` to `init.lua`, created or replaced the `g9-mode.lua` link, or setup wrote the config (it did not exist before setup and does now). The restart is cheap, with no effect on the screen. If nothing changed, leave it alone and print `ok: Hammerspoon is running with g9-mode`.
   - If it is still running after the quit wait (10 s), print that it didn't quit and to reload its config by hand, and don't start it.
   - Then exit with setup's code.

The README's Requirements list keeps only:
- macOS;
- the BetterDisplay Pro licence;
- the firmware patches;
- that setup's closing list names what's left.

Its Install section becomes `git clone … && cd g9mode && ./install.sh`. The Combined brightness line is removed, and Use gets `g9-mode setup`.

### dotfiles

- `configure_g9_display_macos` and its tests are removed. No more hard-coded `LS49AG95`.
- A new step runs `~/.local/bin/g9-mode setup` in the macOS block. It runs after `install_desk_display_macos`, which installs the apps, and after stow, which links the script and the maintainer's config.
- It's best-effort: a non-zero exit prints the output plus `continuing...` and never aborts the install.
- The dotfiles keep their own Homebrew and stow wiring and don't run g9mode's `install.sh`, because stow already does its link work.
- The g9mode submodule is bumped to g9mode's main after all three g9mode PRs have merged. There are no tags, so nothing extra is published to GitHub (Claude's call).

## Delivery

After approval, the design splits into tickets under G9MODE-10, one PR each, in this order:

1. `g9-mode setup`, with tests and its README line.
2. The mode-switch warning and the status line.
3. `install.sh` and the README rewrite of Requirements and Install.
4. dotfiles: the submodule bump, setup in `install.sh`, and removing `configure_g9_display_macos`.

## Tests

Every external tool is stubbed: `betterdisplaycli`, `defaults`, `osascript`, `pgrep`, `open`, `brew`, `uname`.

- **setup:** each step's `ok`/`fixed`/`todo`/`failed` paths, including:
  - identifiers with a DisplayGroup;
  - a second display;
  - no match, and two matches;
  - an existing `display` file whose name matches nothing;
  - already correct, where nothing is quit or written;
  - one key on, which quits, writes `@Display:<tag>` for the right tag, and relaunches;
  - a quit timeout, which writes nothing;
  - a relaunch timeout;
  - the starter config being accepted by `g9-mode list`;
  - an existing config left byte-for-byte unchanged;
  - the exit codes.
- **warning:** on, never set, both off, a failed read (no warning, same exit code), and the warning showing after a mode with failed DDC.
- **install.sh:**
  - fresh HOME;
  - re-run is a no-op (init.lua gets one `require`);
  - a real file at a link target is kept;
  - a dangling link is replaced, and a link to another existing file is kept;
  - BetterDisplay started by install.sh: setup waits until the CLI answers;
  - setup runs from the repo even when a real file sits at the link path;
  - Hammerspoon starts after setup, or is restarted if it was running;
  - no Homebrew;
  - a failed brew install;
  - setup's exit code is passed through.
- **dotfiles:** setup runs in the macOS block after `install_desk_display_macos`, and a failing setup is not fatal.

## Left to the builder

- How to parse the identifiers output in bash: awk over the `"key" : "value"` lines, grouped per object.
- The exact wording of messages, keeping the `ok:`/`fixed:`/`todo:`/`failed:` prefixes.
- Whether `install.sh` shares helpers with `bin/g9-mode` or stays standalone.
