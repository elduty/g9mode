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

# Fresh simulated Mac for each case: a home with a ColorSync folder, a display
# file, a config with the fixture calibration (Photo RGB 43/46/50 at brightness
# 24, Work RGB 42/46/50 at 35, the Local Dimming patch installed), and stubs
# that report Darwin and log every CLI call.
# $1: OS name uname reports; $2: exit code betterdisplaycli returns;
# $3: exit code for DDC calls only (defaults to $2), to fail just the monitor side;
# $4: exit code for the Local Dimming write (VCP 0xE7) only (defaults to $3).
setup() {
    local os="${1:-Darwin}" rc="${2:-0}" ddc_rc="${3:-${2:-0}}" ld_rc="${4:-${3:-${2:-0}}}"
    export HOME="$ROOT/home"
    export XDG_CONFIG_HOME="$ROOT/config"
    rm -rf "$HOME" "$XDG_CONFIG_HOME" "$LOG"
    mkdir -p "$HOME/Library/ColorSync/Profiles" "$XDG_CONFIG_HOME/g9-mode"
    printf 'Odyssey G95NA\n' > "$XDG_CONFIG_HOME/g9-mode/display"
    config "photo_rgb=43 46 50" "photo_brightness=24" "work_rgb=42 46 50" "work_brightness=35" "local_dimming=patched"
    : > "$LOG"
    printf '#!/bin/sh\necho %s\n' "$os" > "$BIN/uname"
    # shellcheck disable=SC2016  # $* must reach the stub unexpanded
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\ncase "$*" in *-vcp=0xE7*) exit %s;; *-ddc*) exit %s;; esac\nexit %s\n' "$LOG" "$ld_rc" "$ddc_rc" "$rc" > "$BIN/betterdisplaycli"
    chmod +x "$BIN/uname" "$BIN/betterdisplaycli"
    export PATH="$BIN:/usr/bin:/bin"
    export G9_SETTLE=0
}

profile() { : > "$HOME/Library/ColorSync/Profiles/$1"; }
# config <lines...>: replace the config file with these lines.
config() { printf '%s\n' "$@" > "$XDG_CONFIG_HOME/g9-mode/config"; }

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

echo "photo"
setup; profile G9-Photo.icc
run photo
check "photo exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "photo turns HDR off at 120 Hz, applies and protects the Photo profile, then sets RGB 43/46/50 and brightness 24" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Photo.icc -protectSDRProfile=on" \
    "set -name=Odyssey G95NA -ddc -vcp=0x16 -value=43" \
    "set -name=Odyssey G95NA -ddc -vcp=0x18 -value=46" \
    "set -name=Odyssey G95NA -ddc -vcp=0x1A -value=50" \
    "set -name=Odyssey G95NA -ddc -vcp=0x10 -value=24" \
    "set -name=Odyssey G95NA -ddc -vcp=0xE7 -value=0"
check "photo reports RGB, brightness and Local Dimming ($OUT)" has "$OUT" "RGB 43/46/50, brightness 24, Local Dimming Off"
check "photo asks for nothing by hand ($OUT)" lacks "$OUT" "by hand"

echo "work"
setup; profile G9-Photo.icc; profile G9-Work.icc
run work
check "work exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "work applies the Work profile when it exists, then sets RGB 42/46/50 and brightness 35" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Work.icc -protectSDRProfile=on" \
    "set -name=Odyssey G95NA -ddc -vcp=0x16 -value=42" \
    "set -name=Odyssey G95NA -ddc -vcp=0x18 -value=46" \
    "set -name=Odyssey G95NA -ddc -vcp=0x1A -value=50" \
    "set -name=Odyssey G95NA -ddc -vcp=0x10 -value=35" \
    "set -name=Odyssey G95NA -ddc -vcp=0xE7 -value=0"
check "work reports RGB and brightness ($OUT)" has "$OUT" "RGB 42/46/50, brightness 35"

setup; profile G9-Photo.icc
run work
check "work without a Work profile exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "work falls back to the Photo profile with Photo's RGB (the profile is only valid there), at brightness 35" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Photo.icc -protectSDRProfile=on" \
    "set -name=Odyssey G95NA -ddc -vcp=0x16 -value=43" \
    "set -name=Odyssey G95NA -ddc -vcp=0x18 -value=46" \
    "set -name=Odyssey G95NA -ddc -vcp=0x1A -value=50" \
    "set -name=Odyssey G95NA -ddc -vcp=0x10 -value=35" \
    "set -name=Odyssey G95NA -ddc -vcp=0xE7 -value=0"
