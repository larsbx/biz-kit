# Android offline-sync acceptance repair

Observed failure: [main run 53230122478, driver trial 2](https://github.com/larsbx/biz-kit/actions/runs/53230122478/job/164841005798).
Server: `80baa69acb044a442a2fafa39160461b782ef781`.
Client before repair: `60f14d2a2c4358385147dbb68ec50fa64ee1aaeb`.
The test accepted an initial disconnect at elapsed 76774 ms, but a default
network existed again at 79023 ms, before offline sync. This was an executed
assertion failure, distinct from the earlier Android system-image download failure.

The client repair disables mobile data independently of airplane mode and
waits for terminal disabled Wi-Fi, disabled mobile data, airplane mode, no
default network and refused API/auth HTTP probes across existing and fresh
connection pools. Readiness must remain observed for five seconds; any
mismatch resets the bounded wait. Radio/default-network guards run around
and during the real offline sync. Original radio state is restored in
`finally` and actual online endpoints must recover before replay.

The workflow now pins client `96ca9d2819a1663592315e9dcc29af359aea9619`.
It retains three independent emulator trials per native role, the browser
trial, real signed outbox submission, zero offline server effects, pending
state and retry assertions, exact signed replay with two server effects,
and logout/token refusal checks. Deterministic client controls cover the
transient disconnect/fallback sequence and interrupted or never-settled
readiness. No test result is replaced by a fabricated transport outcome.

Acceptance is pending hosted execution of this exact server/client pair.
Update the PR with actual CI results before merging. The previous #594
source/packaged restaurant delivery evidence remains scoped to its recorded
revision; this fixture repair does not establish deployment or physical delivery.
