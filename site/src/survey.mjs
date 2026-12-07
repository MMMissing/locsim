// The survey in the app (LocSim/Session/Survey.swift): takes one set of answers per iPhone and
// keeps it 90 days at most. Apple's DeviceCheck confirms that a request comes from a real iPhone
// with our app and marks the iPhone as having sent. No IP address or device token is stored.
import { checkDevice, markDevice } from "./devicecheck.mjs";

/** Answers are taken until the end of 31 January 2027 (UTC); the app has the same date. */
export const END = Date.UTC(2027, 1, 1);
export const KEEP_DAYS = 90;
// The app allows 1000 characters; emoji and other scripts count as more code points here.
export const FEEDBACK_MAX = 4000;
const BODY_MAX = 32_768;
/** Answers a day, at most: a flood cannot fill the database or the DeviceCheck quota. */
export const DAILY_MAX = 2000;

const CHOICES = {
  setup: ["easy", "effort", "hard", "help"],
  hardest: ["developerMode", "pairingFile", "wifi", "diskImage", "nothing"],
  price: ["free", "onceLow", "onceMid", "onceHigh", "subscription"],
  wish: ["drawnRoutes", "savedRoutes", "joystick", "ipad", "other"],
};
const USES = ["games", "testing", "social", "privacy", "other"];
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
export function validate(body) {
  if (!isObject(body) || Object.keys(body).some((key) => !TOP.includes(key))) return null;
  for (const [key, pattern] of Object.entries(PATTERNS)) {
    if (typeof body[key] !== "string" || !pattern.test(body[key])) return null;
  }
  if (body.test !== undefined && typeof body.test !== "boolean") return null;
  if (typeof body.token !== "string" || !/^[A-Za-z0-9+/]{16,8192}={0,2}$/.test(body.token)) return null;
  const given = body.answers;
  const known = ["uses", "ratings", "feedback", ...Object.keys(CHOICES)];
  if (!isObject(given) || Object.keys(given).some((key) => !known.includes(key))) return null;

  const answers = {};
  if (given.uses !== undefined) {
    const uses = given.uses;
    if (!Array.isArray(uses) || uses.some((u) => !USES.includes(u)) || new Set(uses).size !== uses.length) return null;
    if (uses.length) answers.uses = uses;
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
  if (given.feedback !== undefined) {
    if (typeof given.feedback !== "string") return null;
    const text = given.feedback.trim();
    if ([...text].length > FEEDBACK_MAX) return null;
    if (text) answers.feedback = text;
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
  return new Response(JSON.stringify({ result }), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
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
  if (!env.DEVICECHECK_KEY || !env.DEVICECHECK_KEY_ID || !env.APPLE_TEAM_ID) return reply(503, "not ready");

  // The address is used here only, for the limit, and not stored.
  const address = request.headers.get("CF-Connecting-IP") || "unknown";
  if (env.LIMITER) {
    const { success } = await env.LIMITER.limit({ key: address });
    if (!success) return reply(429, "slow down");
  }

  if (!(request.headers.get("Content-Type") || "").startsWith("application/json")) return reply(415, "json only");
  if (Number(request.headers.get("Content-Length") || 0) > BODY_MAX) return reply(413, "too large");
  const text = await request.text();
  if (text.length > BODY_MAX) return reply(413, "too large");
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    return reply(400, "invalid");
  }
  const entry = validate(body);
  if (!entry) return reply(400, "invalid");

  const received = new Date(now).toISOString().slice(0, 10);
  const today = await env.DB.prepare("SELECT COUNT(*) AS count FROM answers WHERE received = ?1").bind(received).first();
  if ((today?.count ?? 0) >= DAILY_MAX) return reply(503, "busy");

  // Builds run from Xcode get their device tokens from Apple's development environment, which
  // only builds signed by our team reach. They may send again, to try the survey out; their
  // answers are marked and left out of the report.
  const device = await checkDevice(env, entry.token, entry.test, fetcher, now);
  if (device === "invalid") return reply(403, "not a genuine device");
  if (device === "unavailable") return reply(503, "try again later");
  if (device === "sent" && !entry.test) return reply(409, "already sent");

  const result = await env.DB.prepare(
    "INSERT INTO answers (sender, received, app, device, ios, language, test, answers) " +
      "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8) ON CONFLICT (sender) DO NOTHING",
  )
    .bind(
      await sha256(entry.sender),
      received,
      entry.app,
      entry.device,
      entry.ios,
      entry.language,
      entry.test ? 1 : 0,
      JSON.stringify(entry.answers),
    )
    .run();
  if (!entry.test) await markDevice(env, entry.token, entry.test, fetcher, now);
  // This installation sent its answers before; the app treats it as sent.
  if (!result.meta || result.meta.changes === 0) return reply(409, "already sent");
  return reply(201, "saved");
}

/** Deletes answers that arrived 90 days ago or earlier; runs daily. */
export async function removeOld(db, now = Date.now()) {
  const cutoff = new Date(now - KEEP_DAYS * 86_400_000).toISOString().slice(0, 10);
  return db.prepare("DELETE FROM answers WHERE received <= ?1").bind(cutoff).run();
}
