#!/usr/bin/env bash
# Tests for install.sh.
#
# install.sh runs on a Mac with Homebrew, so uname, brew, betterdisplaycli,
# pgrep, open, osascript and sleep are stubbed on PATH. Each stub appends its
# argv to its own log, and the stubs that matter for ordering (setup, open,
# osascript) also append to one events log. install.sh is copied into a temp
# repo together with a stub bin/g9-mode (logs `setup`, exits $G9T_SETUP_RC) and
# a placeholder hammerspoon/g9-mode.lua. $G9_APPLICATIONS points at a temp
# folder where the brew stub creates the .app folders.
#
# Usage: tests/install.sh

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:-$REPO_ROOT/install.sh}"

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT
pass=0
fail=0
ok()  { printf '  PASS: %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf '  FAIL: %s\n' "$1"; fail=$((fail + 1)); }
# check <name> <command...>: PASS if the command succeeds, FAIL otherwise.
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
has() { [[ "$1" == *"$2"* ]]; }

BIN="$ROOT/bin"
LOGS="$ROOT/logs"
REPO="$ROOT/repo"
APPS="$ROOT/Applications"

# fresh: a new simulated Mac with Homebrew, nothing installed, no g9-mode files.
fresh() {
    export HOME="$ROOT/home"
    rm -rf "$HOME" "$LOGS" "$BIN" "$REPO" "$APPS"
    mkdir -p "$HOME" "$LOGS" "$BIN" "$APPS" "$REPO/bin" "$REPO/hammerspoon"
    export G9_APPLICATIONS="$APPS"
    unset G9T_SETUP_WRITES_CONFIG
    export G9T_SETUP_RC=0 G9T_BREW_LIST_RC=1 G9T_BREW_INSTALL_RC=0 G9T_CLI_OK_AFTER=1
    export G9_START_WAIT=5
    cp "$SRC" "$REPO/install.sh" 2> /dev/null
    chmod +x "$REPO/install.sh"
    : > "$REPO/hammerspoon/g9-mode.lua"
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/setup.log"\nprintf "setup\\n" >> "%s/events.log"\nif [ -n "${G9T_SETUP_WRITES_CONFIG:-}" ]; then d="${XDG_CONFIG_HOME:-$HOME/.config}/g9-mode"; mkdir -p "$d"; : > "$d/config"; fi\nexit "$G9T_SETUP_RC"\n' "$LOGS" "$LOGS" > "$REPO/bin/g9-mode"
    chmod +x "$REPO/bin/g9-mode"
    printf '#!/bin/sh\necho Darwin\n' > "$BIN/uname"
    # brew: `list` exits $G9T_BREW_LIST_RC; `install` exits $G9T_BREW_INSTALL_RC
    # and, when it succeeds, creates the .app folder of a cask.
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/brew.log"\ncase "$1" in\n  list) exit "$G9T_BREW_LIST_RC";;\n  install) [ "$G9T_BREW_INSTALL_RC" -eq 0 ] || exit "$G9T_BREW_INSTALL_RC"\n    case "$*" in *betterdisplay) mkdir -p "$G9_APPLICATIONS/BetterDisplay.app";; *hammerspoon) mkdir -p "$G9_APPLICATIONS/Hammerspoon.app";; esac;;\nesac\nexit 0\n' "$LOGS" > "$BIN/brew"
    # betterdisplaycli: fails until its $G9T_CLI_OK_AFTER-th call.
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/bd.log"\nn=$(wc -l < "%s/bd.log")\n[ "$n" -ge "$G9T_CLI_OK_AFTER" ]\n' "$LOGS" "$LOGS" > "$BIN/betterdisplaycli"
    # pgrep -x <App>: running when $LOGS/running-<App> exists.
    # shellcheck disable=SC2016
    printf '#!/bin/sh\n[ -e "%s/running-$2" ]\n' "$LOGS" > "$BIN/pgrep"
    # open -a <App>: logged, and the app is running from then on.
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/open.log"\nprintf "open %%s\\n" "$*" >> "%s/events.log"\n: > "%s/running-$2"\nexit 0\n' "$LOGS" "$LOGS" "$LOGS" > "$BIN/open"
    # osascript -e 'quit app "X"': logged, and X stops running.
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/osascript.log"\nprintf "osascript %%s\\n" "$*" >> "%s/events.log"\napp=${2#quit app \\"}\nrm -f "%s/running-${app%%\\"}"\nexit 0\n' "$LOGS" "$LOGS" "$LOGS" > "$BIN/osascript"
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/sleep.log"\nexit 0\n' "$LOGS" > "$BIN/sleep"
    chmod +x "$BIN"/*
    export PATH="$BIN:/usr/bin:/bin"
}
no_brew() { rm -f "$BIN/brew"; }
installed() { mkdir -p "$APPS/$1.app"; }
running() { : > "$LOGS/running-$1"; }
LINK_BIN() { printf '%s' "$HOME/.local/bin/g9-mode"; }
LINK_LUA() { printf '%s' "$HOME/.hammerspoon/g9-mode.lua"; }
INIT() { printf '%s' "$HOME/.hammerspoon/init.lua"; }

run() { OUT="$(cd "$ROOT" && "$REPO/install.sh" 2>&1)"; RC=$?; }
log() { cat "$LOGS/$1.log" 2> /dev/null; }
count() { [[ -e "$LOGS/$1.log" ]] || { echo 0; return; }; grep -c -- "$2" "$LOGS/$1.log" || true; }
# before <log-a> <log-b>: the first line of events.log containing a precedes the first containing b.
event_line() { grep -n -m 1 -- "$1" "$LOGS/events.log" 2> /dev/null | cut -d: -f1; }
before() { local a b; a="$(event_line "$1")"; b="$(event_line "$2")"; [[ -n "$a" && -n "$b" && "$a" -lt "$b" ]]; }
requires() { grep -c '^require("g9-mode")$' "$(INIT)"; }

echo "install: fresh Mac with Homebrew"
for rc in 0 1; do
    fresh
    G9T_SETUP_RC=$rc run
    check "rc $rc equals setup's ($RC: $OUT)" test "$RC" -eq "$rc"
    brew="$(log brew)"
    check "brew installs BetterDisplay" has "$brew" "install --cask betterdisplay"
    check "brew installs Hammerspoon" has "$brew" "install --cask hammerspoon"
    check "brew installs the CLI" has "$brew" "install waydabber/betterdisplay/betterdisplaycli"
    check "bin link points into the repo" test "$(readlink "$(LINK_BIN)")" = "$REPO/bin/g9-mode"
    check "lua link points into the repo" test "$(readlink "$(LINK_LUA)")" = "$REPO/hammerspoon/g9-mode.lua"
    check "init.lua has one require" test "$(requires)" -eq 1
    check "setup ran once" test "$(count setup 'setup')" -eq 1
done

echo "install: no Homebrew"
fresh; no_brew
run
check "names the three installs ($OUT)" bash -c '[[ "$1" == *betterdisplay* && "$1" == *hammerspoon* && "$1" == *waydabber/betterdisplay/betterdisplaycli* ]]' _ "$OUT"
check "still links" test -L "$(LINK_BIN)" -a -L "$(LINK_LUA)"
check "still runs setup" test "$(count setup setup)" -eq 1

echo "install: failed brew install"
fresh; G9T_BREW_INSTALL_RC=1 run
check "says continuing ($OUT)" has "$OUT" "continuing"
check "still links and runs setup" test -L "$(LINK_BIN)" -a "$(count setup setup)" -eq 1

echo "install: re-run"
fresh; run
init_before="$(cat "$(INIT)")"
rm -f "$LOGS/brew.log" "$LOGS/setup.log"
G9T_BREW_LIST_RC=0 run
check "init.lua unchanged" test "$(cat "$(INIT)")" = "$init_before"
check "no brew install when installed" test "$(count brew install)" -eq 0
check "links kept" test "$(readlink "$(LINK_BIN)")" = "$REPO/bin/g9-mode"
check "setup ran again" test "$(count setup setup)" -eq 1

echo "install: existing require forms"
for form in 'require "g9-mode"' "require('g9-mode')" 'require("g9-mode")'; do
    fresh; mkdir -p "$HOME/.hammerspoon"
    printf 'hs.alert("x")\n%s\n' "$form" > "$(INIT)"
    run
    check "not appended after: $form" test "$(grep -c 'g9-mode' "$(INIT)")" -eq 1
done
fresh; mkdir -p "$HOME/.hammerspoon"
printf -- '-- require("g9-mode")' > "$(INIT)"
run
check "commented-out require does not count; appended on its own line" \
    test "$(grep -c '^require("g9-mode")$' "$(INIT)")" -eq 1

echo "install: links"
fresh; mkdir -p "$HOME/.local/bin"; ln -s "$ROOT/gone" "$(LINK_BIN)"
run
check "dangling link replaced" test "$(readlink "$(LINK_BIN)")" = "$REPO/bin/g9-mode"
check "dangling link noted ($OUT)" has "$OUT" "replac"
fresh; mkdir -p "$HOME/.local/bin"; : > "$ROOT/mine"; ln -s "$ROOT/mine" "$(LINK_BIN)"
run
check "working link to another file kept" test "$(readlink "$(LINK_BIN)")" = "$ROOT/mine"
check "working link reported ($OUT)" has "$OUT" "$ROOT/mine"
check "setup still runs from the repo" test "$(count setup setup)" -eq 1
fresh; mkdir -p "$HOME/.hammerspoon"; echo mine > "$(LINK_LUA)"
run
check "real file kept" test "$(cat "$(LINK_LUA)")" = mine -a ! -L "$(LINK_LUA)"
check "real file reported ($OUT)" has "$OUT" "$(LINK_LUA)"
check "setup still runs from the repo (real file)" test "$(count setup setup)" -eq 1

echo "install: BetterDisplay"
fresh; installed BetterDisplay; G9T_CLI_OK_AFTER=3 G9_START_WAIT=5 run
check "BetterDisplay opened before setup" before "open -a BetterDisplay" "setup"
check "waited for the CLI: 2 sleeps ($(log sleep | wc -l))" test "$(count sleep 1)" -eq 2
check "setup ran once" test "$(count setup setup)" -eq 1
fresh; installed BetterDisplay; running BetterDisplay; run
check "running BetterDisplay is not opened" test "$(count open BetterDisplay)" -eq 0
fresh; installed BetterDisplay; G9T_CLI_OK_AFTER=99 G9_START_WAIT=2 G9T_SETUP_RC=1 run
check "CLI never answers: setup still runs once" test "$(count setup setup)" -eq 1
check "CLI never answers: rc is setup's ($RC)" test "$RC" -eq 1
check "CLI never answers: waited 2 s" test "$(count sleep 1)" -eq 2

echo "install: Hammerspoon after setup"
fresh; installed Hammerspoon; run
check "not running: opened after setup" before "setup" "open -a Hammerspoon"
check "not running: not quit" test "$(count osascript Hammerspoon)" -eq 0
fresh; installed Hammerspoon; running Hammerspoon; run
check "running: quit after setup" before "setup" 'quit app "Hammerspoon"'
check "running: opened after the quit" before 'quit app "Hammerspoon"' "open -a Hammerspoon"
fresh; run
fresh; no_brew; run
check "not installed, no brew: not opened" test "$(count open Hammerspoon)" -eq 0

echo "install: hand-installed apps"
fresh; installed BetterDisplay; installed Hammerspoon; run
check "no cask install for apps already in the Applications folder" test "$(count brew 'install --cask')" -eq 0
check "says ok for them ($OUT)" has "$OUT" "ok: betterdisplay"
check "no failed: line" bash -c '[[ "$1" != *failed:* ]]' _ "$OUT"

echo "install: relink fails"
fresh; mkdir -p "$HOME/.local/bin"; ln -s "$ROOT/gone" "$(LINK_BIN)"
printf '#!/bin/sh\nexit 1\n' > "$BIN/ln"; chmod +x "$BIN/ln"
run
check "failed: names the path ($OUT)" has "$OUT" "failed: could not link $(LINK_BIN)"
check "no fixed: line for it" bash -c '[[ "$1" != *"fixed: replaced"* ]]' _ "$OUT"
check "carries on to setup" test "$(count setup setup)" -eq 1

echo "install: Hammerspoon will not quit"
fresh; installed Hammerspoon; running Hammerspoon
printf '#!/bin/sh\nexit 0\n' > "$BIN/osascript"; chmod +x "$BIN/osascript"
G9T_SETUP_RC=1 run
check "says it did not quit ($OUT)" has "$OUT" "did not quit"
check "not opened" test "$(count open Hammerspoon)" -eq 0
check "rc is setup's ($RC)" test "$RC" -eq 1

echo "install: init.lua"
fresh; mkdir -p "$HOME/.hammerspoon/init.lua"
run
check "failed write reported ($OUT)" has "$OUT" "failed: could not write $(INIT)"
check "carries on to setup" test "$(count setup setup)" -eq 1
fresh; mkdir -p "$HOME/.hammerspoon"; printf 'hs.alert("x")\n' > "$(INIT)"
run
check "newline-terminated init.lua gets no blank line" test "$(grep -c '^$' "$(INIT)")" -eq 0
check "require appended" test "$(requires)" -eq 1
fresh; mkdir -p "$HOME/.hammerspoon"; printf 'hs.alert("x")' > "$(INIT)"
run
check "unterminated init.lua: require on its own line" test "$(requires)" -eq 1

echo "install: Hammerspoon restarts only when something changed"
fresh; installed Hammerspoon; run
rm -f "$LOGS/events.log" "$LOGS/osascript.log" "$LOGS/open.log"
run
check "nothing changed: no quit" test "$(count osascript Hammerspoon)" -eq 0
check "nothing changed: no open" test "$(count open Hammerspoon)" -eq 0
check "nothing changed: says so ($OUT)" has "$OUT" "ok: Hammerspoon is running with g9-mode"
rm -f "$LOGS/events.log" "$LOGS/osascript.log" "$LOGS/open.log"
G9T_SETUP_WRITES_CONFIG=1 run
check "config newly written by setup: quit" test "$(count osascript Hammerspoon)" -eq 1
check "config newly written by setup: opened after" before 'quit app "Hammerspoon"' "open -a Hammerspoon"
rm -f "$LOGS/events.log" "$LOGS/osascript.log" "$LOGS/open.log"
G9T_SETUP_WRITES_CONFIG=1 run
check "config already there: no restart" test "$(count osascript Hammerspoon)" -eq 0
fresh; installed Hammerspoon; run
rm -f "$LOGS/osascript.log" "$LOGS/open.log" "$(LINK_LUA)"
run
check "link recreated: restart" test "$(count osascript Hammerspoon)" -eq 1
fresh; installed Hammerspoon; run
rm -f "$LOGS/osascript.log" "$LOGS/open.log" "$(INIT)"
run
check "require appended again: restart" test "$(count osascript Hammerspoon)" -eq 1

echo "install: not macOS"
fresh; printf '#!/bin/sh\necho Linux\n' > "$BIN/uname"
run
check "exits 1 ($RC)" test "$RC" -eq 1
check "says macOS only ($OUT)" has "$OUT" "macOS only"
check "does nothing" bash -c '[ ! -e "$1" ] && [ ! -e "$2/brew.log" ] && [ ! -e "$2/setup.log" ]' _ "$HOME/.local" "$LOGS"

echo
printf 'passed: %d, failed: %d\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
