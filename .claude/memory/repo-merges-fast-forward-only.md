---
name: repo-merges-fast-forward-only
description: g9mode's Gitea repo takes only fast-forward merges, so Raven approves but never merges - merge by hand after approval and green CI
metadata:
  type: project
---

The repo is mirrored to public GitHub, so squash merges (which would put other identities in the history) are off. Raven approves and leaves the PR open.

**How to apply:** after an approval on the current head and successful CI, merge with `tea api -X POST -d '{"Do":"fast-forward-only","head_commit_id":"<sha>","delete_branch_after_merge":true}' /repos/<owner>/g9mode/pulls/<n>/merge`. Stacked branches work well, as the commits keep their hashes. `tea pr create` from a worktree needs `--repo`. `lua5.4` and `shellcheck` may be missing locally: `apt-get download` plus `dpkg -x` into a scratch folder is enough.
