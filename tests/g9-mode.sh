#!/usr/bin/env bash
# Tests for g9-mode, the Neo G9 display-mode switcher.
#
# BetterDisplay and macOS are not available in CI, so `uname` and
# `betterdisplaycli` are stubbed on PATH. The betterdisplaycli stub appends each
# call's argv as one line to a log, so every assertion compares the exact
# commands the script sent, in order. A script that sent the right flags to the
# wrong mode, or in the wrong order, changes those lines and fails.
#
# Usage: tests/g9-mode.sh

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
LOG="$ROOT/bdcli.log"
mkdir -p "$BIN"
D="Odyssey G95NA"

# Fresh simulated Mac for each case: a home with a ColorSync folder, a display
# name, the example modes, and stubs that report Darwin and log every CLI call.
# $1: OS name uname reports; $2: exit code betterdisplaycli returns;
# $3: exit code for monitor writes only (DDC and hardware brightness, defaults
# to $2); $4: exit code for the Local Dimming write (VCP 0xE7) only (defaults
# to $3).
setup() {
    local os="${1:-Darwin}" rc="${2:-0}" ddc_rc="${3:-${2:-0}}" ld_rc="${4:-${3:-${2:-0}}}"
    export HOME="$ROOT/home"
    export XDG_CONFIG_HOME="$ROOT/config"
    export XDG_STATE_HOME="$ROOT/state"
    # G9T_PS: what ps says the lock's holder runs. G9T_BRIGHT: what BetterDisplay
    # reads as the monitor's brightness; "fail" makes the read fail. G9T_HDR:
    # what BetterDisplay reads as HDR (default off). G9T_RAW: what the monitor
    # answers for brightness over DDC (VCP 0x10).
    export G9T_PS="" G9T_BRIGHT="" G9T_HDR="" G9T_RAW=""
    # G9T_HANG: a CLI call containing this text never answers.
    export G9T_HANG=""
    unset G9_LOCK_WAIT G9_CLI_TIMEOUT
    rm -rf "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$LOG"
    mkdir -p "$HOME/Library/ColorSync/Profiles" "$XDG_CONFIG_HOME/g9-mode"
    printf '%s\n' "$D" > "$XDG_CONFIG_HOME/g9-mode/display"
    example_modes
    : > "$LOG"
    printf '#!/bin/sh\necho %s\n' "$os" > "$BIN/uname"
    # shellcheck disable=SC2016  # $* must reach the stub unexpanded
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n[ -n "$G9T_HANG" ] && case "$*" in *"$G9T_HANG"*) exec /bin/sleep 20;; esac\ncase "$*" in *-identifiers*) [ "$1" = get ] && [ "%s" -eq 0 ] && cat "$G9T_IDENTIFIERS";; "get "*-hardwareBrightness) [ "$G9T_BRIGHT" = fail ] && exit 4; [ -n "$G9T_BRIGHT" ] && echo "$G9T_BRIGHT";; "get "*-hdr) [ "$G9T_HDR" = fail ] && exit 4; echo "${G9T_HDR:-off}";; "get "*-vcp=0x10) echo "$G9T_RAW";; esac\ncase "$*" in *-vcp=0xE7*) exit %s;; *-ddc*|*ardware*|*-volume*) exit %s;; esac\nexit %s\n' "$LOG" "$rc" "$ld_rc" "$ddc_rc" "$rc" > "$BIN/betterdisplaycli"
    # defaults reads $G9T_DEFAULTS (key=value lines); the display has tag 3 and
    # both BetterDisplay brightness settings off unless a case says otherwise.
    export G9T_DEFAULTS="$ROOT/defaults.txt" G9T_IDENTIFIERS="$ROOT/identifiers.txt"
    export G9T_READ_ERR='The domain/default pair of (pro.betterdisplay.BetterDisplay, key) does not exist'
    ids_ok; defaults_both off
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nv=$(grep "^$3=" "$G9T_DEFAULTS" | head -n 1)\nif [ -z "$v" ]; then echo "$G9T_READ_ERR" >&2; exit 1; fi\necho "${v#*=}"\n' > "$BIN/defaults"
    chmod +x "$BIN/defaults"
    rm -f "$ROOT/sleep.log"
    printf '#!/bin/sh\necho "$*" >> "%s"\n' "$ROOT/sleep.log" > "$BIN/sleep"
    # shellcheck disable=SC2016
    printf '#!/bin/sh\n[ -n "$G9T_PS" ] || exit 1\necho "$G9T_PS"\n' > "$BIN/ps"
    chmod +x "$BIN/uname" "$BIN/betterdisplaycli" "$BIN/sleep" "$BIN/ps"
    export PATH="$BIN:/usr/bin:/bin"
    export G9_SETTLE=0
}

ids_ok() { printf '{ "name" : "%s", "deviceType" : "Display", "tagID" : "3" }\n' "$D" > "$G9T_IDENTIFIERS"; }
# defaults_both <value>: both BetterDisplay settings for tag 3 (0 = off, 1 = on).
defaults_both() { printf 'allowCombinedBrightness@Display:3=%s\nallowSoftwareAdjustments@Display:3=%s\n' "$([[ $1 == on ]] && echo 1 || echo 0)" "$([[ $1 == on ]] && echo 1 || echo 0)" > "$G9T_DEFAULTS"; }
profile() { : > "$HOME/Library/ColorSync/Profiles/$1"; }
# config <lines...>: replace the config file with these lines.
config() { printf '%s\n' "$@" > "$XDG_CONFIG_HOME/g9-mode/config"; }
# The three modes from the README example (the design's config).
example_modes() {
    config "# Modes for g9-mode." \
        "[photo]" "key = P" "hdr = off" "refresh = 120" "profile = G9-Photo.icc" "rgb = 43 46 50" "brightness = 24" "local_dimming = off" \
        "" \
        "[work]" "key = W" "hdr = off" "refresh = 120" "profile = G9-Work.icc" "rgb = 42 46 50" "brightness = 35" "local_dimming = off" \
        "" \
        "[play]" "key = G" "hdr = on" "refresh = 120" "local_dimming = high"
}

# Three modes with rules, for the automatic switching cases.
auto_modes() {
    config "[photo]" "brightness = 24" "apps = Lightroom" "[hdr]" "brightness = 100" \
        "[work]" "brightness = 35" "apps = everything else"
}
# state <lines...>: write the state file. state_is <name> <lines...>: it must
# hold exactly these lines.
state() { mkdir -p "$XDG_STATE_HOME/g9-mode"; printf '%s\n' "$@" > "$XDG_STATE_HOME/g9-mode/state"; }
state_is() {
    local name="$1" want got; shift
    want="$(printf '%s\n' "$@")"
    got="$(cat "$XDG_STATE_HOME/g9-mode/state" 2>&1)"
    if [[ "$got" == "$want" ]]; then ok "$name"; else bad "$name (got: $got)"; fi
}
# hold_lock <what ps says>: a lock left by process 4242.
hold_lock() { mkdir -p "$XDG_STATE_HOME/g9-mode"; ln -s 4242 "$XDG_STATE_HOME/g9-mode/lock"; G9T_PS="$1"; }
lock_there() { [[ -L "$XDG_STATE_HOME/g9-mode/lock" ]]; }
lock_gone() { [[ ! -L "$XDG_STATE_HOME/g9-mode/lock" && ! -e "$XDG_STATE_HOME/g9-mode/lock.reap" ]]; }

run() { OUT="$("$SCRIPT" "$@" 2>&1)"; RC=$?; }

# expect_log <name> <expected lines...>: the CLI log must equal these lines exactly.
expect_log() {
    local name="$1"; shift
    local want got
    want="$(printf '%s\n' "$@")"
    got="$(cat "$LOG")"
    if [[ "$got" == "$want" ]]; then ok "$name"; else
        bad "$name"; printf '    want:\n%s\n    got:\n%s\n' "$want" "$got"; fi
}

