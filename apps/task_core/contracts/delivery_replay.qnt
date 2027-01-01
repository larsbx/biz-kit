module delivery_replay {
  import delivery_safety_spec(CONSENT_CHECK = true, FENCED = true, SAFE_RECOVERY = true,
    IDEMPOTENT = true, RETAIN = true, IMMUTABLE = true).* from "./delivery_safety"

  run retryAfterFinalAbsenceTest =
    init.then(admit).then(claimBy(1)).then(beginBy(1)).then(expireLease)
      .then(finalAbsence).then(reconcileAbsent).then(claimBy(2)).then(beginBy(2))
      .then(receiveAttempt(2)).then(recordAcceptedAt(s.version, 2))
      .expect(safety and s.attempts == 2 and s.fencedThrough == 1
        and s.keys.get(1) == s.keys.get(2) and s.count == 1)

  run withdrawalBeforeBeginTest =
    init.then(admit).then(claimBy(1)).then(withdraw)
      .expect(not(canBegin(1))).then(observeWithdrawal)
      .expect(safety and s.phase == "suppressed" and s.attempts == 0
        and s.requests == Set())

  run withdrawalAfterBeginTest =
    init.then(admit).then(claimBy(1)).then(beginBy(1)).then(withdraw)
      .then(receiveAttempt(1)).then(recordAcceptedAt(s.version, 1))
      .expect(safety and s.phase == "provider_accepted" and not(s.consent) and s.late)

  run restartWithLostReplyTest =
    init.then(admit).then(claimBy(1)).then(beginBy(1)).then(receiveAttempt(1))
      .then(restartOrLostReply).then(expireLease)
      .expect(safety and not(canClaim(2)) and s.phase == "unknown"
        and s.attempts == 1 and s.count == 1)

  run duplicateAcknowledgmentTest =
    init.then(admit).then(claimBy(1)).then(beginBy(1)).then(receiveAttempt(1))
      .then(receiveAttempt(1)).then(recordAcceptedAt(s.version, 1))
      .expect(not(canAcknowledgeAgain(s.version - 1, 1))
        and not(canAcknowledgeAgain(s.version, 2)))
      .then(acknowledgeAgain(s.version, 1))
      .expect(safety and s.phase == "provider_accepted" and s.version == 4
        and s.count == 1 and s.acknowledged == 1)
}
