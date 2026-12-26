# Stage 1 review

Full scope covers flylint.el (356 lines) and flylint-tests.el (420 lines, 16 ERT tests). All three findings await independent review. The probes use temporary bindings or buffers in separate batch Emacs processes.

## 1. Replacement and stderr are indistinguishable from the original checker

flylint-tests.el:192-209 (test gap)

Ignoring duplicate registrations in memory still passes this test. The original cat echoes the same marker as the replacement shell command, and the registry still contains one entry. Use input without the marker and assert that the replacement parser receives the stderr marker.

## 2. Missing publication looks like a rejected location

flylint-tests.el:180-190 (test gap)

Replacing flylint--publish with a no-op still passes this test. Return a valid line 1 diagnostic together with the invalid line 2 entry and assert that only the first survives.

## 3. A completed nested check allows stale publication

flylint.el:177-193,208-210 (runtime bug)

With a text buffer containing word, register cat and have the first parser call flylint-check-buffer, wait for completion via accept-process-output, then return old at 1:1. The second invocation returns new at 1:1 immediately. Emacs 30.1 reports both old and new in flylint--overlays. The tick is unchanged and the newer process and timer are already nil. Check a per-buffer generation after parsing so only the newest result survives.

## Exclusions

No unconditional passes, redundant wrappers, restated code comments, dead paths, duplicated logic or slow fixed waits identified. The navigation commands implement distinct interactive directions. The direct pipe path supports systems without sh. The record fallback supports older Emacs versions.

The wait helper pumps events until its predicate succeeds. The large input fixture polls a gate with a deadline (lines 215-219). The shutdown fixture's sleep at line 266 keeps the cancellation target alive and is exempt.