# rejects <name> <expected text> <config lines...>: that config makes `list`
# exit 1 with the text in its message, before any CLI call.
rejects() {
    local name="$1" text="$2"; shift 2
    setup; config "$@"
    run list
    if [[ $RC -eq 1 ]] && has "$OUT" "$text" && [[ ! -s "$LOG" ]]; then ok "$name"; else
        bad "$name (rc=$RC, log=$(wc -l < "$LOG"), out: $OUT)"; fi
}

PROF="$ROOT/home/Library/ColorSync/Profiles"

echo "modes: list"
setup
run list
check "list exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "list prints one name<TAB>key line per mode, in file order" \
    [ "$(printf '%s\n' "$OUT" | cut -f1,2)" == "$(printf 'photo\tctrl+alt+cmd+P\nwork\tctrl+alt+cmd+W\nplay\tctrl+alt+cmd+G')" ]
check "list adds a summary ($OUT)" has "$OUT" "RGB 43/46/50, brightness 24"
expect_log "list sends nothing"

setup; config "[a]" "key = p" "brightness = 10"
run list
check "a lower-case hotkey is stored upper case" [ "$(printf '%s\n' "$OUT" | cut -f2)" == "ctrl+alt+cmd+P" ]

setup; printf '[a]\r\nkey = Q\r\nbrightness = 7' > "$XDG_CONFIG_HOME/g9-mode/config"
run list
check "CRLF lines and no final newline parse (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "the CRLF value is read cleanly" [ "$(printf '%s\n' "$OUT" | cut -f1,2)" == "$(printf 'a\tctrl+alt+cmd+Q')" ]
check "the last line without a newline is read ($OUT)" [ "$OUT" == "$(printf 'a\tctrl+alt+cmd+Q\tbrightness 7\t')" ]

setup; config "[nokey]" "brightness = 5"
run list
check "a mode without a key lists an empty key field" [ "$(printf '%s\n' "$OUT" | cut -f1,2)" == "$(printf 'nokey\t')" ]

setup; rm "$XDG_CONFIG_HOME/g9-mode/config"
run list
check "no config: list exits 1" [ "$RC" -eq 1 ]
check "no config: says no modes ($OUT)" has "$OUT" "no modes"
check "no config: names the README" has "$OUT" "README"

echo "hotkey combinations"
# combo <name> <key value> <expected list field>
combo() {
    setup; config "[a]" "key = $2"
    run list
    if [[ $RC -eq 0 && "$(printf '%s\n' "$OUT" | cut -f2)" == "$3" ]]; then ok "$1"; else bad "$1 (rc=$RC: $OUT)"; fi
}
combo "a full combination is used as given" "shift+cmd+W" "shift+cmd+W"
combo "option is the same as alt" "option+cmd+W" "alt+cmd+W"
combo "modifier order and case are normalised" "CMD+Shift+w" "shift+cmd+W"
combo "spaces around + are allowed" "ctrl + alt + 5" "ctrl+alt+5"
combo "all four modifiers in canonical order" "cmd+shift+alt+ctrl+X" "ctrl+alt+shift+cmd+X"
rejects "an unknown modifier" "modifier" "[a]" "key = hyper+P"
rejects "a repeated modifier" "twice" "[a]" "key = cmd+cmd+P"
rejects "a repeated ctrl" "twice" "[a]" "key = ctrl+ctrl+P"
rejects "a repeated shift" "twice" "[a]" "key = shift+shift+P"
rejects "alt and option together" "twice" "[a]" "key = alt+option+P"
rejects "a combination without a key" "key" "[a]" "key = cmd+shift"
rejects "two keys in a combination" "key" "[a]" "key = cmd+P+Q"
rejects "a key of two characters in a combination" "key" "[a]" "key = cmd+PP"
rejects "an empty part" "key" "[a]" "key = cmd++P"
rejects "the same combination in two forms" "duplicate key" "[a]" "key = cmd+shift+P" "[b]" "key = Shift+Cmd+p"
rejects "a bare key that matches a full combination" "duplicate key" "[a]" "key = P" "[b]" "key = cmd+alt+ctrl+P"
setup; config "[a]" "key = P" "[b]" "key = shift+cmd+P"
run list
check "the same key with different modifiers is allowed (rc=$RC: $OUT)" [ "$RC" -eq 0 ]

echo "apps"
FALLBACK_MODE=("[w]" "apps = everything else")
# apps_are <name> <apps value> <expected fourth list field>
apps_are() {
    setup; config "[p]" "apps = $2" "${FALLBACK_MODE[@]}"
    run list
    if [[ $RC -eq 0 && "$(printf '%s\n' "$OUT" | cut -f4 | head -n 1)" == "$3" ]]; then ok "$1"; else bad "$1 (rc=$RC: $OUT)"; fi
}
apps_are "names are trimmed and the bracket word is normalised" " Adobe Lightroom Classic ,Plex ( Full Screen )" "Adobe Lightroom Classic, Plex (full screen)"
apps_are "a bundle ID is kept as it is" "com.adobe.LightroomClassicCC1" "com.adobe.LightroomClassicCC1"
apps_are "a plain and a full-screen rule for one app" "Plex, Plex (full screen)" "Plex, Plex (full screen)"
apps_are "HDR film is an alias of HDR video" "plex ( hdr  FILM ), Plex (full screen)" "plex (HDR video), Plex (full screen)"
apps_are "an HDR film rule with Plex's bundle ID" "tv.plex.desktop (HDR film)" "tv.plex.desktop (HDR video)"
apps_are "a full-screen video rule is normalised" "safari ( full  SCREEN video )" "safari (full screen video)"
apps_are "a full-screen video rule with Safari's bundle ID" "com.apple.Safari (full screen video)" "com.apple.Safari (full screen video)"
apps_are "an HDR video rule for Plex" "Plex (HDR video), Plex (full screen)" "Plex (HDR video), Plex (full screen)"
apps_are "an HDR video rule for Safari" "Safari (HDR video)" "Safari (HDR video)"
apps_are "brackets inside a name are part of it" "Foo (x) Bar" "Foo (x) Bar"
setup; config "[p]" "apps = Plex" "[w]" "apps = Everything  Else"
run list
check "the fallback is listed as 'everything else' (rc=$RC: $OUT)" [ "$(printf '%s\n' "$OUT" | cut -f4 | tail -n 1)" == "everything else" ]
rejects "no app name" "empty app name" "[p]" "apps =" "${FALLBACK_MODE[@]}"
rejects "an empty item" "empty app name" "[p]" "apps = A,,B" "${FALLBACK_MODE[@]}"
rejects "a trailing comma" "empty app name" "[p]" "apps = A," "${FALLBACK_MODE[@]}"
rejects "an empty item names the line" "line 2" "[p]" "apps = A," "${FALLBACK_MODE[@]}"
rejects "brackets without a name" "empty app name" "[p]" "apps = (full screen)" "${FALLBACK_MODE[@]}"
rejects "the same app twice in one mode" "twice" "[p]" "apps = Plex, plex" "${FALLBACK_MODE[@]}"
rejects "the same app twice names the line" "line 2" "[p]" "apps = Plex, plex" "${FALLBACK_MODE[@]}"
rejects "the same app in two modes names the other" "also [a]" "[a]" "apps = Plex" "[b]" "apps = PLEX" "${FALLBACK_MODE[@]}"
rejects "the same app in two modes names the line" "line 4" "[a]" "apps = Plex" "[b]" "apps = PLEX" "${FALLBACK_MODE[@]}"
rejects "an unknown word in brackets" "(window)" "[p]" "apps = Plex (window)" "${FALLBACK_MODE[@]}"
rejects "an unknown word in brackets suggests the bundle ID" "bundle ID" "[p]" "apps = Plex (window)" "${FALLBACK_MODE[@]}"
rejects "an HDR film rule for another app" "only works for Plex and Safari" "[p]" "apps = IINA (HDR film)" "${FALLBACK_MODE[@]}"
rejects "an HDR film rule for another app names the line" "line 2" "[p]" "apps = IINA (HDR film)" "${FALLBACK_MODE[@]}"
rejects "an HDR film rule without a name" "empty app name" "[p]" "apps = (HDR film)" "${FALLBACK_MODE[@]}"
rejects "the same HDR film rule in two modes" "also [a]" "[a]" "apps = Plex (HDR film)" "[b]" "apps = plex (hdr film)" "${FALLBACK_MODE[@]}"
rejects "HDR film and HDR video for one app" "also [a]" "[a]" "apps = Plex (HDR film)" "[b]" "apps = plex (HDR video)" "${FALLBACK_MODE[@]}"
rejects "a full-screen video rule for another app" "only works for Safari" "[p]" "apps = IINA (full screen video)" "${FALLBACK_MODE[@]}"
rejects "an HDR video rule for another app" "only works for Plex and Safari" "[p]" "apps = IINA (HDR video)" "${FALLBACK_MODE[@]}"
rejects "an unknown word lists the markers" "(full screen video)" "[p]" "apps = Plex (window)" "${FALLBACK_MODE[@]}"
rejects "the fallback with an app" "must stand alone" "[w]" "apps = Plex, everything else"
rejects "the fallback with brackets" "must stand alone" "[w]" "apps = everything else (full screen)"
rejects "two fallbacks" "duplicate" "[w]" "apps = everything else" "[x]" "apps = everything else"
rejects "two fallbacks name the line" "line 4" "[w]" "apps = everything else" "[x]" "apps = everything else"
rejects "rules without a fallback" "apps = everything else" "[a]" "apps = Plex"

