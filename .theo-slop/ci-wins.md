# CI execution time

One opportunity in .github/workflows/ci.yml. Group pull_request runs by workflow and PR number and cancel superseded runs. Give other events a unique run ID to preserve push coverage. Keep the 13 Emacs versions and both event types. A PR merge ref can differ from its branch head.

For a superseded matrix with all check steps still pending, avoiding 13 invocations of make check saves an estimated 25.293 aggregate execution seconds at the local median of 1.945631133 s per invocation. For k remaining full checks the estimate is k times that median. Already finished jobs save zero. This proxy uses Emacs 30.1 only and excludes queue time, setup and checkout. Hosted runner timings and cancellation frequency are unknown.

The job lacks timeout-minutes. A timeout bounds stalled work but has no measured benefit on passing runs. Each job runs lint, one compilation and ERT. No duplicate build within a job, serialized job flag, explicit tool compilation, project Nix or Cargo build or external Lisp dependency installation appears. No project dependency cache target identified.

Both action references use release tags matching actions.lock (actions/checkout@v7.0.1 and purcell/setup-emacs@v8.0). Workflow and lock remain unchanged.