check "work says it used the Photo profile ($OUT)" has "$OUT" "G9-Photo.icc"

echo "play"
setup; profile G9-Photo.icc
run play
check "play exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "play turns HDR on at 120 Hz, then Local Dimming High; no profile, RGB or brightness" \
    "set -name=Odyssey G95NA -hdr=on -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -ddc -vcp=0xE7 -value=3"
check "play reports Local Dimming High ($OUT)" has "$OUT" "Local Dimming High"
check "play asks for nothing by hand ($OUT)" lacks "$OUT" "by hand"

setup Darwin 0 4; profile G9-Photo.icc
run play
check "play with failing DDC still exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "play with failing DDC says to set Local Dimming by hand ($OUT)" has "$OUT" "set Local Dimming High by hand"

echo "failures"
setup
run photo
check "photo without a Photo profile fails" [ "$RC" -ne 0 ]
expect_log "photo without a Photo profile sends nothing"
check "the error names the missing profile ($OUT)" has "$OUT" "G9-Photo.icc"

setup; profile G9-Photo.icc; rm "$XDG_CONFIG_HOME/g9-mode/display"
run photo
check "no display config fails" [ "$RC" -ne 0 ]
expect_log "no display config sends nothing"
check "the error says how to find the display name ($OUT)" has "$OUT" "-identifiers"

setup Linux; profile G9-Photo.icc
run photo
check "non-macOS fails" [ "$RC" -ne 0 ]
expect_log "non-macOS sends nothing"

setup Darwin 3; profile G9-Photo.icc
run photo
check "a failing betterdisplaycli makes the mode fail" [ "$RC" -ne 0 ]
expect_log "a failed HDR/refresh step stops before the profile step" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz"

setup Darwin 0 4; profile G9-Photo.icc
run photo
check "failed DDC writes do not fail the mode (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "failed DDC writes: HDR, refresh and profile applied first, every monitor write still tried" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Photo.icc -protectSDRProfile=on" \
    "set -name=Odyssey G95NA -ddc -vcp=0x16 -value=43" \
    "set -name=Odyssey G95NA -ddc -vcp=0x18 -value=46" \
    "set -name=Odyssey G95NA -ddc -vcp=0x1A -value=50" \
    "set -name=Odyssey G95NA -ddc -vcp=0x10 -value=24" \
    "set -name=Odyssey G95NA -ddc -vcp=0xE7 -value=0"
check "failed DDC writes say what to set by hand ($OUT)" has "$OUT" "set RGB 43/46/50, Brightness 24 and Local Dimming Off by hand"

setup Darwin 0 0 4; profile G9-Photo.icc
run photo
check "only the Local Dimming write failing still exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "only the Local Dimming write failing is reported ($OUT)" has "$OUT" "Local Dimming Off by hand"

setup; profile G9-Photo.icc
run disco
check "an unknown mode exits 2 (rc=$RC)" [ "$RC" -eq 2 ]
expect_log "an unknown mode sends nothing"

setup; profile G9-Photo.icc; rm "$BIN/betterdisplaycli"
HOME_BIN_CHECK="$(command -v betterdisplaycli || true)"
if [[ -z "$HOME_BIN_CHECK" && ! -x /opt/homebrew/bin/betterdisplaycli && ! -x /usr/local/bin/betterdisplaycli ]]; then
    run photo
    check "a missing betterdisplaycli fails with its name (rc=$RC: $OUT)" [ "$RC" -ne 0 ]
    check "the error names betterdisplaycli" has "$OUT" "betterdisplaycli"
fi

echo "status"
setup; profile G9-Photo.icc
run status
check "status exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "status only reads, brightness last" \
    "get -name=Odyssey G95NA -hdr" \
    "get -name=Odyssey G95NA -refreshRate" \
    "get -name=Odyssey G95NA -colorProfileURL" \
    "get -name=Odyssey G95NA -ddc -vcp=0x10" \
    "get -name=Odyssey G95NA -ddc -vcp=0x16" \
    "get -name=Odyssey G95NA -ddc -vcp=0x18" \
    "get -name=Odyssey G95NA -ddc -vcp=0x1A"
check "status prints a Brightness line ($OUT)" has "$OUT" "Brightness:"
check "status prints an RGB line ($OUT)" has "$OUT" "RGB:"

setup Darwin 0 4; profile G9-Photo.icc
run status
check "status still succeeds when only the brightness read fails (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "status shows brightness as unavailable ($OUT)" has "$OUT" "Brightness: unavailable"
check "status shows RGB as unavailable ($OUT)" has "$OUT" "RGB: unavailable"