echo "modes: validation"
rejects "an unknown key names the line" "line 3" "[photo]" "key = P" "color = red"
rejects "the unknown key's name is in the message" "color" "[photo]" "key = P" "color = red"
rejects "an unknown key lists the known keys" "known:" "[photo]" "key = P" "color = red"
rejects "a key before any section" "outside a section" "brightness = 5"
rejects "rgb with two values" "rgb" "[a]" "rgb = 43 46"
rejects "rgb above 100" "rgb" "[a]" "rgb = 43 46 101"
rejects "brightness above 100" "brightness" "[a]" "brightness = 101"
rejects "refresh below 24" "refresh" "[a]" "refresh = 23"
rejects "refresh above 240" "refresh" "[a]" "refresh = 241"
rejects "hdr not on/off" "hdr" "[a]" "hdr = maybe"
rejects "local_dimming not off/auto/low/high" "local_dimming" "[a]" "local_dimming = max"
rejects "key of two characters" "key" "[a]" "key = PP"
rejects "key not a letter or digit" "key" "[a]" "key = !"
rejects "a duplicate mode name" "duplicate mode" "[photo]" "brightness = 1" "[photo]" "brightness = 2"
rejects "a duplicate hotkey" "duplicate key" "[a]" "key = P" "[b]" "key = p"
rejects "reserved name status" "status" "[status]" "brightness = 1"
rejects "reserved name list" "list" "[list]" "brightness = 1"
rejects "reserved name check" "check" "[check]" "brightness = 1"
rejects "reserved name restore" "restore" "[restore]" "brightness = 1"
rejects "reserved name help" "help" "[help]" "brightness = 1"
rejects "a name starting with -" "-x" "[-x]" "brightness = 1"
rejects "an upper-case name" "Photo" "[Photo]" "brightness = 1"
rejects "an upper-case key name" "KEY" "[a]" "KEY = P"
rejects "a relative profile with a slash" "profile" "[a]" "profile = a/b.icc"
rejects "profile .." "profile" "[a]" "profile = .."
rejects "profile ." "profile" "[a]" "profile = ."
rejects "a line without =" "line 2" "[a]" "brightness"
rejects "contrast above 100" "contrast" "[a]" "contrast = 101"
rejects "black_level with two values" "black_level" "[a]" "black_level = 50 50"
rejects "black_level above 100" "black_level" "[a]" "black_level = 50 50 101"
rejects "volume above 100" "volume" "[a]" "volume = 101"
rejects "a setting repeated in one mode" "set twice" "[a]" "brightness = 20" "brightness = 30"
rejects "a second key line in one mode" "set twice" "[a]" "key = P" "key = Q"
setup; printf '[a]\nbrightness = 2\t4\n' > "$XDG_CONFIG_HOME/g9-mode/config"
run list
check "a control character in a value is rejected ($OUT)" has "$OUT" "control character"
check "a control character makes list exit 1" [ "$RC" -eq 1 ]

setup; profile G9-Photo.icc; config "[photo]" "brightness = 24" "[play]" "hdr = sideways"
run photo
check "a broken mode elsewhere stops a valid mode (rc=$RC)" [ "$RC" -eq 1 ]
check "the error names the broken setting ($OUT)" has "$OUT" "hdr must be on or off"
expect_log "whole-file validation runs before any call"

echo "photo"
setup; profile G9-Photo.icc
run photo
check "photo exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "photo: Local Dimming Off first, then HDR off at 120 Hz, the profile, RGB, brightness" \
    "set -name=$D -ddc -vcp=0xE7 -value=0" \
    "set -name=$D -hdr=off -refreshRate=120Hz" \
    "set -name=$D -colorProfileURL=file://$PROF/G9-Photo.icc -protectSDRProfile=on" \
    "set -name=$D -redHardwareGain=43%" \
    "set -name=$D -greenHardwareGain=46%" \
    "set -name=$D -blueHardwareGain=50%" \
    "set -name=$D -hardwareBrightness=24%" "get -identifiers"
check "photo names the mode and what it set ($OUT)" has "$OUT" "photo: HDR off, 120Hz, G9-Photo.icc, RGB 43/46/50, brightness 24, Local Dimming Off."
check "photo asks for nothing by hand ($OUT)" lacks "$OUT" "by hand"

echo "work"
setup; profile G9-Work.icc
run work
check "work exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "work: its own profile, RGB and brightness" \
    "set -name=$D -ddc -vcp=0xE7 -value=0" \
    "set -name=$D -hdr=off -refreshRate=120Hz" \
    "set -name=$D -colorProfileURL=file://$PROF/G9-Work.icc -protectSDRProfile=on" \
    "set -name=$D -redHardwareGain=42%" \
    "set -name=$D -greenHardwareGain=46%" \
    "set -name=$D -blueHardwareGain=50%" \
    "set -name=$D -hardwareBrightness=35%" "get -identifiers"

setup; profile G9-Photo.icc
run work
check "a missing profile file fails (rc=$RC)" [ "$RC" -eq 1 ]
check "the error names the profile ($OUT)" has "$OUT" "G9-Work.icc"
expect_log "a missing profile is caught before any call"

echo "play"
setup
run play
check "play exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "play: Local Dimming High, then HDR on at 120 Hz; no profile, RGB or brightness" \
    "set -name=$D -ddc -vcp=0xE7 -value=3" \
    "set -name=$D -hdr=on -refreshRate=120Hz" "get -identifiers"
check "play reports Local Dimming High ($OUT)" has "$OUT" "play: HDR on, 120Hz, Local Dimming High."

echo "custom modes"
setup; config "[reading]" "brightness = 15"
run reading
check "a brightness-only mode exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "a brightness-only mode sends only the brightness" \
    "get -name=$D -hdr" "set -name=$D -hardwareBrightness=15%" "get -identifiers"

setup; config "[empty]"
run empty
check "an empty mode exits 0 (rc=$RC)" [ "$RC" -eq 0 ]
expect_log "an empty mode sends nothing" "get -identifiers"
check "an empty mode says so ($OUT)" [ "$OUT" == "empty: nothing to set." ]

