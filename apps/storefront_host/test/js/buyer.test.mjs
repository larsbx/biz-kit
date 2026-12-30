// Run with node --test apps/storefront_host/test/js/buyer.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { generateKeyPairSync, sign } from "node:crypto";
import { existsSync, readFileSync, writeFileSync, copyFileSync, mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { load, sha256, verifierId } from "../../../../scripts/buyer-bootstrap.mjs";

const source = (name) => new URL("../../../../scripts/" + name, import.meta.url);
const read = (path) => readFileSync(path, "utf8");
const parse = (path) => JSON.parse(read(path));
const write = (path, doc) => writeFileSync(path, JSON.stringify(doc));
const core = await load();
const packages = parse(new URL("../fixtures/package_vectors.json", import.meta.url)).cases;
const receipts = parse(new URL("../../../storefront_core/test/fixtures/receipt_vectors.json", import.meta.url)).cases;
const original = packages.find((v) => v.name === "genuine");

test("reviewed shared region matches the repository page byte for byte", () => {
  const html = read(new URL("../../../storefront_core/priv/static/verify.html", import.meta.url));
  const browser = html.split('<script id="verify-core">')[1].split("</script>")[0];
  const local = read(source("verify-core.mjs")).split("// BEGIN shared core")[1].split("  // END shared core")[0];
  assert.equal(local, browser);
});
for (const c of packages) test("local package / " + c.name, async () => {
  assert.equal(await core.BizKitPackage.check(c.bundle, c.keys, c.holder), c.verdict);
});
for (const c of receipts) test("local receipt / " + c.name, async () => {
  assert.equal(await core.BizKitReceipt.verify(c.entitlement, c.keys, c.holder, c.lock), c.verdict);
});

// Synthetic authorities, with a separate encoder for the signed fixtures.
const pair = () => generateKeyPairSync("ed25519");
const raw = (k) => Buffer.from(k.publicKey.export({ format: "jwk" }).x, "base64url");
const pub = (k) => raw(k).toString("base64");
function signed(k, d, fields) {
  const parts = [Buffer.from(d.schema)];
  for (const field of fields) {
    const b = Buffer.from(String(field));
    const n = Buffer.alloc(4);
    n.writeUInt32BE(b.length);
    parts.push(n, b);
  }
  return { ...d, signature: sign(null, Buffer.concat(parts), k.privateKey).toString("base64") };
}
const vendor = pair(), seller = pair(), other = pair();
const cert = (k, d) => signed(k, d, [d.actor, d.fingerprint, d.paid_through, d.grace_days, d.issued_on, d.key_id]);
const ent = (k, e) => signed(k, e, [e.id, e.holder, e.seller, e.release, e.lock, e.issued_on, e.key_id]);
const lic = (k, l) => signed(k, l, [l.id, l.holder, l.seller, l.product, l.source_commit, l.lock,
  l.pins.length, ...l.pins.flatMap((p) => [p.app, p.version, p.sha256]), l.scope, l.issued_on, l.key_id]);

function sample(k = seller, date = "2020-01-02") {
  const b = structuredClone(original.bundle);
  const e = b.entitlement = ent(k, { ...b.entitlement, issued_on: date });
  b.licence = lic(k, { ...b.licence, issued_on: date });
  const fingerprint = sha256(raw(k));
  const member = cert(vendor, {
    schema: "biz-kit.member.v1", actor: e.seller, key_id: "vendor-1", fingerprint,
    issued_on: "2020-01-01", paid_through: "2020-01-03", grace_days: 2,
  });
  const p = {
    schema: "biz-kit.buyer-purchase.v1", seller: e.seller, vendorId: member.key_id, vendorKey: pub(vendor),
    order: e.id, lock: e.lock, release: e.release, fingerprint, member, keys: { [e.key_id]: pub(k) },
    receiptSignature: e.signature, observedOn: "2020-01-06",
  };
  return { b, p, e };
}

function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), "n3-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const path = (file) => join(root, file);
  for (const f of ["install-standalone", "pin-purchase", "verify-entitlement", "buyer-bootstrap", "verify-core"])
    copyFileSync(source(f + ".mjs"), path(f + ".mjs"));
  const { b, p, e } = sample();
  write(path("member"), p.member);
  write(path("keys"), p.keys);
  write(path("bundle"), b);
  write(path("receipt"), e);
  function run(name, args, status = 0) {
    const r = spawnSync(process.execPath, [name + ".mjs", ...args], { cwd: root, encoding: "utf8" });
    assert.equal(r.status, status, r.stderr + r.stdout);
    return r.stdout.trim();
  }
  const pin = (status, a = p) => run("pin-purchase", ["member", "keys", "receipt", a.vendorId, a.vendorKey,
    a.seller, a.fingerprint, a.order, a.release, a.lock, e.holder, "purchase"], status);
  const install = (digest, status, dir = "out", who = e.holder) => {
    const result = run("install-standalone", ["--purchase", "purchase", digest, "bundle", who, dir], status);
    if (status === 1) {
      assert.equal(existsSync(path(dir)), false);
      assert.equal(existsSync(path(dir + ".partial")), false);
    }
    return result;
  };
  const verify = (digest, status, who = e.holder, lock = e.lock) =>
    run("verify-entitlement", ["--purchase", "purchase", digest, "receipt", who, lock], status);
  return { root, path, b, p, e, run, pin, install, verify };
}

