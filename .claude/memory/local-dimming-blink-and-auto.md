---
name: local-dimming-blink-and-auto
description: Why the G95NA blinks when Local Dimming goes on or off, where the firmware does it, and corrected facts about Auto (what the older notes got wrong)
metadata:
  type: project
---

Read from the 1015.0 firmware and emulated on 2026-12-29.

- The blink is stock firmware: when Local Dimming goes Off↔on, the resolver switches the backlight off, starts a 2000 ms timer, writes the settings at once, and switches the backlight on when the timer ends. Low↔High doesn't blink. All seven versions checked (1005.0 to 1015.0) do it. The maintainer sees no blink between `work` and `photo`, which fits (both Off).
- Patch sites (VA): the branch at 0xD0468 (`be` → `ba` skips the blank), the timer value at 0xD04B8 (`0x7D0` → for example 300).
- The dimming coprocessor (Xtensa, code in chunk 11, VA 0x40000000 = chunk offset 0) handles the on/off command 0x20 by storing the mode and copying gain tables. It then sets every zone to the last stored PWM and current level, until zone control takes over. That handler has no wait and no LED driver re-initialisation.
- The real "HDR active" test is the function at 0x4C0A4. `SYS+0x2F4` is a stored service option, not "IsHDR" as the older reverse-engineering notes say.
- Auto can be patched to mean Off in SDR and High in HDR (a stub plus 24 redirected calls), but then every HDR change blinks unless the blink is patched too.

**Why:** the older notes said no small patch for Auto exists and named the wrong HDR flag.

**Since 2026-12-31 (G9MODE-27):** the blink is shortened, not removed: the timer at 0xD04B8 is 300 ms in the flashed image [44DB], and `g9-mode` sends Local Dimming before the HDR switch, so entering HDR blinks once. Removing the blank (0xD0468) is untried.

**How to apply:** the Auto fix is still parked by the maintainer (2026-12-29), so do not re-propose it unasked. The full write-up is in the G9mode Outline collection, Research, 2026-12-29; start there instead of searching again. Flashing needs the maintainer's explicit go-ahead. See [[modes-the-maintainer-wants]].
