# Local Dimming over DDC/CI: firmware patch

A builder for a patched firmware image for the **49" Samsung Odyssey Neo G9 (G95NA, `LS49AG95xN`) on firmware `M-A9549GGPA-1015.0` only**. The patched monitor sets and reports Local Dimming over DDC/CI:

| VCP 0xE7 value | Local Dimming |
| --- | --- |
| 0 | Off |
| 1 | Auto |
| 2 | Low |
| 3 | High |

The write makes the same firmware call as the OSD menu, so the monitor behaves as if you had picked the setting there. Other values are ignored, like any VCP code the monitor does not support. A read of 0xE7 returns the current setting, 0 to 3, whether it was set over DDC or in the OSD, with a maximum of 3.

It also shortens the blackout when Local Dimming goes between Off and on, from 2 seconds to 0.3 (see [A shorter blank](#a-shorter-blank-when-local-dimming-goes-on-or-off)).

The image also carries the DisplayPort DDC/CI patch from [zhubaohi/neo-g9-49-dp-ddcci](https://github.com/zhubaohi/neo-g9-49-dp-ddcci), so DDC works over DisplayPort as well as HDMI.

No Samsung firmware is distributed here. You download the stock image from Samsung and build the patched one yourself. The builder refuses any input that is not the exact stock 1015.0 image, and refuses to write any output that does not hash to the images described below.

> Flashing modified firmware can brick the monitor. The Neo G9 has a single flash bank: if an update is interrupted, recovery means opening the monitor and programming its SPI flash chip directly. There is no warranty of any kind. You do this at your own risk.

## Why

Stock firmware has no DDC code for Local Dimming: a full VCP scan shows no value that changes when you change it in the OSD. The stock Auto setting also dims SDR content, which crushes shadows on a panel calibrated for photo work. Without the patch, the only way to get Off for SDR and High for HDR is the OSD, every time.

## How it was found

Static analysis of the stock 1015.0 image (SPARC V8, big-endian; the `Leon2M` main CPU of the Novatek NT68500 scaler), with the container format and DP patch site from the upstream project. Addresses below are virtual addresses in chunk 5; the file offset is VA + `0x2AF60`.

- The DDC/CI SET handler dispatches through a 256-entry jump table at `0xB174`. Brightness (`0x10`), the RGB gains and the other picture controls each call `SetOsdValue(id, value, flag)` at `0xC8E48`, the same function the OSD menu uses, so a DDC write and an OSD change are the same thing to the firmware.
- Local Dimming is OSD item `0x5F`. Its setter (`0xC9120`) stores the value, applies per-value tuning, and re-runs the Local Dimming resolver (`0xD00E4`). The OSD menu steps through it with `SetOsdValue(0x5F, v, 1)` (at `0x42DB4`), wrapping 3 back to 0, and the setter has separate code for each of 0 Off, 1 Auto, 2 Low and 3 High.
- Why Auto dims SDR: under Auto the resolver checks for HDR first, but for SDR it also consults further input probes (FreeSync/colour metadata), and if any of them trips it picks a dimming state. There is no "SDR means off" branch.
- No space in the image could be proven free for new code, so the patch reuses an existing handler. VCP `0xE7` is an engineering SET code (it toggles one scaler register bit) that no normal tool sends. Its handler at `0xC158` is reachable only through its own jump-table slot: the instruction before it is an unconditional branch, the only branch into its body from elsewhere is its own tail, and nothing at boot runs it.

The first 11 instructions of that handler become the new SET body:

```text
c158  d00c6004  ldub  [%l1+4], %o0       ! SH (high byte of the value)
c15c  80a22000  cmp   %o0, 0
c160  12bfffb1  bne   0xc024             ! SH != 0: ignore, like an unsupported VCP
c164  d20c6005  ldub  [%l1+5], %o1       ! (delay) SL (low byte)
c168  80a26003  cmp   %o1, 3
c16c  18bfffae  bgu   0xc024             ! SL > 3: ignore
c170  9010205f  mov   0x5f, %o0          ! (delay) OSD item: Local Dimming
c174  4002f335  call  0xc8e48            ! SetOsdValue(0x5f, SL, 1)
c178  94102001  mov   1, %o2             ! (delay) flag 1, as the OSD menu
c17c  10bfffca  ba    0xc0a4             ! the SET success path other handlers use
c180  1b2a00df  sethi 0x2a00df, %o5      ! (delay) the base that path expects
```

The readback lives in the next 7 instructions of the old handler, which the new body leaves unreachable: the old handler was the only code that reached them, including through its own path at `0xCE30`, and nothing else branches into them or points at them. The GET handler dispatches through a second jump table at `0xB560`, where `0xE7` had the default "unsupported" entry. The new handler is the stock GET handler of `0xDC` (at `0xD3B4`) with the Local Dimming item, and slot `0xE7` now points at it:

```text
c184  92102003  mov   3, %o1
c188  d22fbfaf  stb   %o1, [%fp-0x51]    ! maximum 3
c18c  c02fbfab  stb   %g0, [%fp-0x55]    ! result: supported
c190  c02fbfae  stb   %g0, [%fp-0x52]    ! maximum, high byte
c194  c02fbfb0  stb   %g0, [%fp-0x50]    ! current, high byte
c198  108003ed  ba    0xd14c             ! GET 0xDC's tail: GetOsdValue(%o0) into the reply
c19c  9010205f  mov   0x5f, %o0          ! (delay) OSD item: Local Dimming
```

`GetOsdValue(0x5F)` (`0xC85D8`) returns the byte the Local Dimming setter stores, which the OSD menu reads too.

The rest of the old handler stays in place, unreachable. The new SET body was also run in an emulator with `SetOsdValue` stubbed: SL 0 to 3 calls it with `(0x5F, SL, 1)` and continues to the success path; other SL or SH values go to the unsupported path without calling anything. The readback was run in an emulator from the GET jump table through the real `GetOsdValue` to the reply path: for each stored setting 0 to 3 it reports "supported", maximum 3 and that value, while stock firmware reports 0xE7 as unsupported and GET `0xDC` is unchanged.

### A shorter blank when Local Dimming goes on or off

Stock firmware blacks the screen out for 2 seconds whenever Local Dimming changes between Off and any other setting (Low ↔ High doesn't). The Local Dimming resolver (`0xD00E4`) switches the backlight off (`call 0xA1794` at `0xD04A0`), sets a flag (`0xA8038B43`), starts timer `0x15` with 2000 ms, and writes the new settings at once. Each later run of the resolver checks the timer (`0xD0554`), and once it has expired switches the backlight on (`0xA1620`) and clears the flag. The flag and timer `0x15` are used nowhere else in the image.

The patch changes only the timer's length, the delay-slot instruction of the timer call:

```text
d04b4  7fffae8a  call  0xbbedc           ! start timer 0x15
d04b8  921027d0  mov   0x7d0, %o1        ! stock: 2000 ms
d04b8  9210212c  mov   0x12c, %o1        ! patched: 300 ms
```

The backlight still goes off in the same way, for 300 ms instead of 2000. In the emulator, Off → High and High → Off still switch the backlight off and start timer `0x15`, now with 300; Low → High and High → High still don't blank. Not removing the blank altogether (the branch at `0xD0468`) is deliberate: the dimming coprocessor's settle time after Off ↔ on has not been measured, and the blank may be hiding it.

### What changes in the file

66 bytes, all inside chunk 5:

- 1 byte at file `0x0CC48F`, `0x50` to `0x52`: the upstream DP patch.
- 34 bytes in file `0x0370B8`..`0x0370E3`: the new SET handler (11 words; some bytes happen to be unchanged).
- 27 bytes in file `0x0370E4`..`0x0370FF`: the GET handler (7 words).
- 2 bytes at file `0x03685E`..`0x03685F`: GET slot `0xE7`, `0x0000CA04` to `0x0000C184`.
- 2 bytes at file `0x0FB41A`..`0x0FB41B`, `0x27D0` to `0x212C`: the blank's timer, 2000 to 300 ms.

On 1015.0 the container uses sentinel checksums for chunks 5 to 8, so no header changes. The only integrity check is the updater's whole-file 16-bit byte sum, which goes in the filename. The builder checks the stock bytes at every site it reads or writes (the handler, the words on either side, the jump-table slots, the GET tail it branches into, the first word of each function it branches to, the seven words of the blank) and stops on any mismatch.

| File | sum16 | SHA-256 |
| --- | --- | --- |
| stock `M-A9549GGPA-1015.0` | `4063` | `afbfdde1a39b894ec2f0807a204518e474a67aa4e8a3be326dd6416d066787e1` |
| DP + Local Dimming + 300 ms blank `M-A9549GGPA-0000.0[44DB].img` | `44DB` | `128af4c74de5e9b375d800fd2c9489419bab946b160c00e3311b92961f8aa956` |
| DP + Local Dimming, stock blank (rollback) `M-A9549GGPA-0000.0[4585].img` | `4585` | `b210493a390b21a0b37948fd80b4ede427132d974e1190ada803cdd97ba72052` |
| DP only (rollback) `M-A9549GGPA-0000.0[4065].img` | `4065` | `70b3e49b45a9c6f9cf300834d4abe50454a7baefaf653f1bb206266f7dd4cd53` |

The DP-only image is byte-identical to the one the upstream project publishes for 1015.0.

## Build

You need Python 3 (standard library only) and a clone of the upstream project, whose container parser the builder reuses:

```bash
git clone https://github.com/zhubaohi/neo-g9-49-dp-ddcci
```

Download the 1015.0 firmware zip from Samsung (the link is in the upstream README's version table), then:

```bash
python3 -I firmware/patch_ld.py --dp-repo path/to/neo-g9-49-dp-ddcci path/to/M-A9549GGPA.zip
```

It accepts the zip or the `.img` inside it, and writes:

- `build/M-A9549GGPA-0000.0[44DB].img`: DP + Local Dimming + 300 ms blank
- `build/rollback_ld/M-A9549GGPA-0000.0[4585].img`: DP + Local Dimming with the stock 2 s blank, the image earlier versions of this builder wrote
- `build/rollback_dp_only/M-A9549GGPA-0000.0[4065].img`: DP only

`--out DIR` changes the output directory. Check the SHA-256 against the table above before flashing.

## Flash

The same way as the upstream DP patch (see its README for the details and the recovery notes):

1. Quick-format a USB stick as FAT32 (MBR).
2. Copy only `M-A9549GGPA-0000.0[44DB].img` to its root. Keep the name exactly: version `0000.0` makes the updater accept it whatever is installed, and `[44DB]` is the checksum it verifies before it writes anything.
3. Plug it into the monitor's service USB port, then OSD → **Support** → **Software Update**.
4. Do not cut power or pull the stick until the monitor restarts by itself.

## Test

With [BetterDisplay](https://github.com/waydabber/BetterDisplay)'s CLI:

```bash
betterdisplaycli set -name="<your display>" -ddc -vcp=0xE7 -value=0   # Off
betterdisplaycli set -name="<your display>" -ddc -vcp=0xE7 -value=3   # High
betterdisplaycli get -name="<your display>" -ddc -vcp=0xE7             # 3
```

Open the OSD after each write: its Local Dimming setting should show the value you sent. Going from 0 to 3 or back blacks the screen out for about 0.3 s instead of 2; from 2 to 3 it doesn't blank at all. Change it in the OSD and read again: the read should follow. Then use `local_dimming = off|auto|low|high` in your `g9-mode` modes.

## Roll back

- To keep Local Dimming over DDC but go back to the stock 2 s blank, flash `rollback_ld/M-A9549GGPA-0000.0[4585].img` the same way.
- To keep DP DDC but drop the Local Dimming change, flash `rollback_dp_only/M-A9549GGPA-0000.0[4065].img` the same way.
- To return to stock, use the upstream project's stock rollback image (its `patch_firmware.py` writes one), or a later Samsung release.

## Limits

- Firmware 1015.0 only. The builder stops on any other image.
- The old 0xE7 behaviour (an engineering toggle of one scaler register bit) is gone.
- DDC can set Local Dimming in picture modes where the OSD greys it out; the monitor recomputes it on the next mode change.
- A value set over DDC survives a power cycle (confirmed on a G95NA, 1015.0): it goes through the same save path as the OSD and the DDC brightness control. `g9-mode` sets it on every mode switch anyway.

## Credits

The container parsing, the DP patch and the flashing method are from [zhubaohi/neo-g9-49-dp-ddcci](https://github.com/zhubaohi/neo-g9-49-dp-ddcci), MIT licence, copyright (c) 2026 zhubaohi. The builder loads that project's `patch_firmware.py` from your clone; no code from it is copied here. Samsung firmware images remain the property of Samsung Electronics Co., Ltd.
