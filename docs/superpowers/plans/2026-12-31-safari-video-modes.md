# Full-screen Safari video modes: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Full-screen video in Safari switches to an SDR or HDR media mode, with HDR decided from YouTube's format list before anything switches.

**Architecture:** `bin/g9-mode` learns two rule markers, `(full screen video)` (Safari only) and `(HDR video)` (Plex or Safari; `(HDR film)` is its alias), and passes them through `g9-mode list`. The Hammerspoon module parses them, and while Safari is full screen in front it runs a small page script in the front tab through `hs.osascript.javascript` every 2 seconds, the way it already reads Plex's log. `g9-mode setup` checks that Safari lets it run that script.

**Tech Stack:** bash (`bin/g9-mode`), Lua 5.4 for Hammerspoon (`hammerspoon/g9-mode.lua`), JXA through `osascript`, the existing stubbed test suites.

**Spec:** `docs/superpowers/specs/2026-12-31-safari-video-modes-design.md`

## Global Constraints

- The repo is public: no hostnames, IPs or personal details in code, tests or docs.
- Commits: subject starts with `G9MODE-26: `, no Co-Authored-By line, the clone's no-reply identity.
- Mode names stay lower-case (`^[a-z0-9][a-z0-9_-]*$`); the docs' modes are `media-sdr` (key F) and `media-hdr` (key H).
- HDR transfer values: `SMPTEST2084` or `ARIB_STD_B67`, matched inside `colorInfo.transferCharacteristics` (YouTube prefixes them with `COLOR_TRANSFER_CHARACTERISTICS_`).
- The Safari bundle ID is `com.apple.Safari`; the Plex one stays `tv.plex.desktop`.
- Polling interval: the existing `M.film_every` (2 s); nothing is read unless the app is full screen in front and has a matching rule.
- Tests: `bash tests/g9-mode.sh`, `bash tests/g9-mode-setup.sh`, `lua5.4 tests/g9-mode-lua.test.lua`, `shellcheck -S warning bin/g9-mode tests/*.sh`. `lua5.4` and `shellcheck` may be missing locally: `apt-get download` plus `dpkg -x` into the scratchpad.

## Review Focus

- **A YouTube page whose player hasn't loaded the next video yet** (autoplay): the poll answers `unknown` and the mode must stay; covered in Task 3 ("unknown keeps hdr").
- **Safari leaves full screen and comes back with an SDR video**: the session's last answer must not carry over; Task 3 ("a new session forgets the last answer").
- **Safari can't be asked at all** (setting off): a full-screen page must not switch; Task 3 ("a failure with no earlier answer counts as no video").
- **The page script's permission is revoked mid-session**: the alert shows once, not every 2 s; Task 3 ("one alert per load").
- **A Safari window that fills the screen but isn't full screen with a video** (a full-screen web page): stays on the fallback mode; Task 3 ("a full-screen page without video").
- **An old config with `Plex (HDR film)`** keeps loading and switching; Task 1 ("HDR film is an alias") and Task 2 (parses as hdr).

---

### Task 1: The script accepts `(full screen video)` and `(HDR video)`

**Files:**
- Modify: `bin/g9-mode:30-45` (header comment for `apps`), `bin/g9-mode:228-272` (`app_rules`)
- Test: `tests/g9-mode.sh` (next to the `apps_are`/`rejects` lines around 198-223)

**Interfaces:**
- Produces: the fourth `g9-mode list` field holds items normalised to `<name> (full screen)`, `<name> (full screen video)` or `<name> (HDR video)`; `(HDR film)` never appears in the output.

- [ ] **Step 1: Write the failing tests** (in `tests/g9-mode.sh`, same helpers as the neighbours)

```bash
apps_are "a full-screen video rule is normalised" "safari ( full  SCREEN video )" "safari (full screen video)"
apps_are "a full-screen video rule with Safari's bundle ID" "com.apple.Safari (full screen video)" "com.apple.Safari (full screen video)"
apps_are "an HDR video rule for Plex" "Plex (HDR video), Plex (full screen)" "Plex (HDR video), Plex (full screen)"
apps_are "an HDR video rule for Safari" "Safari (HDR video)" "Safari (HDR video)"
apps_are "HDR film is an alias of HDR video" "plex ( hdr  FILM )" "plex (HDR video)"
rejects "a full-screen video rule for another app" "only works for Safari" "[p]" "apps = IINA (full screen video)" "${FALLBACK_MODE[@]}"
rejects "an HDR video rule for another app" "only works for Plex and Safari" "[p]" "apps = IINA (HDR video)" "${FALLBACK_MODE[@]}"
rejects "an HDR film rule for another app" "only works for Plex and Safari" "[p]" "apps = IINA (HDR film)" "${FALLBACK_MODE[@]}"
rejects "HDR film and HDR video for one app" "also [a]" "[a]" "apps = Plex (HDR film)" "[b]" "apps = plex (HDR video)" "${FALLBACK_MODE[@]}"
```

