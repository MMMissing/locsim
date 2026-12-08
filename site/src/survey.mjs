// The survey in the app (LocSim/Session/Survey.swift): takes one set of answers per iPhone and
// keeps it less than 90 days. Apple's DeviceCheck confirms that a request comes from a real
// iPhone with an app of our team and marks the iPhone as having sent. No IP address or device
// token is stored.
import { checkDevice, checkToken, markDevice } from "./devicecheck.mjs";

/** Answers are taken until the end of 31 January 2027 (UTC); the app has the same date. */
export const END = Date.UTC(2027, 1, 1);
export const KEEP_DAYS = 90;
// The app allows 1000 characters for the last question and 300 for own words after a choice,
// counted as people see them; twice that here, in case the two count a few differently.
export const FEEDBACK_MAX = 2000;
export const SHORT_TEXT_MAX = 600;
/** Own words, kept only when the choice they belong to is made. */
const TEXTS = {
  usesOther: (answers) => answers.uses?.includes("other"),
  setupHelp: (answers) => answers.setup === "help",
  wishLanguages: (answers) => answers.wishes?.includes("languages"),
  wishOther: (answers) => answers.wishes?.includes("other"),
};
// Room for every text at its limit in emoji made of several code points.
const BODY_MAX = 65_536;
/** Answers a day, at most: a flood cannot fill the database. */
export const DAILY_MAX = 2000;

const CHOICES = {
  setup: ["easy", "effort", "hard", "help"],
  hardest: ["developerMode", "pairingFile", "wifi", "diskImage", "nothing"],
  price: ["free", "onceLow", "onceMid", "onceHigh", "subscription"],
};
/** Questions with several answers. */
const SEVERAL = {
  uses: ["games", "testing", "social", "privacy", "other"],
  wishes: ["drawnRoutes", "savedRoutes", "languages", "ipad", "other"],
};
const RATED = ["setLocation", "background", "routes", "favorites", "gpx", "widgets"];
const TOP = ["sender", "app", "device", "ios", "language", "test", "token", "answers"];

const PATTERNS = {
  sender: /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/,
  app: /^\d{1,3}(\.\d{1,3}){0,2} \(\d{1,5}\)$/,
  device: /^[A-Za-z0-9,_]{1,20}$/,
  ios: /^\d{1,2}(\.\d{1,2})?$/,
  language: /^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,4})?$/,
};

const isObject = (value) => typeof value === "object" && value !== null && !Array.isArray(value);

/** Checks a request body; returns the answers to store, rebuilt from known keys only, or null. */
// Control and direction characters could rewrite a terminal or a table in the report. The app
// removes the same ones (SurveyAnswers.forSending). A lone surrogate cannot come from the app and
// would break the report.
function cleanText(value) {
  if (typeof value !== "string" || !value.isWellFormed()) return null;
  return value
    .replace(/\r\n?/g, "\n")
    .replace(/[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]/g, "")
    .trim();
}

const segmenter = new Intl.Segmenter();
/** Characters as people see them, like Swift counts them: an emoji family is one. */
function characters(text) {
  let count = 0;
  for (const _ of segmenter.segment(text)) count += 1;
  return count;
}