setup Darwin 3; profile G9-Photo.icc
run status
check "status fails when betterdisplaycli fails" [ "$RC" -ne 0 ]
expect_log "status stops at the first failed read" \
    "get -name=Odyssey G95NA -hdr"


echo "config: missing"
setup; profile G9-Photo.icc; rm "$XDG_CONFIG_HOME/g9-mode/config"
run photo
check "photo without a config exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "photo without a config sets HDR, refresh and profile only: no RGB, brightness or Local Dimming writes" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Photo.icc -protectSDRProfile=on"
check "photo without a config mentions no RGB ($OUT)" lacks "$OUT" "RGB"
check "photo without a config mentions no brightness ($OUT)" lacks "$OUT" "rightness"
check "photo without a config reminds to set Local Dimming Off in the OSD ($OUT)" has "$OUT" "Monitor: set Local Dimming Off in the OSD"
check "photo without a config asks for nothing by hand ($OUT)" lacks "$OUT" "by hand"

setup; profile G9-Photo.icc; profile G9-Work.icc; rm "$XDG_CONFIG_HOME/g9-mode/config"
run work
check "work without a config exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "work without a config sets HDR, refresh and profile only" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Work.icc -protectSDRProfile=on"
check "work without a config gives the OSD reminder ($OUT)" has "$OUT" "Work: G9-Work.icc, HDR off, 120Hz. Monitor: set Local Dimming Off in the OSD"

setup; rm "$XDG_CONFIG_HOME/g9-mode/config"
run play
check "play without a config exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "play without a config writes no Local Dimming" \
    "set -name=Odyssey G95NA -hdr=on -refreshRate=120Hz"
check "play without a config reminds to set Local Dimming High in the OSD ($OUT)" has "$OUT" "Monitor: set Local Dimming High in the OSD"

echo "config: local_dimming=off"
setup; profile G9-Photo.icc
config "photo_rgb=43 46 50" "photo_brightness=24" "local_dimming=off"
run photo
check "local_dimming=off: photo exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "local_dimming=off: photo sets RGB and brightness but no 0xE7" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Photo.icc -protectSDRProfile=on" \
    "set -name=Odyssey G95NA -ddc -vcp=0x16 -value=43" \
    "set -name=Odyssey G95NA -ddc -vcp=0x18 -value=46" \
    "set -name=Odyssey G95NA -ddc -vcp=0x1A -value=50" \
    "set -name=Odyssey G95NA -ddc -vcp=0x10 -value=24"
check "local_dimming=off: photo message ($OUT)" [ "$OUT" == "Photo: G9-Photo.icc, HDR off, 120Hz, RGB 43/46/50, brightness 24. Monitor: set Local Dimming Off in the OSD" ]

setup Darwin 0 4; profile G9-Photo.icc
config "photo_rgb=43 46 50" "photo_brightness=24" "local_dimming=off"
run photo
check "local_dimming=off with failing DDC exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
check "local_dimming=off with failing DDC: by-hand list without Local Dimming, then the OSD reminder ($OUT)" \
    has "$OUT" "Monitor: set RGB 43/46/50 and Brightness 24 by hand (DDC failed); set Local Dimming Off in the OSD"

setup; config "local_dimming=off"
run play
expect_log "local_dimming=off: play writes no 0xE7" \
    "set -name=Odyssey G95NA -hdr=on -refreshRate=120Hz"
check "local_dimming=off: play gives the OSD reminder ($OUT)" has "$OUT" "set Local Dimming High in the OSD"
check "local_dimming=off: play does not claim DDC failed ($OUT)" lacks "$OUT" "DDC failed"

echo "config: partial"
setup; profile G9-Photo.icc
config "photo_brightness=30" "local_dimming=patched"
run photo
check "brightness only: photo exits 0 (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "brightness only: photo writes brightness and Local Dimming, no RGB" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Photo.icc -protectSDRProfile=on" \
    "set -name=Odyssey G95NA -ddc -vcp=0x10 -value=30" \
    "set -name=Odyssey G95NA -ddc -vcp=0xE7 -value=0"
check "brightness only: photo message ($OUT)" [ "$OUT" == "Photo: G9-Photo.icc, HDR off, 120Hz, brightness 30, Local Dimming Off." ]

setup Darwin 0 4; profile G9-Photo.icc
config "photo_brightness=30" "local_dimming=patched"
run photo
check "brightness only with failing DDC names just what was configured ($OUT)" \
    has "$OUT" "Monitor: set Brightness 30 and Local Dimming Off by hand (DDC failed)"

