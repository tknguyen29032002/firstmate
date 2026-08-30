#!/usr/bin/env bash
# Defect 1, end to end as a captain experiences it, run side by side against
# the BEFORE tree (origin/main @ 1fbc7bb) and the AFTER tree (this branch).
#
# Scenario: the worker's composer visibly holds pending text, so fm-send's
# doorbell-skip fail-safe correctly refuses to type into it. The captain
# answers an open keyed decision with `fm-send <task> --resolve-key <key>`.
# The question this demonstrates: what do the durable records say afterwards?
#
# Usage: defect1-undelivered-answer.sh <tree-root> <label>
set -u

TREE=$1
LABEL=$2
SANDBOX=$(mktemp -d "${TMPDIR:-/tmp}/fm-defect1-XXXXXX")
HOME_DIR="$SANDBOX/home"
STATE="$HOME_DIR/state"
FB="$SANDBOX/fakebin"
mkdir -p "$STATE" "$FB"

# This demo drives the real fm-send/fm-wake-drain against a throwaway sandbox
# fleet under $TMPDIR, which is exactly the case bin/fm-gate-refuse-lib.sh's
# documented test-harness escape hatch exists for (tests/lib.sh exports the same
# variable). Nothing real is driven.
export FM_GATE_REFUSE_BYPASS=1

# A tmux whose capture-pane renders a composer that visibly holds text. This is
# the real-world condition (a stray typed word, an overlay holding focus) that
# makes fm-send skip the doorbell. Anything typed is logged to FM_SEND_LOG, so
# an empty log proves nothing was typed at the worker.
cat > "$FB/tmux" <<'SH'
#!/usr/bin/env bash
set -u
case "${1:-}" in
  send-keys)
    shift; literal=0
    while [ $# -gt 0 ]; do
      case "$1" in
        -t) shift 2 ;;
        -l) literal=1; shift ;;
        *) break ;;
      esac
    done
    [ "$literal" = 1 ] && printf '%s' "${1:-}" >> "$FM_SEND_LOG"
    exit 0 ;;
  display-message)
    for a in "$@"; do case "$a" in *cursor_y*) printf '1\n'; exit 0 ;; esac; done
    printf 'fakepane\n'; exit 0 ;;
  capture-pane)
    cat "$FM_PENDING_CAPTURE"
    exit 0 ;;
esac
exit 0
SH
chmod +x "$FB/tmux"
# Byte-identical to the pending-composer fixture tests/fm-task-inbox.test.sh
# and tests/fm-send-resolve-key.test.sh render.
cat > "$SANDBOX/pending.capture" <<'CAP'
╭──────────────╮
│ leftover txt │
╰──────────────╯
CAP
export FM_PENDING_CAPTURE="$SANDBOX/pending.capture"
printf '#!/usr/bin/env bash\nexit 0\n' > "$FB/sleep"; chmod +x "$FB/sleep"

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
run() { printf '$ %s\n' "$*"; }

printf '================================================================\n'
printf ' %s   (tree: %s)\n' "$LABEL" "$TREE"
printf '================================================================\n'

# The worker's task and the captain decision it is blocked on.
printf 'window=sess:fm-t1\nkind=ship\n' > "$STATE/t1.meta"
printf 'needs-decision [key=api-shape]: pick REST or RPC\n' > "$STATE/t1.status"

say "1. The captain sees the open decision (real bin/fm-wake-drain.sh OPEN DECISIONS fold)"
run "fm-wake-drain.sh"
FM_STATE_OVERRIDE="$STATE" "$TREE/bin/fm-wake-drain.sh" 2>/dev/null | sed 's/^/    /'

say "2. The captain answers it. The worker's composer is holding pending text."
run "fm-send.sh t1 --resolve-key api-shape 'go with REST'"
: > "$SANDBOX/send.log"
env PATH="$FB:$PATH" FM_ROOT_OVERRIDE="$HOME_DIR" FM_HOME="$HOME_DIR" \
  FM_SEND_LOG="$SANDBOX/send.log" FM_SEND_SETTLE=0 FM_GATE_REFUSE_BYPASS=1 \
  "$TREE/bin/fm-send.sh" t1 --resolve-key api-shape "go with REST" \
  > "$SANDBOX/send.out" 2> "$SANDBOX/send.err"
printf '    exit=%s\n' "$?"
sed 's/^/    stdout: /' "$SANDBOX/send.out"
sed 's/^/    stderr: /' "$SANDBOX/send.err"

say "3. Was anything actually typed at the worker? (doorbell-skip fail-safe)"
if [ -s "$SANDBOX/send.log" ]; then
  printf '    TYPED: %s\n' "$(cat "$SANDBOX/send.log")"
else
  printf '    nothing typed - the doorbell was skipped, the composer was protected.\n'
  printf '    THE WORKER HAS NOT SEEN THIS ANSWER.\n'
fi

say "4. What the durable status log says now (state/t1.status)"
sed 's/^/    /' "$STATE/t1.status"

say "5. What the captain is told now (real OPEN DECISIONS fold, same consumer as step 1)"
run "fm-wake-drain.sh"
out=$(FM_STATE_OVERRIDE="$STATE" "$TREE/bin/fm-wake-drain.sh" 2>/dev/null)
if [ -n "$out" ]; then printf '%s\n' "$out" | sed 's/^/    /'; else printf '    (nothing - no decision is open)\n'; fi

say "VERDICT for $LABEL"
if grep -q 'resolved \[key=api-shape\]' "$STATE/t1.status"; then
  printf '    RECORD SAYS:  answered ("resolved [key=api-shape]" is in the durable status log)\n'
else
  printf '    RECORD SAYS:  still open (no closing line in the durable status log)\n'
fi
if printf '%s' "$out" | grep -qF '[key=api-shape]'; then
  printf '    CAPTAIN SEES: still open\n'
else
  printf '    CAPTAIN SEES: nothing open\n'
fi
printf '    REALITY:      the worker never saw the answer (nothing was typed, nothing acknowledged)\n'

printf '\n    inbox contents:\n'
find "$STATE/t1.inbox" -mindepth 1 2>/dev/null | sed "s#$STATE/##" | sort | sed 's/^/      /'

rm -rf "$SANDBOX"
