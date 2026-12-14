#!/usr/bin/env bash
# install.sh: set up g9mode from a clone, on a Mac. Safe to re-run.
#
#   ./install.sh
#
# Installs BetterDisplay, Hammerspoon and betterdisplaycli with Homebrew when
# they are missing, links g9-mode and its Hammerspoon module, adds the require
# line, runs `g9-mode setup`, then (re)starts Hammerspoon so it loads the
# result. Never overwrites a file or a working link of yours. Exits with
# setup's exit code.

set -uo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
    echo "install.sh: macOS only" >&2
    exit 1
fi

REPO="$(cd "$(dirname "$0")" && pwd)"
APPS="${G9_APPLICATIONS:-/Applications}"
START_WAIT="${G9_START_WAIT:-15}"

say() { printf '%s\n' "$*"; }

# 1/2. Apps: install what is missing with Homebrew, or say what to install.
# A failed install does not stop the rest.
brew_install() { # <kind> <name> <brew install args...>
    local kind="$1" name="$2" app=""
    shift 2
    case "$name" in
        betterdisplay) app="BetterDisplay.app" ;;
        hammerspoon) app="Hammerspoon.app" ;;
    esac
    # An app installed by hand counts: brew would refuse it ("already an App").
    if [[ -n "$app" && -d "$APPS/$app" ]]; then
        say "ok: $name is installed"
        return
    fi
    if [[ "$kind" == cask ]]; then
        brew list --cask "$name" > /dev/null 2>&1 && { say "ok: $name is installed"; return; }
    else
        brew list --formula "$name" > /dev/null 2>&1 && { say "ok: $name is installed"; return; }
    fi
    if brew install "$@"; then
        say "fixed: installed $name"
    else
        say "failed: brew install $* did not finish; continuing"
    fi
}

if command -v brew > /dev/null 2>&1; then
    brew_install cask betterdisplay --cask betterdisplay
    brew_install cask hammerspoon --cask hammerspoon
    brew_install formula betterdisplaycli waydabber/betterdisplay/betterdisplaycli
else
    say "todo: Homebrew is not installed. Install these yourself:"
    say "  BetterDisplay (cask betterdisplay)"
    say "  Hammerspoon (cask hammerspoon)"
    say "  betterdisplaycli (waydabber/betterdisplay/betterdisplaycli)"
fi

# 3. Links. Never replace a real file or a working link of the user's.
link() { # <target> <link path>
    local target="$1" path="$2" cur
    mkdir -p "$(dirname "$path")"
    if [[ -L "$path" ]]; then
        cur="$(readlink "$path")"
        if [[ "$cur" == "$target" ]]; then
            say "ok: $path"
        elif [[ -e "$path" ]]; then
            say "todo: $path links to $cur, not $target; left alone"
        else
            if rm -f "$path" && ln -s "$target" "$path"; then
                say "fixed: replaced $path (it pointed to $cur, which no longer exists)"
            else
                say "failed: could not link $path to $target; continuing"
            fi
        fi
    elif [[ -e "$path" ]]; then
        say "todo: $path is a file of yours; left alone (it should link to $target)"
    else
        if ln -s "$target" "$path"; then
            say "fixed: linked $path"
        else
            say "failed: could not link $path to $target; continuing"
        fi
    fi
}
link "$REPO/bin/g9-mode" "$HOME/.local/bin/g9-mode"
link "$REPO/hammerspoon/g9-mode.lua" "$HOME/.hammerspoon/g9-mode.lua"

# 4. The require line, unless a line of init.lua already requires g9-mode.
INIT="$HOME/.hammerspoon/init.lua"
if grep -Eq "^[[:space:]]*require[[:space:](]+[\"']g9-mode[\"']" "$INIT" 2> /dev/null; then
    say "ok: $INIT requires g9-mode"
else
    # Start on a new line if the file does not end with one.
    [[ -s "$INIT" && -n "$(tail -c 1 "$INIT")" ]] && printf '\n' >> "$INIT"
    printf 'require("g9-mode")\n' >> "$INIT" && say "fixed: added require(\"g9-mode\") to $INIT"
fi

# 5. Start BetterDisplay (setup needs it), then wait for the CLI to answer.
# find_cli as in bin/g9-mode: Hammerspoon-less shells may lack Homebrew's PATH.
find_cli() {
    if command -v betterdisplaycli > /dev/null 2>&1; then
        CLI="$(command -v betterdisplaycli)"
    elif [[ -x /opt/homebrew/bin/betterdisplaycli ]]; then
        CLI=/opt/homebrew/bin/betterdisplaycli
    elif [[ -x /usr/local/bin/betterdisplaycli ]]; then
        CLI=/usr/local/bin/betterdisplaycli
    else
        return 1
    fi
}
if [[ -d "$APPS/BetterDisplay.app" ]] && ! pgrep -x BetterDisplay > /dev/null 2>&1; then
    say "Starting BetterDisplay"
    open -a BetterDisplay
fi
if find_cli; then
    waited=0
    until "$CLI" get -identifiers > /dev/null 2>&1; do
        if [[ "$waited" -ge "$START_WAIT" ]]; then
            say "note: betterdisplaycli did not answer within ${START_WAIT}s; setup will say what to fix"
            break
        fi
        sleep 1
        waited=$((waited + 1))
    done
fi

# 6. Setup, run from the clone: a file of yours at the link path may predate it.
"$REPO/bin/g9-mode" setup
rc=$?

# 7. Hammerspoon reads `g9-mode list` when its module loads, so load it now.
if [[ -d "$APPS/Hammerspoon.app" ]]; then
    if pgrep -x Hammerspoon > /dev/null 2>&1; then
        osascript -e 'quit app "Hammerspoon"'
        waited=0
        while pgrep -x Hammerspoon > /dev/null 2>&1 && [[ "$waited" -lt 10 ]]; do
            sleep 1
            waited=$((waited + 1))
        done
    fi
    if pgrep -x Hammerspoon > /dev/null 2>&1; then
        say "todo: Hammerspoon did not quit; reload its config by hand to load g9-mode"
    else
        open -a Hammerspoon
    fi
fi

exit "$rc"