setup; profile G9-Photo.icc; profile G9-Work.icc
config "work_rgb=40 45 50"
run work
expect_log "work RGB only: RGB written, no brightness, no 0xE7" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Work.icc -protectSDRProfile=on" \
    "set -name=Odyssey G95NA -ddc -vcp=0x16 -value=40" \
    "set -name=Odyssey G95NA -ddc -vcp=0x18 -value=45" \
    "set -name=Odyssey G95NA -ddc -vcp=0x1A -value=50"

setup; profile G9-Photo.icc
config "work_brightness=35"
run work
expect_log "work fallback without photo_rgb: Photo profile, no RGB, the Work brightness" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Photo.icc -protectSDRProfile=on" \
    "set -name=Odyssey G95NA -ddc -vcp=0x10 -value=35"

setup; profile G9-Photo.icc; profile G9-Work.icc
config "photo_rgb=43 46 50" "work_brightness=35"
run work
expect_log "work with its own profile does not borrow photo_rgb" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Work.icc -protectSDRProfile=on" \
    "set -name=Odyssey G95NA -ddc -vcp=0x10 -value=35"

echo "config: format"
setup; profile G9-Photo.icc
config "# my calibration" "" "   " "  photo_rgb = 43 46 50  " "	# indented comment" "photo_brightness=024" "local_dimming=patched"
run photo
check "comments, blank lines and spaces are accepted (rc=$RC: $OUT)" [ "$RC" -eq 0 ]
expect_log "comments and blank lines are skipped, spaces trimmed, leading zeros read as decimal" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Photo.icc -protectSDRProfile=on" \
    "set -name=Odyssey G95NA -ddc -vcp=0x16 -value=43" \
    "set -name=Odyssey G95NA -ddc -vcp=0x18 -value=46" \
    "set -name=Odyssey G95NA -ddc -vcp=0x1A -value=50" \
    "set -name=Odyssey G95NA -ddc -vcp=0x10 -value=24" \
    "set -name=Odyssey G95NA -ddc -vcp=0xE7 -value=0"

setup; profile G9-Photo.icc
printf 'photo_brightness=24' > "$XDG_CONFIG_HOME/g9-mode/config"
run photo
expect_log "a last line without a newline is still read" \
    "set -name=Odyssey G95NA -hdr=off -refreshRate=120Hz" \
    "set -name=Odyssey G95NA -colorProfileURL=file://$HOME/Library/ColorSync/Profiles/G9-Photo.icc -protectSDRProfile=on" \
    "set -name=Odyssey G95NA -ddc -vcp=0x10 -value=24"

# bad_config <name> <key the error must name> <config lines...>: the mode must
# fail before sending anything, and the error must name the key.
bad_config() {
    local name="$1" key="$2"; shift 2
    setup; profile G9-Photo.icc; config "$@"
    run photo
    check "$name fails (rc=$RC: $OUT)" [ "$RC" -ne 0 ]
    expect_log "$name sends nothing"
    check "$name: the error names '$key' ($OUT)" has "$OUT" "$key"
}

echo "config: invalid"
bad_config "an unknown key" "photo_gamma" "photo_brightness=24" "photo_gamma=2.2"
bad_config "a misspelt key" "local_diming" "local_diming=patched"
bad_config "brightness over 100" "photo_brightness" "photo_brightness=101"
bad_config "a negative brightness" "work_brightness" "work_brightness=-1"
bad_config "a non-numeric brightness" "photo_brightness" "photo_brightness=bright"
bad_config "an empty brightness" "work_brightness" "work_brightness="
bad_config "two RGB values" "photo_rgb" "photo_rgb=43 46"
bad_config "four RGB values" "work_rgb" "work_rgb=43 46 50 50"
bad_config "an RGB value over 100" "work_rgb" "work_rgb=43 146 50"
bad_config "an unknown local_dimming value" "local_dimming" "local_dimming=on"
bad_config "a line without =" "photo_brightness" "photo_brightness 24"

setup; profile G9-Photo.icc; config "photo_brightness=24" "photo_gamma=2.2"
run status
check "status also rejects an invalid config" [ "$RC" -ne 0 ]
check "the error gives the line number ($OUT)" has "$OUT" "line 2"

setup; profile G9-Photo.icc
# shellcheck disable=SC2016  # the value must reach the config unexpanded
config 'photo_brightness=$(touch "$HOME/pwned")'
run photo
check "a config value is never executed" [ ! -e "$HOME/pwned" ]
check "a command substitution value is rejected" [ "$RC" -ne 0 ]

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[[ $fail -eq 0 ]]
