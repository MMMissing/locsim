// The site is static (public/). This script only runs for /api/ (see run_worker_first in
// wrangler.jsonc): the survey in the app. Its hourly cron deletes old answers.
import { handleSurvey, removeOld } from "./survey.mjs";

export { SurveyGate } from "./gate.mjs";

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (pathname === "/api/survey") return handleSurvey(request, env);
    if (pathname.startsWith("/api/")) return new Response("Not found", { status: 404 });
    return env.ASSETS.fetch(request);
  },

  async scheduled(controller, env) {
    await removeOld(env.DB);
  },
};
