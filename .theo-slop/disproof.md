# Independent disproof at 6ce729f1289bf12fbf684d1c3424eaced8e424b3

**3 survived, 0 disproved, 0 vetoed.** Counts cover audit.json IDs 1-3. On Debian 13 with Emacs 30.1 nox, make check passed all 16 ERT cases on temporary copies. Probes used temporary function bindings and real subprocesses.

## 1. The replacement test accepts the original checker

**survived** (flylint-tests.el:192-209)

Ignoring duplicate names leaves one test entry and still passes the ERT case. Both commands supply the same marker to the same parser. The missing executable and wrong mode are skipped. The separate exit-2 case checks stderr in failure reporting, not delivery to an accepted parser.

A test bug only. Registration at flylint.el:72-84 replaces correctly. Use marker-free two-line input and check the replacement parser's captured stderr outside the callback, retaining the count and overlay assertions.

## 2. The invalid-line test passes without publication

**survived** (flylint-tests.el:180-190)

A no-op flylint--publish still passes this case because flylint--finish clears the process before publication. The adjacent empty-buffer case checks valid output but cannot exercise an unterminated nonempty last line. The bolp guard at flylint.el:145 handles that boundary.

A test bug only. Return a valid line 1 and invalid line 2 together. Require exactly the line 1 message and position so dropping both, admitting both or retaining only the wrong one fails.

## 3. An older parser can publish after a newer check completes

**survived** (flylint.el:170-198,208-210)

In a text buffer containing word, a registered cat parser starts a second flylint-check-buffer on its first invocation. The second returns new at 1:1. Without waiting, only new remains. Waiting via accept-process-output until the nested check completes shows new before the first parser returns old, then both old and new. No edit occurs. Both sentinels clear the process before parsing, so the outer post-parser checks see an unchanged tick and no pending work.

The public parser contract does not prohibit reentry. Navigation groups both messages at the same position. Track freshness privately per buffer across cleanup and restart, including the error handler so an obsolete parser cannot clear fresh results. Keep all public signatures and parser ordering.

## Separate leads and safeguards

10wh.md placement lead verified for 2,000 ordered warnings on 50,000 lines only. After one warmup, byte-compiled baseline/cursor seconds were 3.158256/0.005717, 3.140054/0.006629 and 3.502428/0.008925 (median paired speedup about 474x). Ordered overlay positions and properties matched, including separate backward, repeated and invalid line probes on empty, terminated and unterminated buffers. Keep state local to one widened pass and preserve input order. No end-to-end or random-order speedup inferred.

Reject ci-wins.md as a measured win. The 13 jobs run distinct versions. Supersession frequency and hosted savings are unknown. Timeouts do not accelerate successful runs. Both action tags match actions.lock.

Preserve the shutdown cancellation victim's sleep 5 at flylint-tests.el:266. The gate poll at 215-219 and predicate wait at 40-45 are bounded synchronization. No audit ID proposes shortening them.

Checked api-surface.before.txt against definitions, README examples and ERT callers. Preserve commands, mode hooks, options, faces, checker and diagnostic interfaces, Emacs 24.4 compatibility and the no-shell pipe path. Only reports change.
