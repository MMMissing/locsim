// node --test site/test/*.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { END, handleSurvey, removeOld, validate } from "../src/survey.mjs";

const good = () => ({
  sender: "0f8fad5b-d9cb-469f-a165-70867728950e",
  app: "1.0 (14)",
  device: "iPhone18,3",
  ios: "26.4",
  language: "zh-Hans",
  test: false,
  answers: { uses: ["games", "privacy"], setup: "effort", ratings: { routes: "good" }, feedback: " Joystick " },
});

test("takes a complete body and keeps only known answers", () => {
  const entry = validate(good());
  assert.deepEqual(entry.answers, { uses: ["games", "privacy"], setup: "effort", ratings: { routes: "good" }, feedback: "Joystick" });
  assert.equal(entry.test, false);
});

test("rejects unknown fields, values and empty answers", () => {
  const cases = [
    (b) => (b.extra = 1),
    (b) => (b.answers.extra = 1),
    (b) => (b.sender = "not-a-uuid"),
    (b) => (b.app = "<script>"),
    (b) => (b.device = "x".repeat(21)),
    (b) => (b.language = "english please"),
    (b) => (b.test = "yes"),
    (b) => (b.answers.uses = ["games", "games"]),
    (b) => (b.answers.uses = ["hacking"]),
    (b) => (b.answers.setup = "super"),
    (b) => (b.answers.ratings = { routes: "great" }),
    (b) => (b.answers.ratings = { map: "good" }),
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

function fakeDB() {
  const senders = new Set();
  const calls = [];
  return {
    calls,
    senders,
    prepare(sql) {
      return {
        bind(...args) {
          return {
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

test("stores once per sender, without the address", async () => {
  const env = { DB: fakeDB() };
  assert.equal((await handleSurvey(post(good()), env, now)).status, 201);
  assert.equal((await handleSurvey(post(good()), env, now)).status, 409);
  const insert = env.DB.calls[0];
  assert.equal(insert.args[1], "2026-12-08");
  assert.match(insert.args[0], /^[0-9a-f]{64}$/);
  assert.ok(!JSON.stringify(insert.args).includes("203.0.113.5"));
  assert.ok(!JSON.stringify(insert.args).includes(good().sender));
});

test("refuses other methods, bad bodies, the end date and the limit", async () => {
  const env = { DB: fakeDB() };
  const get = new Request("https://locsim.rockykln.com/api/survey");
  assert.equal((await handleSurvey(get, env, now)).status, 405);
  assert.equal((await handleSurvey(post("{"), env, now)).status, 400);
  assert.equal((await handleSurvey(post(good(), { "Content-Type": "text/plain" }), env, now)).status, 415);
  assert.equal((await handleSurvey(post(good()), env, END)).status, 410);
  const limited = { DB: fakeDB(), LIMITER: { limit: async () => ({ success: false }) } };
  assert.equal((await handleSurvey(post(good()), limited, now)).status, 429);
  assert.equal(env.DB.calls.length, 0);
});

test("removes answers that arrived 90 days ago or earlier", async () => {
  const db = fakeDB();
  await removeOld(db, Date.UTC(2027, 2, 7));
  assert.equal(db.calls[0].args[0], "2026-12-07");
  assert.match(db.calls[0].sql, /received <= \?1/);
});
