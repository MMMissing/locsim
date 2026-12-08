// node --test site/test/*.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { DAILY_MAX, END, handleSurvey, limitKey, removeOld, saveAnswer, serial, validate } from "../src/survey.mjs";
import { APPLE_TIMEOUT_MS, appleJWT, checkDevice, markDevice } from "../src/devicecheck.mjs";

const TOKEN = "QUJD".repeat(40);
const DEV_TOKEN = "REVW".repeat(40);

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
const otherSender = (n) => `${n}f8fad5b-d9cb-469f-a165-70867728950e`;

// A throwaway P-256 key in the format of Apple's .p8 file.
async function testKeyPEM() {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const body = btoa(String.fromCharCode(...der)).replace(/(.{64})/g, "$1\n");
  return { pem: `-----BEGIN PRIVATE KEY-----\n${body}\n-----END PRIVATE KEY-----\n`, publicKey: pair.publicKey };
}

const key = await testKeyPEM();
const secrets = { DEVICECHECK_KEY: key.pem, DEVICECHECK_KEY_ID: "KEYID12345", APPLE_TEAM_ID: "TEAMID1234" };

/**
 * Apple's DeviceCheck: remembers bit0 per token. TOKEN is known in production, DEV_TOKEN only in
 * development, anything else nowhere. Answers after a short wait, like the real one.
 */
function fakeApple({ status = 200, text = "Bad Device Token", markStatus = 200, markLost = false } = {}) {
  const bits = new Map();
  const calls = [];
  const fetcher = async (url, init) => {
    const body = JSON.parse(init.body);
    calls.push({ url, body, auth: init.headers.Authorization });
    await new Promise((resolve) => setTimeout(resolve, 5));
    if (status !== 200) return new Response(text, { status });
    const development = url.startsWith("https://api.development.");
    const known = development ? body.device_token === DEV_TOKEN : body.device_token === TOKEN;
    if (!known) return new Response("Missing or incorrectly formatted device token payload", { status: 400 });
    const id = `${development}:${body.device_token}`;
    if (url.endsWith("/v1/query_two_bits")) {
      if (!bits.has(id)) return new Response("Bit State Not Found", { status: 200 });
      return new Response(JSON.stringify({ bit0: bits.get(id), bit1: false }), { status: 200 });
    }
    if (markStatus !== 200) return new Response("no", { status: markStatus });
    bits.set(id, body.bit0);
    // Set, but the reply does not arrive.
    if (markLost) throw new TypeError("network connection lost");
    return new Response("", { status: 200 });
  };
  return { fetcher, calls, bits };
}

function fakeDB() {
  const rows = new Map();
  const calls = [];
  return {
    calls,
    rows,
    prepare(sql) {
      return {
        bind(...args) {
          return {
            async run() {
              calls.push({ sql, args });
              if (sql.startsWith("INSERT")) {
                if (rows.has(args[0])) return { meta: { changes: 0 } };
                rows.set(args[0], args);
              }
              if (sql.startsWith("DELETE FROM answers WHERE sender")) rows.delete(args[0]);
              return { meta: { changes: 1 } };
            },
          };
        },
      };
    },
  };
}

/** The Durable Object binding: one gate with its own storage, one answer at a time. */
function fakeGate(fetcher, storage = new Map()) {
  const queue = serial();
  const store = { get: async (k) => storage.get(k), put: async (k, v) => void storage.set(k, v) };
  let env;
  const gate = { save: (entry, development, now) => queue(() => saveAnswer(env, store, entry, development, now, fetcher)) };
  return {
    storage,
    bind(e) {
      env = e;
      const namespace = { idFromName: () => "survey", get: () => gate };
      return { jurisdiction: (name) => (name === "eu" ? namespace : null) };
    },
  };
}

