module promotions {
  pure def cap(balance: int, offer: int): int =
    if (offer <= balance) offer else balance

  pure def remaining(balance: int, offer: int): int =
    balance - cap(balance, offer)

  pure def best(balance: int, a: int, b: int): int =
    if (cap(balance, a) >= cap(balance, b)) cap(balance, a) else cap(balance, b)

  var s: int
  var a: int
  var b: int
  var fees: int

  action init = all {
    nondet x = 0.to(12).oneOf()
    s' = x,
    a' = 0,
    b' = 0,
    fees' = 0
  }

  action step = all {
    nondet x = 0.to(15).oneOf()
    nondet y = 0.to(15).oneOf()
    nondet f = 0.to(5).oneOf()
    s' = s,
    a' = x,
    b' = y,
    fees' = f
  }

  val safety = all {
    cap(s, a) >= 0,
    cap(s, a) <= s,
    remaining(s, a) + cap(s, a) == s,
    remaining(s, a) + fees >= fees,
    remaining(remaining(s, a), b) >= 0,
    remaining(remaining(s, a), b) <= s,
    best(s, a, b) == best(s, b, a),
    best(s, a, b) <= s
  }
}
