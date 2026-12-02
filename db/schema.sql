-- =====================================================================
-- Edu Platform — PostgreSQL schema (idempotent: safe to run repeatedly)
-- =====================================================================
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------------
-- 1) Users / Auth
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS student_code_counters (
  year        INT PRIMARY KEY,
  last_value  INT NOT NULL
);

CREATE TABLE IF NOT EXISTS users (
  id             BIGSERIAL PRIMARY KEY,
  student_code   VARCHAR(20) UNIQUE,                 -- STU-2026-0001 (NULL for admins)
  full_name      VARCHAR(120) NOT NULL,
  email          VARCHAR(255) NOT NULL UNIQUE,       -- stored lower-cased
  password_hash  VARCHAR(100),                       -- bcrypt; NULL until the student sets it after OTP
  phone          VARCHAR(20)  NOT NULL,
  parent_phone   VARCHAR(20)  NOT NULL,
  parent_email   VARCHAR(255),
  role           VARCHAR(10)  NOT NULL DEFAULT 'student' CHECK (role IN ('student', 'admin')),
  is_verified    BOOLEAN NOT NULL DEFAULT FALSE,
  is_active      BOOLEAN NOT NULL DEFAULT TRUE,
  token_version  INT NOT NULL DEFAULT 0,             -- bump to revoke all JWTs
  ai_spent_egp   NUMERIC(12,6) NOT NULL DEFAULT 0 CHECK (ai_spent_egp >= 0),
  ai_limit_egp   NUMERIC(10,2) NOT NULL DEFAULT 100,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Registration flow: details → email OTP → set password → student code. Existing DBs: allow NULL until then.
ALTER TABLE users ALTER COLUMN password_hash DROP NOT NULL;

CREATE TABLE IF NOT EXISTS otp_codes (
  id           BIGSERIAL PRIMARY KEY,
  user_id      BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose      VARCHAR(20) NOT NULL CHECK (purpose IN ('verify_email', 'reset_password')),
  code_hash    CHAR(64) NOT NULL,
  attempts     INT NOT NULL DEFAULT 0,
  expires_at   TIMESTAMPTZ NOT NULL,
  consumed_at  TIMESTAMPTZ,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_otp_user_purpose ON otp_codes (user_id, purpose, created_at DESC);

-- ---------------------------------------------------------------------
-- 2) Question bank
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS subjects (
  id          SERIAL PRIMARY KEY,
  name        VARCHAR(120) NOT NULL UNIQUE,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS lessons (
  id           SERIAL PRIMARY KEY,
  subject_id   INT NOT NULL REFERENCES subjects(id) ON DELETE CASCADE,
  name         VARCHAR(200) NOT NULL,
  lesson_type  VARCHAR(100),
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (subject_id, name)
);

CREATE TABLE IF NOT EXISTS question_uploads (
  id           BIGSERIAL PRIMARY KEY,
  admin_id     BIGINT REFERENCES users(id) ON DELETE SET NULL,
  filename     VARCHAR(255),
  total_rows   INT NOT NULL DEFAULT 0,
  inserted     INT NOT NULL DEFAULT 0,
  duplicates   INT NOT NULL DEFAULT 0,
  failed       INT NOT NULL DEFAULT 0,
  errors       JSONB NOT NULL DEFAULT '[]',
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS questions (
  id              BIGSERIAL PRIMARY KEY,
  subject_id      INT NOT NULL REFERENCES subjects(id),
  lesson_id       INT REFERENCES lessons(id) ON DELETE SET NULL,
  question_text   TEXT NOT NULL,
  option_a        TEXT NOT NULL,
  option_b        TEXT NOT NULL,
  option_c        TEXT NOT NULL,
  option_d        TEXT NOT NULL,
  correct_option  CHAR(1) NOT NULL CHECK (correct_option IN ('A', 'B', 'C', 'D')),
  explanation     TEXT,                              -- free saved explanation
  law_note        TEXT,                              -- القانون / الملحوظة
  lesson_type     VARCHAR(100),
  category        VARCHAR(20) NOT NULL DEFAULT 'lesson' CHECK (category IN ('lesson', 'past_exam')),
  exam_year       SMALLINT,
  content_hash    CHAR(64) NOT NULL UNIQUE,          -- de-duplication on upload
  upload_id       BIGINT REFERENCES question_uploads(id) ON DELETE SET NULL,
  is_active       BOOLEAN NOT NULL DEFAULT TRUE,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_questions_filters ON questions (subject_id, lesson_id, category) WHERE is_active;

-- ---------------------------------------------------------------------
-- 3) Attempts + Mistakes bank
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS attempts (
  id                    BIGSERIAL PRIMARY KEY,
  user_id               BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  question_id           BIGINT NOT NULL REFERENCES questions(id) ON DELETE CASCADE,
  selected_option       CHAR(1) CHECK (selected_option IN ('A', 'B', 'C', 'D')),  -- NULL = unanswered
  is_correct            BOOLEAN NOT NULL,
  source                VARCHAR(20) NOT NULL CHECK (source IN ('practice', 'mistakes_retry', 'competition')),
  competition_entry_id  BIGINT,
  time_spent_ms         INT,
  created_at            TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_attempts_user_time ON attempts (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_attempts_user_question ON attempts (user_id, question_id);

CREATE TABLE IF NOT EXISTS mistakes (
  id                    BIGSERIAL PRIMARY KEY,
  user_id               BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  question_id           BIGINT NOT NULL REFERENCES questions(id) ON DELETE CASCADE,
  subject_id            INT NOT NULL REFERENCES subjects(id),
  lesson_id             INT REFERENCES lessons(id) ON DELETE SET NULL,
  wrong_count           INT NOT NULL DEFAULT 1,
  last_selected_option  CHAR(1),
  first_wrong_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_wrong_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (user_id, question_id)
);
CREATE INDEX IF NOT EXISTS idx_mistakes_user_subject ON mistakes (user_id, subject_id, lesson_id);

-- ---------------------------------------------------------------------
-- 4) AI (Gemini) usage + cost tracking
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ai_explanations (           -- generated once, served free afterwards
  question_id  BIGINT PRIMARY KEY REFERENCES questions(id) ON DELETE CASCADE,
  content      TEXT NOT NULL,
  model        VARCHAR(60) NOT NULL,
  created_by   BIGINT REFERENCES users(id) ON DELETE SET NULL,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS ai_usage_logs (
  id             BIGSERIAL PRIMARY KEY,
  user_id        BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  question_id    BIGINT REFERENCES questions(id) ON DELETE SET NULL,
  model          VARCHAR(60) NOT NULL,
  input_tokens   INT NOT NULL DEFAULT 0,
  output_tokens  INT NOT NULL DEFAULT 0,
  total_tokens   INT NOT NULL DEFAULT 0,
  cost_usd       NUMERIC(14,8) NOT NULL DEFAULT 0,
  cost_egp       NUMERIC(12,6) NOT NULL DEFAULT 0,
  status         VARCHAR(10) NOT NULL CHECK (status IN ('success', 'blocked', 'error')),
  error          TEXT,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ai_usage_user ON ai_usage_logs (user_id, created_at DESC);

-- ---------------------------------------------------------------------
-- 5) Plans / Payments / Subscriptions
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS plans (
  code           VARCHAR(20) PRIMARY KEY,
  name_ar        VARCHAR(60) NOT NULL,
  price_egp      NUMERIC(10,2) NOT NULL,
  duration_days  INT NOT NULL DEFAULT 30,
  rank           INT NOT NULL DEFAULT 1,              -- higher = better plan
  features       JSONB NOT NULL DEFAULT '{}',
  is_active      BOOLEAN NOT NULL DEFAULT TRUE
);

-- Initial plans only: once created they are managed from the admin dashboard (never overwritten here).
INSERT INTO plans (code, name_ar, price_egp, duration_days, rank, features) VALUES
  ('standard', 'Plus', 99, 30, 1,
     '{"practice": true, "mistakes_bank": true, "ai_explanations": false, "competitions": true, "parent_reports": true, "past_exams": true}'),
  ('premium',  'Premium',   199, 30, 2,
     '{"practice": true, "mistakes_bank": true, "ai_explanations": true, "competitions": true, "parent_reports": true, "past_exams": true, "priority_support": true}')
ON CONFLICT (code) DO NOTHING;

CREATE TABLE IF NOT EXISTS payments (
  id               BIGSERIAL PRIMARY KEY,
  reference        UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),   -- merchant reference sent to gateways
  user_id          BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  plan_code        VARCHAR(20) NOT NULL REFERENCES plans(code),
  amount_egp       NUMERIC(10,2) NOT NULL,
  provider         VARCHAR(20) NOT NULL CHECK (provider IN ('paymob', 'fawry', 'vodafone_cash', 'instapay')),
  method_type      VARCHAR(10) NOT NULL CHECK (method_type IN ('gateway', 'manual')),
  status           VARCHAR(15) NOT NULL DEFAULT 'pending'
                     CHECK (status IN ('pending', 'under_review', 'paid', 'failed', 'rejected')),
  provider_txn_id  VARCHAR(120),
  receipt_path     TEXT,                         -- legacy: receipt file on local disk
  receipt_data     BYTEA,                        -- manual: uploaded receipt (stored in DB — works on serverless/ephemeral disks)
  receipt_mime     VARCHAR(50),
  sender_account   VARCHAR(60),                  -- manual: wallet number / InstaPay address
  transfer_ref     VARCHAR(120),                 -- manual: transaction number shown on receipt
  admin_note       TEXT,
  reviewed_by      BIGINT REFERENCES users(id) ON DELETE SET NULL,
  reviewed_at      TIMESTAMPTZ,
  paid_at          TIMESTAMPTZ,
  raw_payload      JSONB,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE payments ADD COLUMN IF NOT EXISTS receipt_data BYTEA;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS receipt_mime VARCHAR(50);
CREATE UNIQUE INDEX IF NOT EXISTS uq_payments_provider_txn ON payments (provider, provider_txn_id) WHERE provider_txn_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_payments_status ON payments (status, created_at);

CREATE TABLE IF NOT EXISTS subscriptions (
  id          BIGSERIAL PRIMARY KEY,
  user_id     BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  plan_code   VARCHAR(20) NOT NULL REFERENCES plans(code),
  payment_id  BIGINT UNIQUE REFERENCES payments(id) ON DELETE SET NULL,
  starts_at   TIMESTAMPTZ NOT NULL,
  ends_at     TIMESTAMPTZ NOT NULL,
  status      VARCHAR(10) NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'cancelled')),
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (ends_at > starts_at)
);
CREATE INDEX IF NOT EXISTS idx_subscriptions_user ON subscriptions (user_id, ends_at DESC);

CREATE TABLE IF NOT EXISTS webhook_events (             -- audit trail for every gateway callback
  id               BIGSERIAL PRIMARY KEY,
  provider         VARCHAR(20) NOT NULL,
  signature_valid  BOOLEAN NOT NULL,
  payment_ref      VARCHAR(120),
  result           VARCHAR(40),
  payload          JSONB NOT NULL,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------
-- 6) Teams & Competitions
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS teams (
  id                 BIGSERIAL PRIMARY KEY,
  name               VARCHAR(80) NOT NULL,
  captain_id         BIGINT REFERENCES users(id) ON DELETE SET NULL,
  is_auto_generated  BOOLEAN NOT NULL DEFAULT FALSE,
  allow_auto_fill    BOOLEAN NOT NULL DEFAULT TRUE,   -- let the system complete the team to 4
  created_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS team_members (
  team_id    BIGINT NOT NULL REFERENCES teams(id) ON DELETE CASCADE,
  user_id    BIGINT NOT NULL UNIQUE REFERENCES users(id) ON DELETE CASCADE,  -- one team per student
  joined_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (team_id, user_id)
);

CREATE TABLE IF NOT EXISTS team_invites (
  id            BIGSERIAL PRIMARY KEY,
  team_id       BIGINT NOT NULL REFERENCES teams(id) ON DELETE CASCADE,
  inviter_id    BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  invitee_id    BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  status        VARCHAR(10) NOT NULL DEFAULT 'pending'
                  CHECK (status IN ('pending', 'accepted', 'declined', 'cancelled', 'expired')),
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  responded_at  TIMESTAMPTZ
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_team_invites_pending ON team_invites (team_id, invitee_id) WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS idx_team_invites_invitee ON team_invites (invitee_id, status);

CREATE TABLE IF NOT EXISTS competitions (
  id                BIGSERIAL PRIMARY KEY,
  title             VARCHAR(150) NOT NULL,
  type              VARCHAR(20) NOT NULL CHECK (type IN ('team_weekly', 'individual_monthly')),
  starts_at         TIMESTAMPTZ NOT NULL,
  ends_at           TIMESTAMPTZ NOT NULL,
  duration_minutes  INT NOT NULL DEFAULT 30 CHECK (duration_minutes > 0),
  created_by        BIGINT REFERENCES users(id) ON DELETE SET NULL,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (ends_at > starts_at)
);

CREATE TABLE IF NOT EXISTS competition_questions (
  competition_id  BIGINT NOT NULL REFERENCES competitions(id) ON DELETE CASCADE,
  question_id     BIGINT NOT NULL REFERENCES questions(id) ON DELETE CASCADE,
  PRIMARY KEY (competition_id, question_id)
);

CREATE TABLE IF NOT EXISTS competition_entries (
  id                BIGSERIAL PRIMARY KEY,
  competition_id    BIGINT NOT NULL REFERENCES competitions(id) ON DELETE CASCADE,
  user_id           BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  team_id           BIGINT REFERENCES teams(id) ON DELETE SET NULL,
  question_order    JSONB NOT NULL,      -- [{ "qid": 12, "perm": ["C","A","D","B"] }] per-student shuffle
  started_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  deadline_at       TIMESTAMPTZ NOT NULL,
  submitted_at      TIMESTAMPTZ,
  score             INT,
  total_questions   INT NOT NULL,
  duration_seconds  INT,
  UNIQUE (competition_id, user_id)
);
CREATE INDEX IF NOT EXISTS idx_entries_leaderboard ON competition_entries (competition_id, score DESC, duration_seconds ASC);

CREATE TABLE IF NOT EXISTS competition_answers (
  entry_id         BIGINT NOT NULL REFERENCES competition_entries(id) ON DELETE CASCADE,
  question_id      BIGINT NOT NULL REFERENCES questions(id) ON DELETE CASCADE,
  selected_option  CHAR(1),            -- ORIGINAL letter (after un-shuffling)
  is_correct       BOOLEAN NOT NULL,
  PRIMARY KEY (entry_id, question_id)
);

-- ---------------------------------------------------------------------
-- 7) Study planner, parent reports, products
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS study_tasks (
  id                BIGSERIAL PRIMARY KEY,
  user_id           BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  title             VARCHAR(200) NOT NULL,
  notes             TEXT,
  subject_id        INT REFERENCES subjects(id) ON DELETE SET NULL,
  task_date         DATE NOT NULL,
  start_time        TIME,
  duration_minutes  INT CHECK (duration_minutes IS NULL OR duration_minutes BETWEEN 5 AND 720),
  priority          VARCHAR(6) NOT NULL DEFAULT 'medium' CHECK (priority IN ('low', 'medium', 'high')),
  is_done           BOOLEAN NOT NULL DEFAULT FALSE,
  done_at           TIMESTAMPTZ,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_study_tasks_user_date ON study_tasks (user_id, task_date);

CREATE TABLE IF NOT EXISTS parent_reports (
  id            BIGSERIAL PRIMARY KEY,
  user_id       BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  period_start  DATE NOT NULL,
  period_end    DATE NOT NULL,
  summary       JSONB NOT NULL,
  channel       VARCHAR(10) NOT NULL CHECK (channel IN ('email', 'sms', 'log')),
  status        VARCHAR(10) NOT NULL CHECK (status IN ('sent', 'failed')),
  error         TEXT,
  sent_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_parent_reports_user ON parent_reports (user_id, sent_at DESC);

CREATE TABLE IF NOT EXISTS products (
  id                BIGSERIAL PRIMARY KEY,
  title             VARCHAR(200) NOT NULL,
  description       TEXT,
  image_url         TEXT,
  category          VARCHAR(60),
  original_price    NUMERIC(10,2) NOT NULL CHECK (original_price >= 0),
  discount_percent  INT NOT NULL DEFAULT 0 CHECK (discount_percent BETWEEN 0 AND 100),
  final_price       NUMERIC(10,2) GENERATED ALWAYS AS (ROUND(original_price * (100 - discount_percent) / 100.0, 2)) STORED,
  coupon_code       VARCHAR(40),
  external_url      TEXT,
  is_active         BOOLEAN NOT NULL DEFAULT TRUE,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------
-- 8) Platform settings (editable by admins from the dashboard)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS settings (
  key         VARCHAR(60) PRIMARY KEY,
  value       JSONB NOT NULL,
  updated_by  BIGINT REFERENCES users(id) ON DELETE SET NULL,
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------
-- 9) Question images (question / each option / explanation)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS question_media (
  question_id  BIGINT NOT NULL REFERENCES questions(id) ON DELETE CASCADE,
  slot         VARCHAR(12) NOT NULL CHECK (slot IN ('question', 'option_a', 'option_b', 'option_c', 'option_d', 'explanation')),
  mime         VARCHAR(30) NOT NULL,
  data         BYTEA NOT NULL,
  hash         CHAR(64) NOT NULL,          -- sha256 of the bytes; part of the image URL (cache-busting + unguessable)
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (question_id, slot)
);

-- Skipped questions are no longer mistakes: remove bank entries that were created ONLY by an unanswered
-- competition question (never actually answered wrong), and stop counting old unanswered attempts.
DELETE FROM mistakes WHERE last_selected_option IS NULL AND wrong_count = 1;
DELETE FROM attempts WHERE selected_option IS NULL;

-- Competition answers autosaved on the server while solving (displayed labels), used for auto-submit.
ALTER TABLE competition_entries ADD COLUMN IF NOT EXISTS draft_answers JSONB NOT NULL DEFAULT '{}';

-- ---------------------------------------------------------------------
-- 10) Rate-limit counters shared by all server instances (serverless-safe)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS rate_limits (
  key       VARCHAR(200) PRIMARY KEY,
  hits      INT NOT NULL,
  reset_at  TIMESTAMPTZ NOT NULL
);

-- ---------------------------------------------------------------------
-- 11) Announcements from the admins to the students
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS announcements (
  id          BIGSERIAL PRIMARY KEY,
  title       VARCHAR(200) NOT NULL,
  body        TEXT NOT NULL DEFAULT '',
  tone        VARCHAR(10) NOT NULL DEFAULT 'info' CHECK (tone IN ('info', 'success', 'warning')),
  audience    VARCHAR(14) NOT NULL DEFAULT 'all' CHECK (audience IN ('all', 'subscribers', 'free')),
  link_url    TEXT,
  pinned      BOOLEAN NOT NULL DEFAULT FALSE,
  is_active   BOOLEAN NOT NULL DEFAULT TRUE,
  starts_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  expires_at  TIMESTAMPTZ,
  created_by  BIGINT REFERENCES users(id) ON DELETE SET NULL,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_announcements_live ON announcements (starts_at DESC) WHERE is_active;

-- Who already read (dismissed) which announcement.
CREATE TABLE IF NOT EXISTS announcement_reads (
  announcement_id  BIGINT NOT NULL REFERENCES announcements(id) ON DELETE CASCADE,
  user_id          BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  read_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (announcement_id, user_id)
);

-- Mock AI explanations (no GEMINI_API_KEY) used to be cached as if real, hiding the AI button for everyone: remove them.
DELETE FROM ai_explanations WHERE content LIKE '[شرح تجريبي%';

-- ---------------------------------------------------------------------
-- 12) Reading passages / shared figures: one passage (text and/or picture) shown above several questions
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS passages (
  id            BIGSERIAL PRIMARY KEY,
  passage_text  TEXT,
  image_mime    VARCHAR(30),
  image_data    BYTEA,
  image_hash    CHAR(64),
  content_hash  CHAR(64) NOT NULL UNIQUE,   -- text + picture: the same passage uploaded twice is stored once
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (passage_text IS NOT NULL OR image_data IS NOT NULL)
);
ALTER TABLE questions ADD COLUMN IF NOT EXISTS passage_id BIGINT REFERENCES passages(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_questions_passage ON questions (passage_id) WHERE passage_id IS NOT NULL;

-- ---------------------------------------------------------------------
-- 12) Account sharing protection: max 2 devices per student, one active session at a time,
--     email code to add a new device.
-- ---------------------------------------------------------------------
ALTER TABLE otp_codes DROP CONSTRAINT IF EXISTS otp_codes_purpose_check;
ALTER TABLE otp_codes ADD CONSTRAINT otp_codes_purpose_check CHECK (purpose IN ('verify_email', 'reset_password', 'new_device'));

CREATE TABLE IF NOT EXISTS user_devices (
  id            BIGSERIAL PRIMARY KEY,
  user_id       BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  key_hash      CHAR(64) NOT NULL,                 -- sha256 of the device id kept in the browser (cookie + storage)
  name          VARCHAR(80) NOT NULL,              -- e.g. "iPhone · Safari"
  first_ip      VARCHAR(64),
  last_ip       VARCHAR(64),
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_seen_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (user_id, key_hash)
);

-- The one session allowed right now (a new login replaces it → the other device is signed out).
ALTER TABLE users ADD COLUMN IF NOT EXISTS active_session UUID;
ALTER TABLE users ADD COLUMN IF NOT EXISTS active_device_id BIGINT REFERENCES user_devices(id) ON DELETE SET NULL;

CREATE TABLE IF NOT EXISTS device_events (
  id           BIGSERIAL PRIMARY KEY,
  user_id      BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  type         VARCHAR(24) NOT NULL CHECK (type IN ('added', 'blocked_limit', 'removed_by_student', 'removed_by_admin', 'reset_by_admin')),
  device_name  VARCHAR(80),
  ip           VARCHAR(64),
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_device_events_user ON device_events (user_id, created_at DESC);

-- ---------------------------------------------------------------------
-- 13) Per-student, per-subject answer counters (home page / admin performance read these instead of
--     re-counting every attempt). Kept exact by triggers: new answer, question deleted, question moved to
--     another subject. Skipped questions (selected_option NULL) are never counted.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS user_subject_stats (
  user_id     BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  subject_id  INT NOT NULL REFERENCES subjects(id) ON DELETE CASCADE,
  attempts    INT NOT NULL DEFAULT 0,
  correct     INT NOT NULL DEFAULT 0,
  PRIMARY KEY (user_id, subject_id)
);

CREATE OR REPLACE FUNCTION stats_on_attempt() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.selected_option IS NOT NULL THEN
    INSERT INTO user_subject_stats (user_id, subject_id, attempts, correct)
    SELECT NEW.user_id, q.subject_id, 1, CASE WHEN NEW.is_correct THEN 1 ELSE 0 END FROM questions q WHERE q.id = NEW.question_id
    ON CONFLICT (user_id, subject_id) DO UPDATE
      SET attempts = user_subject_stats.attempts + 1, correct = user_subject_stats.correct + EXCLUDED.correct;
  END IF;
  RETURN NULL;
END $$;

-- Before the question (and, by cascade, its attempts) is deleted: take its answers out of the counters.
CREATE OR REPLACE FUNCTION stats_on_question_delete() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  UPDATE user_subject_stats st
     SET attempts = st.attempts - a.n, correct = st.correct - a.c
    FROM (SELECT user_id, COUNT(*)::int AS n, COUNT(*) FILTER (WHERE is_correct)::int AS c
            FROM attempts WHERE question_id = OLD.id AND selected_option IS NOT NULL GROUP BY user_id) a
   WHERE st.user_id = a.user_id AND st.subject_id = OLD.subject_id;
  RETURN OLD;
END $$;

-- Question moved to another subject: its answers move with it.
CREATE OR REPLACE FUNCTION stats_on_question_subject() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.subject_id IS DISTINCT FROM OLD.subject_id THEN
    WITH a AS (SELECT user_id, COUNT(*)::int AS n, COUNT(*) FILTER (WHERE is_correct)::int AS c
                 FROM attempts WHERE question_id = NEW.id AND selected_option IS NOT NULL GROUP BY user_id),
         dec AS (UPDATE user_subject_stats st SET attempts = st.attempts - a.n, correct = st.correct - a.c
                   FROM a WHERE st.user_id = a.user_id AND st.subject_id = OLD.subject_id)
    INSERT INTO user_subject_stats (user_id, subject_id, attempts, correct)
    SELECT user_id, NEW.subject_id, n, c FROM a
    ON CONFLICT (user_id, subject_id) DO UPDATE
      SET attempts = user_subject_stats.attempts + EXCLUDED.attempts, correct = user_subject_stats.correct + EXCLUDED.correct;
  END IF;
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS trg_stats_attempt ON attempts;
CREATE TRIGGER trg_stats_attempt AFTER INSERT ON attempts FOR EACH ROW EXECUTE FUNCTION stats_on_attempt();
DROP TRIGGER IF EXISTS trg_stats_question_delete ON questions;
CREATE TRIGGER trg_stats_question_delete BEFORE DELETE ON questions FOR EACH ROW EXECUTE FUNCTION stats_on_question_delete();
DROP TRIGGER IF EXISTS trg_stats_question_subject ON questions;
CREATE TRIGGER trg_stats_question_subject AFTER UPDATE OF subject_id ON questions FOR EACH ROW EXECUTE FUNCTION stats_on_question_subject();

-- Background jobs that run in batches (e.g. weekly parent reports): when the current run started + a short lease
-- so two batches never work at the same time.
CREATE TABLE IF NOT EXISTS job_runs (
  name          VARCHAR(40) PRIMARY KEY,
  started_at    TIMESTAMPTZ,
  locked_until  TIMESTAMPTZ,
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- One-time fill of the counters from the existing answers (attempts locked meanwhile, so nothing is missed).
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM job_runs WHERE name = 'backfill_user_subject_stats') THEN
    LOCK TABLE attempts IN SHARE MODE;
    TRUNCATE user_subject_stats;
    INSERT INTO user_subject_stats (user_id, subject_id, attempts, correct)
    SELECT a.user_id, q.subject_id, COUNT(*)::int, COUNT(*) FILTER (WHERE a.is_correct)::int
      FROM attempts a JOIN questions q ON q.id = a.question_id
     WHERE a.selected_option IS NOT NULL
     GROUP BY a.user_id, q.subject_id;
    INSERT INTO job_runs (name, started_at) VALUES ('backfill_user_subject_stats', now());
  END IF;
END $$;

-- Which schema.sql versions were applied (cold starts skip the migration when the hash is already here).
CREATE TABLE IF NOT EXISTS schema_migrations (
  hash        CHAR(64) PRIMARY KEY,
  applied_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Parent reports can also be sent by the admin on WhatsApp (wa.me link from the admin's own WhatsApp): logged as 'whatsapp'.
ALTER TABLE parent_reports DROP CONSTRAINT IF EXISTS parent_reports_channel_check;
ALTER TABLE parent_reports ADD CONSTRAINT parent_reports_channel_check CHECK (channel IN ('email', 'sms', 'log', 'whatsapp'));

-- Deleting a student keeps their payments (revenue / accounting): the payment loses its link to the account and
-- keeps the student's name in student_label.
ALTER TABLE payments ADD COLUMN IF NOT EXISTS student_label VARCHAR(200);
ALTER TABLE payments ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE payments DROP CONSTRAINT IF EXISTS payments_user_id_fkey;
ALTER TABLE payments ADD CONSTRAINT payments_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE SET NULL;

-- Competition results are hidden until the admin publishes them (score, ranking, correct answers, and the
-- answers' effect on the mistakes bank / percentages). Competitions that existed before this get "already published"
-- (the column is added with DEFAULT now(), then new competitions default to NULL = hidden).
ALTER TABLE competitions ADD COLUMN IF NOT EXISTS results_published_at TIMESTAMPTZ DEFAULT now();
ALTER TABLE competitions ALTER COLUMN results_published_at SET DEFAULT NULL;
-- Whether this entry's answers were already added to the student's attempts / mistakes bank (done on publish).
ALTER TABLE competition_entries ADD COLUMN IF NOT EXISTS answers_recorded BOOLEAN NOT NULL DEFAULT TRUE;
ALTER TABLE competition_entries ALTER COLUMN answers_recorded SET DEFAULT FALSE;

-- ---------------------------------------------------------------------
-- 14) Personal notifications (🔔): payment accepted/rejected, competition results announced, subscription ending soon
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS notifications (
  id          BIGSERIAL PRIMARY KEY,
  user_id     BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind        VARCHAR(30) NOT NULL,
  title       VARCHAR(200) NOT NULL,
  body        TEXT,
  link        VARCHAR(300),
  tone        VARCHAR(10) NOT NULL DEFAULT 'info' CHECK (tone IN ('info', 'success', 'warning')),
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  read_at     TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_notifications_user ON notifications (user_id, created_at DESC);
-- Renewal reminder sent for this subscription (once, ~3 days before it ends).
ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS reminder_sent_at TIMESTAMPTZ;

-- Questions written for one competition only (added in the competition form or from an Excel sheet just for it):
-- never shown in the question bank, practice, random picks or the mistakes bank; removed with their competition.
ALTER TABLE questions ADD COLUMN IF NOT EXISTS competition_only BOOLEAN NOT NULL DEFAULT FALSE;

-- Uploaded question sheets are kept (the file itself, to download again) so a whole sheet can be deleted at once.
ALTER TABLE question_uploads ADD COLUMN IF NOT EXISTS file_data BYTEA;
ALTER TABLE question_uploads ADD COLUMN IF NOT EXISTS file_size INT;
ALTER TABLE question_uploads ADD COLUMN IF NOT EXISTS for_competition BOOLEAN NOT NULL DEFAULT FALSE;
UPDATE question_uploads u SET for_competition = TRUE
 WHERE NOT u.for_competition AND EXISTS (SELECT 1 FROM questions q WHERE q.upload_id = u.id AND q.competition_only);

-- "Sign in with Google": the Google account id linked to the student (no password needed for those accounts).
ALTER TABLE users ADD COLUMN IF NOT EXISTS google_sub VARCHAR(100);
CREATE UNIQUE INDEX IF NOT EXISTS idx_users_google_sub ON users (google_sub) WHERE google_sub IS NOT NULL;

-- Baccalaureate tracks (الهندسة / الطب / الفنون / الآداب…): each student picks one; a subject linked to tracks is open
-- only to them, a subject linked to none is common to all.
CREATE TABLE IF NOT EXISTS tracks (
  id          SERIAL PRIMARY KEY,
  name        VARCHAR(100) NOT NULL UNIQUE,
  sort        INT NOT NULL DEFAULT 0,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS track_subjects (
  track_id    INT NOT NULL REFERENCES tracks(id) ON DELETE CASCADE,
  subject_id  INT NOT NULL REFERENCES subjects(id) ON DELETE CASCADE,
  PRIMARY KEY (track_id, subject_id)
);
ALTER TABLE users ADD COLUMN IF NOT EXISTS track_id INT REFERENCES tracks(id) ON DELETE SET NULL;
-- Opened by the admin: every track's subjects are open to this student (they are never asked to pick one).
ALTER TABLE users ADD COLUMN IF NOT EXISTS all_tracks BOOLEAN NOT NULL DEFAULT false;
-- Free trial (set from the admin settings): starts the first time a student who never subscribed uses the platform
-- while the trial is on; lasts «trial_days» from then. Once per account.
ALTER TABLE users ADD COLUMN IF NOT EXISTS trial_started_at TIMESTAMPTZ;
-- The four tracks, created once (if the admin deletes or renames them, they are not brought back).
INSERT INTO tracks (name, sort)
SELECT v.name, v.sort FROM (VALUES ('الهندسة', 1), ('الطب', 2), ('الفنون', 3), ('الآداب', 4)) AS v(name, sort)
 WHERE NOT EXISTS (SELECT 1 FROM job_runs WHERE name = 'seed_tracks')
ON CONFLICT (name) DO NOTHING;
INSERT INTO job_runs (name, started_at) VALUES ('seed_tracks', now()) ON CONFLICT (name) DO NOTHING;