function makeEnv(apple, { storage } = {}) {
  const env = { DB: fakeDB(), ...secrets };
  env.GATE = fakeGate(apple.fetcher, storage).bind(env);
  return env;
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

test("keeps own words only with their choice", () => {
  const body = good();
  body.answers = { uses: ["games", "other"], usesOther: " Geocaching ", setupHelp: "Wi-Fi", wishes: ["ipad", "languages"], wishLanguages: "Polski", wishOther: "x" };
  assert.deepEqual(validate(body).answers, { uses: ["games", "other"], usesOther: "Geocaching", wishes: ["ipad", "languages"], wishLanguages: "Polski" });
  body.answers = { wishes: ["languages", "other"], wishLanguages: "Polski", wishOther: "Widgets" };
  assert.deepEqual(validate(body).answers, { wishes: ["languages", "other"], wishLanguages: "Polski", wishOther: "Widgets" });
  body.answers = { setup: "help", setupHelp: "", wishLanguages: "x" };
  assert.deepEqual(validate(body).answers, { setup: "help" });
  body.answers = { setup: "help", setupHelp: "x".repeat(1201) };
  assert.equal(validate(body), null);
  body.answers = { setup: "help", setupHelp: 3 };
  assert.equal(validate(body), null);
});

test("counts characters as people see them, and refuses lone surrogates", () => {
  const body = good();
  const family = "\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}";
  body.answers = { uses: ["other"], usesOther: family.repeat(300), feedback: family.repeat(1000) };
  assert.equal(validate(body).answers.usesOther, family.repeat(300));
  assert.ok(JSON.stringify(body).length < 65_536);
  body.answers = { uses: ["other"], usesOther: family.repeat(601) };
  assert.equal(validate(body), null);
  body.answers = { feedback: "hi \ud800 there" };
  assert.equal(validate(body), null);
});

test("removes control and direction characters from the free text", () => {
  const body = good();
  body.answers.feedback = "a\u001b[2Jb\r\nc‮d\u0007";
  // Without the escape character the rest is plain text.
  assert.equal(validate(body).answers.feedback, "a[2Jb\ncd");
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
    (b) => (b.answers.wishes = ["joystick"]),
    (b) => (b.answers.wishes = ["ipad", "ipad"]),
    (b) => (b.answers.wish = "ipad"),
    (b) => (b.answers.ratings = { routes: "good" }),
    (b) => (b.answers.ratings = { routes: 6 }),
    (b) => (b.answers.ratings = { routes: -1 }),
    (b) => (b.answers.ratings = { routes: 2.5 }),
    (b) => (b.answers.ratings = { routes: "3" }),
    (b) => (b.answers.ratings = { map: 3 }),
    (b) => (b.answers.feedback = "x".repeat(4001)),
    (b) => (b.answers = {}),
    (b) => (b.answers = { feedback: "   " }),
    (b) => (b.answers = JSON.parse('{"__proto__": {"x": 1}}')),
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
  const env = makeEnv(apple);
  const response = await handleSurvey(post(good()), env, now, apple.fetcher);
  assert.equal(response.status, 201);
  assert.equal(response.headers.get("X-Content-Type-Options"), "nosniff");
  assert.equal(apple.bits.get(`false:${TOKEN}`), true);
  // Same iPhone, new installation: Apple's bit says it sent already.
  const again = { ...good(), sender: otherSender(1) };
  assert.equal((await handleSurvey(post(again), env, now, apple.fetcher)).status, 409);
  assert.equal(env.DB.rows.size, 1);
  const [row] = env.DB.rows.values();
  assert.equal(row[1], "2026-12-08");
  assert.equal(row[6], 0);
  assert.match(row[0], /^[0-9a-f]{64}$/);
  const stored = JSON.stringify(row);
  for (const secret of ["203.0.113.5", TOKEN, good().sender]) assert.ok(!stored.includes(secret));
  assert.ok(apple.calls.every((c) => c.url.startsWith("https://api.devicecheck.apple.com/")));
});

test("parallel requests from one iPhone store one answer", async () => {
  const apple = fakeApple();
  const env = makeEnv(apple);
  const bodies = [1, 2, 3, 4, 5].map((n) => ({ ...good(), sender: otherSender(n) }));
  const statuses = await Promise.all(bodies.map((b) => handleSurvey(post(b), env, now, apple.fetcher).then((r) => r.status)));
  assert.deepEqual(statuses.sort(), [201, 409, 409, 409, 409]);
  assert.equal(env.DB.rows.size, 1);
});

test("an answer whose iPhone cannot be marked is not kept", async () => {
  const apple = fakeApple({ markStatus: 500 });
  const env = makeEnv(apple);
  assert.equal((await handleSurvey(post(good()), env, now, apple.fetcher)).status, 503);
  assert.equal(env.DB.rows.size, 0);
});

test("an answer stays when Apple set the bit but its reply got lost", async () => {
  const apple = fakeApple({ markLost: true });
  const env = makeEnv(apple);
  assert.equal((await handleSurvey(post(good()), env, now, apple.fetcher)).status, 201);
  assert.equal(env.DB.rows.size, 1);
});

test("a kept answer whose iPhone was not marked gets the mark on the next try", async () => {
  const apple = fakeApple();
  const env = makeEnv(apple);
  // An earlier try stored the answer and then stopped (a deploy restarted the gate).
  const storage = { get: async () => undefined, put: async () => {} };
  const first = await saveAnswer(env, storage, validate(good()), true, now, apple.fetcher);
  assert.equal(first.status, 201);
  assert.equal(apple.bits.get(`false:${TOKEN}`), undefined);
  assert.equal((await handleSurvey(post(good()), env, now, apple.fetcher)).status, 409);
  assert.equal(apple.bits.get(`false:${TOKEN}`), true);
  assert.equal(env.DB.rows.size, 1);
});

test("a kept answer stays unsent in the app while its iPhone cannot be marked", async () => {
  const apple = fakeApple({ markStatus: 500 });
  const env = makeEnv(apple);
  const storage = { get: async () => undefined, put: async () => {} };
  assert.equal((await saveAnswer(env, storage, validate(good()), true, now, apple.fetcher)).status, 201);
  assert.equal((await handleSurvey(post(good()), env, now, apple.fetcher)).status, 503);
  assert.equal(env.DB.rows.size, 1);
});

test("Apple calls end after a timeout, and a broken reply means unavailable", async () => {
  const env = makeEnv(fakeApple());
  let signal;
  const hanging = (url, init) => {
    signal = init.signal;
    return new Promise((_, reject) => init.signal.addEventListener("abort", () => reject(init.signal.reason)));
  };
  // Node does not wait for AbortSignal.timeout on its own; the Workers runtime does.
  const keepAlive = setTimeout(() => {}, 3 * APPLE_TIMEOUT_MS);
  const started = Date.now();
  assert.equal(await checkDevice(env, TOKEN, false, hanging, now), "unavailable");
  assert.ok(signal instanceof AbortSignal);
  assert.ok(Date.now() - started >= APPLE_TIMEOUT_MS - 100);
  assert.equal(await markDevice(env, TOKEN, false, hanging, now), false);
  clearTimeout(keepAlive);
  const broken = async () =>
    new Response(new ReadableStream({ start: (c) => c.error(new Error("cut off")) }), { status: 200 });
  assert.equal(await checkDevice(env, TOKEN, false, broken, now), "unavailable");
});

test("a failing gate or database is a 503, not an error page", async () => {
  const apple = fakeApple();
  const env = makeEnv(apple);
  env.DB.prepare = () => {
    throw new Error("D1_ERROR");
  };
  const response = await handleSurvey(post(good()), env, now, apple.fetcher);
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { result: "try again later" });
});

