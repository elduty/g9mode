# g9mode

**Hotkeys that switch a Samsung Odyssey Neo G9 49" (G95NA) between display modes you define on a Mac: HDR, refresh rate, ICC profile, monitor RGB, brightness and Local Dimming, one key each. The mode can also follow the app in front. Includes a small firmware patch that makes Local Dimming controllable and readable over DDC/CI.**

A mode is a section in a config file, with only the settings you want it to change. For example, a calibrated photo mode, a film mode, a brighter work mode and an HDR mode for games and films:

| Mode | What it sets |
| --- | --- |
| photo | HDR off, 120 Hz, `G9-Photo.icc`, its RGB gains and brightness, Local Dimming Off |
| film | the photo calibration with Local Dimming High and a lower brightness, for SDR films |
| work | HDR off, 120 Hz, `G9-Work.icc`, its RGB gains and brightness, Local Dimming Off |
| hdr | HDR on, 120 Hz, the BT.2020 profile, Local Dimming High |

A calibrated ICC profile is only right at the monitor settings it was measured at, so a mode can put the monitor's RGB gains and brightness back where they were during calibration.

## Requirements

- macOS.
- A [BetterDisplay](https://github.com/waydabber/BetterDisplay) Pro licence. `./install.sh` installs the app and its CLI; you buy and enter the licence, and turn on CLI access (Settings → Integration).
- Over DisplayPort: the DisplayPort DDC/CI firmware patch from [zhubaohi/neo-g9-49-dp-ddcci](https://github.com/zhubaohi/neo-g9-49-dp-ddcci). Stock firmware answers DDC only on HDMI.
- For Local Dimming by DDC: the firmware patch in [`firmware/`](firmware/README.md), which includes the DP patch. Without it, a mode with `local_dimming` says to set it in the OSD.

[Hammerspoon](https://www.hammerspoon.org/) (for the hotkeys) is installed by `./install.sh` too. Everything else, including turning off BetterDisplay's Combined brightness and software adjustments, is done or checked by `g9-mode setup`.

## Install

With [Homebrew](https://brew.sh):

```bash
git clone <this repo> ~/g9mode && cd ~/g9mode && ./install.sh
```

`install.sh` installs BetterDisplay, Hammerspoon and `betterdisplaycli` if they are missing, links `~/.local/bin/g9-mode` and `~/.hammerspoon/g9-mode.lua` to the clone, adds `require("g9-mode")` to `~/.hammerspoon/init.lua`, starts BetterDisplay, runs `g9-mode setup`, and restarts Hammerspoon so it loads the modes. Without Homebrew it prints what to install and carries on. It never overwrites a file or a working link of yours: it leaves it and says so.

Re-run it any time, for example after moving the clone or once you have bought the BetterDisplay licence. Setup's closing list names what is left to do by hand, such as Hammerspoon's Accessibility permission and calibrating your own profiles and values.

The Hammerspoon module runs `~/.local/bin/g9-mode`, so the link goes there even if that folder is not on your `PATH`. You can also add this repo to your own dotfiles as a git submodule and link from there, then run `g9-mode setup` instead of `install.sh`.

## Configure

Everything lives in `~/.config/g9-mode/` (or `$XDG_CONFIG_HOME/g9-mode/`).

`display` (required): one line with the monitor's name exactly as BetterDisplay shows it in the output of the command below. `g9-mode setup` writes it for you when exactly one display looks like a G95NA; set it yourself if setup can't tell:

```bash
betterdisplaycli get -identifiers
```

`config`: your modes. Each `[name]` starts a mode (lower-case letters, digits, `-` and `_`; `status`, `list`, `help`, `check`, `restore` and `setup` are commands, so a mode named `setup` fails to load with an error naming the line: rename it), followed by any of these settings:

| Setting | Values | What it does |
| --- | --- | --- |
| `key` | a letter or digit, or a combination like `shift+cmd+W` | the hotkey. A bare key means ctrl+alt+cmd plus that key; a combination uses any of `cmd`, `ctrl`, `alt` (or `option`) and `shift`. A mode without one runs from the command line only |
| `apps` | app names or bundle IDs, separated by commas, or `everything else` | the apps that switch to this mode by themselves (see [Automatic switching](#automatic-switching)) |
| `hdr` | `on`, `off` | macOS HDR for the display |
| `refresh` | 24–240 | refresh rate in Hz |
| `profile` | a file name in `~/Library/ColorSync/Profiles`, or an absolute path | ICC profile. macOS uses it in HDR too, so give an HDR mode its own (see below) |
| `rgb` | three numbers, 0–100 | monitor RGB gains |
| `black_level` | three numbers, 0–100 | monitor RGB black levels |
| `contrast` | 0–100 | monitor contrast |
| `brightness` | 0–100 | monitor backlight, through BetterDisplay's hardware brightness, so its slider and your brightness keys start from it |
| `volume` | 0–100 | monitor volume (the headphone output) |
| `local_dimming` | `off`, `auto`, `low`, `high` | needs the [`firmware/`](firmware/README.md) patch |

The monitor settings go through BetterDisplay's hardware controls, so its sliders show what the mode set. A setting you leave out is not touched. Blank lines and lines starting with `#` are ignored. The whole file is checked before anything changes, and a mistake is an error that names the line.

```ini
[photo]
key = P
apps = Adobe Lightroom Classic
hdr = off
refresh = 120
profile = G9-Photo.icc
rgb = 43 46 50
brightness = 24
local_dimming = off

[film]
key = F
apps = Plex (full screen)
hdr = off
refresh = 120
profile = G9-Photo.icc
rgb = 43 46 50
brightness = 20
local_dimming = high

[work]
key = W
apps = everything else
hdr = off
refresh = 120
profile = G9-Work.icc
rgb = 42 46 50
brightness = 35
local_dimming = off

[hdr]
key = H
apps = Plex (HDR film)
hdr = on
refresh = 120
profile = /System/Library/ColorSync/Profiles/ITU-2020.icc
local_dimming = high
```

The values above are one monitor's calibration; use your own.

On the maintainer's monitor (firmware 1015.0), SDR films with Local Dimming Off show grey blacks and a glow from the backlight. High makes the blacks black without visible loss of shadow detail, but it brightens the whole picture, so `film` has a lower brightness than `photo`. Some owners report a wrong SDR gamma with High on other firmware versions; compare Off and High on a dark scene on your own monitor. For photo editing and the desktop, keep Local Dimming off: with still images and windows, the backlight zones show as halos and brightness that shifts as you move things.

macOS can keep the last SDR profile assigned when HDR turns on, and a profile calibrated in SDR is wrong there. The example gives the `hdr` mode macOS's built-in BT.2020 profile instead. On the maintainer's monitor, Display P3 made everything too red in HDR; BT.2020 looked the same as the monitor's own profile and has the same path on every Mac. In the monitor's menu, use the HDR Standard picture mode. Use that mode for HDR games and films only; SDR ones look better in a calibrated SDR mode.

### Automatic switching

With `apps`, the mode follows the app in front. In the example above, Lightroom switches to `photo`, Plex in full screen to `film`, or to `hdr` if it plays an HDR film there, and any other app switches back to `work`. A switch happens 2 seconds after the front app changes, or enters or leaves full screen, so passing through an app does nothing. Without `apps` in any mode, only you switch modes.

- Write app names as the menu bar shows them, or use bundle IDs (`osascript -e 'id of app "Plex"'` prints one). Upper and lower case don't matter.
- `(full screen)` after a name limits the rule to when the app fills the screen. It needs Hammerspoon's Accessibility permission.
- `Plex (HDR film)` is for while the Plex app plays an HDR film in full screen. It goes before a `(full screen)` rule, so together they give HDR and SDR films their own mode. It works only for Plex for Mac (`Plex` or `tv.plex.desktop`). Pausing keeps the mode; when the film ends, the `(full screen)` rule counts again. The screen goes black for a moment while macOS turns HDR on or off.
- To know what plays, the Hammerspoon module reads Plex's log on your Mac (`~/Library/Logs/Plex/Plex.log`) every 2 seconds, only while Plex is full screen in front. It needs no Plex account or key, and stores or sends nothing. Plex can change its log in any update; HDR films would then count as SDR ones.
- `apps = everything else` marks the mode for all other apps. One mode must have it as soon as any mode has `apps`.
- **A mode you pick yourself stays.** Automatic switching carries on when you pick the `everything else` mode, when the Mac wakes from sleep, or when Hammerspoon loads its config.
- **Your brightness comes back.** If you changed the monitor's brightness in the `everything else` mode, an automatic return to it restores that. Picking the mode yourself uses the config's value.
- Windows on other screens don't count, and nothing happens while the G9 isn't connected.
- An automatic switch is silent. If one fails, you see an alert once, until a switch has worked again.

g9-mode records the mode that is on in `~/.local/state/g9-mode/state` (or `$XDG_STATE_HOME/g9-mode/state`). If you set `XDG_STATE_HOME` or `XDG_CONFIG_HOME` in your shell, set it for Hammerspoon too, or the two will use different files.

### Finding your RGB and brightness

Set the monitor's RGB gains and brightness where you want them, calibrate, then read them back before you change anything:

```bash
n="$(cat ~/.config/g9-mode/display)"
for vcp in 0x10 0x16 0x18 0x1A; do      # brightness, red, green, blue
  printf '%s: ' "$vcp"; betterdisplaycli get -name="$n" -ddc -vcp="$vcp"
done
```

Write those values into the mode's `brightness` and `rgb`.

## Use

- Press a mode's hotkey (ctrl+alt+cmd plus its `key`, or the combination you gave it), or run `g9-mode <mode>`. Each shows a one-line result. If a monitor write fails, the mode still applies HDR, refresh rate and profile, and says what to set by hand in the OSD.
- The menu bar shows the mode that is on (see [The menu bar item](#the-menu-bar-item)).
- `g9-mode check` compares the display with the mode that is on and prints a line for each setting that differs. `g9-mode restore` sets them again.
- `g9-mode list` prints the modes, their keys, what each sets and its `apps`.
- `g9-mode setup` checks a new install: BetterDisplay's CLI, the display file, BetterDisplay's Combined brightness and software adjustments (it turns them off, restarting BetterDisplay only when it must), a starter config if you have none, DDC and the hotkey wiring. Each step prints `ok:`, `fixed:`, `todo:` or `failed:`, then a list of what is left to do by hand. It exits 1 only if a step failed.
- `g9-mode status` prints HDR, refresh rate, colour profile, and (when DDC works) brightness, contrast, RGB gains and black levels. It doesn't read the config, so it works even when the config has a mistake.
- After editing the config, reload the Hammerspoon config so the hotkeys and the `apps` rules follow.

### The menu bar item

It shows the mode that is on, and adds ⚠ when the display no longer matches that mode, for example after someone changed the brightness in a calibrated one. Its menu lists what differs, puts the mode back, switches to another one, and says whether automatic switching is on or paused by your pick.

It compares the display a few seconds after each switch, after the Mac wakes or a screen is connected, and when you open the menu. It doesn't watch all the time, so a change can go unnoticed until then. What a look finds after you open the menu shows in the title, and in the menu the next time you open it.

Three things are left out: Local Dimming, which the monitor doesn't report; the volume; and the brightness of the `everything else` mode, which is yours to change. Putting that mode back leaves its brightness alone too.

## Tests

```bash
bash tests/g9-mode.sh
bash tests/g9-mode-setup.sh
bash tests/install.sh
python3 -B tests/patch_ld.test.py
lua5.4 tests/g9-mode-lua.test.lua
```

They run on any machine with bash, Python 3 and Lua 5.4: `betterdisplaycli`, `uname`, `brew` and the macOS tools are stubbed, and the firmware tests use a synthetic image. To also build from the real stock image, set `G9_STOCK_IMG` to Samsung's 1015.0 zip and `G9_DP_REPO` to your clone of the upstream DP project.

## Credits

The DisplayPort DDC/CI patch, the firmware container parsing and the flashing method come from [zhubaohi/neo-g9-49-dp-ddcci](https://github.com/zhubaohi/neo-g9-49-dp-ddcci), MIT licence, copyright (c) 2026 zhubaohi. `firmware/patch_ld.py` loads its `patch_firmware.py` from your own clone.

## Licence

MIT, see [LICENSE](LICENSE). No Samsung firmware is included; it remains Samsung's property.

## Disclaimer

Not affiliated with Samsung. The scripts only send DDC/CI writes, but the firmware patch replaces code on the monitor: flashing it is at your own risk, and a failed flash can brick it. No warranty of any kind.
