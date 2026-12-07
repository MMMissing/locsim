// node --test site/test/*.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { DAILY_MAX, END, handleSurvey, removeOld, validate } from "../src/survey.mjs";
import { appleJWT } from "../src/devicecheck.mjs";

const TOKEN = "QUJD".repeat(40);

const good = () => ({
  sender: "0f8fad5b-d9cb-469f-a165-70867728950e",
  app: "1.0 (14)",
  device: "iPhone18,3",
  ios: "26.4",
  language: "zh-Hans",
  test: false,
  token: TOKEN,
  answers: { uses: ["games", "privacy"], setup: "effort", ratings: { routes: 4, gpx: 0 }, feedback: " Joystick " },
});

// A throwaway P-256 key in the format of Apple's .p8 file.
async function testKeyPEM() {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const body = btoa(String.fromCharCode(...der)).replace(/(.{64})/g, "$1\n");
  return { pem: `-----BEGIN PRIVATE KEY-----\n${body}\n-----END PRIVATE KEY-----\n`, publicKey: pair.publicKey };
}

const key = await testKeyPEM();
const secrets = { DEVICECHECK_KEY: key.pem, DEVICECHECK_KEY_ID: "KEYID12345", APPLE_TEAM_ID: "TEAMID1234" };

/** Apple's DeviceCheck: remembers bit0 per token. */
function fakeApple({ status = 200 } = {}) {
  const bits = new Map();
  const calls = [];
  const fetcher = async (url, init) => {
    const body = JSON.parse(init.body);
    calls.push({ url, body, auth: init.headers.Authorization });
    if (status !== 200) return new Response("no", { status });
    if (url.endsWith("/v1/query_two_bits")) {
      if (!bits.has(body.device_token)) return new Response("Failed to find bit state", { status: 200 });
      return new Response(JSON.stringify({ bit0: bits.get(body.device_token), bit1: false }), { status: 200 });
    }
    bits.set(body.device_token, body.bit0);
    return new Response("", { status: 200 });
  };
  return { fetcher, calls, bits };
}

function fakeDB({ today = 0 } = {}) {
  const senders = new Set();
  const calls = [];
  return {
    calls,
    prepare(sql) {
      return {
        bind(...args) {
          return {
            async first() {
              return { count: today };
            },
            async run() {
              calls.push({ sql, args });
              if (sql.startsWith("INSERT")) {
                if (senders.has(args[0])) return { meta: { changes: 0 } };
                senders.add(args[0]);
              }
              return { meta: { changes: 1 } };
            },
          };
        },
      };
    },
  };
}

const post = (body, headers = {}) =>
  new Request("https://locsim.rockykln.com/api/survey", {
    method: "POST",
    headers: { "Content-Type": "application/json", "CF-Connecting-IP": "203.0.113.5", ...headers },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });

const now = Date.UTC(2026, 11, 8, 12);

test("takes a complete body and keeps only known answers", () => {
  const entry = validate(good());
  assert.deepEqual(entry.answers, { uses: ["games", "privacy"], setup: "effort", ratings: { routes: 4, gpx: 0 }, feedback: "Joystick" });
  assert.equal(entry.test, false);
});

test("rejects unknown fields, values, missing tokens and empty answers", () => {
  const cases = [
    (b) => (b.extra = 1),
    (b) => (b.answers.extra = 1),
    (b) => (b.sender = "not-a-uuid"),
    (b) => (b.app = "<script>"),
    (b) => (b.device = "x".repeat(21)),
    (b) => (b.language = "english please"),
    (b) => (b.test = "yes"),
    (b) => delete b.token,
    (b) => (b.token = "short"),
    (b) => (b.token = "not base64!".repeat(4)),
    (b) => (b.answers.uses = ["games", "games"]),
    (b) => (b.answers.uses = ["hacking"]),
    (b) => (b.answers.setup = "super"),
    (b) => (b.answers.ratings = { routes: "good" }),
    (b) => (b.answers.ratings = { routes: 6 }),
    (b) => (b.answers.ratings = { routes: -1 }),
    (b) => (b.answers.ratings = { routes: 2.5 }),
    (b) => (b.answers.ratings = { routes: "3" }),
    (b) => (b.answers.ratings = { map: 3 }),
    (b) => (b.answers.feedback = "x".repeat(4001)),
    (b) => (b.answers = {}),
    (b) => (b.answers = { feedback: "   " }),
  ];
  for (const change of cases) {
    const body = good();
    change(body);
    assert.equal(validate(body), null, JSON.stringify(body).slice(0, 120));
  }
  assert.equal(validate(null), null);
  assert.equal(validate([]), null);
});

