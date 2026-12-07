-- Survey answers (src/survey.mjs). Run once: npx wrangler@4 d1 execute locsim-survey --remote --file schema.sql
CREATE TABLE IF NOT EXISTS answers (
  id INTEGER PRIMARY KEY,
  -- SHA-256 of a random ID the app makes for the survey only: one set of answers per installation.
  sender TEXT NOT NULL UNIQUE,
  -- Day it arrived (UTC); an hourly cron deletes answers before they are 90 days old.
  received TEXT NOT NULL,
  app TEXT NOT NULL,
  device TEXT NOT NULL,
  ios TEXT NOT NULL,
  language TEXT NOT NULL,
  -- 1 for builds run from Xcode.
  test INTEGER NOT NULL DEFAULT 0,
  answers TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS answers_received ON answers (received);
