// Buyer release, loaded only after a byte identity check. No external imports.
// This region is a verbatim copy from the reviewed repository source at build
// time. A test checks drift. No page is read at purchase or installation.
const local = {};
function browserChecks(globalThis) {
  // BEGIN shared core
// The check, kept apart from the page so it can be tested on its own. It is
// StorefrontCore.Receipt.verify/4: decode, then EntitlementCore.verify/4.
// Verdicts: ok, malformed, forged, tampered, wrong_holder, lock_mismatch.
(function (root) {
  "use strict";
  const TAG = "biz-kit.entitlement.v1";
  const FIELDS = ["id", "holder", "seller", "release", "lock", "issued_on", "key_id", "signature"];
  const SIGNED = ["id", "holder", "seller", "release", "lock", "issued_on", "key_id"];
  const B64 = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;
  const utf8 = (s) => new TextEncoder().encode(s);

  function base64(s) {
    if (typeof s !== "string" || !B64.test(s)) return null;
    return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
  }

  function isoDate(s) {
    const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
    if (!m) return false;
    const [y, mo, d] = m.slice(1).map(Number);
    const t = new Date(Date.UTC(y, mo - 1, d));
    return t.getUTCFullYear() === y && t.getUTCMonth() === mo - 1 && t.getUTCDate() === d;
  }

  // LicenceCore.Canonical.encode/2: the tag, then each field as a 4-byte
  // big-endian byte length and its UTF-8 bytes.
  function encode(tag, fields) {
    const parts = [utf8(tag)];
    for (const field of fields) {
      const bytes = utf8(field);
      const len = new Uint8Array(4);
      new DataView(len.buffer).setUint32(0, bytes.length);
      parts.push(len, bytes);
    }
    const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
    let at = 0;
    for (const p of parts) { out.set(p, at); at += p.length; }
    return out;
  }

  const payload = (doc) => encode(TAG, SIGNED.map((f) => doc[f]));

  async function signedBy(message, signature, key) {
    if (signature.length !== 64 || key.length !== 32) return false;
    const k = await crypto.subtle.importKey("raw", key, { name: "Ed25519" }, false, ["verify"]);
    return crypto.subtle.verify({ name: "Ed25519" }, k, signature, message);
  }

  const signed = (doc, signature, key) => signedBy(payload(doc), signature, key);

  // keys: { key id: Base64 public key }, as the seller's /keys.json.
  async function verify(doc, keys, holder, lock) {
    if (doc === null || typeof doc !== "object" || Array.isArray(doc) || doc.schema !== TAG) return "malformed";
    if (!FIELDS.every((f) => typeof doc[f] === "string")) return "malformed";
    if (!isoDate(doc.issued_on)) return "malformed";
    const signature = base64(doc.signature);
    if (signature === null) return "malformed";
    if (!SIGNED.filter((f) => f !== "issued_on").every((f) => doc[f] !== "")) return "malformed";
    if (keys === null || typeof keys !== "object" || !Object.prototype.hasOwnProperty.call(keys, doc.key_id)) return "forged";
    const key = base64(keys[doc.key_id]);
    if (key === null) return "malformed";
    if (!(await signed(doc, signature, key))) return "tampered";
    if (doc.holder !== holder) return "wrong_holder";
    if (doc.lock !== lock) return "lock_mismatch";
    return "ok";
  }

  root.BizKitReceipt = { verify, payload };

  // Gate N3: PackageCore.install_wire/5 on a downloaded bundle, the package,
  // its runtime licence and the entitlement, checked in the same order.
  // Verdicts: ok, malformed, lock, component, entitlement, licence_forged,
  // licence_holder, licence_product, licence_scope.
  const PACKAGE = "biz-kit.package.v1";
  const LICENCE = "biz-kit.runtime-licence.v1";
  const RELEASE = ["id", "version", "source_commit", "manifest_sha256"];
  const LICENSED = ["id", "holder", "seller", "product", "source_commit", "lock", "scope", "key_id"];
  const PIN = ["app", "version", "sha256"];
  const own = (o, k) => Object.prototype.hasOwnProperty.call(o, k);
  const isObject = (v) => v !== null && typeof v === "object" && !Array.isArray(v);
  const isPin = (p) => isObject(p) && Object.keys(p).length === 3 && PIN.every((k) => typeof p[k] === "string");
  const pinsOf = (v) => (Array.isArray(v) && v.every(isPin) ? v : null);
  const strings = (o, fields) => fields.every((f) => typeof o[f] === "string");

  async function sha256(bytes) {
    const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
    return Array.from(digest, (b) => b.toString(16).padStart(2, "0")).join("");
  }

  // PackageCore.Wire.decode_package/1: the payloads as bytes, or null.
  function decodePackage(doc) {
    if (!isObject(doc) || doc.schema !== PACKAGE || !isObject(doc.release) || !strings(doc.release, RELEASE)) return null;
    const preimage = base64(doc.lock_preimage);
    if (preimage === null || pinsOf(doc.pins) === null || !isObject(doc.payloads)) return null;
    const payloads = new Map();
    for (const app of Object.keys(doc.payloads)) {
      const bytes = base64(doc.payloads[app]);
      if (bytes === null) return null;
      payloads.set(app, bytes);
    }
    return { preimage, payloads };
  }

  // PackageCore.Wire.decode_licence/1: the signature as bytes, or null.
  function decodeLicence(doc) {
    if (!isObject(doc) || doc.schema !== LICENCE || !strings(doc, LICENSED)) return null;
    if (pinsOf(doc.pins) === null || !isoDate(doc.issued_on)) return null;
    return base64(doc.signature);
  }

  // PackageCore.RuntimeLicence.payload/1.
  const licencePayload = (l) =>
    encode(LICENCE, [...LICENSED.slice(0, 6).map((f) => l[f]), String(l.pins.length),
      ...l.pins.flatMap((p) => PIN.map((k) => p[k])), l.scope, l.issued_on, l.key_id]);

  const samePins = (a, b) => a.length === b.length && a.every((p, i) => PIN.every((k) => p[k] === b[i][k]));

  async function components(pkg, payloads) {
    const apps = [...payloads.keys()].sort(), pinned = pkg.pins.map((p) => p.app).sort();
    if (apps.length !== pinned.length || apps.some((a, i) => a !== pinned[i])) return false;
    for (const pin of pkg.pins) if ((await sha256(payloads.get(pin.app))) !== pin.sha256) return false;
    return true;
  }

  async function forgedLicence(l, signature, keys) {
    if (!LICENSED.every((f) => l[f] !== "") || !l.pins.every((p) => PIN.every((k) => p[k] !== ""))) return true;
    if (!isObject(keys) || !own(keys, l.key_id)) return true;
    const key = base64(keys[l.key_id]);
    return key === null || !(await signedBy(licencePayload(l), signature, key));
  }

  // bundle: { package, licence, entitlement }, as POST /orders/:id/package.
  async function check(bundle, keys, holder) {
    if (!isObject(bundle)) return "malformed";
    const { package: pkg, licence: l, entitlement } = bundle;
    const decoded = decodePackage(pkg), signature = decodeLicence(l);
    if (decoded === null || signature === null) return "malformed";
    const release = pkg.release, lock = release.manifest_sha256;
    if ((await sha256(decoded.preimage)) !== lock) return "lock";
    if (!(await components(pkg, decoded.payloads))) return "component";
    if ((await verify(entitlement, keys, holder, lock)) !== "ok" || entitlement.release !== release.id) return "entitlement";
    if (await forgedLicence(l, signature, keys)) return "licence_forged";
    if (l.holder !== holder) return "licence_holder";
    if (l.product !== release.id || l.source_commit !== release.source_commit || l.lock !== lock || !samePins(l.pins, pkg.pins))
      return "licence_product";
    if (l.scope !== "run") return "licence_scope";
    return "ok";
  }

  root.BizKitPackage = { check, decodePackage };
})(globalThis);
  // END shared core
}
browserChecks(local);
export const { BizKitReceipt, BizKitPackage } = local;