test("the server, not the request, decides what is a test answer", async () => {
  const apple = fakeApple();
  const env = makeEnv(apple);
  // A build run from Xcode: only the development environment knows its token. It may send again.
  const dev = { ...good(), test: true, token: DEV_TOKEN };
  assert.equal((await handleSurvey(post(dev), env, now, apple.fetcher)).status, 201);
  assert.equal((await handleSurvey(post({ ...dev, sender: otherSender(1) }), env, now, apple.fetcher)).status, 201);
  assert.equal(apple.calls.filter((c) => c.url.endsWith("/v1/update_two_bits")).length, 0);
  assert.ok([...env.DB.rows.values()].every((row) => row[6] === 1));
  // A production token that claims to be a test is still marked, and limited like any other.
  const claimed = { ...good(), test: true, sender: otherSender(2) };
  assert.equal((await handleSurvey(post(claimed), env, now, apple.fetcher)).status, 201);
  assert.equal((await handleSurvey(post({ ...claimed, sender: otherSender(3) }), env, now, apple.fetcher)).status, 409);
  assert.equal(apple.bits.get(`false:${TOKEN}`), true);
});

test("refuses fake tokens, but not when Apple refuses the key", async () => {
  const env = makeEnv(fakeApple());
  const fake = { ...good(), token: "WFla".repeat(40) };
  assert.equal((await handleSurvey(post(fake), env, now, fakeApple().fetcher)).status, 403);
  const wrongKey = fakeApple({ status: 400, text: "Missing or badly formatted authorization token" });
  assert.equal((await handleSurvey(post(good()), env, now, wrongKey.fetcher)).status, 503);
  assert.equal((await handleSurvey(post(good()), env, now, fakeApple({ status: 500 }).fetcher)).status, 503);
  assert.equal(env.DB.calls.length, 0);
});