test("offline reinstall after lapse, original key and audit identities survive", (t) => {
  const { path, e, b, p, pin, install, verify } = fixture(t);
  const digest = pin();
  assert.equal(digest, sha256(readFileSync(path("purchase"))));
  assert.equal(verify(digest), "ok");
  assert.equal(verify(digest, 1, "Other"), "wrong_holder");
  assert.equal(verify(digest, 1, e.holder, "0".repeat(64)), "lock_mismatch");
  for (const f of ["keys", "member", "receipt"]) rmSync(path(f));
  for (const dir of ["first", "again"]) {
    assert.equal(install(digest, 0, dir), "ok");
    const info = parse(path(dir + "/installed.json"));
    assert.deepEqual(info.permits, ["run"]);
    assert.equal(info.seller_fingerprint, p.fingerprint);
    assert.equal(info.verifier_sha256, verifierId);
    assert.equal(info.purchase_sha256, digest);
    for (const x of b.package.pins)
      assert.equal(sha256(readFileSync(path(dir + "/components/" + x.app))), x.sha256);
  }
});

test("replacement verifier refused before execution by all three commands", (t) => {
  const { path, pin, install, verify } = fixture(t);
  const digest = pin();
  rmSync(path("purchase"));
  const fake = 'import { writeFileSync } from "node:fs"; writeFileSync("marker","ran");';
  writeFileSync(path("verify-core.mjs"), fake);
  assert.equal(pin(1), "verifier_identity");
  assert.equal(existsSync(path("purchase")), false);
  assert.equal(verify(digest, 1), "verifier_identity");
  assert.equal(install(digest, 1), "verifier_identity");
  assert.equal(existsSync(path("marker")), false);
});

test("legacy page arguments fail closed and HTML is never executed", (t) => {
  const { path, pin, run, install } = fixture(t);
  const digest = pin();
  const page = '<script id="verify-core">throw new Error("page executed")</script>';
  writeFileSync(path("verify.html"), page);
  run("install-standalone", ["verify.html", "bundle", "keys", "Plain Buyer", "out"], 2);
  run("verify-entitlement", ["verify.html", "receipt", "keys", "Plain Buyer", "lock"], 2);
  assert.equal(existsSync(path("out")), false);
  writeFileSync(path("bundle"), page);
  assert.equal(install(digest, 1), "malformed");
});

test("a separately valid signed bundle under the same seller name and key ID cannot replace a purchase", async (t) => {
  const { path, pin, install, verify } = fixture(t);
  const digest = pin(), alt = sample(other);
  assert.equal(await core.install(alt.p, alt.b, alt.e.holder), "ok");
  write(path("bundle"), alt.b);
  assert.equal(install(digest, 1), "tampered");
  write(path("purchase"), alt.p);
  write(path("receipt"), alt.e);
  assert.equal(verify(digest, 1), "purchase_identity");
  assert.equal(install(digest, 1), "purchase_identity");
});

test("wrong issuer, actor, fingerprint, order, lock and extra key never create evidence", (t) => {
  const { path, p, e, pin } = fixture(t);
  for (const [change, verdict] of [
    [{ vendorKey: pub(other) }, "certificate"], [{ vendorId: "coop" }, "certificate"],
    [{ seller: "other" }, "certificate"], [{ fingerprint: sha256(raw(other)) }, "certificate"],
    [{ order: "other" }, "purchase"], [{ release: "other" }, "purchase"], [{ lock: "0".repeat(64) }, "lock_mismatch"],
  ]) assert.equal(pin(1, { ...p, ...change }), verdict);
  for (const c of [cert(other, p.member), { ...p.member, grace_days: 3 }, { ...p.member, cooperative: true },
    { ...p.member, signature: "invalid" }, { ...p.member, paid_through: "2020-02-31" }]) {
    write(path("member"), c);
    assert.equal(pin(1), "certificate");
  }
  write(path("member"), p.member);
  for (const keys of [{}, { [e.key_id]: pub(other) }, { ...p.keys, extra: pub(other) }, { [e.key_id]: "invalid" }]) {
    write(path("keys"), keys);
    assert.equal(pin(1), "seller_key");
  }
  assert.equal(existsSync(path("purchase")), false);
});