const hex = /^[0-9a-f]{64}$/;
const text = (s) => typeof s === "string" && s.length > 0 && s.isWellFormed();
const record = (o) => o !== null && typeof o === "object" && !Array.isArray(o);
const day = (s) => typeof s === "string" && /^\d{4}-\d\d-\d\d$/.test(s) &&
  Number.isFinite(Date.parse(s)) && new Date(s).toISOString().slice(0, 10) === s;
function decode(s, length) {
  if (typeof s !== "string" || s.length !== 4 * Math.ceil(length / 3)) return null;
  const bytes = Buffer.from(s, "base64");
  return bytes.length === length && bytes.toString("base64") === s ? bytes : null;
}

// StorefrontHost.MemberCert.payload/1 and LicenceCore.Canonical.encode/2.
const memberTag = "biz-kit.member.v1";
function memberPayload(c) {
  const fields = [c.actor, c.fingerprint, c.paid_through, String(c.grace_days), c.issued_on, c.key_id];
  return Buffer.concat([Buffer.from(memberTag), ...fields.flatMap((s) => {
    const bytes = Buffer.from(s), length = Buffer.alloc(4);
    length.writeUInt32BE(bytes.length);
    return [length, bytes];
  })]);
}

async function certified(p) {
  const { member: c, vendorId, vendorKey, seller, fingerprint, keys } = p;
  if (!record(c) || Object.keys(c).length !== 8 || c.schema !== memberTag ||
      ![seller, vendorId, fingerprint].every(text) || !hex.test(fingerprint) ||
      c.actor !== seller || c.key_id !== vendorId || c.fingerprint !== fingerprint ||
      !day(c.issued_on) || c.issued_on > p.observedOn || !day(c.paid_through) ||
      !Number.isSafeInteger(c.grace_days) || c.grace_days < 0) return "certificate";
  const root = decode(vendorKey, 32), sig = decode(c.signature, 64);
  if (!root || !sig) return "certificate";
  const key = await crypto.subtle.importKey("raw", root, "Ed25519", false, ["verify"]);
  if (!await crypto.subtle.verify("Ed25519", key, sig, memberPayload(c))) return "certificate";

  // A v1 home publishes exactly one key. Never hand through an extra
  // unvouched licence key, even if the receipt key itself is certified.
  if (!record(keys) || Object.keys(keys).length !== 1) return "seller_key";
  const [id] = Object.keys(keys);
  const raw = decode(keys[id], 32);
  if (!text(id) || !raw || Buffer.from(await crypto.subtle.digest("SHA-256", raw)).toString("hex") !== fingerprint)
    return "seller_key";
  return "ok";
}

