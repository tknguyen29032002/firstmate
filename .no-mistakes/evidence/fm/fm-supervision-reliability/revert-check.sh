#!/usr/bin/env bash
# Revert-check: prove each new regression test fails FOR ITS OWN REASON when
# only its specific fix is undone, then restore the tree.
#
# The user intent requires "tests must fail for the right reason (demonstrated
# failing on reintroduction, not just asserted)". This reintroduces one defect
# at a time in the worktree, runs the colocated suite, and restores.
#
# Usage: revert-check.sh <worktree-root> <baseline-tree-root>
set -u

WT=$1
BASE=$2
BAK=$(mktemp -d "${TMPDIR:-/tmp}/fm-revert-XXXXXX")
cd "$WT" || exit 1

restore() { cp "$BAK"/*.sh.bak.d/* /dev/null 2>/dev/null || true; }

hdr() { printf '\n=== %s ===\n' "$*"; }

# --- 1. overdue escalation dedupe (bin/fm-task-inbox-lib.sh) ----------------
hdr "REVERT 1: overdue escalation dedupe tied back to .ring-state"
cp bin/fm-task-inbox-lib.sh "$BAK/inbox.bak"
python3 - <<'PY'
p='bin/fm-task-inbox-lib.sh'
s=open(p).read()
old = """    blocked=0
  fi
  case "$count" in"""
new = """    blocked=0
    rm -f "$dir/.escalated" 2>/dev/null || true
  fi
  case "$count" in"""
assert old in s; s = s.replace(old, new, 1)
old2 = """  escalated=$(cat "$dir/.escalated" 2>/dev/null || true)
  if [ -n "$escalated" ] && [ "$escalated" != "$base" ]; then
    rm -f "$dir/.escalated" 2>/dev/null || true
    escalated=
  fi
  if [ "$escalated" = "$base" ]; then"""
new2 = """  escalated=$(cat "$dir/.escalated" 2>/dev/null || true)
  if [ "$(cat "$dir/.escalated" 2>/dev/null || true)" = "$base" ]; then"""
assert old2 in s; s = s.replace(old2, new2, 1)
open(p,'w').write(s)
PY
printf 'reintroduced: .escalated is cleared whenever .ring-state names a different record\n'
printf '$ bash tests/fm-task-inbox.test.sh\n'
bash tests/fm-task-inbox.test.sh 2>&1 | grep -E '^not ok' | sed 's/^/    /'
cp "$BAK/inbox.bak" bin/fm-task-inbox-lib.sh

# --- 2. orphan scan admits a non-file (bin/fm-task-inbox-lib.sh) ------------
hdr "REVERT 2: orphan sidecar scan back to [ -e ] instead of [ -f ]"
python3 - <<'PY'
p='bin/fm-task-inbox-lib.sh'
s=open(p).read()
i = s.index("_fm_task_inbox_orphaned_sidecar() {")
j = s.index('[ -f "$f" ] || continue', i)
s = s[:j] + '[ -e "$f" ] || continue' + s[j+len('[ -f "$f" ] || continue'):]
open(p,'w').write(s)
PY
printf 'reintroduced: a non-file squatting on a .NNN.resolve path reads as an orphan\n'
printf '$ bash tests/fm-task-inbox.test.sh\n'
bash tests/fm-task-inbox.test.sh 2>&1 | grep -E '^not ok' | sed 's/^/    /'
cp "$BAK/inbox.bak" bin/fm-task-inbox-lib.sh

# --- 3. crew-state run attribution -----------------------------------------
hdr "REVERT 3: fm-crew-state run attribution back to origin/main"
cp bin/fm-crew-state.sh "$BAK/cs.bak"; cp bin/fm-nm-run-lib.sh "$BAK/nrl.bak"
cp "$BASE/bin/fm-crew-state.sh" bin/fm-crew-state.sh
cp "$BASE/bin/fm-nm-run-lib.sh" bin/fm-nm-run-lib.sh
printf 'reintroduced: the coarse list walks past a non-binding newest row onto an older one\n'
printf '$ bash tests/fm-crew-state.test.sh\n'
bash tests/fm-crew-state.test.sh 2>&1 | grep -E '^not ok' | sed 's/^/    /'
cp "$BAK/cs.bak" bin/fm-crew-state.sh; cp "$BAK/nrl.bak" bin/fm-nm-run-lib.sh

hdr "TREE RESTORED"
printf '$ git status --porcelain\n'
git status --porcelain | sed 's/^/    /'
printf '    (no output above = the worktree is byte-identical to the commit under test)\n'
rm -rf "$BAK"
