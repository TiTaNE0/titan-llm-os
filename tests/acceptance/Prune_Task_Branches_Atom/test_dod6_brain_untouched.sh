#!/usr/bin/env bash
# DoD 6: no file under 03_Brain is touched by this atom (registration belongs to Graduate_Autonomy_v2_1_Kernel).
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
eq "git diff HEAD -- 03_Brain is empty" "$(git -C "$VAULT" diff HEAD --stat -- 03_Brain)" ""
eq "no untracked file under 03_Brain" "$(git -C "$VAULT" ls-files --others --exclude-standard -- 03_Brain)" ""
eq "atom never names a 03_Brain path to write" "$(grep -c '03_Brain' "$ATOM" | tr -d ' ')" 0
# running the atom (dry-run on the live repo, real run on temp repos) leaves 03_Brain checksums unchanged
B0="$(find "$VAULT/03_Brain" -type f | sort | while IFS= read -r f; do cksum "$f"; done | cksum)"
run --repo "$VAULT" --dry-run
R="$TMP/r"; mkrepo "$R"; git -C "$R" branch orch/x main; run --repo "$R"
eq "03_Brain checksums unchanged after runs" "$(find "$VAULT/03_Brain" -type f | sort | while IFS= read -r f; do cksum "$f"; done | cksum)" "$B0"
finish