export function validate(body) {
  if (!isObject(body) || Object.keys(body).some((key) => !TOP.includes(key))) return null;
  for (const [key, pattern] of Object.entries(PATTERNS)) {
    if (typeof body[key] !== "string" || !pattern.test(body[key])) return null;
  }
  if (body.test !== undefined && typeof body.test !== "boolean") return null;
  if (typeof body.token !== "string" || !/^[A-Za-z0-9+/]{16,8192}={0,2}$/.test(body.token)) return null;
  const given = body.answers;
  const known = ["ratings", "feedback", ...Object.keys(SEVERAL), ...Object.keys(CHOICES), ...Object.keys(TEXTS)];
  if (!isObject(given) || Object.keys(given).some((key) => !known.includes(key))) return null;

  const answers = {};
  for (const [key, options] of Object.entries(SEVERAL)) {
    const chosen = given[key];
    if (chosen === undefined) continue;
    if (!Array.isArray(chosen) || chosen.some((c) => !options.includes(c)) || new Set(chosen).size !== chosen.length) return null;
    if (chosen.length) answers[key] = chosen;
  }
  for (const [key, options] of Object.entries(CHOICES)) {
    if (given[key] === undefined || given[key] === null) continue;
    if (!options.includes(given[key])) return null;
    answers[key] = given[key];
  }
  if (given.ratings !== undefined) {
    if (!isObject(given.ratings)) return null;
    const ratings = {};
    for (const [item, rating] of Object.entries(given.ratings)) {
      // Stars from 1 to 5; 0 is "not used".
      if (!RATED.includes(item) || !Number.isInteger(rating) || rating < 0 || rating > 5) return null;
      ratings[item] = rating;
    }
    if (Object.keys(ratings).length) answers.ratings = ratings;
  }
  for (const [key, max] of [["feedback", FEEDBACK_MAX], ...Object.keys(TEXTS).map((k) => [k, SHORT_TEXT_MAX])]) {
    if (given[key] === undefined) continue;
    const text = cleanText(given[key]);
    if (text === null || characters(text) > max) return null;
    if (text && (key === "feedback" || TEXTS[key](answers))) answers[key] = text;
  }
  if (!Object.keys(answers).length) return null;

  return {
    sender: body.sender,
    app: body.app,
    device: body.device,
    ios: body.ios,
    language: body.language,
    test: body.test === true,
    token: body.token,
    answers,
  };
}

function reply(status, result) {
  const headers = { "Content-Type": "application/json", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" };
  if (status === 429) headers["Retry-After"] = "60";
  if (status === 503) headers["Retry-After"] = "3600";
  return new Response(JSON.stringify({ result }), { status, headers });
}

/** The key for the rate limit: an IPv4 address, or the /64 network of an IPv6 address. */
export function limitKey(address) {
  if (!address.includes(":") || address.includes(".")) return address;
  const [head, tail] = address.toLowerCase().split("::");
  const front = head ? head.split(":") : [];
  const back = tail ? tail.split(":") : [];
  const groups = tail === undefined ? front : [...front, ...Array(Math.max(0, 8 - front.length - back.length)).fill("0"), ...back];
  return groups.slice(0, 4).map((group) => group.replace(/^0+(?=.)/, "")).join(":") + "::/64";
}

/** The body as text, or null when it is larger than allowed, also without Content-Length. */
async function readBody(request, max) {
  if (Number(request.headers.get("Content-Length") || 0) > max) return null;
  if (!request.body) return "";
  const reader = request.body.getReader();
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > max) {
      await reader.cancel();
      return null;
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder().decode(bytes);
}

/** Runs tasks one after another; a failed task does not stop the next. */
export function serial() {
  let last = Promise.resolve();
  return (task) => {
    const run = last.then(task);
    last = run.catch(() => {});
    return run;
  };
}

async function sha256(text) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export async function handleSurvey(request, env, now = Date.now(), fetcher = fetch) {
  if (request.method !== "POST") {
    return new Response(null, { status: 405, headers: { Allow: "POST", "Cache-Control": "no-store" } });
  }
  if (now >= END) return reply(410, "closed");
  // Without DeviceCheck nothing is taken.
  if (!env.DEVICECHECK_KEY || !env.DEVICECHECK_KEY_ID || !env.APPLE_TEAM_ID || !env.GATE) return reply(503, "not ready");

  // The address is used here only, for the limit, and not stored.
  const address = request.headers.get("CF-Connecting-IP") || "unknown";
  if (env.LIMITER) {
    const { success } = await env.LIMITER.limit({ key: limitKey(address) });
    if (!success) return reply(429, "slow down");
  }

  if (!(request.headers.get("Content-Type") || "").startsWith("application/json")) return reply(415, "json only");
  const text = await readBody(request, BODY_MAX);
  if (text === null) return reply(413, "too large");
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    return reply(400, "invalid");
  }
  const entry = validate(body);
  if (!entry) return reply(400, "invalid");

  // A first look, so that fake tokens never wait for the gate.
  const { state, development } = await checkToken(env, entry.token, fetcher, now);
  if (state === "invalid") return reply(403, "not a genuine device");
  if (state === "unavailable") return reply(503, "try again later");
  if (state === "sent" && !development) return reply(409, "already sent");

  // In the EU, like the database: the gate keeps only the day's count, but sees the answers.
  const gates = env.GATE.jurisdiction("eu");
  const gate = gates.get(gates.idFromName("survey"));
  try {
    const { status, result } = await gate.save(entry, development, now);
    return reply(status, result);
  } catch {
    // The gate restarted (a deploy) or the database failed; the app tries again later.
    return reply(503, "try again later");
  }
}