Update the existing lines 201-202 and 218-221 to expect `(HDR video)` and the new message.

- [ ] **Step 2: Run them to see them fail**

Run: `bash tests/g9-mode.sh 2>&1 | grep FAIL`
Expected: the new lines FAIL.

- [ ] **Step 3: Extend the bracket `case` in `app_rules`**

`"full screen video"` is allowed for an empty name, `safari` or `com.apple.safari` (compared lower-case), otherwise `printf "(full screen video) only works for Safari (com.apple.Safari), not '%s'"`. `"hdr film"|"hdr video"` is allowed for empty, `plex`, `tv.plex.desktop`, `safari` or `com.apple.safari`, otherwise `printf "(HDR video) only works for Plex and Safari, not '%s'"`; both normalise to ` (HDR video)`. The unknown-word message lists `(full screen)`, `(full screen video)`, `(HDR video)`. The header comment names the three markers in one line each.

- [ ] **Step 4: Run the tests and shellcheck**

Run: `bash tests/g9-mode.sh && shellcheck -S warning bin/g9-mode`
Expected: all PASS, no shellcheck output.

- [ ] **Step 5: Commit**

```bash
git add bin/g9-mode tests/g9-mode.sh
git commit -m "G9MODE-26: script: (full screen video) for Safari, (HDR video) for Plex and Safari"
```

### Task 2: The module parses and picks video rules

**Files:**
- Modify: `hammerspoon/g9-mode.lua:53-65` (`parse_rules`), `:121-140` (`find_rule`, `M.pick`), `:225-228` (`context`)
- Test: `tests/g9-mode-lua.test.lua` (sections "rules: parse", "rules: pick", "automatic: HDR films")

**Interfaces:**
- Consumes: Task 1's normalised list field.
- Produces: rule `{app=, full=, hdr=, video=}` (booleans); app `{name=, bundle=, full=, hdr=, video=}`; `M.pick(modes, app)` order: HDR rule (needs `app.full and app.hdr`), then video rule (needs `app.full and app.video`), then full-screen rule (needs `app.full`), then plain rule, then the fallback. `context(app)` appends `" video"` when `app.video`.

- [ ] **Step 1: Write the failing tests**

```lua
modes = M.parse("media-hdr\t\tx\tPlex (HDR video), Safari (HDR video)\n"
  .. "media-sdr\t\tx\tPlex (full screen), Safari (full screen video)\n"
  .. "work\t\tx\teverything else\n")
check("an HDR video rule is parsed", modes[1].rules[2].app == "safari" and modes[1].rules[2].hdr and not modes[1].rules[2].video)
check("a full-screen video rule is parsed", modes[2].rules[2].app == "safari" and modes[2].rules[2].video and not modes[2].rules[2].full)
local function web(full, video, hdr) return M.pick(modes, { name = "Safari", bundle = "com.apple.Safari", full = full, video = video, hdr = hdr }) end
check("Safari full screen with an HDR video", web(true, true, true) == "media-hdr")
check("Safari full screen with an SDR video", web(true, true, false) == "media-sdr")
check("a full-screen page without video", web(true, false, false) == "work")
check("a video in a window", web(false, true, false) == "work")
check("Plex still picks by full screen", M.pick(modes, { name = "Plex", bundle = "", full = true, hdr = false }) == "media-sdr")
```

The FILMS list in "automatic: HDR films" changes `plex (HDR film)` to `plex (HDR video)`; its assertions stay.

- [ ] **Step 2: Run to see them fail**

Run: `lua5.4 tests/g9-mode-lua.test.lua | grep FAIL`
Expected: the new checks FAIL.

- [ ] **Step 3: Implement**

`parse_rules` matches the three suffixes `(full screen)`, `(full screen video)`, `(HDR video)`. `find_rule(modes, app, full, hdr, video)` compares all three flags. `M.pick` follows the order above. Update the comment at the top of the file (`(HDR film)` → `(HDR video)`, and Safari).

- [ ] **Step 4: Run the Lua tests**

Run: `lua5.4 tests/g9-mode-lua.test.lua | tail -3`
Expected: no FAIL lines.