setup; : > "$PROF/Display P3.icc"; config "[hdr]" "key = H" "hdr = on" "refresh = 120" "profile = Display P3.icc" "local_dimming = high"
run hdr
check "an HDR mode with a profile exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "an HDR mode applies its profile after HDR is on, with HDR protection" \
    "set -name=$D -ddc -vcp=0xE7 -value=3" \
    "set -name=$D -hdr=on -refreshRate=120Hz" \
    "set -name=$D -colorProfileURL=file://$PROF/Display%20P3.icc -protectHDRProfile=on" "get -identifiers"
check "an HDR mode pauses before its profile" [ "$(cat "$ROOT/sleep.log" 2>/dev/null)" == "0" ]
check "an HDR mode reports its profile ($OUT)" has "$OUT" "hdr: HDR on, 120Hz, Display P3.icc, Local Dimming High."

setup; config "[film]" "key = F" "hdr = on" "refresh = 24" "local_dimming = auto"
run film
check "a fourth mode exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "a film mode at 24 Hz with Local Dimming Auto" \
    "set -name=$D -ddc -vcp=0xE7 -value=1" \
    "set -name=$D -hdr=on -refreshRate=24Hz" "get -identifiers"

setup; config "[hb]" "hdr = on" "brightness = 100" "local_dimming = high"
run hb
check "an HDR mode with a brightness exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "an HDR mode sets its brightness through BetterDisplay and over DDC, which reaches the monitor in HDR" \
    "set -name=$D -ddc -vcp=0xE7 -value=3" \
    "set -name=$D -hdr=on" \
    "set -name=$D -hardwareBrightness=100%" \
    "set -name=$D -ddc -vcp=0x10 -value=100" "get -identifiers"
setup Darwin 0 4; config "[hb]" "hdr = on" "brightness = 100"
run hb
check "a failed HDR brightness is reported by hand once ($OUT)" bash -c '[[ $1 == *"set Brightness 100 by hand"* && $1 != *Brightness\ 100,* ]]' _ "$OUT"
setup; G9T_HDR=on; config "[nb]" "brightness = 15"
run nb
expect_log "a mode without hdr, run while HDR is on, sets the HDR brightness over DDC too" \
    "get -name=$D -hdr" \
    "set -name=$D -hardwareBrightness=15%" \
    "set -name=$D -ddc -vcp=0x10 -value=15" "get -identifiers"
setup; G9T_HDR=fail; config "[nb]" "brightness = 15"
run nb
check "a mode without hdr: when the HDR state can't be read, brightness is to set by hand ($OUT)" has "$OUT" "set Brightness 15 by hand"
setup; config "[sb]" "hdr = off" "brightness = 30"
run sb
expect_log "an SDR mode sets its brightness through BetterDisplay only" \
    "set -name=$D -hdr=off" \
    "set -name=$D -hardwareBrightness=30%" "get -identifiers"

setup; config "[low]" "local_dimming = low"
run low
expect_log "low maps to 2" "set -name=$D -ddc -vcp=0xE7 -value=2" "get -identifiers"

setup; config "[r]" "refresh = 60"
run r
expect_log "refresh alone is sent without hdr" "set -name=$D -refreshRate=60Hz" "get -identifiers"

setup; mkdir -p "$ROOT/abs"; : > "$ROOT/abs/X.icc"; config "[abs]" "profile = $ROOT/abs/X.icc"
run abs
expect_log "an absolute profile path is used as is" \
    "set -name=$D -colorProfileURL=file://$ROOT/abs/X.icc -protectSDRProfile=on" "get -identifiers"

setup
run
check "no argument exits 2 (rc=$RC)" [ "$RC" -eq 2 ]
check "no argument prints usage and the defined modes ($OUT)" has "$OUT" "modes: photo work play"
run help
check "help prints usage and the defined modes ($OUT)" has "$OUT" "modes: photo work play"

setup
run nosuchmode
check "an unknown mode exits 2 (rc=$RC)" [ "$RC" -eq 2 ]
check "an unknown mode prints usage ($OUT)" has "$OUT" "usage"
check "usage lists the defined modes ($OUT)" has "$OUT" "photo"
expect_log "an unknown mode sends nothing"

echo "settle pause"
setup; profile G9-Photo.icc
run photo
check "a mode that sets hdr pauses once" [ "$(cat "$ROOT/sleep.log" 2>/dev/null)" == "0" ]
setup; config "[reading]" "brightness = 15"
run reading
check "a mode without hdr does not pause" [ ! -e "$ROOT/sleep.log" ]
setup; config "[r]" "refresh = 60"
run r
check "a refresh-only mode does not pause" [ ! -e "$ROOT/sleep.log" ]

setup; mkdir -p "$ROOT/My Profiles"; : > "$ROOT/My Profiles/DisplayCAL #1 50%?.icc"; config "[cal]" "profile = $ROOT/My Profiles/DisplayCAL #1 50%?.icc"
run cal
check "a profile path with spaces, #, % and ? is applied (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "the profile URL is percent-encoded" \
    "set -name=$D -colorProfileURL=file://$ROOT/My%20Profiles/DisplayCAL%20%231%2050%25%3F.icc -protectSDRProfile=on" "get -identifiers"

setup; : > "$PROF/G9 Photo.icc"; config "[sp]" "profile = G9 Photo.icc"
run sp
expect_log "a bare profile name with a space is encoded too" \
    "set -name=$D -colorProfileURL=file://$PROF/G9%20Photo.icc -protectSDRProfile=on" "get -identifiers"

setup; : > "$PROF/Écran é.icc"; config "[utf]" "profile = Écran é.icc"
run utf
expect_log "a non-ASCII profile name is encoded as UTF-8 bytes" \
    "set -name=$D -colorProfileURL=file://$PROF/%C3%89cran%20%C3%A9.icc -protectSDRProfile=on" "get -identifiers"

setup; config "[full]" "rgb = 40 41 42" "black_level = 50 51 52" "contrast = 55" "brightness = 30" "volume = 20" "local_dimming = low"
run full
check "every monitor setting applies (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "monitor settings go through BetterDisplay, in the fixed order, Local Dimming first" \
    "set -name=$D -ddc -vcp=0xE7 -value=2" \
    "set -name=$D -redHardwareGain=40%" \
    "set -name=$D -greenHardwareGain=41%" \
    "set -name=$D -blueHardwareGain=42%" \
    "set -name=$D -redHardwareBlackLevel=50%" \
    "set -name=$D -greenHardwareBlackLevel=51%" \
    "set -name=$D -blueHardwareBlackLevel=52%" \
    "set -name=$D -hardwareContrast=55%" \
    "get -name=$D -hdr" "set -name=$D -hardwareBrightness=30%" \
    "set -name=$D -volume=20%" "get -identifiers"
check "the summary names every value ($OUT)" has "$OUT" "full: RGB 40/41/42, black level 50/51/52, contrast 55, brightness 30, volume 20, Local Dimming Low."

setup Darwin 0 4; config "[full]" "black_level = 50 50 50" "contrast = 55" "volume = 20"
run full
check "failed new writes are all reported by hand ($OUT)" has "$OUT" "set Black level 50/50/50, Contrast 55 and Volume 20 by hand"

setup
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\ncase "$*" in *Brightness*) echo 0.35;; *Contrast*) echo 0.5;; *redHardwareGain*) echo 0.42;; *greenHardwareGain*) echo 0.46;; *blueHardwareGain*) echo 0.5;; *BlackLevel*) echo 0.5;; *) echo x;; esac\n' "$LOG" > "$BIN/betterdisplaycli"
run status
check "status converts BetterDisplay fractions to 0-100 ($OUT)" has "$OUT" "Brightness: 35"
check "status shows contrast ($OUT)" has "$OUT" "Contrast: 50"
check "status shows the RGB gains ($OUT)" has "$OUT" "RGB: 42/46/50"
check "status shows the black levels ($OUT)" has "$OUT" "Black level: 50/50/50"
setup
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\ncase "$*" in *-hdr) echo on;; *-vcp=0x10*) echo 80;; *Brightness*) echo 1.0;; *Contrast*) echo 0.5;; *Gain*) echo 0.5;; *BlackLevel*) echo 0.5;; *) echo x;; esac\n' "$LOG" > "$BIN/betterdisplaycli"
run status
check "status in HDR shows the monitor's own brightness, read over DDC ($OUT)" has "$OUT" "Brightness: 80"

