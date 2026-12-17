---
name: hdr-profile-on-the-g95na
description: What was measured about HDR on the Neo G9 (G95NA) with a Mac - which ICC profile, which settings have no effect, and how to judge HDR by photo
metadata:
  type: project
---

Settled on 2026-12-15 by comparing phone photos of the monitor:

- macOS applies the assigned ICC profile in HDR too. Display P3 makes the whole screen too red on this monitor. `ITU-2020.icc` (BT.2020) looks the same as the factory profile, and is what `hdr` uses, at brightness 100.
- In HDR, DDC RGB gains change nothing (the monitor seems to keep a separate HDR set that DDC doesn't show), and neither does Color Tone. The picture mode is HDR Standard, Saturation 50.
- Ordinary screenshots can't show HDR. Phone photos work for comparing colour (Dock icons as the reference), not for highlights.

**Why:** Display P3 is what general advice recommends, and it was wrong here; it cost several rounds.

**How to apply:** don't suggest Display P3 or the RGB gains to fix HDR colour. Compare against the factory profile first. See [[modes-the-maintainer-wants]].