- [ ] **Step 5: Commit**

```bash
git add hammerspoon/g9-mode.lua tests/g9-mode-lua.test.lua
git commit -m "G9MODE-26: module: parse and pick (full screen video) and (HDR video)"
```

### Task 3: The module reads Safari's front tab

**Files:**
- Modify: `hammerspoon/g9-mode.lua` (new `M.safari_page`, `read_safari`, changes to `front`, `watch_film` → `watch_reader`, `check`, `M.start`)
- Test: `tests/g9-mode-lua.test.lua` (stub `hs.osascript` in `fresh()`; new section "automatic: Safari")

**Interfaces:**
- Consumes: Task 2's rules, `find_rule`, `M.pick`, `context`.
- Produces:
  - `M.safari_page` (string): the page script; returns `"none"`, `"sdr"`, `"hdr"` or `"unknown"`.
  - `M.safari_cause(text) -> string`: the alert text for a failed call.
  - `read_safari() -> "none"|"sdr"|"hdr"` (local): one poll with the session rule applied (unknown → last or sdr; failure → last or none).
  - `front()` sets `found.reader = "plex"` (with `found.pid`, as now) or `"safari"`, and for Safari `found.video`, `found.hdr`.

- [ ] **Step 1: Add the stub and write the failing tests**

In `fresh()`: `osascript = { javascript = function(src) rec.osa_src = src; local a = rec.osa or { true, "none" }; return a[1], a[2], a[3] end }`. A Safari list: `media-hdr … Safari (HDR video)`, `media-sdr … Safari (full screen video)`, `work … everything else`; `TAB = app("Safari", { full = true, bundle = "com.apple.Safari" })`, `PAGE = app("Safari", { bundle = "com.apple.Safari" })`. Checks, each starting from a loaded module with work on:

```lua
rec.osa = { true, "hdr" };  ... go(TAB); wait()
check("an HDR video switches to media-hdr", last_args() == "--auto 4 media-hdr")
rec.osa = { true, "sdr" }  -> check("an SDR video switches to media-sdr", ... "media-sdr")
rec.osa = { true, "none" } -> check("a full-screen page without video stays in work", autos() == 0)
go(PAGE) -> check("Safari in a window isn't asked", rec.osa_src == nil and not rec.every)
check("the page script is run in Safari's front tab", rec.osa_src:find('Application("Safari")', 1, true) and rec.osa_src:find("currentTab", 1, true))
check("the page script's backslashes survive the wrapper", rec.osa_src:find("youtube\\\\.com", 1, true))
-- media-hdr on, polling:
check("Safari is asked every 2 s", rec.every and rec.every.sec == 2)
rec.osa = { true, "unknown" }; look(); -> check("unknown keeps hdr", not armed())
rec.osa = { false, nil, { OSAScriptErrorMessageKey = "boom" } }; look(); -> check("a failed call keeps hdr", not armed())
rec.osa = { true, "sdr" }; look(); wait() -> check("the next video in SDR switches", last_args():find("media%-sdr$"))
-- session:
hdr, then go(WEB), then rec.osa = { true, "unknown" }; go(TAB) -> check("a new session forgets the last answer", last_args():find("media%-sdr$"))
-- alerts:
rec.osa = { false, nil, { OSAScriptErrorMessageKey = "You must enable 'Allow JavaScript from Apple Events' in the Developer section of Safari Settings to use 'do JavaScript'." } }
  -> check("a failure with no earlier answer counts as no video", autos() == 0); check("the alert names the Safari setting", alerted("Allow JavaScript from Apple Events"))
  look(); look() -> check("one alert per load", #rec.alerts == 1)
{ OSAScriptErrorNumberKey = -1743, OSAScriptErrorMessageKey = "Not authorized to send Apple events to Safari." }
  -> check("a missing Automation permission is named", alerted("Automation"))
-- Plex untouched:
check("Plex HDR still works", ...)  -- the existing "automatic: HDR films" section passes unchanged
```

`look()` is the existing helper that fires `rec.every`.

- [ ] **Step 2: Run to see them fail**

Run: `lua5.4 tests/g9-mode-lua.test.lua | grep FAIL`
Expected: the Safari checks FAIL.

- [ ] **Step 3: Write `M.safari_page`**

One line, single quotes only inside, so it can be embedded in a double-quoted JXA string:

