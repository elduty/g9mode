# Hardware controls through BetterDisplay: design

Status: approved in chat on 2026-12-14. Ticket: G9MODE-5. Amends `2026-12-14-custom-modes-design.md`.

## Why

Every monitor setting a mode applies should go through BetterDisplay's own control for it. That way BetterDisplay's sliders and keys show what the mode set, as brightness already does, and every control BetterDisplay can drive in hardware can be set per mode.

## Decisions

- Each setting goes through BetterDisplay's hardware (DDC) control, as a percentage. On a G95NA, BetterDisplay's value maps 1:1 onto the monitor's own value. Checked on the monitor on 2026-12-14: `-redHardwareGain` 0.43 matched DDC 0x16 = 43, `-hardwareContrast` 0.5 matched 0x12 = 50, and `-redHardwareBlackLevel` 0.5 matched 0x6C = 50.
- BetterDisplay's software controls (software gain, gamma, contrast, temperature, filters) are never used. They change the picture on top of a calibrated ICC profile.
- Local Dimming stays a raw write to VCP 0xE7. It is this project's firmware command, and BetterDisplay has no control for it.
- Input switching, power off and factory reset are excluded. Switching input would cut off the Mac that pressed the key, and the other two aren't settings.

## Mode settings

The existing settings are unchanged except that `rgb` now goes through BetterDisplay. Three settings are new. All of them are optional.

| Setting | Values | BetterDisplay call |
|---|---|---|
| `brightness` | 0–100 | `-hardwareBrightness=N%` (unchanged) |
| `contrast` | 0–100 | `-hardwareContrast=N%` |
| `rgb` | three of 0–100 | `-redHardwareGain=R%`, `-greenHardwareGain=G%`, `-blueHardwareGain=B%` |
| `black_level` | three of 0–100 | `-redHardwareBlackLevel=R%`, `-greenHardwareBlackLevel=G%`, `-blueHardwareBlackLevel=B%` |
| `volume` | 0–100 | BetterDisplay's hardware volume. The exact CLI form is confirmed on the monitor before the build |
| `local_dimming` | off/auto/low/high | raw `-ddc -vcp=0xE7` (unchanged) |

Order of the monitor writes: RGB gains, black levels, contrast, brightness, volume, Local Dimming. Every write is tried, and a failure is listed in the single "set … by hand" message, as before. The summary names each value, for example `contrast 50, black level 50/50/50, volume 20`.

## Status

`g9-mode status` reads through BetterDisplay too: brightness, contrast, RGB gains and black levels, converted from a fraction back to 0–100. As before, they print as `unavailable` when the reads fail.

## Tests

- The existing CLI logs change only in the RGB lines: three `-…HardwareGain=N%` calls replace the three `-ddc -vcp=0x16/18/1A` writes.
- New tests cover each new setting's call and validation (range, three values for `black_level`), the summary, a failed write in the "by hand" message, and the status reads.
