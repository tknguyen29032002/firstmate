# Test evidence - fm/fm-supervision-reliability

Every transcript below is the real firstmate CLI (`bin/fm-send.sh`,
`bin/fm-watch.sh`, `bin/fm-wake-drain.sh`, `bin/fm-crew-state.sh`) driven against a
throwaway sandbox fleet under `$TMPDIR`.
The only fakes are the terminal backend (a `tmux` stub whose pane renders a composer holding pending text, or a busy pane) and the `no-mistakes` CLI; everything else is production code.

Each defect is shown side by side: the same scenario run against an unmodified `origin/main` checkout (`git archive 1fbc7bb`, extracted to a temp dir) and against this branch at `5815bec`.

## Artifacts

| File | What it shows |
| --- | --- |
| `defect1-before-after.txt` | Defect 1, first half. The composer holds pending text, the doorbell is correctly skipped, and nothing is typed at the worker. BEFORE: the status log already reads `resolved [key=api-shape]` and the OPEN DECISIONS fold shows nothing open. AFTER: the decision is still open and the fold says `(answer already delivered, still unread by the worker)`. |
| `defect1-escalation-lifecycle.txt` | Defect 1, second half. Scene A: the blocked composer escalates by name through the real watcher and reaches the captain through the real drain, then the worker's `mv` into `handled/` is what closes the decision. Scene B: a busy pane no longer holds an unread instruction in silence - the absolute bound fires and says the pane read busy. BEFORE: no escalation in either scene, and nothing reaches the captain. |
| `defect2-before-after.txt` | Defect 2. Two run-attribution shapes (a newest run whose head resolves but is no longer the tip, and the branch's own run whose head is not a commit in this worktree). BEFORE: `state: failed - source: run-step - run failed` for a busy, healthy, validating crew. AFTER: `state: working - source: pane`. |
| `revert-check.txt` | Each new regression test failing for its own reason when only its specific fix is undone, plus the worktree restored byte-identical afterwards. Also records the one isolated case the full suite cannot reach on this machine. |
| `targeted-tests.txt` | The seven colocated suites this change touches. |
| `preexisting-failures.txt` | The three local failures, each reproduced identically on an unmodified `origin/main` checkout on this same machine. |

## Reproducing

```
git archive 1fbc7bb | tar -x -C /tmp/nm-baseline
bash defect1-undelivered-answer.sh  /tmp/nm-baseline "BEFORE"
bash defect1-undelivered-answer.sh  <worktree>      "AFTER"
bash defect1-escalation-and-close.sh /tmp/nm-baseline
bash defect1-escalation-and-close.sh <worktree>
bash defect2-stale-run-match.sh      /tmp/nm-baseline "BEFORE"
bash defect2-stale-run-match.sh      <worktree>       "AFTER"
bash revert-check.sh <worktree> /tmp/nm-baseline
```

The demo scripts export `FM_GATE_REFUSE_BYPASS=1`, the escape hatch
`bin/fm-gate-refuse-lib.sh` documents for firstmate's own suite: they drive a sandbox fleet under `$TMPDIR`, never a real one.
The escalation demo compresses `FM_TASK_INBOX_GRACE_SECS` to 1s so it does not have to wait 90s per rung; every other ladder bound is left at its production default.