```js
(function(){var f=document.fullscreenElement||document.webkitFullscreenElement;if(!f)return 'none';var t=f.tagName;if(t!=='VIDEO'&&t!=='IFRAME'&&!f.querySelector('video'))return 'none';if(!/(^|\.)youtube\.com$/.test(location.hostname))return 'sdr';try{var p=document.getElementById('movie_player'),r=p&&p.getPlayerResponse&&p.getPlayerResponse(),a=r&&r.streamingData&&r.streamingData.adaptiveFormats;if(!a||!a.length)return 'unknown';for(var i=0;i<a.length;i++){var c=a[i].colorInfo&&a[i].colorInfo.transferCharacteristics||'';if(/SMPTEST2084|ARIB_STD_B67/.test(c))return 'hdr';}return 'sdr';}catch(e){return 'unknown';}})()
```

The JXA wrapper: `var s = Application("Safari"); s.doJavaScript("<page>", { in: s.windows[0].currentTab() })`, where `<page>` is `M.safari_page` escaped as a JavaScript string literal: every `\` doubled first, then every `"` as `\"`. Without that, JXA turns `\.` into `.` and the hostname check also matches hosts like `notyoutube.com`.

- [ ] **Step 4: Implement `M.safari_cause`, `read_safari`, and the `front`/polling changes**

- `M.safari_cause(text)`: text containing `Allow JavaScript from Apple Events` → `turn on Safari's Develop → Allow JavaScript from Apple Events (it lets apps allowed to control Safari run script in any tab)`; containing `-1743` or `Not authorized` → `allow Hammerspoon to control Safari in System Settings → Privacy & Security → Automation`; else the text itself. The error text is every string and number value of the third return value joined with spaces.
- `read_safari()`: `auto.page = { last = nil, warned = false }` is created in `M.start`. A result of `"none"` returns `"none"` and clears `last`; `"sdr"`/`"hdr"` is stored in `last` and returned; `"unknown"` returns `last or "sdr"`; a failure returns `last or "none"`. A failure calls `hs.alert.show("g9-mode: can't read Safari: " .. M.safari_cause(text), 8)` once, tracked by `auto.page.warned`, which stays set until the module loads again.
- `front()`: for a full-screen app whose bundle (lower-case) is `com.apple.safari` and that has an HDR or video rule (`find_rule(auto.modes, found, false, true, false) or find_rule(auto.modes, found, false, false, true)`), set `found.reader = "safari"`, `local a = read_safari()`, `found.video = a ~= "none"`, `found.hdr = a == "hdr"`. Any front app that isn't a full-screen Safari clears `auto.page.last` (the session ends). The Plex branch sets `found.reader = "plex"`.
- `watch_film(pid)` becomes `watch_reader(app)`: stops the old timer; for `"plex"` it keeps today's behaviour; for `"safari"` it polls every `M.film_every` and calls `schedule(false)` when `read_safari()` differs from the last answer it saw. `check()` calls `watch_reader(app)`.

- [ ] **Step 5: Run the Lua tests**

Run: `lua5.4 tests/g9-mode-lua.test.lua | tail -3`
Expected: no FAIL lines; the Plex sections unchanged.

- [ ] **Step 6: Commit**

```bash
git add hammerspoon/g9-mode.lua tests/g9-mode-lua.test.lua
git commit -m "G9MODE-26: module: full-screen Safari video, HDR from YouTube's format list"
```

### Task 4: Setup checks Safari

**Files:**
- Modify: `bin/g9-mode` (`setup_cmd`, a new step 7 after the hotkeys step, about line 667)
- Test: `tests/g9-mode-setup.sh` (osascript stub, new section "setup: Safari")

**Interfaces:**
- Consumes: Task 1's normalised `MODE_APPS` (the config is loaded the way the other steps read it).

- [ ] **Step 1: Extend the osascript stub and write the failing tests**

The stub prints `$G9T_OSA_OUT` to stdout and `$G9T_OSA_ERR` to stderr when set and exits `${G9T_OSA_RC:-0}`; `fresh` unsets the three. Tests, each with a config whose mode has `apps = Safari (full screen video)` plus a fallback mode:

| Stub | Expected line |
| --- | --- |
| out `ok` | `ok:` and `Safari` |
| err `… Allow JavaScript from Apple Events …`, rc 1 | `todo:` naming `Develop → Allow JavaScript from Apple Events` and `any tab` |
| err `… (-1743)`, rc 1 | `todo:` naming `Automation` and `Hammerspoon` |
| out `notrunning` | `todo:` with `open a Safari window and run setup again` |
| out `nowindow` | the same todo |
| config without Safari rules | no line mentioning Safari, and `osascript.log` empty |

