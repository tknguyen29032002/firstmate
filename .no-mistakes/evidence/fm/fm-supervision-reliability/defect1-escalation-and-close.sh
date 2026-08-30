#!/usr/bin/env bash
# Defect 1, second half: an unacknowledged instruction must be RECOVERED OR
# ESCALATED within a bounded, stated time - not sit silently - and the
# decision must close the moment the worker actually acknowledges it.
#
# Driven through the real bin/fm-watch.sh supervision loop and the real
# bin/fm-wake-drain.sh captain presentation. The only fakes are the terminal
# backend (a tmux stub whose pane renders a composer holding pending text, or a
# busy pane) and the crew-state verdict, so the pane is a fixture and
# everything else is production code.
#
# Usage: defect1-escalation-and-close.sh <tree-root>
set -u

TREE=$1
WATCH="$TREE/bin/fm-watch.sh"
DRAIN="$TREE/bin/fm-wake-drain.sh"
SANDBOX=$(mktemp -d "${TMPDIR:-/tmp}/fm-defect1-esc-XXXXXX")

# See defect1-undelivered-answer.sh: sandbox fleet under $TMPDIR, so
# bin/fm-gate-refuse-lib.sh's documented test-harness escape hatch applies.
export FM_GATE_REFUSE_BYPASS=1

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
run() { printf '$ %s\n' "$*"; }
wrap() { fold -s -w 100 | sed 's/^/    /'; }

# A scene's own home, tmux stub, and crew-state stub. $CAPTURE selects what the
# pane renders.
new_scene() {  # <name> -> sets HOME_DIR STATE FB
  HOME_DIR="$SANDBOX/$1"; STATE="$HOME_DIR/state"; FB="$HOME_DIR/fakebin"
  mkdir -p "$STATE" "$FB"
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
    [ "$literal" = 1 ] && printf '%s\n' "${1:-}" >> "${FM_SEND_LOG:-/dev/null}"
    exit 0 ;;
  display-message)
    for a in "$@"; do case "$a" in *cursor_y*) printf '1\n'; exit 0 ;; esac; done
    printf 'fakepane\n'; exit 0 ;;
  capture-pane) cat "$FM_CAPTURE"; exit 0 ;;
  list-windows) exit 0 ;;
esac
exit 0
SH
  chmod +x "$FB/tmux"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$FB/sleep"; chmod +x "$FB/sleep"
  cat > "$FB/fm-crew-state.sh" <<'SH'
#!/usr/bin/env bash
printf 'state: working · source: run-step · validating (running)\n'
SH
  chmod +x "$FB/fm-crew-state.sh"
  printf 'window=sess:fm-t1\nkind=ship\nharness=grok\n' > "$STATE/t1.meta"
}

# One bounded run of the REAL watcher. It exits when it queues a wake.
poll_watcher() {  # <extra env assignments...>
  local pid i=0
  env PATH="$FB:$PATH" FM_STATE_OVERRIDE="$STATE" \
    FM_CREW_STATE_BIN="$FB/fm-crew-state.sh" \
    FM_SEND_LOG="$HOME_DIR/send.log" FM_CAPTURE="$FM_CAPTURE" \
    FM_POLL=1 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 \
    "$@" "$WATCH" > "$HOME_DIR/watch.out" 2>/dev/null &
  pid=$!
  while [ "$i" -lt 300 ]; do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.1; i=$((i + 1))
  done
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  return 1
}

printf '================================================================\n'
printf ' Defect 1, second half: bounded escalation + acknowledgement close\n'
printf ' tree: %s\n' "$TREE"
printf '================================================================\n'

# ---------------------------------------------------------------------------
printf '\n\033[1m### SCENE A - the reported incident: a permanently blocked composer\033[0m\n'
# ---------------------------------------------------------------------------
new_scene blocked
cat > "$HOME_DIR/pending.capture" <<'CAP'
╭──────────────╮
│ leftover txt │
╰──────────────╯
CAP
export FM_CAPTURE="$HOME_DIR/pending.capture"
printf 'needs-decision [key=api-shape]: pick REST or RPC\n' > "$STATE/t1.status"
FM_STATE_OVERRIDE="$STATE" bash -c '. "$1"; fm_wake_status_mark_current "$2" "$3"' \
  _ "$TREE/bin/fm-wake-lib.sh" "$STATE" "$STATE/t1.status" >/dev/null 2>&1

say "A1. The captain answers the decision. The composer holds pending text, so the doorbell is skipped."
run "fm-send.sh t1 --resolve-key api-shape 'go with REST'"
: > "$HOME_DIR/send.log"
env PATH="$FB:$PATH" FM_ROOT_OVERRIDE="$HOME_DIR" FM_HOME="$HOME_DIR" \
  FM_SEND_LOG="$HOME_DIR/send.log" FM_SEND_SETTLE=0 FM_CAPTURE="$FM_CAPTURE" \
  "$TREE/bin/fm-send.sh" t1 --resolve-key api-shape "go with REST" \
  >/dev/null 2> "$HOME_DIR/send.err"