// V4: paid_through is the first grace day. Never gate a reinstall on
// membership today. As in Peers, the seller asserts the sale date.
export async function receipt(p, e, holder, lock) {
  if (!record(p) || p.schema !== "biz-kit.buyer-purchase.v1" || !day(p.observedOn) ||
      ![p.order, p.release, p.lock, holder].every(text) || !hex.test(p.lock)) return "purchase";
  const trust = await certified(p);
  if (trust !== "ok") return trust;
  if (!record(e) || !text(e.issued_on) || !day(e.issued_on)) return "malformed";
  const verdict = await BizKitReceipt.verify(e, p.keys, holder, lock);
  if (verdict !== "ok") return verdict;
  if (e.seller !== p.seller || e.id !== p.order || e.release !== p.release ||
      e.lock !== p.lock || e.signature !== p.receiptSignature) return "purchase";
  const c = p.member;
  const elapsed = (Date.parse(e.issued_on) - Date.parse(c.paid_through)) / 86400000;
  if (e.issued_on > p.observedOn || elapsed >= c.grace_days) return "sale_date";
  return "ok";
}

export async function install(p, bundle, holder) {
  if (!record(bundle)) return "malformed";
  const e = bundle.entitlement, l = bundle.licence;
  const trust = await receipt(p, e, holder, p?.lock);
  if (trust !== "ok") return trust === "wrong_holder" ? "entitlement" : trust;
  if (!record(l) || !day(l.issued_on)) return "malformed";
  const verdict = await BizKitPackage.check(bundle, p.keys, holder);
  if (verdict !== "ok") return verdict;
  if (l.seller !== e.seller || l.key_id !== e.key_id || l.id !== e.id || l.issued_on !== e.issued_on)
    return "licence_binding";
  if (!bundle.package.pins.every((pin) => /^[a-z][a-z0-9_]{0,63}$/.test(pin.app))) return "unsafe_name";
  return "ok";
}