test("refuses without DeviceCheck and when the day is full", async () => {
  const apple = fakeApple();
  const withoutKey = makeEnv(apple);
  delete withoutKey.DEVICECHECK_KEY;
  assert.equal((await handleSurvey(post(good()), withoutKey, now, apple.fetcher)).status, 503);
  const full = makeEnv(apple, { storage: new Map([["today", { day: "2026-12-08", count: DAILY_MAX }]]) });
  const response = await handleSurvey(post(good()), full, now, apple.fetcher);
  assert.equal(response.status, 503);
  assert.equal(response.headers.get("Retry-After"), "3600");
  // A new day starts counting again.
  const nextDay = makeEnv(apple, { storage: new Map([["today", { day: "2026-12-07", count: DAILY_MAX }]]) });
  assert.equal((await handleSurvey(post(good()), nextDay, now, apple.fetcher)).status, 201);
});

test("refuses other methods, bad bodies, large bodies, the end date and the rate limit", async () => {
  const apple = fakeApple();
  const env = makeEnv(apple);
  const get = new Request("https://locsim.rockykln.com/api/survey");
  assert.equal((await handleSurvey(get, env, now, apple.fetcher)).status, 405);
  assert.equal((await handleSurvey(post("{"), env, now, apple.fetcher)).status, 400);
  assert.equal((await handleSurvey(post(good(), { "Content-Type": "text/plain" }), env, now, apple.fetcher)).status, 415);
  assert.equal((await handleSurvey(post("x".repeat(70_000)), env, now, apple.fetcher)).status, 413);
  // Without Content-Length, as a stream.
  const stream = new ReadableStream({
    pull(controller) {
      controller.enqueue(new TextEncoder().encode("x".repeat(10_000)));
    },
  });
  const chunked = new Request("https://locsim.rockykln.com/api/survey", {
    method: "POST", headers: { "Content-Type": "application/json" }, body: stream, duplex: "half",
  });
  assert.equal((await handleSurvey(chunked, env, now, apple.fetcher)).status, 413);
  assert.equal((await handleSurvey(post(good()), env, END, apple.fetcher)).status, 410);
  const keys = [];
  const limited = { ...env, LIMITER: { limit: async ({ key }) => (keys.push(key), { success: false }) } };
  const response = await handleSurvey(post(good(), { "CF-Connecting-IP": "2001:db8:a:b:1:2:3:4" }), limited, now, apple.fetcher);
  assert.equal(response.status, 429);
  assert.equal(response.headers.get("Retry-After"), "60");
  assert.deepEqual(keys, ["2001:db8:a:b::/64"]);
  assert.equal(env.DB.calls.length, 0);
  assert.equal(apple.calls.length, 0);
});

test("limits IPv6 by its /64 network", () => {
  assert.equal(limitKey("203.0.113.5"), "203.0.113.5");
  assert.equal(limitKey("2001:db8:a:b:1:2:3:4"), "2001:db8:a:b::/64");
  assert.equal(limitKey("2001:DB8:0A:000b::1"), "2001:db8:a:b::/64");
  assert.equal(limitKey("2001:db8::1"), "2001:db8:0:0::/64");
  assert.equal(limitKey("::1"), "0:0:0:0::/64");
  assert.equal(limitKey("::ffff:203.0.113.5"), "::ffff:203.0.113.5");
});

test("removes answers before they are 90 days old", async () => {
  const db = fakeDB();
  await removeOld(db, Date.UTC(2027, 2, 7));
  assert.equal(db.calls[0].args[0], "2026-12-08");
  assert.match(db.calls[0].sql, /received <= \?1/);
});