test("even a newly certified different key must match the buyer's prior fingerprint", (t) => {
  const { path, pin } = fixture(t);
  const alt = sample(other);
  write(path("receipt"), alt.e);
  write(path("member"), alt.p.member);
  write(path("keys"), alt.p.keys);
  assert.equal(pin(1), "certificate");
  assert.equal(existsSync(path("purchase")), false);
});

test("valid signatures alone cannot mix order, actor or issue day", async (t) => {
  const { b, e, p, path, pin, install } = fixture(t);
  const digest = pin();
  for (const change of [{ id: "other" }, { seller: "other" }, { issued_on: "2020-01-01" }]) {
    const mixed = { ...b, licence: lic(seller, { ...b.licence, ...change }) };
    assert.equal(await core.BizKitPackage.check(mixed, p.keys, e.holder), "ok");
    write(path("bundle"), mixed);
    assert.equal(install(digest, 1), "licence_binding");
  }
  write(path("bundle"), sample(seller, "2020-01-01").b);
  assert.equal(install(digest, 1), "purchase");
});

test("V4 active, both days of grace, first lapsed day and future", async () => {
  for (const [on, expected] of [["02", "ok"], ["03", "ok"], ["04", "ok"], ["05", "sale_date"]]) {
    const { p, e } = sample(seller, "2020-01-" + on);
    assert.equal(await core.receipt(p, e, e.holder, e.lock), expected);
  }
  const { p, e } = sample();
  assert.equal(await core.receipt({ ...p, observedOn: "2020-01-01" }, e, e.holder, e.lock), "sale_date");
});

test("holder, changed component, other package and unsafe app are refused without staging", (t) => {
  const { b, path, pin, install } = fixture(t);
  const digest = pin();
  assert.equal(install(digest, 1, "out", "Other"), "entitlement");
  const changed = structuredClone(b);
  changed.package.payloads.licence_core = "AA==";
  write(path("bundle"), changed);
  assert.equal(install(digest, 1), "component");
  const swapped = structuredClone(b);
  swapped.package.release.id = "other";
  write(path("bundle"), swapped);
  assert.equal(install(digest, 1), "entitlement");
  b.package.pins[0].app = "../escape";
  b.package.payloads = { "../escape": b.package.payloads.licence_core };
  b.licence = lic(seller, { ...b.licence, pins: b.package.pins });
  write(path("bundle"), b);
  assert.equal(install(digest, 1), "unsafe_name");
});

test("preexisting staging is untouched on refusal", (t) => {
  const { path, run, pin, e } = fixture(t);
  const digest = pin();
  mkdirSync(path("out.partial"));
  writeFileSync(path("out.partial/kept"), "keep");
  assert.equal(run("install-standalone", ["--purchase", "purchase", digest, "bundle", e.holder, "out"], 1), "exists");
  assert.equal(read(path("out.partial/kept")), "keep");
  assert.equal(existsSync(path("out")), false);
});

test("replay needs no current clock, network, or current membership", async (t) => {
  const { b, e, p } = sample();
  const NativeDate = globalThis.Date;
  t.after(() => { globalThis.Date = NativeDate; });
  globalThis.Date = class extends NativeDate {
    constructor(...args) {
      if (!args.length) throw new Error("live clock read");
      super(...args);
    }
    static now() { throw new Error("live clock read"); }
  };
  t.mock.method(globalThis, "fetch", () => { throw new Error("network access"); });
  assert.equal(await core.install(p, b, e.holder), "ok");
});

test("wrong purchase digest, missing and unreadable trust evidence fail closed", (t) => {
  const { pin, path, install } = fixture(t);
  const digest = pin();
  assert.equal(install("0".repeat(64), 1), "purchase_identity");
  writeFileSync(path("purchase"), "{");
  assert.equal(install(digest, 1), "purchase_identity");
  assert.equal(install(sha256("{"), 1), "malformed");
  rmSync(path("purchase"));
  assert.equal(install(digest, 1), "malformed");
});

test("release manifest covers every executable buyer input, including the bootstrap", () => {
  const files = ["buyer-bootstrap", "verify-core", "pin-purchase", "install-standalone", "verify-entitlement"];
  const expected = files.map((f) => sha256(readFileSync(source(f + ".mjs"))) + "  scripts/" + f + ".mjs");
  assert.deepEqual(read(source("buyer-tools.sha256")).trimEnd().split("\n"), expected);
});

test("a second signing key cannot be attached solely for a second, valid licence", async (t) => {
  const { path, p, b, e, pin, install } = fixture(t);
  const digest = pin();
  const extra = { ...p.keys, second: pub(other) };
  b.licence = lic(other, { ...b.licence, key_id: "second" });
  assert.equal(await core.BizKitPackage.check(b, extra, e.holder), "ok");
  write(path("bundle"), b);
  assert.equal(install(digest, 1), "licence_forged");
  assert.equal(await core.install({ ...p, keys: extra }, b, e.holder), "seller_key");
});
