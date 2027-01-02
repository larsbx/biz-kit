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

The workflow now pins client `5e3c7791e023dd3e5de7f33761ac32eee4dbc7ff`.
It retains three independent emulator trials per native role, the browser
trial, real signed outbox submission, zero offline server effects, pending
state and retry assertions, exact signed replay with two server effects,
and logout/token refusal checks. Deterministic client controls cover the
transient disconnect/fallback sequence and interrupted or never-settled
readiness. No test result is replaced by a fabricated transport outcome.

Initial server `429304c956c078f0e0d400e6306e93ca21bc34f9` paired with client
`96ca9d2819a1663592315e9dcc29af359aea9619` passed all seven jobs in
[run 53280496068](https://github.com/larsbx/biz-kit/actions/runs/53280496068).
The client also needed its existing dependency audit repaired. Normal hosted
Mix/Hex resolution produced a clean retirement/security audit; the resulting
lockfile is committed and the temporary resolver diagnostic is removed.
The final pinned pair must pass all applicable CI before merging. Exact
revision-specific results are recorded in
[Biz-kit #601](https://github.com/larsbx/biz-kit/pull/601) and
[d-patch #52](https://github.com/larsbx/d-patch/pull/52). The previous #594
source/packaged restaurant delivery evidence remains scoped to its recorded
revision; this fixture repair does not establish deployment or physical delivery.