echo "failures"
setup Darwin 0 4; profile G9-Photo.icc
run photo
check "failed monitor writes do not fail the mode (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "failed monitor writes: every write is still tried" \
    "set -name=$D -ddc -vcp=0xE7 -value=0" \
    "set -name=$D -hdr=off -refreshRate=120Hz" \
    "set -name=$D -colorProfileURL=file://$PROF/G9-Photo.icc -protectSDRProfile=on" \
    "set -name=$D -redHardwareGain=43%" \
    "set -name=$D -greenHardwareGain=46%" \
    "set -name=$D -blueHardwareGain=50%" \
    "set -name=$D -hardwareBrightness=24%" "get -identifiers"
check "failed monitor writes say what to set by hand ($OUT)" has "$OUT" "set RGB 43/46/50, Brightness 24 and Local Dimming Off by hand"

setup Darwin 0 0 4; profile G9-Photo.icc
run photo
check "only the Local Dimming write failing exits 0 (rc=$RC)" [ "$RC" -eq 0 ]
check "only the Local Dimming write failing is reported alone ($OUT)" has "$OUT" "set Local Dimming Off by hand"

setup Darwin 0 4
run play
check "play with failing DDC still exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "play with failing DDC says to set Local Dimming by hand ($OUT)" has "$OUT" "set Local Dimming High by hand"

setup Darwin 3; profile G9-Photo.icc
run photo
check "a failing HDR/refresh step fails the mode" [ "$RC" -ne 0 ]
expect_log "a failed HDR/refresh step stops before the profile; Local Dimming went first" \
    "set -name=$D -ddc -vcp=0xE7 -value=0" \
    "set -name=$D -hdr=off -refreshRate=120Hz"
check "when the Local Dimming write failed too, it isn't claimed as set ($OUT)" lacks "$OUT" "already"
setup Darwin 3 0 0; profile G9-Photo.icc; state "mode = work" "by = auto" "change = 4"
run photo
check "a failed HDR/refresh step says Local Dimming was already set, and that restore puts the last mode back ($OUT)" \
    bash -c '[[ $1 -ne 0 && $2 == *"Local Dimming is already Off"*"g9-mode restore puts work back"* ]]' _ "$RC" "$OUT"
setup Darwin 3 0 0; profile G9-Photo.icc
run photo
check "with no last mode recorded, it points to the OSD instead ($OUT)" \
    bash -c '[[ $1 == *"Local Dimming is already Off"*"OSD"* && $1 != *restore* ]]' _ "$OUT"
setup Darwin 3 0 0; config "[a]" "brightness = 1" "[p]" "hdr = off" "local_dimming = high"; state "mode = a" "by = hand" "change = 4"
run p
check "when the last mode doesn't set Local Dimming, it points to the OSD too ($OUT)" \
    bash -c '[[ $1 == *"Local Dimming is already High"*"OSD"* && $1 != *restore* ]]' _ "$OUT"

setup; profile G9-Photo.icc; rm "$XDG_CONFIG_HOME/g9-mode/display"
run photo
check "no display name fails" [ "$RC" -ne 0 ]
check "the error says how to find the display name ($OUT)" has "$OUT" "-identifiers"
expect_log "no display name sends nothing"

setup Linux; profile G9-Photo.icc
run photo
check "non-macOS fails" [ "$RC" -ne 0 ]
expect_log "non-macOS sends nothing"

setup; profile G9-Photo.icc; rm "$BIN/betterdisplaycli"
HOME_BIN_CHECK="$(command -v betterdisplaycli || true)"
if [[ -z "$HOME_BIN_CHECK" && ! -x /opt/homebrew/bin/betterdisplaycli && ! -x /usr/local/bin/betterdisplaycli ]]; then
    run photo
    check "a missing betterdisplaycli fails with its name (rc=$RC: $OUT)" [ "$RC" -ne 0 ]
    check "the error names betterdisplaycli" has "$OUT" "betterdisplaycli"
fi

echo "state file"
setup; auto_modes
run photo
check "a mode by hand exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
state_is "a first switch by hand is recorded" "mode = photo" "by = hand" "change = 1"
expect_log "a first switch by hand reads no brightness" "get -name=$D -hdr" "set -name=$D -hardwareBrightness=24%" "get -identifiers"
check "nothing but the state file is left behind" [ "$(ls -A "$XDG_STATE_HOME/g9-mode")" == state ]

setup; state "mode = play" "by = auto" "change = 08"; config "[a]" "brightness = 1"
run a
state_is "the counter is decimal, even with a leading zero" "mode = a" "by = hand" "change = 9"
expect_log "without apps, nothing more is sent" "get -name=$D -hdr" "set -name=$D -hardwareBrightness=1%" "get -identifiers"

# damaged <name> <state lines...>: the file counts as missing.
damaged() {
    local name="$1"; shift
    setup; auto_modes; state "$@"
    run photo
    state_is "$name" "mode = photo" "by = hand" "change = 1"
}
damaged "an empty state file counts as missing" ""
damaged "an unknown by counts as missing" "mode = work" "by = maybe" "change = 7"
damaged "a bad change counts as missing" "mode = work" "by = auto" "change = x"
damaged "a missing mode counts as missing" "by = auto" "change = 7" "brightness = 20"
# shellcheck disable=SC2016  # the $() must reach the file unexpanded
damaged "a command in the state file is not run" 'mode = $(touch pwned)' "by = auto" "change = 7"
check "no file was made by the state file" [ ! -e pwned ]

setup; auto_modes; rm -rf "$XDG_STATE_HOME"; mkdir -p "$XDG_STATE_HOME"; : > "$XDG_STATE_HOME/g9-mode"
run photo
check "an unwritable state folder: the mode still applies (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "an unwritable state folder: a warning ($OUT)" has "$OUT" "Warning"
expect_log "an unwritable state folder: the mode is sent" "get -name=$D -hdr" "set -name=$D -hardwareBrightness=24%" "get -identifiers"
run --auto 0 photo
check "an unwritable state folder: --auto fails (rc=$RC: $OUT)" [ "$RC" -eq 1 ]
check "an unwritable state folder: --auto names it ($OUT)" has "$OUT" "$XDG_STATE_HOME/g9-mode"
check "an unwritable state folder: --auto sets nothing" [ "$(grep -c '^set' "$LOG")" -eq 1 ]

setup Darwin 3; config "[hdr]" "hdr = on"; state "mode = work" "by = auto" "change = 4"
run hdr
check "a failed mode exits 1 (rc=$RC)" [ "$RC" -eq 1 ]
state_is "a failed mode is not recorded" "mode = work" "by = auto" "change = 4"
check "a failed mode releases the lock" lock_gone

echo "--auto"
setup; auto_modes
run --auto 0 photo
check "--auto exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
state_is "--auto is recorded as auto" "mode = photo" "by = auto" "change = 1"
check "--auto releases the lock" lock_gone

setup; auto_modes; state "mode = photo" "by = hand" "change = 7"
run --auto 6 work
check "a change that moved on exits 3 silently (rc=$RC: $OUT)" [ "$RC$OUT" == 3 ]
expect_log "a change that moved on sends nothing"
state_is "a change that moved on records nothing" "mode = photo" "by = hand" "change = 7"

setup; auto_modes
printf '{ "name" : "Some Other", "deviceType" : "Display", "tagID" : "9" }\n' > "$G9T_IDENTIFIERS"
run --auto 0 photo
check "no G9 exits 3 silently (rc=$RC: $OUT)" [ "$RC$OUT" == 3 ]
expect_log "no G9 sets nothing" "get -identifiers"
check "no G9 records nothing" [ ! -e "$XDG_STATE_HOME/g9-mode/state" ]