/**
 * Behind the gate (src/gate.mjs), one answer at a time for all: checks the iPhone again, saves
 * the answer and marks the iPhone, so parallel requests from one iPhone cannot all get through.
 * Builds of our team run from Xcode (Apple's development environment) may send again, to try the
 * survey out; their answers are marked as tests and do not mark the iPhone.
 */
export async function saveAnswer(env, storage, entry, development, now = Date.now(), fetcher = fetch) {
  const received = new Date(now).toISOString().slice(0, 10);
  let today = (await storage.get("today")) ?? {};
  if (today.day !== received) today = { day: received, count: 0 };
  if (today.count >= DAILY_MAX) return { status: 503, result: "busy" };

  if (!development) {
    const state = await checkDevice(env, entry.token, false, fetcher, now);
    if (state === "invalid") return { status: 403, result: "not a genuine device" };
    if (state === "unavailable") return { status: 503, result: "try again later" };
    if (state === "sent") return { status: 409, result: "already sent" };
  }

  const sender = await sha256(entry.sender);
  const inserted = await env.DB.prepare(
    "INSERT INTO answers (sender, received, app, device, ios, language, test, answers) " +
      "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8) ON CONFLICT (sender) DO NOTHING",
  )
    .bind(
      sender,
      received,
      entry.app,
      entry.device,
      entry.ios,
      entry.language,
      entry.test || development ? 1 : 0,
      JSON.stringify(entry.answers),
    )
    .run();
  if (!inserted.meta || inserted.meta.changes === 0) {
    // This installation's answers are kept already. If an earlier try stopped before the iPhone
    // was marked, it is marked now; the app treats the answers as sent. Without the mark it
    // tries again later, so a new installation on this iPhone cannot add a second answer.
    if (!development && !(await markDevice(env, entry.token, false, fetcher, now))) {
      return { status: 503, result: "try again later" };
    }
    return { status: 409, result: "already sent" };
  }
  today.count += 1;
  await storage.put("today", today);

  // Without the mark the iPhone could send again: then the answer does not count either. Apple
  // may have set the bit and only its reply got lost; then the answer stays.
  if (!development && !(await markDevice(env, entry.token, false, fetcher, now))) {
    const state = await checkDevice(env, entry.token, false, fetcher, now);
    if (state === "sent") return { status: 201, result: "saved" };
    // When Apple cannot tell, the answer stays as well: the app tries again with the same
    // installation, and that try marks the iPhone (above).
    if (state === "new") {
      try {
        await env.DB.prepare("DELETE FROM answers WHERE sender = ?1").bind(sender).run();
      } catch {}
    }
    return { status: 503, result: "try again later" };
  }
  return { status: 201, result: "saved" };
}

/**
 * Deletes answers that arrived 89 days ago or earlier; runs hourly. Only the day of arrival is
 * stored, so every answer is gone before it is 90 days old, even if a few runs fail.
 */
export async function removeOld(db, now = Date.now()) {
  const cutoff = new Date(now - (KEEP_DAYS - 1) * 86_400_000).toISOString().slice(0, 10);
  return db.prepare("DELETE FROM answers WHERE received <= ?1").bind(cutoff).run();
}