test("the Apple token is a valid ES256 JWT", async () => {
  const jwt = await appleJWT(secrets, now);
  const [header, claims, signature] = jwt.split(".");
  const decode = (part) => Uint8Array.from(atob(part.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
  assert.deepEqual(JSON.parse(new TextDecoder().decode(decode(header))), { alg: "ES256", kid: "KEYID12345" });
  assert.deepEqual(JSON.parse(new TextDecoder().decode(decode(claims))), { iss: "TEAMID1234", iat: now / 1000 });
  const ok = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" }, key.publicKey, decode(signature), new TextEncoder().encode(`${header}.${claims}`),
  );
  assert.ok(ok);
});

test("stores once per iPhone, without address or token", async () => {
  const apple = fakeApple();
  const env = { DB: fakeDB(), ...secrets };
  assert.equal((await handleSurvey(post(good()), env, now, apple.fetcher)).status, 201);
  assert.equal(apple.bits.get(TOKEN), true);
  // Same iPhone, new installation: Apple's bit says it sent already.
  const again = { ...good(), sender: "1f8fad5b-d9cb-469f-a165-70867728950e" };
  assert.equal((await handleSurvey(post(again), env, now, apple.fetcher)).status, 409);
  const inserts = env.DB.calls.filter((c) => c.sql.startsWith("INSERT"));
  assert.equal(inserts.length, 1);
  assert.equal(inserts[0].args[1], "2026-12-08");
  assert.match(inserts[0].args[0], /^[0-9a-f]{64}$/);
  const stored = JSON.stringify(inserts[0].args);
  for (const secret of ["203.0.113.5", TOKEN, good().sender]) assert.ok(!stored.includes(secret));
  assert.ok(apple.calls.every((c) => c.url.startsWith("https://api.devicecheck.apple.com/")));
});

test("test answers ask Apple's development environment and may come again", async () => {
  const apple = fakeApple();
  const env = { DB: fakeDB(), ...secrets };
  assert.equal((await handleSurvey(post({ ...good(), test: true }), env, now, apple.fetcher)).status, 201);
  const again = { ...good(), test: true, sender: "1f8fad5b-d9cb-469f-a165-70867728950e" };
  assert.equal((await handleSurvey(post(again), env, now, apple.fetcher)).status, 201);
  assert.ok(apple.calls.every((c) => c.url.startsWith("https://api.development.devicecheck.apple.com/")));
  // Never marked, so the iPhone can still send its real answers.
  assert.ok(apple.calls.every((c) => c.url.endsWith("/v1/query_two_bits")));
  assert.equal(apple.bits.size, 0);
  // A fake token is refused there too.
  assert.equal((await handleSurvey(post({ ...good(), test: true }), env, now, fakeApple({ status: 400 }).fetcher)).status, 403);
});

test("refuses without DeviceCheck, with a fake token, when Apple fails or the day is full", async () => {
  const db = fakeDB();
  assert.equal((await handleSurvey(post(good()), { DB: db }, now, fakeApple().fetcher)).status, 503);
  assert.equal((await handleSurvey(post(good()), { DB: db, ...secrets }, now, fakeApple({ status: 400 }).fetcher)).status, 403);
  assert.equal((await handleSurvey(post(good()), { DB: db, ...secrets }, now, fakeApple({ status: 500 }).fetcher)).status, 503);
  const full = { DB: fakeDB({ today: DAILY_MAX }), ...secrets };
  assert.equal((await handleSurvey(post(good()), full, now, fakeApple().fetcher)).status, 503);
  assert.equal(db.calls.length, 0);
});

test("refuses other methods, bad bodies, the end date and the rate limit", async () => {
  const env = { DB: fakeDB(), ...secrets };
  const apple = fakeApple();
  const get = new Request("https://locsim.rockykln.com/api/survey");
  assert.equal((await handleSurvey(get, env, now, apple.fetcher)).status, 405);
  assert.equal((await handleSurvey(post("{"), env, now, apple.fetcher)).status, 400);
  assert.equal((await handleSurvey(post(good(), { "Content-Type": "text/plain" }), env, now, apple.fetcher)).status, 415);
  assert.equal((await handleSurvey(post(good()), env, END, apple.fetcher)).status, 410);
  const limited = { ...env, LIMITER: { limit: async () => ({ success: false }) } };
  assert.equal((await handleSurvey(post(good()), limited, now, apple.fetcher)).status, 429);
  assert.equal(env.DB.calls.length, 0);
  assert.equal(apple.calls.length, 0);
});

test("removes answers that arrived 90 days ago or earlier", async () => {
  const db = fakeDB();
  await removeOld(db, Date.UTC(2027, 2, 7));
  assert.equal(db.calls[0].args[0], "2026-12-07");
  assert.match(db.calls[0].sql, /received <= \?1/);
});