grep -F 'doorbell skipped' "$HOME_DIR/send.err" | wrap
printf '    typed at the worker: %s\n' "$([ -s "$HOME_DIR/send.log" ] && echo YES || echo 'none (fail-safe held)')"

say "A2. The real watcher supervises. The composer stays blocked, so every attempt is skipped."
printf '    bounds left at production shape except the grace period, compressed to 1s so this\n'
printf '    demo does not have to wait 90s per rung; the ABSOLUTE unhandled bound is left at its\n'
printf '    900s default and is NOT what fires here.\n'
: > "$HOME_DIR/send.log"
run "fm-watch.sh"
poll_watcher FM_TASK_INBOX_GRACE_SECS=1 FM_TASK_INBOX_RING_MAX=99 \
  || printf '    (watcher did not escalate within the demo window)\n'
printf '    doorbell typed into the pending composer: %s\n' \
  "$([ -s "$HOME_DIR/send.log" ] && echo 'YES (FAIL-SAFE BROKEN)' || echo 'none - the fail-safe is intact')"

say "A3. What the captain is presented (real fm-wake-drain.sh - the supervision-turn surface)"
run "fm-wake-drain.sh"
FM_STATE_OVERRIDE="$STATE" "$DRAIN" 2>/dev/null | wrap

say "A4. What the status log says BEFORE the worker has acknowledged anything"
sed 's/^/    /' "$STATE/t1.status"
CLOSED_BEFORE_ACK=no
grep -q 'resolved \[key=api-shape\]' "$STATE/t1.status" && CLOSED_BEFORE_ACK=yes
printf '    -> closed before the worker ever saw it: %s\n' "$CLOSED_BEFORE_ACK"

say "A5. The worker finally reads its inbox and acknowledges the record (the mv IS the acknowledgement)"
run "mv <inbox>/001.msg <inbox>/handled/"
mv "$STATE/t1.inbox/001.msg" "$STATE/t1.inbox/handled/"
run "fm-watch.sh   # the next supervision poll commits the acknowledged closure"
poll_watcher FM_TASK_INBOX_GRACE_SECS=1 FM_TASK_INBOX_RING_MAX=99 >/dev/null 2>&1 || true

say "A6. The durable status log now"
sed 's/^/    /' "$STATE/t1.status"

say "A7. What the captain is told now"
run "fm-wake-drain.sh"
out=$(FM_STATE_OVERRIDE="$STATE" "$DRAIN" 2>/dev/null)
if printf '%s' "$out" | grep -qF 'OPEN DECISIONS'; then
  printf '%s\n' "$out" | wrap
elif [ "$CLOSED_BEFORE_ACK" = yes ]; then
  printf '    (no OPEN DECISIONS section - but it had already read as answered at A4,\n'
  printf '     before the worker had seen anything. THIS IS THE DEFECT.)\n'
else
  printf '    (no OPEN DECISIONS section - the decision is answered, and the worker\n'
  printf '     acknowledging it is what closed it)\n'
fi
printf '\n    inbox contents (the closure was filed with the record it belonged to):\n'
find "$STATE/t1.inbox" -mindepth 1 2>/dev/null | sed "s#$STATE/##" | sort | sed 's/^/      /'

# ---------------------------------------------------------------------------
printf '\n\033[1m### SCENE B - "busy" must never mean "unread forever": the absolute bound\033[0m\n'
# ---------------------------------------------------------------------------
new_scene busy
printf 'some output\nBUSYTOKEN active\n' > "$HOME_DIR/busy.capture"
export FM_CAPTURE="$HOME_DIR/busy.capture"
say "B1. An instruction is enqueued for a worker whose pane reads BUSY and never acknowledges it."
FM_STATE_OVERRIDE="$STATE" bash -c '. "$1"; fm_task_inbox_write "$2" t1 "unload the model now"' \
  _ "$TREE/bin/fm-task-inbox-lib.sh" "$STATE" >/dev/null
touch -t 202001010000 "$STATE/t1.inbox/001.msg"
printf '    record: %s\n' "$(ls "$STATE/t1.inbox"/*.msg)"

say "B2. The real watcher supervises a busy pane past the absolute unhandled bound."
: > "$HOME_DIR/send.log"
run "fm-watch.sh"
poll_watcher FM_TASK_INBOX_GRACE_SECS=1 FM_TASK_INBOX_RING_MAX=99 \
  FM_BUSY_REGEX=BUSYTOKEN FM_TASK_INBOX_UNHANDLED_MAX_SECS=1 \
  || printf '    (watcher did not escalate within the demo window)\n'
printf '    doorbell typed into the busy pane: %s\n' \
  "$([ -s "$HOME_DIR/send.log" ] && echo 'YES (FAIL-SAFE BROKEN)' || echo 'none - a busy pane is still never typed into')"

say "B3. What the captain is presented"
run "fm-wake-drain.sh"
FM_STATE_OVERRIDE="$STATE" "$DRAIN" 2>/dev/null | wrap

rm -rf "$SANDBOX"
