#!/usr/bin/env bash
# The last commit on this branch (fefdf60) extends bin/fm-test-run.sh so that a
# change confined to bin/fm-task-inbox-lib.sh also selects
# tests/fm-captain-hold-lifecycle.test.sh, which now has a real direct
# dependency on that library.
#
# This drives the runner's OWN user-facing selection surface
# (`fm-test-run.sh --list --changed`) over a one-line edit to that library.
set -u
ROOT=$1
LABEL=$2
cd "$ROOT"
git checkout -q -- bin/fm-task-inbox-lib.sh 2>/dev/null || true
printf '\n# touched by the selection demo\n' >> bin/fm-task-inbox-lib.sh
printf '=== %s ===\n' "$LABEL"
printf 'changed files:\n'
git diff --name-only HEAD | sed 's/^/  /'
printf '\nfm-test-run.sh --list --changed --base HEAD selects:\n'
bash bin/fm-test-run.sh --list --changed --base HEAD 2>&1 | sed 's/^/  /'
printf '\ncaptain-hold suite selected? '
if bash bin/fm-test-run.sh --list --changed --base HEAD 2>/dev/null | grep -qx 'tests/fm-captain-hold-lifecycle.test.sh'; then
  printf 'YES\n'
else
  printf 'NO - a later edit that breaks the deferred closure would leave this suite unrun\n'
fi
git checkout -q -- bin/fm-task-inbox-lib.sh
printf '\n'
