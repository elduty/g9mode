# g9mode

**Hotkeys that switch a Samsung Odyssey Neo G9 49" (G95NA) between Photo, Work and Play from a Mac, covering HDR, refresh rate, ICC profile, monitor RGB, brightness and Local Dimming. Includes a small firmware patch that makes Local Dimming controllable over DDC/CI.**

| Mode | What it sets |
| --- | --- |
| Photo | HDR off, 120 Hz, `G9-Photo.icc`, the Photo RGB gains and brightness, Local Dimming Off |
| Work | HDR off, 120 Hz, `G9-Work.icc`, the Work RGB gains and brightness, Local Dimming Off |
| Play | HDR on, 120 Hz, Local Dimming High; macOS picks the profile |

A calibrated ICC profile is only right at the monitor settings it was measured at, so each SDR mode also puts the monitor's RGB gains and brightness back where they were during calibration.

## Requirements

- macOS.
- [BetterDisplay](https://github.com/waydabber/BetterDisplay) Pro, with CLI access turned on (Settings → Integration), and its CLI: `brew install waydabber/betterdisplay/betterdisplaycli`.
- [Hammerspoon](https://www.hammerspoon.org/) for the hotkeys.
- Over DisplayPort: the DisplayPort DDC/CI firmware patch from [zhubaohi/neo-g9-49-dp-ddcci](https://github.com/zhubaohi/neo-g9-49-dp-ddcci). Stock firmware answers DDC only on HDMI.
- For Local Dimming by DDC: the firmware patch in [`firmware/`](firmware/README.md), which includes the DP patch. Without it the modes tell you which Local Dimming to pick in the OSD.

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

`config` (optional): `key=value` lines. Blank lines and lines starting with `#` are ignored; an unknown key or a bad value is an error that names the line and the key.

```ini
# RGB gains (red green blue) and brightness, each 0-100 on the OSD scale,
# as they were when each profile was calibrated
photo_rgb=50 50 50
photo_brightness=30
work_rgb=50 50 50
work_brightness=45
# patched: the firmware/ patch is installed; off (the default): set Local Dimming in the OSD
local_dimming=patched
```

A value left out is not written, and the mode does not mention it. Without a config the modes only set HDR, refresh rate and profile.

Put the profiles in `~/Library/ColorSync/Profiles` as `G9-Photo.icc` and `G9-Work.icc`. Without `G9-Work.icc`, Work uses `G9-Photo.icc` with the Photo RGB gains (the profile is only valid there) at the Work brightness.

### Finding your RGB and brightness

Set the monitor's RGB gains and brightness where you want them, calibrate, then read them back before you change anything:

```bash
n="$(cat ~/.config/g9-mode/display)"
for vcp in 0x10 0x16 0x18 0x1A; do      # brightness, red, green, blue
  printf '%s: ' "$vcp"; betterdisplaycli get -name="$n" -ddc -vcp="$vcp"
done
```

Write those values into the `photo_*` or `work_*` keys.

## Use

| Hotkey | Command |
| --- | --- |
| ctrl+alt+cmd+P | `g9-mode photo` |
| ctrl+alt+cmd+W | `g9-mode work` |
| ctrl+alt+cmd+G | `g9-mode play` |

Each hotkey shows the mode's one-line result. If a DDC write fails, the mode still applies HDR, refresh rate and profile, and says what to set by hand in the OSD.

`g9-mode status` prints HDR, refresh rate, colour profile, and (when DDC works) brightness and RGB.

## Tests

```bash
bash tests/g9-mode.sh
python3 -B tests/patch_ld.test.py
```

Both run on any machine with bash and Python 3: `betterdisplaycli` and `uname` are stubbed, and the firmware tests use a synthetic image. To also build from the real stock image, set `G9_STOCK_IMG` to Samsung's 1015.0 zip and `G9_DP_REPO` to your clone of the upstream DP project.

## Credits

The DisplayPort DDC/CI patch, the firmware container parsing and the flashing method come from [zhubaohi/neo-g9-49-dp-ddcci](https://github.com/zhubaohi/neo-g9-49-dp-ddcci), MIT licence, copyright (c) 2026 zhubaohi. `firmware/patch_ld.py` loads its `patch_firmware.py` from your own clone.

## Licence

MIT, see [LICENSE](LICENSE). No Samsung firmware is included; it remains Samsung's property.

## Disclaimer

Not affiliated with Samsung. The scripts only send DDC/CI writes, but the firmware patch replaces code on the monitor: flashing it is at your own risk, and a failed flash can brick it. No warranty of any kind.
