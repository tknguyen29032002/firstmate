#!/usr/bin/env bash
# End-to-end demonstration of Defect 1: "a silently undelivered instruction
# reads as answered".
#
# Drives the REAL bin/fm-send.sh and bin/fm-wake-drain.sh of the tree passed in
# $1, over a stubbed tmux whose composer visibly holds pending text - the exact
# condition that makes fm-send correctly skip the doorbell.
set -u
ROOT=$1
LABEL=$2
WORK=$(mktemp -d "${TMPDIR:-/tmp}/fmdemo1.XXXXXX")
HOME_DIR="$WORK/home"; mkdir -p "$HOME_DIR/state"
FB="$WORK/fakebin"; mkdir -p "$FB"

cat > "$FB/tmux" <<'SH'
#!/usr/bin/env bash
set -u
case "${1:-}" in
  send-keys)
    shift; literal=0
    while [ $# -gt 0 ]; do
      case "$1" in -t) shift 2 ;; -l) literal=1; shift ;; *) break ;; esac
    done
    [ "$literal" = 1 ] && printf '%s' "${1:-}" >> "$FM_SEND_LOG"
    exit 0 ;;
  display-message)
    for a in "$@"; do case "$a" in *cursor_y*) printf '1\n'; exit 0 ;; esac; done
    printf 'fakepane\n'; exit 0 ;;
  capture-pane)
    if [ "${FM_FAKE_TMUX_COMPOSER:-}" = pending ]; then
      printf '╭──────────────╮\n│ leftover txt │\n╰──────────────╯\n'
    else
      printf '╭────╮\n│    │\n╰────╯\n'
    fi
    exit 0 ;;
  list-windows) exit 0 ;;
esac
exit 0
SH
cat > "$FB/sleep" <<'SH'
#!/usr/bin/env bash
exit 0
SH
chmod +x "$FB/tmux" "$FB/sleep"

STATE="$HOME_DIR/state"
printf 'window=sess:fm-t1\nkind=ship\n' > "$STATE/t1.meta"
printf 'needs-decision [key=api-shape]: pick REST or RPC for the mapping endpoint\n' > "$STATE/t1.status"
printf 'working: kept busy on an unrelated stream\n' >> "$STATE/t1.status"

hr() { printf '\n----- %s -----\n' "$*"; }
drain() { FM_STATE_OVERRIDE="$STATE" "$ROOT/bin/fm-wake-drain.sh" 2>/dev/null; }

printf '=========================================================================\n'
printf ' DEFECT 1 - the captain answers a decision the worker never sees\n'
printf ' tree under test: %s\n' "$LABEL"
printf '=========================================================================\n'

hr '1. the worker has an open captain decision; what a supervisor reads'
drain

hr '2. the captain answers it: fm-send.sh t1 --resolve-key api-shape "go with REST"'
printf '   (the worker'\''s composer visibly holds pending text, so the\n'
printf '    doorbell fail-safe must skip the keystroke - that part is correct)\n\n'
: > "$WORK/send.log"
env PATH="$FB:$PATH" FM_FAKE_TMUX_COMPOSER=pending FM_GATE_REFUSE_BYPASS=1 \
  FM_ROOT_OVERRIDE="$HOME_DIR" FM_HOME="$HOME_DIR" FM_SEND_LOG="$WORK/send.log" FM_SEND_SETTLE=0 \
  "$ROOT/bin/fm-send.sh" t1 --resolve-key api-shape "go with REST" 2>&1
printf '   exit=%s\n' "$?"
printf '   keystrokes actually typed into the worker pane: %s bytes\n' "$(wc -c < "$WORK/send.log" | tr -d ' ')"
printf '   durable inbox record on disk: %s\n' "$(ls "$STATE"/t1.inbox/*.msg 2>/dev/null | xargs -n1 basename 2>/dev/null | tr '\n' ' ')"
printf '   worker acknowledgements (handled/): %s\n' "$(ls "$STATE"/t1.inbox/handled/*.msg 2>/dev/null | wc -l | tr -d ' ') - the worker has NOT seen it"

hr '3. the task status log right after the answer was sent'
nl -ba "$STATE/t1.status"

hr '4. what the supervisor now reads (OPEN DECISIONS fold, fm-wake-drain.sh)'
drain
CLOSED_EARLY=0
printf '\n>>> VERDICT: '
if drain | grep -qF '[key=api-shape]'; then
  if drain | grep -qF 'still unread by the worker'; then
    printf 'decision still OPEN and marked as delivered-but-unread. CORRECT.\n'
  else
    printf 'decision still open (no unread annotation).\n'
  fi
else
  CLOSED_EARLY=1
  printf 'decision reads as ANSWERED although the worker never saw it. THE DEFECT.\n'
fi

hr '5. the worker finally reads its inbox and acknowledges the record'
mkdir -p "$STATE/t1.inbox/handled"
for f in "$STATE"/t1.inbox/*.msg; do [ -e "$f" ] && mv "$f" "$STATE/t1.inbox/handled/"; done
printf '   moved to handled/: %s\n' "$(ls "$STATE"/t1.inbox/handled/*.msg | xargs -n1 basename | tr '\n' ' ')"
printf '   the next supervision poll commits any parked closure:\n'
FM_STATE_OVERRIDE="$STATE" bash -c '
  . "$1"
  if declare -F fm_task_inbox_commit_resolutions >/dev/null; then
    fm_task_inbox_commit_resolutions "$2" t1 "$2/t1.status" && echo "   commit_resolutions: ok"
  else
    echo "   (this tree has no acknowledgement-gated closure to commit)"
  fi
' _ "$ROOT/bin/fm-task-inbox-lib.sh" "$STATE"

hr '6. the task status log after the acknowledgement'
nl -ba "$STATE/t1.status"

hr '7. what the supervisor reads once the worker has actually read the answer'
out=$(drain)
if [ -n "$out" ]; then printf '%s\n' "$out"; else printf '(nothing - no open decisions)\n'; fi
printf '\n>>> VERDICT: '
if printf '%s' "$out" | grep -qF '[key=api-shape]'; then
  printf 'still open after acknowledgement - the answer never closed it.\n'
elif [ "$CLOSED_EARLY" = 1 ]; then
  printf 'closed - but it had ALREADY read as closed back at step 4, before delivery.\n'
else
  printf 'the decision closed exactly when the worker acknowledged it. CORRECT.\n'
fi
printf '\n'
