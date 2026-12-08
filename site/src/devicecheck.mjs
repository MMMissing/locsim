// Apple DeviceCheck: proves that a survey comes from a real iPhone running an app of our team,
// and keeps one bit per device ("sent"), so each iPhone sends once. The key, its ID and the team ID
// are Worker secrets (see docs/RELEASING.md), never in the repository.

const HOSTS = {
  production: "https://api.devicecheck.apple.com",
  development: "https://api.development.devicecheck.apple.com",
};

const base64url = (bytes) =>
  btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

const text64url = (text) => base64url(new TextEncoder().encode(text));

let cachedKey;

async function signingKey(pem) {
  if (cachedKey?.pem === pem) return cachedKey.key;
  const body = pem.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  cachedKey = { pem, key };
  return key;
}

/** The ES256 token Apple wants for each call. */
export async function appleJWT(env, now = Date.now()) {
  const header = text64url(JSON.stringify({ alg: "ES256", kid: env.DEVICECHECK_KEY_ID }));
  const claims = text64url(JSON.stringify({ iss: env.APPLE_TEAM_ID, iat: Math.floor(now / 1000) }));
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    await signingKey(env.DEVICECHECK_KEY),
    new TextEncoder().encode(`${header}.${claims}`),
  );
  return `${header}.${claims}.${base64url(signature)}`;
}

/** All answers wait behind one gate: a call that hangs must not hold up the others. */
export const APPLE_TIMEOUT_MS = 5000;

async function call(env, path, token, development, extra, fetcher, now) {
  return fetcher(HOSTS[development ? "development" : "production"] + path, {
    method: "POST",
    headers: { Authorization: `Bearer ${await appleJWT(env, now)}`, "Content-Type": "application/json" },
    body: JSON.stringify({ device_token: token, transaction_id: crypto.randomUUID(), timestamp: now, ...extra }),
    // Also ends reading the reply.
    signal: AbortSignal.timeout(APPLE_TIMEOUT_MS),
  });
}

/** "new", "sent" (this iPhone sent before), "invalid" (no genuine device token) or "unavailable". */
export async function checkDevice(env, token, development, fetcher = fetch, now = Date.now()) {
  let response;
  try {
    response = await call(env, "/v1/query_two_bits", token, development, {}, fetcher, now);
  } catch {
    return "unavailable";
  }
  // Apple also answers 400 for a wrong timestamp or key; only a bad device token means a fake.
  if (response.status === 400) return /device token/i.test(await response.text().catch(() => "")) ? "invalid" : "unavailable";
  if (response.status !== 200) return "unavailable";
  // Without bits set before, Apple answers with a plain text instead of JSON.
  let text;
  try {
    text = await response.text();
  } catch {
    return "unavailable";
  }
  if (!text.trim().startsWith("{")) return "new";
  try {
    return JSON.parse(text).bit0 === true ? "sent" : "new";
  } catch {
    return "unavailable";
  }
}

/** Sets the "sent" bit of this iPhone. */
export async function markDevice(env, token, development, fetcher = fetch, now = Date.now()) {
  try {
    const response = await call(env, "/v1/update_two_bits", token, development, { bit0: true, bit1: false }, fetcher, now);
    return response.status === 200;
  } catch {
    return false;
  }
}

/**
 * Asks production first; a token that only Apple's development environment knows comes from a
 * build of our team run from Xcode. The server decides this, not the request.
 */
export async function checkToken(env, token, fetcher = fetch, now = Date.now()) {
  const production = await checkDevice(env, token, false, fetcher, now);
  if (production !== "invalid") return { state: production, development: false };
  return { state: await checkDevice(env, token, true, fetcher, now), development: true };
}
