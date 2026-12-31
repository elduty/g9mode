#!/usr/bin/env bash
# Tests for `g9-mode setup`.
#
# BetterDisplay and macOS are not available in CI, so uname, betterdisplaycli,
# defaults, osascript, pgrep, open and sleep are stubbed on PATH. Each stub
# appends its argv to its own log, so a test can assert what was (not) called.
# The betterdisplaycli stub prints $G9T_IDENTIFIERS (a file) for
# `get -identifiers`, exits with $G9T_BD_RC for calls containing -identifiers
# and with $G9T_DDC_RC for calls containing "ardware".
#
# Usage: tests/g9-mode-setup.sh

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${1:-$REPO_ROOT/bin/g9-mode}"

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT
pass=0
fail=0
ok()  { printf '  PASS: %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf '  FAIL: %s\n' "$1"; fail=$((fail + 1)); }
# check <name> <command...>: PASS if the command succeeds, FAIL otherwise.
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
has() { [[ "$1" == *"$2"* ]]; }
lacks() { [[ "$1" != *"$2"* ]]; }

BIN="$ROOT/bin"
LOGS="$ROOT/logs"
mkdir -p "$BIN"

# fresh: a new simulated Mac with every stub and a home with no g9-mode files.
fresh() {
    export HOME="$ROOT/home"
    export XDG_CONFIG_HOME="$ROOT/config"
    rm -rf "$HOME" "$XDG_CONFIG_HOME" "$LOGS" "$BIN"
    mkdir -p "$HOME" "$XDG_CONFIG_HOME/g9-mode" "$LOGS" "$BIN"
    export G9T_IDENTIFIERS="$ROOT/identifiers.txt"
    export G9T_BD_RC=0 G9T_DDC_RC=0
    unset G9T_CLI_DEAD_AFTER_OPEN
    : > "$G9T_IDENTIFIERS"
    printf '#!/bin/sh\necho Darwin\n' > "$BIN/uname"
    # shellcheck disable=SC2016  # $* must reach the stub unexpanded
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/bd.log"\n[ -n "${G9T_CLI_DEAD_AFTER_OPEN:-}" ] && [ -e "%s/opened" ] && exit 1\ncase "$*" in\n  *-identifiers*) [ "$G9T_BD_RC" -eq 0 ] && cat "$G9T_IDENTIFIERS"; exit "$G9T_BD_RC";;\n  *ardware*) exit "$G9T_DDC_RC";;\nesac\nexit 0\n' "$LOGS" "$LOGS" > "$BIN/betterdisplaycli"
    export G9T_DEFAULTS="$ROOT/defaults.txt" G9T_RUNNING_POLLS=0 G9T_WRITE_RC=0
    export G9T_READ_ERR='The domain/default pair of (pro.betterdisplay.BetterDisplay, key) does not exist'
    unset G9_QUIT_WAIT G9_CLI_WAIT
    : > "$G9T_DEFAULTS"
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/sleep.log"\nexit 0\n' "$LOGS" > "$BIN/sleep"
    # osascript: prints $G9T_OSA_OUT and $G9T_OSA_ERR (stderr), exits $G9T_OSA_RC.
    unset G9T_OSA_OUT G9T_OSA_ERR G9T_OSA_RC
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/osascript.log"\n[ -n "${G9T_OSA_OUT:-}" ] && printf "%%s\\n" "$G9T_OSA_OUT"\n[ -n "${G9T_OSA_ERR:-}" ] && printf "%%s\\n" "$G9T_OSA_ERR" >&2\nexit "${G9T_OSA_RC:-0}"\n' "$LOGS" > "$BIN/osascript"
    # open also raises the flag the betterdisplaycli stub checks.
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/open.log"\n: > "%s/opened"\nexit 0\n' "$LOGS" "$LOGS" > "$BIN/open"
    # pgrep: exits 0 (running) for the first $G9T_RUNNING_POLLS calls.
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nn=$(cat "%s/pgrep.n" 2>/dev/null || echo 0)\necho $((n + 1)) > "%s/pgrep.n"\n[ "$n" -lt "$G9T_RUNNING_POLLS" ]\n' "$LOGS" "$LOGS" > "$BIN/pgrep"
    # defaults: reads come from $G9T_DEFAULTS (key=value lines), writes are logged.
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nif [ "$1" = write ]; then printf "%%s\\n" "$*" >> "%s/defaults.log"; exit "$G9T_WRITE_RC"; fi\nv=$(grep "^$3=" "$G9T_DEFAULTS" | head -n 1)\nif [ -z "$v" ]; then echo "$G9T_READ_ERR" >&2; exit 1; fi\necho "${v#*=}"\n' "$LOGS" > "$BIN/defaults"
    chmod +x "$BIN"/*
    # No betterdisplaycli on PATH unless a test links it back in.
    export PATH="$BIN:/usr/bin:/bin"
}
hide_cli() { rm -f "$BIN/betterdisplaycli"; }
DISPLAY_PATH() { printf '%s' "$XDG_CONFIG_HOME/g9-mode/display"; }
# displays <json>: what `get -identifiers` prints.
displays() { printf '%s\n' "$1" > "$G9T_IDENTIFIERS"; }
GROUP='{ "deviceType" : "DisplayGroup", "name" : "Group", "tagID" : "1" }'
G9='{ "tagID" : "3", "originalName" : "LS49AG95", "deviceType" : "Display", "productName" : "LS49AG95", "name" : "LS49AG95" }'

run() { OUT="$("$SCRIPT" "$@" 2>&1)"; RC=$?; }
logged() { [[ -s "$LOGS/$1.log" ]]; }

echo "setup: BetterDisplay CLI"
fresh; hide_cli
run setup
check "no betterdisplaycli: failed with the brew command, rc 1 ($RC: $OUT)" \
    bash -c '[[ $1 -eq 1 && $2 == *failed:* && $2 == *"brew install waydabber/betterdisplay/betterdisplaycli"* ]]' _ "$RC" "$OUT"
check "no betterdisplaycli: no defaults calls" bash -c '[[ ! -s "$1/defaults.log" ]]' _ "$LOGS"

fresh; G9T_BD_RC=1
run setup
check "CLI does not answer: failed with the Integration hint, rc 1 ($RC: $OUT)" \
    bash -c '[[ $1 -eq 1 && $2 == *failed:* && $2 == *"Settings → Integration"* ]]' _ "$RC" "$OUT"

echo "setup: display file"
fresh; displays "[ $GROUP , $G9 ]"
run setup
check "writes the display file ($RC: $OUT)" [ "$(cat "$(DISPLAY_PATH)" 2>/dev/null)" == "LS49AG95" ]
check "writes the display file: says fixed:" has "$OUT" "fixed:"

fresh
displays '[ { "deviceType" : "DisplayGroup", "name" : "Group" },{ "tagID" : "5", "originalName" : "LS49AG95", "deviceType" : "Display", "productName" : "LS49AG95", "name" : "Odyssey G95NA" } ]'
run setup
check "G9 renamed in BetterDisplay: the file holds the name ($OUT)" [ "$(cat "$(DISPLAY_PATH)" 2>/dev/null)" == "Odyssey G95NA" ]

fresh
displays '{ "deviceType" : "Display", "name" : "Dell", "tagID" : "2", "productName" : "DELL U2720Q", "originalName" : "DELL U2720Q" }'
run setup
check "no G9: failed listing the displays, rc 1 ($RC: $OUT)" \
    bash -c '[[ $1 -eq 1 && $2 == *failed:* && $2 == *"DELL U2720Q"* ]]' _ "$RC" "$OUT"
check "no G9: no display file" bash -c '[[ ! -e "$1" ]]' _ "$(DISPLAY_PATH)"

fresh
displays "$G9,{ \"deviceType\" : \"Display\", \"name\" : \"LS49AG95 (2)\", \"tagID\" : \"4\", \"productName\" : \"LS49AG95\" }"
run setup
check "two G9s: failed with several, rc 1 ($RC: $OUT)" \
    bash -c '[[ $1 -eq 1 && $2 == *failed:* && $2 == *several* ]]' _ "$RC" "$OUT"
check "two G9s: no display file" bash -c '[[ ! -e "$1" ]]' _ "$(DISPLAY_PATH)"

fresh; displays "[ $GROUP , $G9 ]"
printf 'LS49AG95' > "$(DISPLAY_PATH)"
run setup
check "existing display file matches: ok: ($OUT)" has "$OUT" "ok:"
check "existing display file matches: unchanged byte for byte" \
    bash -c '[[ "$(od -c "$1")" == "$(printf "LS49AG95" | od -c)" ]]' _ "$(DISPLAY_PATH)"

fresh; displays "[ $GROUP , $G9 ]"
printf 'Something else\n' > "$(DISPLAY_PATH)"
run setup
check "existing display file matches nothing: failed with the names, rc 1 ($RC: $OUT)" \
    bash -c '[[ $1 -eq 1 && $2 == *failed:* && $2 == *LS49AG95* ]]' _ "$RC" "$OUT"
check "existing display file matches nothing: unchanged" \
    bash -c '[[ "$(cat "$1")" == "Something else" ]]' _ "$(DISPLAY_PATH)"

fresh
displays '[ { "deviceType" : "DisplayGroup", "name" : "Default Group", "tagID" : "1" }, { "tagID" : "3", "originalName" : "LS49AG95", "deviceType" : "Display", "productName" : "LS49AG95", "name" : "LS49AG95" } ]'
printf 'Default Group' > "$(DISPLAY_PATH)"
run setup
check "display file names a DisplayGroup: failed, rc 1 ($RC: $OUT)" \
    bash -c '[[ $1 -eq 1 && $2 == *failed:* ]]' _ "$RC" "$OUT"

fresh
displays '{ "tagID" : "3", "originalName" : "LS49AG95", "deviceType" : "Display", "productName" : "LS49AG95", "name" : "G9\Left" }'
printf 'G9\\Left' > "$(DISPLAY_PATH)"
printf 'allowCombinedBrightness@Display:3=0\nallowSoftwareAdjustments@Display:3=0\n' > "$G9T_DEFAULTS"
run setup
check "display name with a backslash is found ($RC: $OUT)" \
    bash -c '[[ $1 -eq 0 && $2 == *ok:* && $2 != *failed:* ]]' _ "$RC" "$OUT"

echo "setup: BetterDisplay settings"
D=pro.betterdisplay.BetterDisplay
settings_fixture() { displays "[ $GROUP , $G9 ]"; printf 'LS49AG95' > "$(DISPLAY_PATH)"; }
fresh; settings_fixture
printf 'allowCombinedBrightness@Display:3=0\nallowSoftwareAdjustments@Display:3=false\n' > "$G9T_DEFAULTS"
run setup
check "settings already off: ok:, rc 0 ($RC: $OUT)" bash -c '[[ $1 -eq 0 && $2 == *"ok:"*Combined* ]]' _ "$RC" "$OUT"
check "settings already off: nothing quit, launched or written" \
    bash -c 'for s in osascript open defaults; do [[ ! -s "$1/$s.log" ]] || exit 1; done' _ "$LOGS"

fresh; settings_fixture
printf 'allowCombinedBrightness@Display:3=1\nallowSoftwareAdjustments@Display:3=0\n' > "$G9T_DEFAULTS"
run setup
check "combined on: quits BetterDisplay" has "$(cat "$LOGS/osascript.log" 2>/dev/null)" 'quit app "BetterDisplay"'
check "combined on: writes both keys in order" \
    [ "$(cat "$LOGS/defaults.log" 2>/dev/null)" == "write $D allowCombinedBrightness@Display:3 -bool false
write $D allowSoftwareAdjustments@Display:3 -bool false" ]
check "combined on: relaunches" has "$(cat "$LOGS/open.log" 2>/dev/null)" "-a BetterDisplay"
check "combined on: fixed:, rc 0 ($RC: $OUT)" bash -c '[[ $1 -eq 0 && $2 == *fixed:* ]]' _ "$RC" "$OUT"

fresh; settings_fixture
run setup
check "never set: treated as on, written, fixed: ($RC: $OUT)" \
    bash -c '[[ $1 -eq 0 && $2 == *fixed:* && -s "$3/defaults.log" ]]' _ "$RC" "$OUT" "$LOGS"

fresh; displays "[ $GROUP , { \"tagID\" : \"7\", \"originalName\" : \"LS49AG95\", \"deviceType\" : \"Display\", \"productName\" : \"LS49AG95\", \"name\" : \"LS49AG95\" }, { \"tagID\" : \"3\", \"deviceType\" : \"Display\", \"productName\" : \"DELL\", \"name\" : \"Dell\" } ]"
printf 'LS49AG95' > "$(DISPLAY_PATH)"
run setup
check "tag of the named display: keys end @Display:7" \
    bash -c '[[ "$(cat "$1/defaults.log")" == *"allowCombinedBrightness@Display:7 "* && "$(cat "$1/defaults.log")" != *"Display:3"* ]]' _ "$LOGS"

fresh; settings_fixture; G9T_READ_ERR='boom'
run setup
check "defaults read fails otherwise: failed:, rc 1 ($RC: $OUT)" bash -c '[[ $1 -eq 1 && $2 == *failed:* ]]' _ "$RC" "$OUT"
check "defaults read fails otherwise: nothing quit or written" \
    bash -c 'for s in osascript open defaults; do [[ ! -s "$1/$s.log" ]] || exit 1; done' _ "$LOGS"

fresh; settings_fixture; G9T_WRITE_RC=1
run setup
check "write fails: failed: naming the key, rc 1 ($RC: $OUT)" \
    bash -c '[[ $1 -eq 1 && $2 == *failed:*allowCombinedBrightness* ]]' _ "$RC" "$OUT"
check "write fails: BetterDisplay is relaunched" has "$(cat "$LOGS/open.log" 2>/dev/null)" "-a BetterDisplay"

fresh; settings_fixture; G9T_RUNNING_POLLS=99 G9_QUIT_WAIT=2
export G9T_RUNNING_POLLS G9_QUIT_WAIT
run setup
check "quit times out: failed:, rc 1 ($RC: $OUT)" bash -c '[[ $1 -eq 1 && $2 == *failed:* ]]' _ "$RC" "$OUT"
check "quit times out: no write, no open" bash -c '[[ ! -s "$1/defaults.log" && ! -s "$1/open.log" ]]' _ "$LOGS"

fresh; settings_fixture; G9T_CLI_DEAD_AFTER_OPEN=1 G9_CLI_WAIT=2
export G9T_CLI_DEAD_AFTER_OPEN G9_CLI_WAIT
run setup
check "relaunch never answers: failed:, rc 1 ($RC: $OUT)" bash -c '[[ $1 -eq 1 && $2 == *failed:* ]]' _ "$RC" "$OUT"

fresh; settings_fixture; G9T_WRITE_RC=1; G9T_CLI_DEAD_AFTER_OPEN=1 G9_CLI_WAIT=2
export G9T_CLI_DEAD_AFTER_OPEN G9_CLI_WAIT
run setup
check "write fails and relaunch fails: failed: says BetterDisplay could not be restarted ($OUT)" \
    bash -c '[[ $1 == *failed:*allowCombinedBrightness*"could not be restarted"* ]]' _ "$OUT"

echo "setup: config, DDC, hotkeys, closing list"
export G9_APPLICATIONS="$ROOT/Applications"
off_defaults() { printf 'allowCombinedBrightness@Display:3=0\nallowSoftwareAdjustments@Display:3=0\n' > "$G9T_DEFAULTS"; }
wire_hotkeys() {
    mkdir -p "$G9_APPLICATIONS/Hammerspoon.app" "$HOME/.hammerspoon"
    : > "$HOME/.hammerspoon/g9-mode.lua"
    printf '%s\n' "${1:-require(\"g9-mode\")}" > "$HOME/.hammerspoon/init.lua"
}
full_fixture() { settings_fixture; off_defaults; wire_hotkeys; }
CONFIG_PATH() { printf '%s' "$XDG_CONFIG_HOME/g9-mode/config"; }

fresh; full_fixture
run setup
check "starter config written: fixed: and reload Hammerspoon ($OUT)" \
    bash -c '[[ $1 == *fixed:*"reload Hammerspoon"* ]]' _ "$OUT"
check "starter config written: the closing list mentions the starter modes ($OUT)" has "$OUT" "the starter modes set only HDR and refresh"
run list
check "starter config: list prints both modes ($RC: $OUT)" \
    bash -c '[[ $1 -eq 0 && "$2" == "$(printf "sdr\tctrl+alt+cmd+S\tHDR off, 120Hz\t\nhdr\tctrl+alt+cmd+H\tHDR on, 120Hz\t")" ]]' _ "$RC" "$OUT"
check "starter config points to the README" bash -c 'grep -q "README" "$1"' _ "$(CONFIG_PATH)"

fresh; full_fixture
printf '[mine]\nkey = M\nhdr = off\n' > "$(CONFIG_PATH)"
run setup
check "own config: the closing list still says to calibrate ($OUT)" has "$OUT" "calibrate"
check "own config: the closing list doesn't mention starter modes ($OUT)" lacks "$OUT" "starter modes"

fresh; full_fixture
cat > "$(CONFIG_PATH)" <<'CFG'
[photo]
key = P
hdr = off
refresh = 120
profile = G9-Photo.icc
rgb = 43 46 50
brightness = 24
local_dimming = off

[play]
key = G
hdr = on
refresh = 120
local_dimming = high
CFG
cp "$(CONFIG_PATH)" "$ROOT/config.before"
run setup
check "existing config: ok:, no fixed: for it ($OUT)" bash -c '[[ $1 == *"ok: $2 "* && $1 != *fixed:* ]]' _ "$OUT" "$(CONFIG_PATH)"
check "existing config untouched" cmp -s "$ROOT/config.before" "$(CONFIG_PATH)"

fresh; full_fixture
run setup
check "DDC answers: ok: ($RC: $OUT)" bash -c '[[ $1 == *"ok:"*DDC* ]]' _ "$OUT"
check "DDC asked for hardwareBrightness of the display" has "$(cat "$LOGS/bd.log")" "get -name=LS49AG95 -hardwareBrightness"

fresh; full_fixture; G9T_DDC_RC=1
run setup
check "DDC fails: todo: firmware, rc 0 ($RC: $OUT)" bash -c '[[ $1 -eq 0 && $2 == *todo:*firmware* && $2 != *failed:* ]]' _ "$RC" "$OUT"

fresh; full_fixture
run setup
check "hotkeys wired: ok: ($OUT)" bash -c '[[ $1 == *"ok:"*otkey* ]]' _ "$OUT"
for form in 'require "g9-mode"' "require('g9-mode')"; do
    fresh; full_fixture; wire_hotkeys "$form"
    run setup
    check "hotkeys wired with $form: ok: ($OUT)" bash -c '[[ $1 == *"ok:"*otkey* ]]' _ "$OUT"
done
fresh; full_fixture; rm -rf "$G9_APPLICATIONS/Hammerspoon.app"
run setup
check "no Hammerspoon.app: todo: naming it and install.sh ($OUT)" bash -c '[[ $1 == *todo:*Hammerspoon.app*install.sh* ]]' _ "$OUT"
fresh; full_fixture; rm -f "$HOME/.hammerspoon/g9-mode.lua"
run setup
check "no g9-mode.lua: todo: naming it and install.sh" bash -c '[[ $1 == *todo:*g9-mode.lua*install.sh* ]]' _ "$OUT"
fresh; full_fixture; printf -- '-- nothing\n' > "$HOME/.hammerspoon/init.lua"
run setup
check "init.lua without the require: todo: naming init.lua and install.sh" bash -c '[[ $1 == *todo:*init.lua*install.sh* ]]' _ "$OUT"
fresh; full_fixture; printf -- '-- require("g9-mode")\n' > "$HOME/.hammerspoon/init.lua"
run setup
check "commented-out require: todo: naming init.lua" bash -c '[[ $1 == *todo:*init.lua* ]]' _ "$OUT"
fresh; full_fixture; rm -f "$HOME/.hammerspoon/init.lua"
run setup
check "no init.lua: todo: naming init.lua" bash -c '[[ $1 == *todo:*init.lua* ]]' _ "$OUT"

fresh; full_fixture; G9T_DDC_RC=1; rm -rf "$G9_APPLICATIONS/Hammerspoon.app"
run setup
check "closing list: heading, todo: texts, then the fixed manual steps ($OUT)" bash -c '
    t="${1#*Still to do by hand:}"
    [[ "$1" == *"Still to do by hand:"* && "$t" == *firmware*Hammerspoon.app*"Hammerspoon'"'"'s Accessibility permission"*calibrate* ]]' _ "$OUT"
fresh; full_fixture
run setup
check "closing list with no todo: still has both manual steps" \
    bash -c '[[ $1 == *"Still to do by hand:"*"Hammerspoon'"'"'s Accessibility permission"*calibrate* ]]' _ "$OUT"
fresh; settings_fixture; G9T_BD_RC=1
run setup
check "closing list also after a failed: stop" \
    bash -c '[[ $2 -eq 1 && $1 == *failed:*"Still to do by hand:"*"Accessibility permission"*calibrate* ]]' _ "$OUT" "$RC"

fresh; full_fixture
run setup
run setup
check "second run changes nothing ($OUT)" bash -c '[[ $1 != *fixed:* && $1 != *failed:* && ! -s "$2/osascript.log" && ! -s "$2/defaults.log" ]]' _ "$OUT" "$LOGS"

echo "setup: Safari"
# safari_fixture <apps>: a wired Mac whose config has a mode with these apps.
safari_fixture() { full_fixture; printf '[v]\napps = %s\n[w]\napps = everything else\n' "$1" > "$(CONFIG_PATH)"; }
fresh; safari_fixture "Safari (full screen video)"; export G9T_OSA_OUT=ok
run setup
check "Safari runs the page script: ok: ($OUT)" bash -c '[[ $1 == *"ok: Safari runs"* ]]' _ "$OUT"
check "the ok line says Hammerspoon's permission isn't checked here" has "$OUT" "Hammerspoon's own Automation permission"
fresh; safari_fixture "com.apple.Safari (HDR video)"
export G9T_OSA_RC=1 G9T_OSA_ERR="execution error: Error: You must enable 'Allow JavaScript from Apple Events' in the Developer section of Safari Settings to use 'do JavaScript'. (8)"
run setup
check "JavaScript from Apple Events off: todo: naming it ($OUT)" bash -c '[[ $1 == *"todo:"*"Develop → Allow JavaScript from Apple Events"* ]]' _ "$OUT"
check "and what it exposes" has "$OUT" "any tab"
fresh; safari_fixture "Safari (full screen video)"
export G9T_OSA_RC=1 G9T_OSA_ERR="execution error: Not authorized to send Apple events to Safari. (-1743)"
run setup
check "no Automation permission: todo: naming it ($OUT)" bash -c '[[ $1 == *"todo:"*Automation*Hammerspoon* ]]' _ "$OUT"
fresh; safari_fixture "Safari (full screen video)"; export G9T_OSA_OUT=notrunning
run setup
check "Safari not running: todo: open a window ($OUT)" has "$OUT" "open a Safari window and run setup again"
fresh; safari_fixture "Safari (full screen video)"; export G9T_OSA_OUT=nowindow
run setup
check "no Safari window: the same todo ($OUT)" has "$OUT" "open a Safari window and run setup again"
fresh; safari_fixture "Safari (full screen video)"; export G9T_OSA_RC=1 G9T_OSA_ERR="something odd"
run setup
check "another error: todo: with its text ($OUT)" bash -c '[[ $1 == *"todo:"*"something odd"* ]]' _ "$OUT"
fresh; safari_fixture "Safari (full screen), Lightroom"
run setup
check "only a plain Safari full-screen rule: Safari isn't asked ($OUT)" bash -c '[[ $1 != *"Allow JavaScript"* && ! -s "$2/osascript.log" ]]' _ "$OUT" "$LOGS"
fresh; safari_fixture "Lightroom"
run setup
check "no Safari rule: Safari isn't asked ($OUT)" bash -c '[[ $1 != *Safari* && ! -s "$2/osascript.log" ]]' _ "$OUT" "$LOGS"

echo "modes: reserved name"
fresh
printf '[setup]\nhdr = off\n' > "$XDG_CONFIG_HOME/g9-mode/config"
run list
check "a mode named setup is rejected ($RC: $OUT)" \
    bash -c '[[ $1 -eq 1 && $2 == *"'"'"'setup'"'"' is a command"* ]]' _ "$RC" "$OUT"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[[ $fail -eq 0 ]]
