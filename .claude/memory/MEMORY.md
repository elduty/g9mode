# Memory Index

- [HDR profile on the G95NA](hdr-profile-on-the-g95na.md) — BT.2020, not Display P3 (too red); RGB gains and Color Tone do nothing in HDR; judge by phone photo
- [Modes the maintainer wants](modes-the-maintainer-wants.md) — four modes, no evening mode, a hand pick has no timer, full-screen SDR video uses media-sdr (Local Dimming High), HDR video media-hdr
- [Fast-forward merges only](repo-merges-fast-forward-only.md) — Raven approves but never merges here; the merge command, stacked branches, missing test tools
- [Local Dimming blink and Auto](local-dimming-blink-and-auto.md) — the blink is a stock 2 s backlight-off; patch sites; the real HDR test is 0x4C0A4, not SYS+0x2F4
- [BetterDisplay in HDR](betterdisplay-in-hdr.md) — in HDR its hardware brightness misses the monitor, which keeps its own HDR brightness and gains (gains reach it but HDR ignores them); Local Dimming is shared; test with raw DDC reads
