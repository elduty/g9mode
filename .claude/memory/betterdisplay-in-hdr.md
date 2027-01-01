---
name: betterdisplay-in-hdr
description: In HDR, BetterDisplay's hardware brightness doesn't reach the G95NA (its RGB gains do, but HDR ignores them); the monitor keeps its own HDR brightness and gains; Local Dimming is shared
metadata:
  type: project
---

Measured on the maintainer's G95NA (firmware [44DB]) on 2026-12-31 with raw DDC reads (`betterdisplaycli get -ddc -vcp=...`):

- In HDR, BetterDisplay's `-hardwareBrightness` doesn't reach the monitor: BetterDisplay reports what it was last told, the monitor stays where it was. Raw DDC VCP 0x10 writes do reach it.
- The monitor keeps a separate, remembered brightness for HDR. A value set in SDR does not carry over.
- Local Dimming (VCP 0xE7) is one setting across SDR and HDR: set in SDR, it reads the same in HDR.
- RGB gains (2027-01-01, G9MODE-29): BetterDisplay's writes do reach the monitor in HDR, and the monitor keeps separate HDR gains (50/50/50), but cutting red from 50 to 20 in HDR changed nothing visible. The HDR picture mode ignores gains.
- One read 3 s after an HDR switch once returned a stale value (35); it didn't reproduce. Treat a read right after an HDR switch with suspicion.

**Why:** these explained G9MODE-27 (Local Dimming moved before the HDR switch) and G9MODE-28 (HDR modes also write brightness over DDC, and check/status read it raw in HDR).

**How to apply:** test a monitor assumption with a value the other state has never had, and read it back raw over DDC, never through BetterDisplay's own value. The RGB gains note in [[hdr-profile-on-the-g95na]] holds: the monitor ignores them in HDR. See [[hdr-profile-on-the-g95na]].
