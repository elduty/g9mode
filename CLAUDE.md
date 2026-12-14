# CLAUDE.md

g9mode switches a Samsung Odyssey Neo G9 49" (G95NA) between display modes from a Mac: `g9-mode` (bash, driving the BetterDisplay CLI over DDC/CI) plus a Hammerspoon hotkey module. It also holds a Python, standard-library-only builder for a Local Dimming firmware patch, built on [zhubaohi/neo-g9-49-dp-ddcci](https://github.com/zhubaohi/neo-g9-49-dp-ddcci).

## This repo is public

The Gitea repo is mirrored to public GitHub (`elduty/g9mode`), including this file, `TODO.md` and `.claude/memory/`. Never commit internal hostnames, URLs, IPs, personal details, ICC profiles or firmware images. Commits use the GitHub no-reply identity set in this clone's `.git/config`.

## Where things live

- Docs: the maintainer's Outline collection `G9mode` (Overview, Decision log).
- Open work: YouTrack project `G9MODE`.
- The calibrated ICC profiles and the install wiring live in the maintainer's dotfiles, which use this repo as a git submodule.

## Memory

Project memory lives in `.claude/memory/` and travels with the repo. On a new machine run `link-claude-memory <repo-path>` once; the global SessionStart hook keeps the link current after that. It is public too, so the same rule applies.