setup Darwin 3; auto_modes
run --auto 0 photo
check "BetterDisplay not answering is a failure (rc=$RC)" [ "$RC" -eq 1 ]
check "BetterDisplay not answering is named ($OUT)" has "$OUT" "BetterDisplay"

setup Darwin 0 4; auto_modes
run --auto 0 photo
check "a failed monitor write makes --auto exit 1 (rc=$RC)" [ "$RC" -eq 1 ]
check "a failed monitor write says what to set ($OUT)" has "$OUT" "by hand"
state_is "a failed monitor write is still recorded" "mode = photo" "by = auto" "change = 1"
setup Darwin 0 4; auto_modes
run photo
check "a failed monitor write by hand still exits 0 (rc=$RC)" [ "$RC" -eq 0 ]
state_is "a failed monitor write by hand is recorded" "mode = photo" "by = hand" "change = 1"

setup; auto_modes; defaults_both on
run --auto 0 photo
check "--auto leaves out the BetterDisplay warning ($OUT)" lacks "$OUT" "Warning"

# bad_auto <name> <arguments...>: a usage error that sends nothing.
bad_auto() {
    local name="$1"; shift
    setup; auto_modes
    run "$@"
    if [[ $RC -eq 2 && ! -s "$LOG" ]]; then ok "$name"; else bad "$name (rc=$RC: $OUT)"; fi
}
bad_auto "--auto alone" --auto
bad_auto "--auto without a mode" --auto 0
bad_auto "--auto with a change that isn't a number" --auto x photo
bad_auto "--auto with an unknown mode" --auto 0 nosuch
bad_auto "--auto with a command" --auto 0 restore
bad_auto "--auto with an extra argument" --auto 0 photo extra

echo "remembered brightness"
setup; auto_modes; state "mode = work" "by = auto" "change = 4"; G9T_BRIGHT=0.22
run --auto 4 photo
expect_log "leaving the fallback reads the brightness first" \
    "get -identifiers" "get -name=$D -hdr" "get -name=$D -hardwareBrightness" "get -name=$D -hdr" "set -name=$D -hardwareBrightness=24%"
state_is "leaving the fallback remembers it" "mode = photo" "by = auto" "change = 5" "brightness = 22"
run --auto 5 work
check "an automatic return restores it ($OUT)" has "$(cat "$LOG")" "-hardwareBrightness=22%"
state_is "after a return nothing is remembered" "mode = work" "by = auto" "change = 6"

setup; auto_modes; state "mode = work" "by = auto" "change = 4"; G9T_BRIGHT=0.22; G9T_HDR=on; G9T_RAW=60
run --auto 4 photo
state_is "leaving the fallback while HDR is on remembers nothing: an HDR value isn't an SDR one" "mode = photo" "by = auto" "change = 5"
setup; auto_modes; state "mode = work" "by = auto" "change = 4"; G9T_BRIGHT=0.22; G9T_HDR=fail
run --auto 4 photo
state_is "nor when the HDR state can't be read" "mode = photo" "by = auto" "change = 5"

setup; auto_modes; state "mode = photo" "by = auto" "change = 5" "brightness = 22"; G9T_HDR=on
run --auto 5 work
check "an automatic return while HDR is on doesn't restore the SDR value ($(cat "$LOG"))" \
    bash -c '[[ $1 == *"-hardwareBrightness=35%"* && $1 == *"-vcp=0x10 -value=35"* && $1 != *"=22"* ]]' _ "$(cat "$LOG")"

setup; auto_modes; state "mode = work" "by = hand" "change = 4"; G9T_BRIGHT=0.22
run photo
state_is "leaving the fallback by hand remembers it too" "mode = photo" "by = hand" "change = 5" "brightness = 22"

setup; config "[photo]" "apps = Lightroom" "[work]" "apps = everything else"
state "mode = photo" "by = auto" "change = 5" "brightness = 22"
run --auto 5 work
expect_log "it is restored for a fallback without a brightness" "get -identifiers" "get -name=$D -hdr" "get -name=$D -hdr" "set -name=$D -hardwareBrightness=22%"

setup; auto_modes; state "mode = photo" "by = auto" "change = 5" "brightness = 22"
run work
expect_log "the fallback by hand uses the config's brightness" "get -name=$D -hdr" "set -name=$D -hardwareBrightness=35%" "get -identifiers"
state_is "the fallback by hand forgets it" "mode = work" "by = hand" "change = 6"

setup; auto_modes; state "mode = photo" "by = auto" "change = 5" "brightness = 22"
run hdr
state_is "it is kept between two other modes" "mode = hdr" "by = hand" "change = 6" "brightness = 22"

for value in fail x 1.5; do
    setup; auto_modes; state "mode = work" "by = auto" "change = 4"; G9T_BRIGHT="$value"
    run --auto 4 photo
    check "an unreadable brightness ($value) doesn't stop the switch (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
    state_is "an unreadable brightness ($value) is left out" "mode = photo" "by = auto" "change = 5"
done

setup; auto_modes; state "mode = photo" "by = auto" "change = 5" "brightness = 900"
run --auto 5 work
check "a bad remembered brightness is ignored ($(cat "$LOG"))" has "$(cat "$LOG")" "-hardwareBrightness=35%"
state_is "a bad remembered brightness doesn't damage the rest" "mode = work" "by = auto" "change = 6"

# The write that should have restored it fails, so the monitor still has the
# other mode's value. That one must not be taken for the fallback's.
setup Darwin 0 4; auto_modes; state "mode = photo" "by = auto" "change = 5" "brightness = 22"
run --auto 5 work
state_is "a failed restore keeps the remembered brightness" "mode = work" "by = auto" "change = 6" "brightness = 22"
setup; auto_modes; state "mode = work" "by = auto" "change = 6" "brightness = 22"; G9T_BRIGHT=0.24
run --auto 6 photo
state_is "and it is not replaced by the other mode's value" "mode = photo" "by = auto" "change = 7" "brightness = 22"
setup Darwin 0 4; auto_modes; state "mode = photo" "by = auto" "change = 5" "brightness = 22"
run work
state_is "a failed write by hand keeps the config's value" "mode = work" "by = hand" "change = 6" "brightness = 35"

echo "BetterDisplay hangs"
for hang in -identifiers -hdr; do
    setup; config "[hdr]" "hdr = on"; export G9_CLI_TIMEOUT=1; G9T_HANG="$hang"
    began=$SECONDS
    run --auto 0 hdr
    check "a call that hangs ($hang) fails the switch (rc=$RC: $OUT)" [ "$RC" -eq 1 ]
    check "a call that hangs ($hang) is given up soon" [ $((SECONDS - began)) -lt 8 ]
    check "a call that hangs ($hang) releases the lock" lock_gone
done

# What Hammerspoon does after its 60 s: stop a switch that waits for BetterDisplay.
setup; config "[hdr]" "hdr = on"; export G9_CLI_TIMEOUT=2; G9T_HANG=-hdr
"$SCRIPT" --auto 0 hdr > /dev/null 2>&1 & stopped=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do lock_there && break; /bin/sleep 0.1; done
check "the switch to stop holds the lock" lock_there
kill -TERM "$stopped"; wait "$stopped"; RC=$?
check "a switch stopped during a hanging call exits by the signal (rc=$RC)" [ "$RC" -eq 143 ]
check "a switch stopped during a hanging call releases the lock" lock_gone

