// Candidate boundary, not wired into TaskHost. Inputs must come from trusted UI
// state, NOT the prepare response. `decode` must enforce canonical CBOR.
const bytesEqual = (a,b) => a.length === b.length && a.every((x,i)=>x===b[i]);
const copy = x => structuredClone(x);
export function same(a,b) {
  if (typeof a === 'bigint' || typeof b === 'bigint') {
    const integer = x => typeof x === 'bigint' || Number.isSafeInteger(x);
    return integer(a) && integer(b) && BigInt(a) === BigInt(b);
  }
  if (a === b) return true;
  if (!a || !b || typeof a !== 'object' || typeof b !== 'object' || Array.isArray(a)!==Array.isArray(b)) return false;
  const keys=Object.keys(a);
  return keys.length===Object.keys(b).length && keys.every(k=>Object.hasOwn(b,k)&&same(a[k],b[k]));
}
// Full expected core for this prototype: production needs an independently
// derived per-command projection and explicit neutral envelope-field policy.
export const matches = (core,expected) => same(core,expected);
export function consentBoundary({decode,encode,sign,submit,current,confirm,guard=matches}) {
  let busy=false, highest=0;
  return async function execute(intent,prepare) {
    if (busy || !Number.isSafeInteger(intent.id) || intent.id <= highest) return {kind:'duplicate'};
    if (intent.origin !== 'human-final-act') return {kind:'inert'};
    busy=true; highest=intent.id;
    const snap=copy(intent);
    const fresh=()=>same(current(),snap.context);
    try {
      if (!fresh()) return {kind:'stale'};
      const held=await prepare();
      const bytes=held.commands.map(c=>Uint8Array.from(c));
      if (!bytes.length || bytes.length!==snap.cores.length) return {kind:'substitution'};
      const cores=bytes.map(decode);
      if (!cores.every((c,i)=>bytesEqual(encode(c),bytes[i]) && guard(c,snap.cores[i]))) return {kind:'substitution'};
      // A single governance act and every batch require the confirmation.
      if (snap.governance || bytes.length>1) {
        if (!await confirm(copy(cores))) return {kind:'cancelled'};
      }
      if (!fresh()) return {kind:'stale'};
      const signatures=[];
      for (const b of bytes) {
        if (!fresh()) return {kind:'stale',signed:signatures.length};
        signatures.push(await sign(b));
      }
      // A signature already generated cannot be undone; avoid submission if
      // context changed meanwhile. Ledger checks authority independently.
      if (!fresh()) return {kind:'stale',signed:signatures.length};
      const result=await submit(held.id,signatures);
      return {kind:result.accepted?'recorded':'ledger-refused',signed:signatures.length};
    } finally {busy=false;}
  };
}
