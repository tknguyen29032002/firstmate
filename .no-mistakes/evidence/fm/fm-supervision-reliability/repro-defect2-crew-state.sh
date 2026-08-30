#!/usr/bin/env bash
# End-to-end demonstration of Defect 2: "a healthy waiting job reported as
# failed".
#
# Drives the REAL bin/fm-crew-state.sh of the tree passed in $1 - the helper the
# watcher and the captain-facing fleet views read - over real throwaway git
# repos, a fake `no-mistakes` CLI serving real-shaped run rows, and a fake tmux
# pane that is genuinely busy.
set -u
ROOT=$1
LABEL=$2
WORK=$(mktemp -d "${TMPDIR:-/tmp}/fmdemo2.XXXXXX")
FB="$WORK/fakebin"; mkdir -p "$FB"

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
  capture-pane)
    if [ "${FM_FAKE_BUSY:-0}" = 1 ]; then printf 'reviewing the mapping leaf filter\nesc to interrupt\n'
    else printf 'all quiet\n> \n'; fi ;;
esac
exit 0
SH
chmod +x "$FB/no-mistakes" "$FB/tmux"
export FM_FAKE_BUSY=1 FM_FAKE_CI_LOGS="" FM_FAKE_AXI_STATUS_RUN=""

printf '=========================================================================\n'
printf ' DEFECT 2 - a healthy, actively validating crew reported as failed\n'
printf ' tree under test: %s\n' "$LABEL"
printf '=========================================================================\n'

# ---------------------------------------------------------------------------
# scenario <name> <branch>: builds a fresh crew worktree + state, busy pane.
setup() {
  local name=$1 branch=$2
  CASE="$WORK/$name"; STATE="$CASE/state"; WT="$CASE/wt"
  mkdir -p "$STATE" "$WT"
  git -C "$WT" init -q
  git -C "$WT" -c user.name=fmtest -c user.email=fmtest@example.invalid commit -q --allow-empty -m init
  git -C "$WT" checkout -q -b "$branch"
  printf 'window=fm:fm-%s\nworktree=%s\nkind=ship\nharness=claude\n' "$name" "$WT" > "$STATE/$name.meta"
  printf 'working: validating\n' > "$STATE/$name.status"
  FM_STATE_OVERRIDE="$STATE" "$ROOT/bin/fm-busy-event.sh" arm "$STATE" "$name" >/dev/null
}

report() {  # <id> <scenario title>
  local id=$1 title=$2 out
  printf '\n--- what a captain/watcher actually reads: bin/fm-crew-state.sh %s ---\n' "$id"
  out=$(PATH="$FB:$PATH" FM_STATE_OVERRIDE="$STATE" "$ROOT/bin/fm-crew-state.sh" "$id" 2>&1)
  printf '%s\n' "$out" | sed 's/^/    /'
  printf '\n>>> VERDICT (%s): ' "$title"
  if printf '%s' "$out" | grep -q 'state: failed'; then
    printf 'a live, busy, validating crew is reported FAILED off a superseded run. THE DEFECT.\n'
  elif printf '%s' "$out" | grep -q 'state: working'; then
    printf 'the live crew reads as working, sourced from the pane. CORRECT.\n'
  else
    printf 'unexpected verdict.\n'
  fi
}

# ===========================================================================
printf '\n\n#########################################################################\n'
printf '# SCENARIO A - the crew moved past the live run'\''s head\n'
printf '#########################################################################\n'
BR=fm/switav-mapping-leaf-filter
setup moved "$BR"
OLDER=$(git -C "$WT" rev-parse --short=8 HEAD)
git -C "$WT" -c user.name=fmtest -c user.email=fmtest@example.invalid commit -q --allow-empty -m "one more commit after the run started"
NOW=$(git -C "$WT" rev-parse --short=8 HEAD)
export FM_FAKE_AXI_STATUS="run:
  id: \"01OTHER\"
  branch: fm/other-crew
  status: running
  head: \"deadbee1\"
  pr: \"\"
  findings: none"
export FM_FAKE_RUNS_LIST="  running    $BR $OLDER  2026-08-27 19:02
  failed     $BR $NOW  2026-08-27 17:17"
printf '\ncrew branch        : %s\n' "$BR"
printf 'crew worktree HEAD : %s\n' "$NOW"
printf 'crew pane          : busy ("esc to interrupt") - the agent is working right now\n'
printf 'crew status log    : %s\n' "$(cat "$STATE/moved.status")"
printf '\n`no-mistakes axi status` (repo-wide answer; belongs to ANOTHER crew):\n'
printf '%s\n' "$FM_FAKE_AXI_STATUS" | sed 's/^/    /'
printf '\n`no-mistakes runs --limit N` (newest first):\n'
printf '%s\n' "$FM_FAKE_RUNS_LIST" | sed 's/^/  /'
printf '    ^ row 1: this branch'\''s LIVE run, pinned at %s - the crew has since\n' "$OLDER"
printf '      committed on top, so this head resolves but is no longer current.\n'
printf '    ^ row 2: an OLDER, superseded FAILED run whose head is exactly the\n'
printf '      worktree'\''s HEAD %s, so it binds perfectly. It is the trap.\n' "$NOW"
report moved "scenario A"

# ===========================================================================
printf '\n\n#########################################################################\n'
printf '# SCENARIO B - this branch'\''s own live run reports a head this worktree\n'
printf '#              cannot resolve (no-mistakes commits review fixes inside\n'
printf '#              its OWN repo mirror under ~/.no-mistakes/repos/<id>.git)\n'
printf '#########################################################################\n'
BR2=fm/feat-mismatch
setup mismatch "$BR2"
SHORT=$(git -C "$WT" rev-parse --short=8 HEAD)
export FM_FAKE_AXI_STATUS="run:
  id: \"01LIVE\"
  branch: $BR2
  status: running
  head: \"305b0969\"
  pr: \"\"
  findings: none"
export FM_FAKE_RUNS_LIST="  failed     $BR2 $SHORT  2026-08-27 17:17"
printf '\ncrew branch        : %s\n' "$BR2"
printf 'crew worktree HEAD : %s\n' "$SHORT"
printf 'crew pane          : busy ("esc to interrupt") - the agent is working right now\n'
printf 'crew status log    : %s\n' "$(cat "$STATE/mismatch.status")"
printf '\n`no-mistakes axi status` (this branch'\''s OWN live run, head 305b0969\n'
printf 'which does not exist in this worktree):\n'
printf '%s\n' "$FM_FAKE_AXI_STATUS" | sed 's/^/    /'
printf '\n`no-mistakes runs --limit N`:\n'
printf '%s\n' "$FM_FAKE_RUNS_LIST" | sed 's/^/  /'
printf '    ^ the only row is an OLDER FAILED run at the worktree'\''s own HEAD.\n'
report mismatch "scenario B"
printf '\n'
