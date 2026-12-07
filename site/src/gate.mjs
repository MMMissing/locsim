// One instance for all requests: the survey's answers are checked and saved one after another
// (saveAnswer in survey.mjs), so an iPhone cannot send twice by sending in parallel. Durable
// Objects may take the next request while one waits for Apple, hence the queue.
import { DurableObject } from "cloudflare:workers";
import { saveAnswer, serial } from "./survey.mjs";

export class SurveyGate extends DurableObject {
  #queue = serial();

  save(entry, development, now) {
    return this.#queue(() => saveAnswer(this.env, this.ctx.storage, entry, development, now));
  }
}
