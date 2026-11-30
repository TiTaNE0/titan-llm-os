#!/usr/bin/env bash
# Shared sandbox for Git_Flow_C_Publish_Drift_Cleanup acceptance tests. Sandbox repos, a local bare
# origin and a stubbed gh under mktemp only. The real repository is only read (static checks).
# ACC_SKIP_GATEWAY=1: no gateway or suite loop of the real vault runs here.
set -uo pipefail
unset TITAN_SESSION_ID TELEMETRY_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR FAKE_GIT_FAIL_MATCH
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C TZ=UTC GIT_TERMINAL_PROMPT=0 ACC_SKIP_GATEWAY=1
VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
FAILED=0
fail() { echo "FAIL: $1" >&2; FAILED=1; }
pass() { echo "ok: $1"; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (expected [$3] got [$2])"; fi; }
has() { if printf '%s' "$2" | grep -Fq -- "$3"; then pass "$1"; else fail "$1 (missing [$3] in [$2])"; fi; }
hasnt() { if printf '%s' "$2" | grep -Fq -- "$3"; then fail "$1 (unexpected [$3] in [$2])"; else pass "$1"; fi; }
finish() { [ "$FAILED" -eq 0 ] && { echo PASS; exit 0; }; echo FAILED >&2; exit 1; }

RG="$(command -v git)"
mkdir -p "$TMP/shim" "$TMP/q"
export GITLOG="$TMP/git.log" GHLOG="$TMP/gh.log" GHSTATE="$TMP/ghstate" GWFLAG="$TMP/gwflag"
: > "$GITLOG"; : > "$GHLOG"; mkdir -p "$GHSTATE" "$GWFLAG"
cat > "$TMP/shim/git" <<G
#!/bin/bash
printf '%s\\n' "\$*" >> "\$GITLOG"
exec "$RG" "\$@"
G
cat > "$TMP/shim/gh" <<'G'
#!/bin/bash
echo "$*" >> "$GHLOG"
head=""; state=""; prev=""
for a in "$@"; do case "$prev" in --head) head="$a";; --state) state="$a";; esac; prev="$a"; done
key="$(printf '%s' "$head" | tr '/' '_')"
case "$1 $2" in
  "pr list") if [ "$state" = open ]; then cat "$GHSTATE/open_$key" 2>/dev/null; else cat "$GHSTATE/merged_$key" 2>/dev/null; fi; exit 0;;
  "pr create") if [ -e "$GHSTATE/fail_create" ]; then rm -f "$GHSTATE/fail_create"; echo "gh: injected create failure" >&2; exit 1; fi
     n="$(cat "$GHSTATE/count" 2>/dev/null || echo 0)"; n=$((n+1)); echo "$n" > "$GHSTATE/count"
     echo "https://example.test/pr/$n" >> "$GHSTATE/open_$key"; echo "https://example.test/pr/$n"; exit 0;;
esac
exit 0
G
chmod +x "$TMP/shim/git" "$TMP/shim/gh"
export PATH="$TMP/shim:$PATH"

V="$TMP/vault"; S="$V/.scripts"
mkdir -p "$S" "$V/04_Logs/Telemetry" "$V/02_Tasks/Proj" "$V/99_Archive/Tasks/2026/Proj"
for f in publish drift_check epic_switch_check lib_git_flow_publish lib_git_flow lib_epic lib_section persona_check emit_telemetry queue_attention panel_guard run_gateway; do
  cp "$VAULT/.scripts/$f.sh" "$S/"
