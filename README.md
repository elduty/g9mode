# g9mode

**Hotkeys that switch a Samsung Odyssey Neo G9 49" (G95NA) between display modes you define on a Mac: HDR, refresh rate, ICC profile, monitor RGB, brightness and Local Dimming, one key each. Includes a small firmware patch that makes Local Dimming controllable over DDC/CI.**

A mode is a section in a config file, with only the settings you want it to change. For example, a calibrated photo mode, a brighter work mode and an HDR mode for games and films:

| Mode | What it sets |
| --- | --- |
| photo | HDR off, 120 Hz, `G9-Photo.icc`, its RGB gains and brightness, Local Dimming Off |
| work | HDR off, 120 Hz, `G9-Work.icc`, its RGB gains and brightness, Local Dimming Off |
| play | HDR on, 120 Hz, Local Dimming High |

A calibrated ICC profile is only right at the monitor settings it was measured at, so a mode can put the monitor's RGB gains and brightness back where they were during calibration.

## Requirements

- macOS.
- [BetterDisplay](https://github.com/waydabber/BetterDisplay) Pro, with CLI access turned on (Settings → Integration), and its CLI: `brew install waydabber/betterdisplay/betterdisplaycli`.
- [Hammerspoon](https://www.hammerspoon.org/) for the hotkeys.
- Over DisplayPort: the DisplayPort DDC/CI firmware patch from [zhubaohi/neo-g9-49-dp-ddcci](https://github.com/zhubaohi/neo-g9-49-dp-ddcci). Stock firmware answers DDC only on HDMI.
- For Local Dimming by DDC: the firmware patch in [`firmware/`](firmware/README.md), which includes the DP patch. Without it, a mode with `local_dimming` says to set it in the OSD.
- In BetterDisplay's settings for the G9, turn **off** Combined brightness and software-based video adjustments. Otherwise BetterDisplay can apply brightness as software dimming on top of the picture, which breaks a calibrated profile.

## Install

```bash
git clone <this repo> ~/g9mode
mkdir -p ~/.local/bin ~/.hammerspoon
ln -s ~/g9mode/bin/g9-mode ~/.local/bin/g9-mode
ln -s ~/g9mode/hammerspoon/g9-mode.lua ~/.hammerspoon/g9-mode.lua
echo 'require("g9-mode")' >> ~/.hammerspoon/init.lua
```

The Hammerspoon module runs `~/.local/bin/g9-mode`, so link the script there even if that folder is not on your `PATH`. Reload the Hammerspoon config afterwards. You can also add this repo to your own dotfiles as a git submodule and link from there.

## Configure

Everything lives in `~/.config/g9-mode/` (or `$XDG_CONFIG_HOME/g9-mode/`).

`display` (required): one line with the monitor's name exactly as BetterDisplay shows it in:

```bash
betterdisplaycli get -identifiers
```

`config`: your modes. Each `[name]` starts a mode (lower-case letters, digits, `-` and `_`; `status`, `list`, `help` and `setup` are commands, so a mode named `setup` fails to load with an error naming the line: rename it), followed by any of these settings:

| Setting | Values | What it does |
| --- | --- | --- |
| `key` | a letter or digit, or a combination like `shift+cmd+W` | the hotkey. A bare key means ctrl+alt+cmd plus that key; a combination uses any of `cmd`, `ctrl`, `alt` (or `option`) and `shift`. A mode without one runs from the command line only |
| `hdr` | `on`, `off` | macOS HDR for the display |
| `refresh` | 24–240 | refresh rate in Hz |
| `profile` | a file name in `~/Library/ColorSync/Profiles`, or an absolute path | ICC profile; not with `hdr = on`, because macOS ignores profiles in HDR |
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

The values above are one monitor's calibration; use your own.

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
- `g9-mode list` prints the modes, their keys and what each sets.
- `g9-mode setup` checks a new install: BetterDisplay's CLI, the display file, BetterDisplay's Combined brightness and software adjustments (it turns them off, restarting BetterDisplay only when it must), a starter config if you have none, DDC and the hotkey wiring. Each step prints `ok:`, `fixed:`, `todo:` or `failed:`, then a list of what is left to do by hand. It exits 1 only if a step failed.
- `g9-mode status` prints HDR, refresh rate, colour profile, and (when DDC works) brightness, contrast, RGB gains and black levels. It doesn't read the config, so it works even when the config has a mistake.
- After editing the config, reload the Hammerspoon config so the hotkeys follow.

## Tests

```bash
bash tests/g9-mode.sh
python3 -B tests/patch_ld.test.py
lua5.4 tests/g9-mode-lua.test.lua
```

They run on any machine with bash, Python 3 and Lua 5.4: `betterdisplaycli` and `uname` are stubbed, and the firmware tests use a synthetic image. To also build from the real stock image, set `G9_STOCK_IMG` to Samsung's 1015.0 zip and `G9_DP_REPO` to your clone of the upstream DP project.

## Credits

The DisplayPort DDC/CI patch, the firmware container parsing and the flashing method come from [zhubaohi/neo-g9-49-dp-ddcci](https://github.com/zhubaohi/neo-g9-49-dp-ddcci), MIT licence, copyright (c) 2026 zhubaohi. `firmware/patch_ld.py` loads its `patch_firmware.py` from your own clone.

## Licence

MIT, see [LICENSE](LICENSE). No Samsung firmware is included; it remains Samsung's property.

## Disclaimer

Not affiliated with Samsung. The scripts only send DDC/CI writes, but the firmware patch replaces code on the monitor: flashing it is at your own risk, and a failed flash can brick it. No warranty of any kind.