- [ ] **Step 2: Run to see them fail**

Run: `bash tests/g9-mode-setup.sh 2>&1 | grep FAIL`
Expected: the Safari lines FAIL.

- [ ] **Step 3: Implement step 7**

Only when some `MODE_APPS` entry matches `safari (` or `com.apple.safari (` (lower-case). One call:

```bash
osascript -l JavaScript -e 'var s = Application("Safari"); if (!s.running()) "notrunning"; else if (!s.windows.length) "nowindow"; else { s.doJavaScript("1", { in: s.windows[0].currentTab() }); "ok" }'
```

`ok` → `say ok: "Safari runs g9-mode's page script from this terminal; Hammerspoon's own Automation permission is checked on its first Safari poll, which names it in an alert if missing"`: setup runs `osascript` as the terminal, so it can't test Hammerspoon's permission. Stderr with `Allow JavaScript from Apple Events` → `say todo: "turn on Safari's Develop → Allow JavaScript from Apple Events for the Safari rules; it lets any app allowed to control Safari run script in any tab, logged-in sites included"`. `-1743`/`Not authorized` → `say todo: "allow Terminal and Hammerspoon to control Safari (System Settings → Privacy & Security → Automation)"`. `notrunning`/`nowindow` → `say todo: "open a Safari window and run setup again to check that Safari runs g9-mode's page script"`. Anything else → `say todo:` with the error text.

- [ ] **Step 4: Run setup tests and shellcheck**

Run: `bash tests/g9-mode-setup.sh && shellcheck -S warning bin/g9-mode tests/g9-mode-setup.sh`
Expected: all PASS, no output from shellcheck.

- [ ] **Step 5: Commit**

```bash
git add bin/g9-mode tests/g9-mode-setup.sh
git commit -m "G9MODE-26: setup: check that Safari runs the page script"
```

### Task 5: Docs and memory

**Files:**
- Modify: `README.md` (intro table, example config, the film paragraph, Automatic switching, the `setup` bullet), `.claude/memory/modes-the-maintainer-wants.md`, `.claude/memory/MEMORY.md` (its index line for the modes note)

- [ ] **Step 1: README**

- Table and example: `film` → `media-sdr` ("full-screen SDR video: the photo calibration with Local Dimming High and a lower brightness"), `hdr` → `media-hdr` ("full-screen HDR video"); `apps` as in the spec's maintainer config.
- Automatic switching: `(full screen video)` (Safari only; counts when the full-screen part of the page is or holds a video, an embedded player included); `(HDR video)` (Plex from its log, Safari from YouTube's format list; other sites count as SDR); `(HDR film)` still accepted. A Safari bullet: polled every 2 s only while Safari is full screen in front; a missed answer keeps the last one; it needs Develop → Allow JavaScript from Apple Events and Automation permission for Hammerspoon, with what that setting exposes (any app allowed to control Safari can run script in any tab, logged-in sites included; needed only for the Safari rules); YouTube can change its page in any update, and HDR videos would then count as SDR.
- The paragraph about SDR films and the HDR one: `film`/`hdr` → `media-sdr`/`media-hdr`.

- [ ] **Step 2: Memory** — the index line in `MEMORY.md` says "SDR video uses media-sdr" instead of "SDR films use film"; the modes note: four modes are work, photo, media-sdr, media-hdr (renamed 2026-12-31, G9MODE-26); full-screen SDR video (Plex and Safari) uses media-sdr.

- [ ] **Step 3: Check nothing still names the old modes**

Run: `grep -n '\bfilm\b\|\[hdr\]\|HDR film' README.md .claude/memory/*.md`
Expected: only the `(HDR film)` alias sentence and the Plex log details ("HDR films").

- [ ] **Step 4: Commit**

```bash
git add README.md .claude/memory/modes-the-maintainer-wants.md .claude/memory/MEMORY.md
git commit -m "G9MODE-26: README and memory: media-sdr and media-hdr, Safari rules"
```

### Task 6: Check on the Mac (maintainer)

Not code; recorded on G9MODE-26.

- [ ] Rename the modes and add the Safari rules in the dotfiles config; reload Hammerspoon; run `g9-mode setup`.
- [ ] Full-screen an HDR YouTube video in Safari: `media-hdr` within ~4 s. An SDR one: `media-sdr`. A full-screen page without video: stays `work`.
- [ ] After the switch to `media-hdr`, does YouTube move to the HDR stream by itself (the quality menu shows `HDR`), or only after a reload? Record the answer on the ticket; a reload, if needed, is a follow-up ticket.