done
chmod +x "$S"/*.sh
printf '{\n  "persona": "Executioner",\n  "session_id": "acc",\n  "started_at": "2026-11-30T00:00:00Z",\n  "agent_surface": "test"\n}\n' > "$V/.session_state.json"

EPIC_S='[[Epic - Sandbox]]'; EPIC_O='[[Epic - Other]]'
R=""; O=""; Q=""; RC=0; OUT=""; ERR=""
run_in() { local cwd="$1" sc="$2"; shift 2; RC=0; : > "$GITLOG"; : > "$GHLOG"
  (cd "$cwd" && /bin/bash "$S/$sc" "$@") >"$TMP/out" 2>"$TMP/err" || RC=$?
  OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"; }
pub() { run_in "$R" publish.sh "$@" --source-persona Executioner --queue-file "$Q"; }
pe() { pub --mode epic --project Proj --epic "$EPIC_S" "$@"; }
pt() { pub --mode tail --project Proj "$@"; }
pc() { pub --mode cleanup --project Proj --epic "$EPIC_S" "$@"; }
pb() { pub --mode backup --task-path "$V/02_Tasks/Proj/$1.md"; }
dc() { run_in "$R" drift_check.sh --task-path "$V/02_Tasks/Proj/$1.md" --queue-file "$Q" "${@:2}"; }
sw() { run_in "$R" epic_switch_check.sh --task-path "$V/02_Tasks/Proj/$1.md"; }
g() { "$RG" -C "$R" "$@"; }
rp() { g rev-parse "$1"; }
parents_of() { g rev-list --parents -n 1 "$1" | cut -d' ' -f2-; }
head_br() { g symbolic-ref --short HEAD; }
exists() { g show-ref --verify --quiet "refs/heads/$1"; }
rexists() { g show-ref --verify --quiet "refs/remotes/origin/$1"; }
oref() { "$RG" --git-dir="$O" rev-parse -q --verify "refs/heads/$1" 2>/dev/null || echo none; }
ostate() { { "$RG" --git-dir="$O" for-each-ref; find "$O/objects" -type f | wc -l; } | cksum; }
snap() { { g for-each-ref --format='%(refname) %(objectname)'; g symbolic-ref -q HEAD || echo detached
  g ls-files -s | cksum; g status --porcelain
  (cd "$R" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 cksum); } | cksum; }
gitfiles() { (cd "$R/.git" && find . -type f -print0 | sort -z | xargs -0 cksum | cksum); }
entries() { if [ -f "$Q" ]; then grep -c "$1" "$Q" || true; else echo 0; fi; }
pr_count() { cat "$GHSTATE/count" 2>/dev/null || echo 0; }
has_call() { grep -Eq "$1" "$2"; }

new_repo() { # <name> <staging yes|no>
  local name="$1" st="$2" f n
  R="$TMP/$name/repo"; O="$TMP/$name/origin.git"; Q="$TMP/q/$name.md"
  rm -f "$Q" "$V/02_Tasks/Proj/"*.md "$V/99_Archive/Tasks/2026/Proj/"*.md
  rm -rf "$V/04_Logs/Orchestrator" "$GHSTATE" "$GWFLAG"; mkdir -p "$GHSTATE" "$GWFLAG" "$R/tests"
  "$RG" init -q -b main "$R"; g config user.name T; g config user.email t@e.com
  for f in a b x y z; do printf '%s0\n' $f > "$R/$f.txt"; done
  for n in 1 2 3 4 5; do
    printf '#!/bin/bash\necho %s >> "$GWFLAG/runs.log"\nif [ -e "$GWFLAG/red_%s" ]; then echo "gateway %s is red"; exit 1; fi\necho green\nexit 0\n' "$n" "$n" "$n" > "$R/tests/gw_$n.sh"
  done
  g add -A; g commit -q -m init
  "$RG" init -q --bare -b main "$O"
  g remote add origin "$O"; g push -q -u origin main; g remote set-head origin main >/dev/null
  if [ "$st" = yes ]; then g switch -q -c staging; printf 'stg\n' > "$R/stg.txt"; g add -A; g commit -q -m stg-base; g push -q -u origin staging; fi
}
mk_task() { # <Name> <epic> <status> <gw N|na> [archive]
  local dir="$V/02_Tasks/Proj" cmd
  [ "${5:-}" = archive ] && dir="$V/99_Archive/Tasks/2026/Proj"
  if [ "$4" = na ]; then cmd='n/a - no automated check'; else cmd="\`bash tests/gw_$4.sh\`"; fi
  printf -- '---\nproject: [[Proj]]\nepic: %s\nstatus: %s\n---\n\n# Task: %s\n\n## 🧪 Verification Gateway\n- **Test Command:** %s\n\n## 📐 Spec\n\n### Files touched\n- [EDIT] `x.txt`\n' "$2" "$3" "$1" "$cmd" > "$dir/$1.md"
}
land() { g switch -q "$1"; printf '%s\n' "$4" > "$R/$3"; g add -A; g commit -q -m "task $2" -m "Task-Branch: task/$2"; }
commit_local() { printf '%s\n' "$2" > "$R/$1"; g add -A; g commit -q -m "$3"; }
setup_epic_staging() { # epic/sandbox with T_e1,T_e2; staging advanced by T_s1 (epic none); HEAD on epic
  new_repo "$1" yes
  g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt ex1; land epic/sandbox T_e2 y.txt ey1
  land staging T_s1 z.txt sz1; g switch -q epic/sandbox
  mk_task T_e1 "$EPIC_S" done 1; mk_task T_e2 "$EPIC_S" done 2; mk_task T_s1 none done 3 archive
  mk_task T_na "$EPIC_S" done na; mk_task T_o "$EPIC_O" in_progress 5
}
setup_epic_nostaging() { # main + epic/sandbox with two tasks; HEAD on epic
  new_repo "$1" no
  g switch -q -c epic/sandbox; land epic/sandbox T_e1 x.txt ex1; land epic/sandbox T_e2 y.txt ey1
  mk_task T_e1 "$EPIC_S" done 1; mk_task T_e2 "$EPIC_S" done 2
}