echo "check"
# monitor <name=value...>: what BetterDisplay reads; the rest matches [photo].
monitor() {
    local hdr=off rate=120Hz profile="file://$PROF/G9%20Photo.icc" bright=0.24 contrast=0.5 red=0.43 green=0.46 blue=0.5 black=0.5 raw=100
    local "$@"
    cat > "$BIN/betterdisplaycli" <<STUB
#!/bin/sh
printf '%s\\n' "\$*" >> "$LOG"
case "\$*" in
    *-identifiers*) cat "\$G9T_IDENTIFIERS" ;;
    "get "*-hdr) [ "$hdr" = fail ] && exit 4; echo $hdr ;;
    "get "*-refreshRate) echo $rate ;;
    "get "*-colorProfileURL) echo "$profile" ;;
    "get "*-hardwareBrightness) [ "$bright" = fail ] && exit 4; echo $bright ;;
    "get "*-vcp=0x10) [ "$raw" = fail ] && exit 4; echo $raw ;;
    "get "*-hardwareContrast) echo $contrast ;;
    "get "*-redHardwareGain) echo $red ;;
    "get "*-greenHardwareGain) echo $green ;;
    "get "*-blueHardwareGain) echo $blue ;;
    "get "*BlackLevel) echo $black ;;
esac
STUB
}
# checking <mode>: that mode is on, and everything matches [photo].
checking() {
    setup; profile "G9 Photo.icc"
    config "[photo]" "hdr = off" "refresh = 120" "profile = G9 Photo.icc" "rgb = 43 46 50" "black_level = 50 50 50" \
        "contrast = 50" "brightness = 24" "volume = 10" "local_dimming = off" "apps = Lightroom" \
        "[work]" "brightness = 35" "apps = everything else" "[plain]" "[film]" "hdr = on" "brightness = 100" "[dim]" "brightness = 50"
    state "mode = $1" "by = auto" "change = 5"
    monitor
}
checking photo
run check
check "nothing changed: exit 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "nothing changed: says so ($OUT)" [ "$OUT" == "photo: everything matches." ]
check "check changes nothing" [ "$(grep -c '^set' "$LOG")" -eq 0 ]
state_is "check records nothing" "mode = photo" "by = auto" "change = 5"

# differs <name> <monitor value> <expected line>
differs() {
    checking photo; monitor "$2"
    run check
    if [[ $RC -eq 4 && "$OUT" == "$3" ]]; then ok "$1"; else bad "$1 (rc=$RC: $OUT)"; fi
}
differs "HDR" hdr=on "HDR is on, should be off"
differs "refresh rate" rate=60Hz "Refresh rate is 60Hz, should be 120Hz"
differs "colour profile" "profile=file:///Library/ColorSync/Profiles/Displays/LS%201.icc" "Colour profile is LS 1.icc, should be G9 Photo.icc"
differs "RGB" red=0.1 "RGB is 10/46/50, should be 43/46/50"
differs "black level" black=0.4 "Black level is 40/40/40, should be 50/50/50"
differs "contrast" contrast=0.6 "Contrast is 60, should be 50"
differs "brightness" bright=0.4 "Brightness is 40, should be 24"
checking photo; monitor hdr=on bright=0.4
run check
check "every difference gets a line ($OUT)" [ "$OUT" == "$(printf 'HDR is on, should be off\nBrightness is 40, should be 24')" ]
checking photo; monitor rate=119.88Hz
run check
check "a fractional refresh rate matches (rc=$RC: $OUT)" [ "$RC" -eq 0 ]

checking work; monitor bright=0.2
run check
check "brightness is the user's in the fallback mode (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
checking plain; monitor bright=fail
run check
check "a setting the mode leaves out isn't read (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
checking film; monitor hdr=on bright=1.0 raw=80
run check
check "in an HDR mode the brightness is the monitor's own, read over DDC (rc=$RC: $OUT)" \
    [ "$RC$OUT" == "4Brightness is 80, should be 100" ]
checking film; monitor hdr=on bright=0.2 raw=100
run check
check "and BetterDisplay's value doesn't count there (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
checking film; monitor hdr=on raw=fail
run check
check "a failed DDC read is a failure (rc=$RC: $OUT)" [ "$RC" -eq 1 ]
checking film; monitor hdr=on raw=101
run check
check "a DDC reading above 100 is a failure too (rc=$RC: $OUT)" [ "$RC" -eq 1 ]
checking photo; monitor raw=80
run check
check "an SDR mode doesn't read it over DDC (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
checking dim; monitor hdr=on bright=0.5 raw=40
run check
check "a mode without hdr, while HDR is on, reads it over DDC too (rc=$RC: $OUT)" \
    [ "$RC$OUT" == "4Brightness is 40, should be 50" ]
checking dim; monitor hdr=fail bright=0.5
run check
check "a mode without hdr: an unreadable HDR state is a failure (rc=$RC: $OUT)" [ "$RC" -eq 1 ]
checking photo; monitor bright=fail
run check
check "a failed read is a failure, not a difference (rc=$RC)" [ "$RC" -eq 1 ]
checking photo; monitor bright=
run check
check "an empty reading is a failure too (rc=$RC: $OUT)" [ "$RC" -eq 1 ]
check "a failed read is named ($OUT)" has "$OUT" "brightness"

checking photo; rm "$XDG_STATE_HOME/g9-mode/state"
run check
check "no mode yet: exit 3 and a reason (rc=$RC: $OUT)" [ "$RC$OUT" == "3No mode is on yet." ]
checking gone
run check
check "a mode that left the config: the same (rc=$RC: $OUT)" [ "$RC$OUT" == "3No mode is on yet." ]
checking photo; printf '{ "name" : "Some Other", "deviceType" : "Display", "tagID" : "9" }\n' > "$G9T_IDENTIFIERS"
run check
check "no G9: exit 3 and a reason (rc=$RC: $OUT)" [ "$RC$OUT" == "3The G9 isn't connected." ]
checking photo; hold_lock "bash /x/bin/g9-mode hdr"; monitor bright=0.4
run check
check "during a switch: exit 3, silent (rc=$RC: $OUT)" [ "$RC$OUT" == 3 ]
check "check leaves the switch's lock" lock_there
expect_log "check doesn't ask the display during a switch"
checking photo; monitor bright=0.4
sed -i "2i case \"\$*\" in *-hardwareBrightness) printf 'mode = work\\\\nby = hand\\\\nchange = 6\\\\n' > '$XDG_STATE_HOME/g9-mode/state';; esac" "$BIN/betterdisplaycli"
run check
check "a switch that came in between: exit 3, silent (rc=$RC: $OUT)" [ "$RC$OUT" == 3 ]

echo "restore"
checking photo; state "mode = photo" "by = hand" "change = 5" "brightness = 22"
run restore
check "restore exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "restore sets the mode again ($(cat "$LOG"))" has "$(cat "$LOG")" "-hardwareBrightness=24%"
state_is "restore isn't a new pick" "mode = photo" "by = hand" "change = 5" "brightness = 22"
check "restore releases the lock" lock_gone
checking work
run restore
check "restore leaves the fallback's brightness alone ($(cat "$LOG"))" lacks "$(cat "$LOG")" "set -name=$D -hardwareBrightness"
checking photo; rm "$XDG_STATE_HOME/g9-mode/state"
run restore
check "restore without a mode fails (rc=$RC: $OUT)" [ "$RC" -eq 1 ]
check "restore without a mode sends nothing" [ ! -s "$LOG" ]

echo "one switch at a time"
setup; auto_modes; hold_lock "bash /x/bin/g9-mode hdr"
run --auto 0 photo
check "--auto during a switch exits 3 silently (rc=$RC: $OUT)" [ "$RC$OUT" == 3 ]
check "--auto during a switch leaves its lock" lock_there
expect_log "--auto during a switch sends nothing"

setup; auto_modes; hold_lock "bash /x/bin/g9-mode hdr"
# The running switch ends while this one waits.
printf '#!/bin/sh\nrm "%s/lock"\nprintf "mode = photo\\nby = auto\\nchange = 8\\n" > "%s/state"\n' "$XDG_STATE_HOME/g9-mode" "$XDG_STATE_HOME/g9-mode" > "$BIN/sleep"
run work
check "a mode by hand waits for a running switch (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
state_is "a mode by hand is applied after it and wins" "mode = work" "by = hand" "change = 9"

