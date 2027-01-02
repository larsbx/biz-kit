// Independent finite cross-check. Run with node formal/quint/check-storefront-rotation.mjs.
// This is a transition enumeration, not a Quint interpreter or an Elixir replay.
// Bit i of a purchase set denotes one exact signed receipt, two per key.
function explore(mode) {
  const start = { issued: 1, pin: 1, bought: 0, installed: 0, skipped: false };
  const queue = [[start, []]];
  const seen = new Set([JSON.stringify(start)]);
  const witnesses = {};
  let edges = 0;

  for (const [s, trace] of queue) {
    function step(label, patch, violates = false) {
      const t = { ...s, ...patch };
      const path = [...trace, label];
      edges++;
      if (violates || t.pin < s.pin || t.pin > t.issued ||
          (s.installed & ~t.installed) || (t.installed & ~t.bought)) {
        if (mode === "guarded") throw Error(JSON.stringify(path));
        witnesses.violation ??= path;
        return;
      }
      if (s.pin < t.pin && t.pin < t.issued) witnesses.lag ??= path;
      if (s.skipped && t.installed !== s.installed && (t.installed & ~s.installed & 3)) {
        witnesses.deferred ??= path;
      }
      const key = JSON.stringify(t);
      if (!seen.has(key)) {
        seen.add(key);
        queue.push([t, path]);
      }
    }

    if (s.issued < 3) step("rotate", { issued: s.issued + 1 });
    for (let end = 1; end <= s.issued; end++) {
      for (const fault of ["ok", "gap", "fork", "reuse", "untrusted"]) {
        const eligible = fault === "ok" && end > s.pin;
        const move = eligible || (mode === "rollback" && fault === "ok" && end !== s.pin) ||
          (mode === "gap" && fault === "gap" && end > s.pin);
        step("history " + end + " " + fault, move ?
          { pin: end, skipped: s.skipped || end > s.pin + 1 } : {}, move && !eligible);
      }
    }

    for (let k = 1; k <= 4; k++) {
      if (k !== 4 && k > s.issued) continue;
      for (let bit = 0; bit < 2; bit++) {
        for (const now of [false, true]) {
          const id = 1 << (2 * (k - 1) + bit);
          const known = Boolean(s.bought & id);
          const current = k === s.pin;
          const accept = current || known || (mode === "date" && k < s.pin);
          const bought = current ? s.bought | id : s.bought;
          const installed = now && accept ? s.installed | id : s.installed;
          step((now ? "install " : "record ") + k + "/" + bit, { bought, installed },
            (accept && !current && !known) || (known && now && !(installed & id)));
        }
      }
    }
  }
  if (mode === "guarded" ? !witnesses.deferred || !witnesses.lag : !witnesses.violation) {
    throw Error("Missing witness or surviving control " + mode);
  }
  return { mode, states: seen.size, edges, witnesses };
}

for (const mode of ["guarded", "rollback", "gap", "date"]) {
  console.log(JSON.stringify(explore(mode)));
}
