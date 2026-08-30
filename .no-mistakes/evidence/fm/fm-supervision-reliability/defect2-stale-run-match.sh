#!/usr/bin/env bash
# Defect 2 (fm-crew-state-stale-run-match), end to end as a captain experiences
# it, run side by side against the BEFORE tree (origin/main @ 1fbc7bb) and the
# AFTER tree (this branch).
#
# The 2026-08-27 incident: a healthy task waiting on a validation round was
# reported "state: failed - run failed" four times in one afternoon. Shape: a
# crew branch has a LIVE no-mistakes run whose head the crew worktree does not
# have as its current tip - no-mistakes commits its review fixes inside its OWN
# repo mirror (~/.no-mistakes/repos/<id>.git), and the worker itself commits on
# top while validating - and an OLDER, FAILED run for the same branch whose
# head IS the crew worktree's HEAD, so it binds perfectly. The worker is
# genuinely busy validating.
#
# bin/fm-crew-state.sh is the read the watcher's stuck-crew check and every
# captain-facing digest consume. This shows what it reports for that crew.
#
# Usage: defect2-stale-run-match.sh <tree-root> <label>
set -u

TREE=$1
LABEL=$2
SANDBOX=$(mktemp -d "${TMPDIR:-/tmp}/fm-defect2-XXXXXX")

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }

# A scene's crew worktree, state dir and fakebin. The fake `no-mistakes`
# mirrors the real command surface fm-crew-state uses: `axi status` (the
# repo-wide active-or-most-recent run) and `no-mistakes runs --limit N` (the
# plain-text coarse list, newest first). The fake tmux renders a busy pane.
new_scene() {  # <name> <branch> -> sets WT STATE FB
  local name=$1 branch=$2
  WT="$SANDBOX/$name/wt"; STATE="$SANDBOX/$name/state"; FB="$SANDBOX/$name/fakebin"
  mkdir -p "$WT" "$STATE" "$FB"
  git -C "$WT" init -q
  git -C "$WT" -c user.name=fmtest -c user.email=fmtest@example.invalid \
    commit -q --allow-empty -m init
  git -C "$WT" checkout -q -b "$branch"
  cat > "$FB/no-mistakes" <<'SH'
#!/usr/bin/env bash
set -u
case "${1:-}" in
  axi) shift
    case "${1:-}" in
      status) shift
        if [ "${1:-}" = --run ]; then printf '%s\n' "${FM_FAKE_AXI_STATUS_RUN:-}"
        else printf '%s\n' "${FM_FAKE_AXI_STATUS:-}"; fi ;;
      logs) printf '%s\n' "${FM_FAKE_CI_LOGS:-}" ;;
    esac ;;
  runs) printf '%s\n' "${FM_FAKE_RUNS_LIST:-}" ;;
esac
exit 0
SH
  cat > "$FB/tmux" <<'SH'
#!/usr/bin/env bash
set -u
case "${1:-}" in
  display-message) printf '%%1\n' ;;
  capture-pane) printf 'work in progress\nesc to interrupt\n' ;;
esac
exit 0
SH
  chmod +x "$FB/no-mistakes" "$FB/tmux"
  printf 'window=fm:fm-%s\nworktree=%s\nkind=ship\nharness=claude\n' "$name" "$WT" > "$STATE/$name.meta"
  printf 'working: validating\n' > "$STATE/$name.status"
  "$TREE/bin/fm-busy-event.sh" arm "$STATE" "$name" >/dev/null
  export FM_FAKE_AXI_STATUS_RUN='' FM_FAKE_CI_LOGS=''
}

report() {  # <id>
  local out
  printf '\n$ fm-crew-state.sh %s\n' "$1"
  out=$(PATH="$FB:$PATH" FM_STATE_OVERRIDE="$STATE" "$TREE/bin/fm-crew-state.sh" "$1")
  printf '%s\n' "$out" | sed 's/^/    /'
  case "$out" in
    *"state: failed"*)
      printf '    => WRONG: a healthy, busy, validating crew is reported FAILED from a\n'
      printf '       superseded run a newer run already replaced. `failed` is terminal in the\n'
      printf '       lifecycle, so live work reads as dead.\n' ;;
    *"state: working"*)
      printf '    => CORRECT: the newest run does not bind to this worktree, so nothing is\n'
      printf '       attributed from a run and the pane answers - the crew reads as working.\n' ;;
    *) printf '    => (unexpected verdict)\n' ;;
  esac
}

printf '================================================================\n'
printf ' %s   (tree: %s)\n' "$LABEL" "$TREE"
printf '================================================================\n'

# ---------------------------------------------------------------------------
say "SCENE 1 - the newest run's head RESOLVES here but is no longer the tip"
# ---------------------------------------------------------------------------
new_scene moved fm/feat-moved-on
OLDER=$(git -C "$WT" rev-parse --short=8 HEAD)
git -C "$WT" -c user.name=fmtest -c user.email=fmtest@example.invalid \
  commit -q --allow-empty -m "the worker moved on after the run started"
NOW=$(git -C "$WT" rev-parse --short=8 HEAD)
export FM_FAKE_AXI_STATUS="run:
  id: \"01RUN\"
  branch: fm/other-crew
  status: running
  head: \"deadbeef\"
  pr: \"\"
  findings: none
  steps[2]{step,status,findings,duration_ms}:
    intent,completed,0,0
    review,running,0,0"
export FM_FAKE_RUNS_LIST="  running    fm/feat-moved-on ${OLDER}  2026-08-27 19:02
  failed     fm/feat-moved-on ${NOW}  2026-08-27 17:17"
printf '    crew worktree HEAD : %s   (the worker committed on top while validating)\n' "$NOW"
printf '    pane               : busy\n'
printf '    `no-mistakes axi status` answers for ANOTHER crew, so the coarse list is consulted:\n'
printf '%s\n' "$FM_FAKE_RUNS_LIST" | sed 's/^/    /'
printf '      row 1 = the branch'"'"'s LIVE run, at the commit the worktree has moved past\n'
printf '      row 2 = an OLDER, superseded FAILED run - at this worktree'"'"'s exact HEAD, so it binds\n'
report moved

# ---------------------------------------------------------------------------
say "SCENE 2 - the branch's OWN run answers, but its head is not a commit here"
# ---------------------------------------------------------------------------
new_scene mismatch fm/feat-mismatch
SHORT=$(git -C "$WT" rev-parse --short=8 HEAD)
export FM_FAKE_AXI_STATUS='run:
  id: "01LIVE"
  branch: fm/feat-mismatch
  status: running
  head: "305b0969"'
export FM_FAKE_RUNS_LIST="  failed     fm/feat-mismatch ${SHORT}  2026-08-27 17:17"
printf '    crew worktree HEAD : %s\n' "$SHORT"
printf '    pane               : busy\n'
printf '    `no-mistakes axi status` answers for THIS branch - a LIVE run at head 305b0969,\n'
printf '    a commit no-mistakes made inside its own repo mirror, so this worktree cannot\n'
printf '    resolve it. The coarse list for the same branch holds only:\n'
printf '%s\n' "$FM_FAKE_RUNS_LIST" | sed 's/^/    /'
printf '      ^ an OLDER, superseded FAILED run - at this worktree'"'"'s exact HEAD, so it binds\n'
report mismatch

rm -rf "$SANDBOX"
