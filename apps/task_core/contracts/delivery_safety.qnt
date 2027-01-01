// Synthetic School Ops reminder; finite abstraction of the proposed policy.
// ONE accepted source event, ONE logical effect, TWO workers, TWO attempts.
// Provider receive is deliberately separate from committed begin-attempt.
// Durable provider dedup/tombstone retention covers delayed in-flight traffic.
// No recipient-delivery or liveness theorem is asserted here.
module delivery_safety_spec {
  const CONSENT_CHECK: bool
  const FENCED: bool
  const SAFE_RECOVERY: bool
  const IDEMPOTENT: bool
  const RETAIN: bool
  const IMMUTABLE: bool

  type State = {
    phase: str, consent: bool, version: int, epoch: int, holder: int,
    tokenVersion: int -> int, tokenEpoch: int -> int, expired: bool,
    attempts: int, requests: Set[int], keys: int -> int,
    acceptedKeys: Set[int], seen: Set[int], acknowledged: int, count: int, fencedThrough: int,
    absence: bool, badBegin: bool, badWrite: bool, badRetry: bool,
    binding: int, deployment: int, window: bool, late: bool,
    bundle: bool, cursor: int,
  }
  pure val workers = Set(1, 2)
  pure val attemptIds = Set(1, 2)
  pure val maxAttempts = 2
  pure val maxVersion = 8
  pure val maxEpoch = 3
  var s: State
  action init = s' = {
    phase: "absent", consent: true, version: 0, epoch: 0, holder: 0,
    tokenVersion: Map(1 -> 0, 2 -> 0), tokenEpoch: Map(1 -> 0, 2 -> 0), expired: false,
    attempts: 0, requests: Set(), keys: Map(1 -> 1, 2 -> 1),
    acceptedKeys: Set(), seen: Set(), acknowledged: 0, count: 0, fencedThrough: 0,
    absence: false, badBegin: false, badWrite: false, badRetry: false,
    binding: 1, deployment: 1, window: true, late: false, bundle: false, cursor: 0,
  }

  // Reuses complete-effect-bundle+processed-receipt atomicity as an assumption.
  // 'bundle' abstracts both required-effect registration and processed receipt.
  action admit = all {
    s.phase == "absent", s.consent,
    s' = s.with("phase", "pending").with("version", 1).with("bundle", true).with("cursor", 1),
  }
  pure def live(st: State, w: int): bool = and {
    st.holder == w, not(st.expired), st.tokenVersion.get(w) == st.version,
    st.tokenEpoch.get(w) == st.epoch,
  }
  def canClaim(w: int): bool = and {
    w.in(workers), s.consent, s.window, s.version < maxVersion, s.epoch < maxEpoch,
    s.phase == "pending" or (s.phase == "leased" and s.expired),
  }
  action claimBy(w: int): bool = all {
    canClaim(w),
    s' = s.with("phase", "leased").with("version", s.version + 1)
      .with("epoch", s.epoch + 1).with("holder", w).with("expired", false)
      .with("tokenVersion", s.tokenVersion.set(w, s.version + 1))
      .with("tokenEpoch", s.tokenEpoch.set(w, s.epoch + 1)),
  }
  action claim = {
    nondet w = workers.oneOf()
    claimBy(w)
  }
  def canBegin(w: int): bool = and {
    w.in(workers), s.phase == "leased", s.window, s.version < maxVersion,
    s.attempts < maxAttempts, s.consent or not(CONSENT_CHECK),
    live(s, w) or (not(FENCED) and s.tokenEpoch.get(w) > 0),
  }
  action beginBy(w: int): bool = all {
    canBegin(w),
    s' = s.with("phase", "unknown").with("version", s.version + 1)
      .with("attempts", s.attempts + 1).with("absence", false)
      .with("requests", s.requests.union(Set(s.attempts + 1)))
      .with("keys", s.keys.set(s.attempts + 1, s.binding))
      .with("tokenVersion", s.tokenVersion.set(w, s.version + 1))
      .with("badBegin", s.badBegin or not(s.consent))
      .with("badWrite", s.badWrite or not(live(s, w))),
  }
  action beginAttempt = {
    nondet w = workers.oneOf()
    beginBy(w)
  }
  // Shared grant withdrawal can commit before an individual outbox row is visited.
  action withdraw = all { s.consent, s' = s.with("consent", false) }
  action observeWithdrawal = all {
    not(s.consent), s.holder != 0, s.version < maxVersion, s.epoch < maxEpoch,
    s' = s.with("version", s.version + 1).with("epoch", s.epoch + 1)
      .with("holder", 0).with("expired", true)
      .with("phase", if (s.phase == "leased") "suppressed" else s.phase),
  }
  action suppressPending = all {
    not(s.consent), s.phase == "pending", s.version < maxVersion,
    s' = s.with("phase", "suppressed").with("version", s.version + 1),
  }
  action expireLease = all {
    s.phase.in(Set("leased", "unknown")), not(s.expired), s' = s.with("expired", true),
  }
  action closeWindow = all { s.window, s' = s.with("window", false) }

  // The network may duplicate an attempt, including after a lost response or
  // local withdrawal. A provider fence removes *all* old in-flight attempts.
  action receiveAttempt(n: int): bool = {
    val fresh = not(s.keys.get(n).in(s.acceptedKeys)) or not(IDEMPOTENT)
    all {
      n.in(s.requests), n > s.fencedThrough, s.count < 2,
      s' = s.with("acceptedKeys", s.acceptedKeys.union(Set(s.keys.get(n))))
        .with("seen", s.seen.union(Set(n)))
        .with("count", if (fresh) s.count + 1 else s.count)
        .with("late", s.late or (fresh and not(s.consent))),
    }
  }
  action providerReceive = {
    nondet n = attemptIds.oneOf()
    receiveAttempt(n)
  }
  action recordAcceptedAt(expected: int, n: int): bool = all {
    s.phase == "unknown", n.in(s.seen), s.version < maxVersion,
    expected == s.version or not(FENCED),
    s' = s.with("phase", "provider_accepted").with("version", s.version + 1)
      .with("holder", 0).with("acknowledged", n)
      .with("badWrite", s.badWrite or expected != s.version),
  }
  action recordAccepted = {
    nondet expected = Set(0, s.version).oneOf()
    nondet n = attemptIds.oneOf()
    recordAcceptedAt(expected, n)
  }
  // One authenticated acknowledgment per accepted attempt in this abstraction.
  // An exact replay with a current CAS leaves the row and version untouched.
  def canAcknowledgeAgain(expected: int, n: int): bool = and {
    expected == s.version, s.phase == "provider_accepted", s.acknowledged == n,
  }
  action acknowledgeAgain(expected: int, n: int): bool = all {
    canAcknowledgeAgain(expected, n), s' = s,
  }
  // Provider assumption: this attestation excludes both past acceptance and
  // every old/delayed request. An ordinary 404 or timeout does NOT implement it.
  action finalAbsence = all {
    s.phase == "unknown", s.count == 0, not(s.absence),
    s' = s.with("absence", true).with("fencedThrough", s.attempts),
  }
  action reconcileAbsent = all {
    s.phase == "unknown", s.absence, s.fencedThrough == s.attempts, s.count == 0,
    s.version < maxVersion,
    s' = s.with("phase", if (s.consent and s.window) "pending" else "confirmed_no_effect")
      .with("version", s.version + 1).with("holder", 0).with("expired", false),
  }
  // Deliberate negative controls, disabled in the positive model.
  action blindRetry = all {
    not(SAFE_RECOVERY), s.phase == "unknown", s.expired, s.consent, s.window,
    s' = s.with("phase", "pending").with("holder", 0).with("badRetry", true),
  }
  action forgetProviderKey = all {
    not(RETAIN), s.acceptedKeys != Set(), s' = s.with("acceptedKeys", Set()),
  }
  action deploy = all {
    s.deployment == 1,
    s' = s.with("deployment", 2).with("binding", if (IMMUTABLE) s.binding else 2),
  }
  action restartOrLostReply = s' = s
  action step = any {
    admit, claim, beginAttempt, withdraw, observeWithdrawal, suppressPending,
    expireLease, closeWindow, providerReceive, recordAccepted,
    acknowledgeAgain(s.version, s.acknowledged), finalAbsence,
    reconcileAbsent, blindRetry, forgetProviderKey, deploy, restartOrLostReply,
  }

  val bundleSafe = (s.cursor == 1) implies s.bundle
  val bindingSafe = s.binding == 1 and s.requests.forall(n => s.keys.get(n) == 1)
  val noPostWithdrawalBegin = not(s.badBegin)
  val noStaleWrite = not(s.badWrite)
  val noUnknownRetry = not(s.badRetry)
  val atMostOneAcceptance = s.count <= 1
  val suppressionSound = s.phase.in(Set("pending", "suppressed", "confirmed_no_effect"))
    implies (s.count == 0 and s.fencedThrough >= s.attempts)
  val acceptedHasEvidence = s.phase == "provider_accepted"
    implies (s.count > 0 and s.acknowledged.in(s.seen))
  val safety = bundleSafe and bindingSafe and noPostWithdrawalBegin and noStaleWrite
    and noUnknownRetry and atMostOneAcceptance and suppressionSound and acceptedHasEvidence

  // These are deliberately false candidate invariants; a violation is a
  // nonvacuity or impossibility witness, NEVER a positive safety failure.
  val noAdmissionWitness = not(s.phase == "pending" and s.bundle)
  val noUnknownWitness = not(s.phase == "unknown" and s.expired and s.count == 0)
  val noAcceptedAfterWithdrawal = not(s.late)
  val noRetryWitness = not(s.attempts == 2)
  val noEvidenceAfterWithdrawal = not(s.phase == "provider_accepted" and not(s.consent))
}

module delivery_safety {
  import delivery_safety_spec(CONSENT_CHECK = true, FENCED = true, SAFE_RECOVERY = true,
    IDEMPOTENT = true, RETAIN = true, IMMUTABLE = true).*
}
module delivery_safety_consent_control {
  import delivery_safety_spec(CONSENT_CHECK = false, FENCED = true, SAFE_RECOVERY = true,
    IDEMPOTENT = true, RETAIN = true, IMMUTABLE = true).*
}
module delivery_safety_fence_control {
  import delivery_safety_spec(CONSENT_CHECK = true, FENCED = false, SAFE_RECOVERY = true,
    IDEMPOTENT = true, RETAIN = true, IMMUTABLE = true).*
}
module delivery_safety_retry_control {
  import delivery_safety_spec(CONSENT_CHECK = true, FENCED = true, SAFE_RECOVERY = false,
    IDEMPOTENT = true, RETAIN = true, IMMUTABLE = true).*
}
module delivery_safety_idempotency_control {
  import delivery_safety_spec(CONSENT_CHECK = true, FENCED = true, SAFE_RECOVERY = true,
    IDEMPOTENT = false, RETAIN = true, IMMUTABLE = true).*
}
module delivery_safety_retention_control {
  import delivery_safety_spec(CONSENT_CHECK = true, FENCED = true, SAFE_RECOVERY = true,
    IDEMPOTENT = true, RETAIN = false, IMMUTABLE = true).*
}
module delivery_safety_binding_control {
  import delivery_safety_spec(CONSENT_CHECK = true, FENCED = true, SAFE_RECOVERY = true,
    IDEMPOTENT = true, RETAIN = true, IMMUTABLE = false).*
}
