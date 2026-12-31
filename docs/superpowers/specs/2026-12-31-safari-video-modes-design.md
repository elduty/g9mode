# Full-screen video modes in Safari: design

G9MODE-26. Approved 2026-12-31; Raven's review of PR #29 folded in (unknown answers, embedded players, the two Safari permissions, what the setting exposes).

## Intent

`film` and `hdr` were Plex modes. The maintainer wants them to mean "full-screen SDR video" and "full-screen HDR video", so that a full-screen YouTube video in Safari lands on the right one by itself. They are renamed `media-sdr` and `media-hdr` to say so.

## Goals

- Safari full screen with a video in it switches to the SDR media mode, or to the HDR media mode when the video is HDR.
- HDR is decided before switching, so an SDR video never blacks the screen out twice.
- Plex keeps working as it does.

## Non-goals

- Other browsers, and other apps besides Plex.
- HDR detection on sites other than YouTube: their full-screen video counts as SDR for now. A generic check of the site's HLS or DASH format list is a possible follow-up.

## Anti-goals

- A full-screen web page with no video switching modes.
- Switching to HDR first to find out (a double blackout for every SDR video).

## Approaches

- **A. Read what the page knows (picked).** Hammerspoon runs a small script in Safari's tab through AppleScript. YouTube's player response lists every format the video has, HDR ones included, even while the G9 is in SDR. Smallest addition, fits the existing 2-second Plex polling, needs no extra blackout.
- **B. HDR first, then read the playing frame's colour space.** Works on any non-DRM site, but blacks out twice for SDR video and can't read DRM video at all.
- **C. Window title contains "HDR".** No setup, misses most HDR videos.
- **D. A Safari Web Extension.** Same answer as A for far more to build and sign.

Evidence for A: a probe on the maintainer's Mac on 2026-12-31, with macOS HDR off (`matchMedia('(dynamic-range: high)')` false):

- HDR video: `adaptiveFormats` held `COLOR_TRANSFER_CHARACTERISTICS_SMPTEST2084` and labels like `2160p60 HDR`.
- SDR video: only `COLOR_TRANSFER_CHARACTERISTICS_BT709`; labels included `1080p60 Premium`, so labels are not a reliable signal: decide on the transfer value.
- YouTube puts the whole document full screen (`document.fullscreenElement` is `<html>`), not the player.

## Decided

- Modes renamed in the README example, modes table and memory: `film` → `media-sdr`, `hdr` → `media-hdr`. Hotkeys F and H stay. The lower-case mode-name rule stays.
- New rule marker `(full screen video)`, Safari only (a config error for any other app, as `(HDR film)` is for anything but Plex): Safari is full screen in front **and** the tab's full-screen element is a `<video>`, an `<iframe>` (an embedded player, whose video the page can't see), or contains a `<video>`. Paused counts, as with Plex.
- `(HDR film)` is renamed `(HDR video)`; `(HDR film)` keeps working as an alias. It covers Plex (log, as now) and Safari (page check).
- Safari check, one answer per poll: `none` (no full-screen video), `sdr`, `hdr` or `unknown`. On a YouTube page, `hdr` when any entry of `movie_player.getPlayerResponse().streamingData.adaptiveFormats` has `colorInfo.transferCharacteristics` of `SMPTEST2084` or `ARIB_STD_B67` (HLG), `sdr` when the list has entries and none is HDR, and `unknown` when the player or its list isn't there yet (autoplay loading the next video). Other sites give `sdr`.
- `unknown`, or a Safari call that fails, keeps the last answer for this full-screen session, so one missed poll never switches `media-hdr` → `media-sdr` and back (two blackouts). With no answer yet in the session, `unknown` counts as an SDR video (the page did say it has one), and a failed call counts as `none`: a failure says nothing about whether there is a video, so a full-screen page never switches when Safari can't be asked. The session ends when Safari leaves full screen or the front.
- Polling: every 2 seconds, only while Safari is full screen in front, same as Plex. Autoplay to the next video is re-decided by the next poll.
- A failing Safari call shows one alert per Hammerspoon load, naming the cause from the error: Safari's "Allow JavaScript from Apple Events" (Develop menu) is off, or macOS Automation permission for Hammerspoon to control Safari is missing (System Settings → Privacy & Security → Automation), or else the error text. `g9-mode setup`, when the config has a Safari rule, checks the same and says which one is missing.
- The README and the setup message say what the Safari setting exposes: any app allowed to control Safari can then run script in any tab, logged-in sites included; it is needed only for the Safari rules.
- Maintainer's config:

  ```ini
  [media-sdr]
  apps = Plex (full screen), Safari (full screen video)

  [media-hdr]
  apps = Plex (HDR video), Safari (HDR video)
  ```

## Left to the builder

- How setup tells whether Apple Events JavaScript is on (a trivial `do JavaScript` on a tab, or Safari's defaults key).
- Open, to check on the Mac after the build: whether YouTube moves to its HDR stream by itself once HDR turns on, or needs a reload.