setup; auto_modes; hold_lock "bash /x/bin/g9-mode hdr"; export G9_LOCK_WAIT=0
run work
check "waiting by hand ends (rc=$RC)" [ "$RC" -eq 1 ]
check "waiting by hand ends with the lock's name ($OUT)" has "$OUT" "$XDG_STATE_HOME/g9-mode/lock"
check "waiting by hand leaves the lock" lock_there
expect_log "waiting by hand sends nothing"

for holder in "" "/usr/sbin/cfprefsd agent"; do
    setup; auto_modes; hold_lock "$holder"
    run --auto 0 photo
    check "a lock left behind is removed (holder now: '$holder', rc=$RC: $OUT)" [ "$RC" -eq 0 ]
    check "and ours is released (holder now: '$holder')" lock_gone
done

setup; auto_modes; hold_lock ""; mkdir "$XDG_STATE_HOME/g9-mode/lock.reap"
run --auto 0 photo
check "a lock being cleared by another process is left alone (rc=$RC: $OUT)" [ "$RC$OUT" == 3 ]
touch -t 202601010000 "$XDG_STATE_HOME/g9-mode/lock.reap"
run --auto 0 photo
check "unless that process died while clearing it (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "and nothing of it is left" lock_gone

setup; config "[hdr]" "hdr = on"
# shellcheck disable=SC2016
printf '#!/bin/sh\nkill -TERM "$PPID"\n' > "$BIN/sleep"
run hdr
check "a switch that is stopped exits non-zero (rc=$RC)" [ "$RC" -ne 0 ]
check "a switch that is stopped releases the lock" lock_gone
check "a switch that is stopped records nothing" [ ! -e "$XDG_STATE_HOME/g9-mode/state" ]

echo "status"
setup
run status
check "status exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "status only reads, brightness last" \
    "get -name=$D -hdr" \
    "get -name=$D -refreshRate" \
    "get -name=$D -colorProfileURL" \
    "get -name=$D -hardwareBrightness" \
    "get -name=$D -hardwareContrast" \
    "get -name=$D -redHardwareGain" \
    "get -name=$D -greenHardwareGain" \
    "get -name=$D -blueHardwareGain" \
    "get -name=$D -redHardwareBlackLevel" \
    "get -name=$D -greenHardwareBlackLevel" \
    "get -name=$D -blueHardwareBlackLevel" "get -identifiers"
check "status prints a Brightness line ($OUT)" has "$OUT" "Brightness:"
check "status prints an RGB line ($OUT)" has "$OUT" "RGB:"
check "status prints a Contrast line ($OUT)" has "$OUT" "Contrast:"
check "status prints a Black level line ($OUT)" has "$OUT" "Black level:"

setup; config "[broken" "garbage" "rgb = 1"
run status
check "status ignores a broken config (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "status still reads everything with a broken config" [ "$(wc -l < "$LOG")" -eq 12 ]

setup Darwin 0 4
run status
check "status still succeeds when only the monitor reads fail (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "status shows brightness as unavailable ($OUT)" has "$OUT" "Brightness: unavailable"
check "status shows RGB as unavailable ($OUT)" has "$OUT" "RGB: unavailable"

setup Darwin 3
run status
check "status fails when betterdisplaycli fails" [ "$RC" -ne 0 ]
expect_log "status stops at the first failed read" "get -name=$D -hdr"

echo "BetterDisplay warning and status line"
WARN="Warning: BetterDisplay Combined brightness or software adjustments are on for this display; run 'g9-mode setup'."
last_line() { printf '%s\n' "$1" | tail -n 1; }
first_line() { printf '%s\n' "$1" | head -n 1; }

setup; profile G9-Work.icc
printf 'allowCombinedBrightness@Display:3=1\nallowSoftwareAdjustments@Display:3=0\n' > "$G9T_DEFAULTS"
run work
check "warning when combined on: last line is the warning ($OUT)" [ "$(last_line "$OUT")" == "$WARN" ]
check "warning when combined on: rc 0 (rc=$RC)" [ "$RC" -eq 0 ]
check "warning when combined on: the result line comes first ($OUT)" has "$(first_line "$OUT")" "work: HDR off"

setup; profile G9-Work.icc
printf 'allowSoftwareAdjustments@Display:3=0\n' > "$G9T_DEFAULTS"
run work
check "warning when never set: last line is the warning ($OUT)" [ "$(last_line "$OUT")" == "$WARN" ]
check "warning when never set: rc 0 (rc=$RC)" [ "$RC" -eq 0 ]

setup; profile G9-Work.icc
printf 'allowCombinedBrightness@Display:3=0\nallowSoftwareAdjustments@Display:3=1\n' > "$G9T_DEFAULTS"
run work
check "warning when only software adjustments on ($OUT)" [ "$(last_line "$OUT")" == "$WARN" ]

setup; profile G9-Work.icc
run work
check "no warning when both off ($OUT)" lacks "$OUT" "Warning"
check "no warning when both off: one output line ($OUT)" [ "$(printf '%s\n' "$OUT" | wc -l)" -eq 1 ]

setup; profile G9-Work.icc
printf '{ "name" : "Some Other", "deviceType" : "Display", "tagID" : "9" }\n' > "$G9T_IDENTIFIERS"
printf 'allowCombinedBrightness@Display:3=1\n' > "$G9T_DEFAULTS"
run work
check "no warning when the lookup fails (rc=$RC: $OUT)" bash -c '[[ $1 -eq 0 && $2 != *Warning* && $(printf "%s\n" "$2" | wc -l) -eq 1 ]]' _ "$RC" "$OUT"

setup; profile G9-Work.icc
export G9T_READ_ERR='boom'
printf 'allowCombinedBrightness@Display:3=1\n' > "$G9T_DEFAULTS"
printf '#!/bin/sh\necho boom >&2\nexit 1\n' > "$BIN/defaults"
run work
check "no warning when a setting reads unknown ($OUT)" lacks "$OUT" "Warning"
check "no warning when a setting reads unknown: rc 0 (rc=$RC)" [ "$RC" -eq 0 ]

setup Darwin 0 4; profile G9-Work.icc
printf 'allowCombinedBrightness@Display:3=1\nallowSoftwareAdjustments@Display:3=1\n' > "$G9T_DEFAULTS"
run work
check "warning after failed DDC: first line has the by-hand note ($OUT)" has "$(first_line "$OUT")" "set "
check "warning after failed DDC: first line names by hand ($OUT)" has "$(first_line "$OUT")" "by hand"
check "warning after failed DDC: second line is the warning ($OUT)" [ "$(printf '%s\n' "$OUT" | sed -n 2p)" == "$WARN" ]
check "warning after failed DDC: rc 0 (rc=$RC)" [ "$RC" -eq 0 ]

setup
run status
check "status line, both off ($OUT)" has "$OUT" "BetterDisplay: combined brightness off, software adjustments off"
setup
printf 'allowCombinedBrightness@Display:3=1\n' > "$G9T_DEFAULTS"
run status
check "status line, combined on and adjustments not set ($OUT)" has "$OUT" "BetterDisplay: combined brightness on, software adjustments not set"
setup
printf '{ "name" : "Some Other", "deviceType" : "Display", "tagID" : "9" }\n' > "$G9T_IDENTIFIERS"
run status
check "status line, lookup failing ($OUT)" has "$OUT" "BetterDisplay: unknown"
check "status line, lookup failing: rc 0 (rc=$RC)" [ "$RC" -eq 0 ]
setup
printf '#!/bin/sh\necho boom >&2\nexit 1\n' > "$BIN/defaults"
run status
check "status line, a setting unknown ($OUT)" has "$OUT" "BetterDisplay: combined brightness unknown, software adjustments unknown"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[[ $fail -eq 0 ]]
