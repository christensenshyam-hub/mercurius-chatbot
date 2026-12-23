'use strict';

const logger = require('./lib/logger');
const { PROGRESS_STATUS_RANK, INT4_MAX } = require('./lib/schemas');
const productDay = require('./lib/productDay');

// The call log's columns on the usage ledger (R2 fixes, docs/r2-fixes/
// CALL_LOG.md; written by lib/claudeCall, null on every row that is not a
// model call and on rows from before them). One list for both drivers' ALTERs
// and for recordUsage, so a column can't be in one and missing in another.
//   call_type        what the call was for (lib/callLog CALL_TYPES)
//   prompt_version   8 hex of the system prompt's static part's sha256, after
//                    the prompt's name when it has one (card-1.0123abcd)
//   effort, thinking the settings sent ('default' thinking = none sent)
//   max_tokens       the output cap sent
//   request_id       Anthropic's id for the request
//   ttft_ms          a stream's first text, from sending the request to the
//                    API (first_token_ms is the student's, see initSchema)
//   first_event_ms   a stream's first event of any kind, same start
//   thinking_tokens  of output_tokens, how many were thinking
//   stop_reason      as the API gave it
//   validation       the server's check of the reply: a short code
//   retry_count      which of our own tries this was (0 = the first)
//   sdk_retries      how many times the SDK sent this call again by itself
//   device_hash      HMAC of the session id; only beside a session id
const CALL_LOG_COLUMNS = Object.freeze([
  ['call_type', 'TEXT'],
  ['prompt_version', 'TEXT'],
  ['effort', 'TEXT'],
  ['thinking', 'TEXT'],
  ['max_tokens', 'INTEGER'],
  ['request_id', 'TEXT'],
  ['ttft_ms', 'INTEGER'],
  ['first_event_ms', 'INTEGER'],
  ['thinking_tokens', 'INTEGER'],
  ['stop_reason', 'TEXT'],
  ['validation', 'TEXT'],
  ['retry_count', 'INTEGER'],
  ['sdk_retries', 'INTEGER'],
  ['device_hash', 'TEXT'],
].map((c) => Object.freeze(c)));

// ─── Database abstraction: PostgreSQL (production) or SQLite (local dev) ───
const DATABASE_URL = process.env.DATABASE_URL;
const USE_PG = !!DATABASE_URL;

// Production never runs on SQLite. Without this guard a production boot that
// lost its DATABASE_URL (variable deleted, reference renamed, service
// re-linked) would come up "healthy" on a throwaway SQLite file inside the
// container: every session, report and ledger row written until the next
// deploy silently vanishes with it, and the spend cap starts from $0. Fail the
// boot instead, so Railway's healthcheck keeps the previous deployment live.
// Railway injects RAILWAY_ENVIRONMENT_NAME, so the guard holds even on a
// service whose NODE_ENV was never set. ALLOW_SQLITE_IN_PROD=1 is the
// deliberate escape hatch.
const DEPLOYED = process.env.NODE_ENV === 'production' || Boolean(process.env.RAILWAY_ENVIRONMENT_NAME);
if (!USE_PG && DEPLOYED && process.env.ALLOW_SQLITE_IN_PROD !== '1') {
  throw new Error(
    `db: ${process.env.NODE_ENV === 'production' ? 'NODE_ENV=production' : 'running on Railway'} but DATABASE_URL is empty. `
    + 'Refusing to fall back to ephemeral SQLite. Set DATABASE_URL (the Railway Postgres reference) on this service.',
  );
}

let pool, sqliteDb;

if (USE_PG) {
  const { Pool } = require('pg');
  pool = new Pool({
    connectionString: DATABASE_URL,
    ssl: DATABASE_URL.includes('localhost') ? false : { rejectUnauthorized: false },
    max: 10,
    idleTimeoutMillis: 30000,
    // Bounded waits (ops safety rails): a wedged Postgres must surface as a
    // fast error, not a request that hangs until the client gives up.
    // statement_timeout is enforced server-side per connection; query_timeout
    // is the client-side backstop; connectionTimeoutMillis caps checkout from
    // the pool when every connection is busy or the host is unreachable.
    statement_timeout: 10000,
    query_timeout: 10000,
    connectionTimeoutMillis: 5000,
  });
  // pg-pool emits 'error' for a failure on an IDLE client (Postgres restart,
  // proxy reset). With no listener that is an uncaught exception that takes
  // the whole process — and every open lesson stream — down. The pool drops
  // the dead client itself; we only need to log it.
  pool.on('error', (err) => {
    logger.error({ err: err.message }, 'pg pool idle client error');
  });
  logger.info({ driver: 'pg' }, 'db driver: PostgreSQL (persistent)');
} else {
  const Database = require('better-sqlite3');
  const path = require('path');
  // SQLITE_PATH lets tests point at an isolated temp database. Unset in
  // production (which uses Postgres anyway) and in local-default dev → behavior
  // is identical (mercurius.db beside this file).
  const sqlitePath = process.env.SQLITE_PATH || path.join(__dirname, 'mercurius.db');
  sqliteDb = new Database(sqlitePath);
  sqliteDb.pragma('journal_mode = WAL');
  logger.info({ driver: 'sqlite', path: sqlitePath }, 'db driver: SQLite (ephemeral)');
}

// ─── Helper: run a query ───
async function query(sql, params = []) {
  if (USE_PG) {
    // Convert ? placeholders to $1, $2, ... for pg
    let idx = 0;
    const pgSql = sql.replace(/\?/g, () => `$${++idx}`);
    const res = await pool.query(pgSql, params);
    return res.rows;
  } else {
    // SQLite — detect SELECT vs mutation
    const trimmed = sql.trim().toUpperCase();
    if (trimmed.startsWith('SELECT') || trimmed.startsWith('PRAGMA') || trimmed.startsWith('WITH')) {
      return sqliteDb.prepare(sql).all(...params);
    } else {
      sqliteDb.prepare(sql).run(...params);
      return [];
    }
  }
}

async function queryOne(sql, params = []) {
  const rows = await query(sql, params);
  return rows[0] || null;
}

// ─── Schema initialization ───
async function initSchema() {
  if (USE_PG) {
    await pool.query(`
      CREATE TABLE IF NOT EXISTS sessions (
        session_id TEXT PRIMARY KEY,
        created_at BIGINT NOT NULL,
        last_active BIGINT NOT NULL,
        message_count INTEGER DEFAULT 0,
        topics TEXT DEFAULT '[]',
        student_name TEXT DEFAULT NULL,
        mode TEXT DEFAULT 'socratic',
        unlocked INTEGER DEFAULT 0,
        test_state TEXT DEFAULT NULL,
        difficulty_level INTEGER DEFAULT 1,
        struggled_topics TEXT DEFAULT '[]',
        streak INTEGER DEFAULT 1,
        last_session_date TEXT DEFAULT NULL,
        total_session_count INTEGER DEFAULT 1,
        display_name TEXT DEFAULT NULL
      );

      CREATE TABLE IF NOT EXISTS messages (
        id SERIAL PRIMARY KEY,
        session_id TEXT NOT NULL REFERENCES sessions(session_id),
        role TEXT NOT NULL CHECK(role IN ('user', 'assistant')),
        content TEXT NOT NULL,
        timestamp BIGINT NOT NULL,
        kind TEXT NOT NULL DEFAULT 'chat'
      );

      -- messages.kind ('chat' | 'lesson'): lets the free-chat history replay
      -- and the quiz/report-card/concept-map helpers read only the turns that
      -- belong to them. Existing rows predate the column and are all free
      -- chat, so the DEFAULT backfills them correctly. The ALTER is the
      -- migration for databases created before the column existed; it must
      -- run BEFORE the (session_id, kind, timestamp) index is created.
      ALTER TABLE messages ADD COLUMN IF NOT EXISTS kind TEXT NOT NULL DEFAULT 'chat';

      CREATE INDEX IF NOT EXISTS idx_messages_session ON messages(session_id, timestamp);
      CREATE INDEX IF NOT EXISTS idx_messages_session_kind ON messages(session_id, kind, timestamp);
      CREATE INDEX IF NOT EXISTS idx_sessions_leaderboard ON sessions(message_count, streak);

      CREATE TABLE IF NOT EXISTS events (
        id INTEGER PRIMARY KEY CHECK(id = 1),
        data TEXT NOT NULL,
        updated_at BIGINT NOT NULL
      );

      -- student_memory (the LLM-extracted profile of each student) is gone:
      -- never created here again, and dropped on EVERY boot. That makes the
      -- drop automatic inside Railway's network (the operator-run
      -- migrations/002 cannot reach the private Postgres from a laptop), and
      -- it re-cleans after a rollback to a pre-removal build, whose own
      -- initSchema would recreate the table. IF EXISTS keeps it idempotent.
      -- A pre-removal replica still draining during the deploy overlap wraps
      -- its memory reads/writes in try/catch, so the drop cannot break it.
      DROP TABLE IF EXISTS student_memory;

      -- v3 image uploads. The DB-backed image store (lib/imageStore.js)
      -- persists bytes here; swapping to object storage (S3/R2) later means
      -- a new imageStore driver, not a schema change. id is an opaque,
      -- unguessable token that doubles as the retrieval capability.
      CREATE TABLE IF NOT EXISTS images (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        content_type TEXT NOT NULL,
        file_name TEXT DEFAULT NULL,
        size_bytes BIGINT NOT NULL,
        data BYTEA NOT NULL,
        created_at BIGINT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_images_session ON images(session_id, created_at);
      CREATE INDEX IF NOT EXISTS idx_images_created ON images(created_at);
      -- Photo re-attach (AUD-10, lib/photoReattach): which user turn of the
      -- client's thread an answered photo belongs to, as hashes of that
      -- turn's text, of the message before it and of the reply it got (never
      -- the text itself). NULL until the photo's turn is answered. The
      -- ALTERs migrate databases created before the columns.
      ALTER TABLE images ADD COLUMN IF NOT EXISTS turn_key TEXT DEFAULT NULL;
      ALTER TABLE images ADD COLUMN IF NOT EXISTS turn_anchor TEXT DEFAULT NULL;
      ALTER TABLE images ADD COLUMN IF NOT EXISTS turn_reply TEXT DEFAULT NULL;

      -- User reports of objectionable AI responses (App Store Guideline 1.2).
      -- user_message = the student's turn that preceded the reported reply,
      -- context = a JSON blob the client attaches (lesson id, model, trace
      -- id…), resolved_at = when an admin cleared it from the review queue
      -- (NULL = still open). The ALTERs migrate databases created before
      -- those three columns existed.
      CREATE TABLE IF NOT EXISTS reports (
        id SERIAL PRIMARY KEY,
        session_id TEXT NOT NULL,
        content TEXT NOT NULL,
        reason TEXT DEFAULT NULL,
        user_message TEXT DEFAULT NULL,
        context TEXT DEFAULT NULL,
        created_at BIGINT NOT NULL,
        resolved_at BIGINT DEFAULT NULL
      );
      ALTER TABLE reports ADD COLUMN IF NOT EXISTS user_message TEXT DEFAULT NULL;
      ALTER TABLE reports ADD COLUMN IF NOT EXISTS context TEXT DEFAULT NULL;
      ALTER TABLE reports ADD COLUMN IF NOT EXISTS resolved_at BIGINT DEFAULT NULL;
      CREATE INDEX IF NOT EXISTS idx_reports_created ON reports(created_at);

      -- Lesson funnel events (start / turn / complete), one row per event.
      -- Feeds the admin stats (lessons started, completed, abandoned) and is
      -- session-keyed, so deleteSession and the retention purge clear it.
      CREATE TABLE IF NOT EXISTS lesson_events (
        id SERIAL PRIMARY KEY,
        ts BIGINT NOT NULL,
        session_id TEXT NOT NULL,
        unit INTEGER,
        lesson INTEGER,
        lesson_id TEXT,
        event TEXT NOT NULL CHECK(event IN ('start', 'turn', 'complete')),
        turn_index INTEGER
      );
      CREATE INDEX IF NOT EXISTS idx_lesson_events_ts ON lesson_events(ts);
      CREATE INDEX IF NOT EXISTS idx_lesson_events_session ON lesson_events(session_id, ts);

      -- Runtime key/value settings (ops safety rails): admin-flipped switches
      -- that must survive a restart, unlike the in-memory lib/killSwitch flag.
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at BIGINT NOT NULL
      );

      -- Per-call usage/cost ledger: one row per Anthropic call (or refusal),
      -- and one per stored photo upload (usage.bytes below). A network's new
      -- session and each stored content report add a $0 row too (kind
      -- 'session' / 'report', session_id NULL: only the network's hashed
      -- address, and ts is the start of the product day, not the moment),
      -- so a restart can count the network's day. A refused turn with no
      -- session id (refused before its session existed) is written the same
      -- way. Those are deleted after two days (purgeNetworkCountsBefore).
      -- Feeds the spend cap, per-session and per-network throttles and the
      -- admin stats view.
      -- session_id is a plain column (no FK) so a row can outlive its session
      -- for accounting — deleteSession still clears it (privacy cascade).
      CREATE TABLE IF NOT EXISTS usage (
        id SERIAL PRIMARY KEY,
        ts BIGINT NOT NULL,
        session_id TEXT,
        ip_hash TEXT,
        route TEXT NOT NULL,
        kind TEXT NOT NULL,
        model TEXT,
        input_tokens INTEGER DEFAULT 0,
        output_tokens INTEGER DEFAULT 0,
        cache_read_tokens INTEGER DEFAULT 0,
        cache_write_tokens INTEGER DEFAULT 0,
        cost_usd DOUBLE PRECISION DEFAULT 0,
        status TEXT NOT NULL,
        error_kind TEXT,
        duration_ms INTEGER,
        trace_id TEXT,
        answered INTEGER DEFAULT NULL,
        bytes BIGINT DEFAULT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_usage_ts ON usage(ts);
      CREATE INDEX IF NOT EXISTS idx_usage_session ON usage(session_id, ts);
      -- usage.answered (AUD-31): 1 when the call uses a daily turn (it gave
      -- the student an answer, or the client stopped it before the API's
      -- message_start, when it has no usage to bill); 0 when it was refused,
      -- failed, or stopped after message_start but before any text, and for
      -- a follow-up call on a turn an earlier call already counted (the
      -- answer guard's rewrite, the quiz asked again; lib/claudeCall). The
      -- per-session hydrate counts only the 1s. NULL = written before the
      -- column existed (counted, as every call was then). The ALTER migrates
      -- older databases.
      ALTER TABLE usage ADD COLUMN IF NOT EXISTS answered INTEGER DEFAULT NULL;
      -- A stored photo upload (POST /api/images) is a usage row too: kind
      -- 'image', $0, its size in usage.bytes (NULL on every model call). It
      -- is what lets a restart count a day's photos for the session and the
      -- network (sessionUsageSince / networkUsageSince).
      ALTER TABLE usage ADD COLUMN IF NOT EXISTS bytes BIGINT DEFAULT NULL;
      -- Retention measurement (2026-12, server-only):
      --   status 'refused' — a chat or lesson turn the server turned away
      --     before any model call (kill switch, spend cap, a daily or
      --     per-minute limit, a network's cap, busy, restarting). $0,
      --     answered = 0, error_kind = the refusal code. Never a turn, never
      --     a dollar, never activity (see getAdminStats).
      --   first_token_ms — on a streamed chat/lesson turn: ms from the
      --     server receiving the turn to the first reply text it wrote to
      --     the socket (for a held-back turn, the guarded reply). NULL when
      --     no text went out, and on every non-streamed call.
      --   held_back — on a streamed chat/lesson turn: 1 when the homework /
      --     writing hold-back was on for it (nothing streams until the whole
      --     reply is checked), else 0. NULL on every other row.
      -- Additive and nullable: a build without them never names them.
      ALTER TABLE usage ADD COLUMN IF NOT EXISTS first_token_ms INTEGER DEFAULT NULL;
      ALTER TABLE usage ADD COLUMN IF NOT EXISTS held_back INTEGER DEFAULT NULL;
      -- The call log (CALL_LOG_COLUMNS above): additive and nullable too.
      ${CALL_LOG_COLUMNS.map(([name, type]) => `ALTER TABLE usage ADD COLUMN IF NOT EXISTS ${name} ${type} DEFAULT NULL;`).join('\n      ')}

      -- One row of aggregates per product day (STREAK_TZ), written by the
      -- scheduler once the day is over and rewritten idempotently (keyed on
      -- the day). Counts only — no session id, hash or text — so history
      -- outlives the 30-day transcript and does not live only in Discord.
      -- Purged with the usage ledger (USAGE_RETENTION_DAYS, 400).
      CREATE TABLE IF NOT EXISTS daily_stats (
        day TEXT PRIMARY KEY,
        day_start BIGINT NOT NULL,
        time_zone TEXT NOT NULL,
        generated_at BIGINT NOT NULL,
        dau INTEGER NOT NULL DEFAULT 0,
        wau INTEGER NOT NULL DEFAULT 0,
        new_students INTEGER NOT NULL DEFAULT 0,
        d1_cohort INTEGER NOT NULL DEFAULT 0,
        d1_retained INTEGER NOT NULL DEFAULT 0,
        d7_cohort INTEGER NOT NULL DEFAULT 0,
        d7_retained INTEGER NOT NULL DEFAULT 0,
        d30_cohort INTEGER NOT NULL DEFAULT 0,
        d30_retained INTEGER NOT NULL DEFAULT 0,
        refusals INTEGER NOT NULL DEFAULT 0,
        refusals_by_code TEXT NOT NULL DEFAULT '{}',
        ttft_n INTEGER NOT NULL DEFAULT 0,
        ttft_p50_ms INTEGER,
        ttft_p90_ms INTEGER,
        ttft_streamed_p50_ms INTEGER,
        ttft_streamed_p90_ms INTEGER,
        ttft_held_p50_ms INTEGER,
        ttft_held_p90_ms INTEGER,
        lessons_started INTEGER NOT NULL DEFAULT 0,
        lessons_completed INTEGER NOT NULL DEFAULT 0,
        cost_usd DOUBLE PRECISION NOT NULL DEFAULT 0
      );
      CREATE INDEX IF NOT EXISTS idx_daily_stats_start ON daily_stats(day_start);

      -- Content-free usage events (docs/r2-fixes/EVENTS.md): how many of each
      -- arrived on a UTC day. No id, hash or text, so no row belongs to a
      -- session and erasing one has nothing to remove here. Purged at
      -- USAGE_EVENTS_RETENTION_DAYS (90).
      CREATE TABLE IF NOT EXISTS usage_event_counts (
        day TEXT NOT NULL,
        event TEXT NOT NULL,
        detail TEXT NOT NULL DEFAULT '',
        n INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (day, event, detail)
      );

      -- Read-path indexes for the admin/ops queries (recent sessions, per-session
      -- report lookups, time-windowed message counts).
      CREATE INDEX IF NOT EXISTS idx_sessions_last_active ON sessions(last_active);
      CREATE INDEX IF NOT EXISTS idx_reports_session ON reports(session_id);
      CREATE INDEX IF NOT EXISTS idx_messages_timestamp ON messages(timestamp);

      -- Server-synced curriculum progress (Phase 3A): one row per session +
      -- item (lesson 'u1_l3' or unit 'unit_1'), status forward-only (see
      -- PROGRESS_STATUS_RANK in lib/schemas.js). curriculum_version is the
      -- client curriculum version the row was last confirmed at. The FK is
      -- deliberate: every writer runs refuseUnseenSession → ensureSession
      -- first, so the only write that can find no session is the chat
      -- handler's fire-and-forget [LESSON_COMPLETE] upsert landing AFTER an
      -- erasure — the FK refuses it (swallowed by its .catch) instead of
      -- resurrecting the erased id as an orphan nothing would ever purge.
      -- deleteSession cascades it and the retention sweep never purges it on
      -- its own (an idle session's whole-session purge does).
      CREATE TABLE IF NOT EXISTS curriculum_progress (
        session_id TEXT NOT NULL REFERENCES sessions(session_id),
        item_id TEXT NOT NULL,
        item_type TEXT NOT NULL CHECK(item_type IN ('lesson', 'unit')),
        status TEXT NOT NULL,
        curriculum_version INTEGER NOT NULL DEFAULT 1,
        updated_at BIGINT NOT NULL,
        PRIMARY KEY (session_id, item_id)
      );
      CREATE INDEX IF NOT EXISTS idx_curriculum_progress_session ON curriculum_progress(session_id);

      -- Practice sets being written, or written in the last 24 h
      -- (lib/practice/jobs.js). items: sealed tokens only. request: what was
      -- asked for, which can hold the student's own problem, so it is cleared
      -- when the job ends. The FK is there for the same reason as
      -- curriculum_progress': nothing can be written for an erased session.
      CREATE TABLE IF NOT EXISTS practice_jobs (
        job_id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL REFERENCES sessions(session_id),
        request_id TEXT NOT NULL,
        status TEXT NOT NULL CHECK(status IN ('running', 'done', 'failed', 'cancelled')),
        requested INTEGER NOT NULL,
        request TEXT,
        items TEXT NOT NULL DEFAULT '[]',
        dropped TEXT NOT NULL DEFAULT '[]',
        error TEXT,
        crisis INTEGER NOT NULL DEFAULT 0,
        turn_used INTEGER NOT NULL DEFAULT 0,
        lease_owner TEXT,
        lease_until BIGINT NOT NULL DEFAULT 0,
        deadline_at BIGINT NOT NULL,
        created_at BIGINT NOT NULL,
        updated_at BIGINT NOT NULL,
        UNIQUE (session_id, request_id)
      );
      CREATE INDEX IF NOT EXISTS idx_practice_jobs_running ON practice_jobs(status, lease_until);
      CREATE INDEX IF NOT EXISTS idx_practice_jobs_created ON practice_jobs(created_at);

      -- Daily Debate (docs/daily-debate/API.md). One attempt per session per
      -- puzzle number: the PRIMARY KEY is what makes a second attempt
      -- impossible. No free text here (side, tiles, score only); kept 400
      -- days (DAILY_DEBATE_RETENTION_DAYS) for stats and streaks. tiles is
      -- one letter a round (G green, Y yellow, X gray). fallback_rounds is a
      -- bitmask of rounds that used the fixed fallback (bit 0 = round 1).
      -- model_calls bounds the model calls one session spends on one puzzle.
      -- client is 'ios' | 'mac' | 'web' (the surface, for the founder's
      -- numbers; never a device id). FK + deleteSession, like
      -- curriculum_progress.
      CREATE TABLE IF NOT EXISTS daily_debate_attempts (
        session_id TEXT NOT NULL REFERENCES sessions(session_id),
        puzzle_number INTEGER NOT NULL,
        topic_id TEXT NOT NULL,
        side TEXT NOT NULL CHECK(side IN ('for', 'against')),
        status TEXT NOT NULL CHECK(status IN ('in_progress', 'complete', 'closed')),
        tiles TEXT NOT NULL DEFAULT '',
        fallback_rounds SMALLINT NOT NULL DEFAULT 0,
        score SMALLINT,
        model_calls SMALLINT NOT NULL DEFAULT 0,
        client TEXT,
        product_day TEXT NOT NULL,
        started_at BIGINT NOT NULL,
        completed_at BIGINT,
        under13_at BIGINT,
        PRIMARY KEY (session_id, puzzle_number)
      );
      -- under13_at: when Merc found the player under 13 mid-debate (founder
      -- decision D9). No text: the rounds are deleted; this marker alone makes
      -- every later round or resend of the attempt answer under13 again.
      ALTER TABLE daily_debate_attempts ADD COLUMN IF NOT EXISTS under13_at BIGINT DEFAULT NULL;
      CREATE INDEX IF NOT EXISTS idx_daily_debate_attempts_puzzle ON daily_debate_attempts(puzzle_number);
      CREATE INDEX IF NOT EXISTS idx_daily_debate_attempts_started ON daily_debate_attempts(started_at);
      -- The debate transcript: the same rules as chat messages (kept
      -- MESSAGE_RETENTION_DAYS, 30; erased by deleteSession). A round row is
      -- written 'pending' when the round is claimed (the in-flight lock that
      -- makes a resend safe) and becomes 'done' with the result, or is
      -- deleted when the claim is released.
      CREATE TABLE IF NOT EXISTS daily_debate_rounds (
        session_id TEXT NOT NULL REFERENCES sessions(session_id),
        puzzle_number INTEGER NOT NULL,
        round SMALLINT NOT NULL CHECK(round BETWEEN 1 AND 5),
        argument TEXT NOT NULL,
        rebuttal TEXT,
        reason TEXT,
        tile TEXT CHECK(tile IN ('green', 'yellow', 'gray')),
        notice TEXT,
        fallback INTEGER NOT NULL DEFAULT 0,
        well_done TEXT,
        try_tomorrow TEXT,
        state TEXT NOT NULL CHECK(state IN ('pending', 'done')),
        claimed_at BIGINT NOT NULL,
        completed_at BIGINT,
        PRIMARY KEY (session_id, puzzle_number, round)
      );
      CREATE INDEX IF NOT EXISTS idx_daily_debate_rounds_claimed ON daily_debate_rounds(claimed_at);
      -- A puzzle when Daily Debate was resting for everyone (kill switch,
      -- spend cap, debate budget): streak-neutral (plan decision 6). No
      -- session id. Kept 400 days.
      CREATE TABLE IF NOT EXISTS daily_debate_outages (
        puzzle_number INTEGER PRIMARY KEY,
        first_seen_at BIGINT NOT NULL,
        reason TEXT NOT NULL
      );
      -- Anonymous daily totals (plan decision 4): how often the card was
      -- viewed, a result shared, a reminder opted into, per product day and
      -- surface ('app' | 'web'). No session id, no address. Kept 400 days.
      CREATE TABLE IF NOT EXISTS daily_debate_tallies (
        day TEXT NOT NULL,
        event TEXT NOT NULL,
        client TEXT NOT NULL,
        count INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (day, event, client)
      );
    `);
  } else {
    sqliteDb.exec(`
      CREATE TABLE IF NOT EXISTS sessions (
        session_id TEXT PRIMARY KEY,
        created_at INTEGER NOT NULL,
        last_active INTEGER NOT NULL,
        message_count INTEGER DEFAULT 0,
        topics TEXT DEFAULT '[]',
        student_name TEXT DEFAULT NULL,
        mode TEXT DEFAULT 'socratic',
        unlocked INTEGER DEFAULT 0,
        test_state TEXT DEFAULT NULL
      );
      CREATE TABLE IF NOT EXISTS messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id TEXT NOT NULL,
        role TEXT NOT NULL CHECK(role IN ('user', 'assistant')),
        content TEXT NOT NULL,
        timestamp INTEGER NOT NULL,
        kind TEXT NOT NULL DEFAULT 'chat',
        FOREIGN KEY (session_id) REFERENCES sessions(session_id)
      );
      CREATE INDEX IF NOT EXISTS idx_messages_session ON messages(session_id, timestamp);
      CREATE TABLE IF NOT EXISTS events (
        id INTEGER PRIMARY KEY CHECK(id = 1),
        data TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      );
      -- student_memory: dropped on every boot (see the pg block above).
      DROP TABLE IF EXISTS student_memory;
      CREATE TABLE IF NOT EXISTS images (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        content_type TEXT NOT NULL,
        file_name TEXT DEFAULT NULL,
        size_bytes INTEGER NOT NULL,
        data BLOB NOT NULL,
        created_at INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_images_session ON images(session_id, created_at);
      CREATE INDEX IF NOT EXISTS idx_images_created ON images(created_at);
      CREATE TABLE IF NOT EXISTS reports (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id TEXT NOT NULL,
        content TEXT NOT NULL,
        reason TEXT DEFAULT NULL,
        user_message TEXT DEFAULT NULL,
        context TEXT DEFAULT NULL,
        created_at INTEGER NOT NULL,
        resolved_at INTEGER DEFAULT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_reports_created ON reports(created_at);
      CREATE TABLE IF NOT EXISTS lesson_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ts INTEGER NOT NULL,
        session_id TEXT NOT NULL,
        unit INTEGER,
        lesson INTEGER,
        lesson_id TEXT,
        event TEXT NOT NULL CHECK(event IN ('start', 'turn', 'complete')),
        turn_index INTEGER
      );
      CREATE INDEX IF NOT EXISTS idx_lesson_events_ts ON lesson_events(ts);
      CREATE INDEX IF NOT EXISTS idx_lesson_events_session ON lesson_events(session_id, ts);
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS usage (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ts INTEGER NOT NULL,
        session_id TEXT,
        ip_hash TEXT,
        route TEXT NOT NULL,
        kind TEXT NOT NULL,
        model TEXT,
        input_tokens INTEGER DEFAULT 0,
        output_tokens INTEGER DEFAULT 0,
        cache_read_tokens INTEGER DEFAULT 0,
        cache_write_tokens INTEGER DEFAULT 0,
        cost_usd REAL DEFAULT 0,
        status TEXT NOT NULL,
        error_kind TEXT,
        duration_ms INTEGER,
        trace_id TEXT,
        answered INTEGER DEFAULT NULL,
        bytes INTEGER DEFAULT NULL,
        first_token_ms INTEGER DEFAULT NULL,
        held_back INTEGER DEFAULT NULL,
        ${CALL_LOG_COLUMNS.map(([name, type]) => `${name} ${type} DEFAULT NULL`).join(',\n        ')}
      );
      CREATE INDEX IF NOT EXISTS idx_usage_ts ON usage(ts);
      CREATE INDEX IF NOT EXISTS idx_usage_session ON usage(session_id, ts);
      CREATE TABLE IF NOT EXISTS daily_stats (
        day TEXT PRIMARY KEY,
        day_start INTEGER NOT NULL,
        time_zone TEXT NOT NULL,
        generated_at INTEGER NOT NULL,
        dau INTEGER NOT NULL DEFAULT 0,
        wau INTEGER NOT NULL DEFAULT 0,
        new_students INTEGER NOT NULL DEFAULT 0,
        d1_cohort INTEGER NOT NULL DEFAULT 0,
        d1_retained INTEGER NOT NULL DEFAULT 0,
        d7_cohort INTEGER NOT NULL DEFAULT 0,
        d7_retained INTEGER NOT NULL DEFAULT 0,
        d30_cohort INTEGER NOT NULL DEFAULT 0,
        d30_retained INTEGER NOT NULL DEFAULT 0,
        refusals INTEGER NOT NULL DEFAULT 0,
        refusals_by_code TEXT NOT NULL DEFAULT '{}',
        ttft_n INTEGER NOT NULL DEFAULT 0,
        ttft_p50_ms INTEGER,
        ttft_p90_ms INTEGER,
        ttft_streamed_p50_ms INTEGER,
        ttft_streamed_p90_ms INTEGER,
        ttft_held_p50_ms INTEGER,
        ttft_held_p90_ms INTEGER,
        lessons_started INTEGER NOT NULL DEFAULT 0,
        lessons_completed INTEGER NOT NULL DEFAULT 0,
        cost_usd REAL NOT NULL DEFAULT 0
      );
      CREATE INDEX IF NOT EXISTS idx_daily_stats_start ON daily_stats(day_start);
      CREATE TABLE IF NOT EXISTS usage_event_counts (
        day TEXT NOT NULL,
        event TEXT NOT NULL,
        detail TEXT NOT NULL DEFAULT '',
        n INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (day, event, detail)
      );
      CREATE INDEX IF NOT EXISTS idx_sessions_last_active ON sessions(last_active);
      CREATE INDEX IF NOT EXISTS idx_reports_session ON reports(session_id);
      CREATE INDEX IF NOT EXISTS idx_messages_timestamp ON messages(timestamp);
      CREATE TABLE IF NOT EXISTS curriculum_progress (
        session_id TEXT NOT NULL,
        item_id TEXT NOT NULL,
        item_type TEXT NOT NULL CHECK(item_type IN ('lesson', 'unit')),
        status TEXT NOT NULL,
        curriculum_version INTEGER NOT NULL DEFAULT 1,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (session_id, item_id),
        FOREIGN KEY (session_id) REFERENCES sessions(session_id)
      );
      CREATE INDEX IF NOT EXISTS idx_curriculum_progress_session ON curriculum_progress(session_id);
      CREATE TABLE IF NOT EXISTS practice_jobs (
        job_id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        request_id TEXT NOT NULL,
        status TEXT NOT NULL CHECK(status IN ('running', 'done', 'failed', 'cancelled')),
        requested INTEGER NOT NULL,
        request TEXT,
        items TEXT NOT NULL DEFAULT '[]',
        dropped TEXT NOT NULL DEFAULT '[]',
        error TEXT,
        crisis INTEGER NOT NULL DEFAULT 0,
        turn_used INTEGER NOT NULL DEFAULT 0,
        lease_owner TEXT,
        lease_until INTEGER NOT NULL DEFAULT 0,
        deadline_at INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        UNIQUE (session_id, request_id),
        FOREIGN KEY (session_id) REFERENCES sessions(session_id)
      );
      CREATE INDEX IF NOT EXISTS idx_practice_jobs_running ON practice_jobs(status, lease_until);
      CREATE INDEX IF NOT EXISTS idx_practice_jobs_created ON practice_jobs(created_at);
      -- Daily Debate tables: see the pg block above.

      CREATE TABLE IF NOT EXISTS daily_debate_attempts (
        session_id TEXT NOT NULL,
        puzzle_number INTEGER NOT NULL,
        topic_id TEXT NOT NULL,
        side TEXT NOT NULL CHECK(side IN ('for', 'against')),
        status TEXT NOT NULL CHECK(status IN ('in_progress', 'complete', 'closed')),
        tiles TEXT NOT NULL DEFAULT '',
        fallback_rounds INTEGER NOT NULL DEFAULT 0,
        score INTEGER,
        model_calls INTEGER NOT NULL DEFAULT 0,
        client TEXT,
        product_day TEXT NOT NULL,
        started_at INTEGER NOT NULL,
        completed_at INTEGER,
        under13_at INTEGER,
        PRIMARY KEY (session_id, puzzle_number),
        FOREIGN KEY (session_id) REFERENCES sessions(session_id)
      );
      CREATE INDEX IF NOT EXISTS idx_daily_debate_attempts_puzzle ON daily_debate_attempts(puzzle_number);
      CREATE INDEX IF NOT EXISTS idx_daily_debate_attempts_started ON daily_debate_attempts(started_at);
      CREATE TABLE IF NOT EXISTS daily_debate_rounds (
        session_id TEXT NOT NULL,
        puzzle_number INTEGER NOT NULL,
        round INTEGER NOT NULL CHECK(round BETWEEN 1 AND 5),
        argument TEXT NOT NULL,
        rebuttal TEXT,
        reason TEXT,
        tile TEXT CHECK(tile IN ('green', 'yellow', 'gray')),
        notice TEXT,
        fallback INTEGER NOT NULL DEFAULT 0,
        well_done TEXT,
        try_tomorrow TEXT,
        state TEXT NOT NULL CHECK(state IN ('pending', 'done')),
        claimed_at INTEGER NOT NULL,
        completed_at INTEGER,
        PRIMARY KEY (session_id, puzzle_number, round),
        FOREIGN KEY (session_id) REFERENCES sessions(session_id)
      );
      CREATE INDEX IF NOT EXISTS idx_daily_debate_rounds_claimed ON daily_debate_rounds(claimed_at);
      CREATE TABLE IF NOT EXISTS daily_debate_outages (
        puzzle_number INTEGER PRIMARY KEY,
        first_seen_at INTEGER NOT NULL,
        reason TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS daily_debate_tallies (
        day TEXT NOT NULL,
        event TEXT NOT NULL,
        client TEXT NOT NULL,
        count INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (day, event, client)
      );
    `);
    // Migrate existing SQLite DB: add new columns if missing
    const cols = sqliteDb.prepare('PRAGMA table_info(sessions)').all().map(c => c.name);
    if (!cols.includes('mode'))       sqliteDb.exec("ALTER TABLE sessions ADD COLUMN mode TEXT DEFAULT 'socratic'");
    if (!cols.includes('unlocked'))   sqliteDb.exec("ALTER TABLE sessions ADD COLUMN unlocked INTEGER DEFAULT 0");
    if (!cols.includes('test_state')) sqliteDb.exec("ALTER TABLE sessions ADD COLUMN test_state TEXT DEFAULT NULL");
    if (!cols.includes('difficulty_level'))   sqliteDb.exec("ALTER TABLE sessions ADD COLUMN difficulty_level INTEGER DEFAULT 1");
    if (!cols.includes('struggled_topics'))   sqliteDb.exec("ALTER TABLE sessions ADD COLUMN struggled_topics TEXT DEFAULT '[]'");
    if (!cols.includes('streak'))             sqliteDb.exec("ALTER TABLE sessions ADD COLUMN streak INTEGER DEFAULT 1");
    if (!cols.includes('last_session_date'))  sqliteDb.exec("ALTER TABLE sessions ADD COLUMN last_session_date TEXT DEFAULT NULL");
    if (!cols.includes('total_session_count'))sqliteDb.exec("ALTER TABLE sessions ADD COLUMN total_session_count INTEGER DEFAULT 1");
    if (!cols.includes('display_name')) sqliteDb.exec("ALTER TABLE sessions ADD COLUMN display_name TEXT DEFAULT NULL");
    sqliteDb.exec("CREATE INDEX IF NOT EXISTS idx_sessions_leaderboard ON sessions(message_count, streak)");
    // messages.kind ('chat' | 'lesson') — see the pg block above. SQLite
    // allows ADD COLUMN ... NOT NULL only with a non-null DEFAULT, which is
    // exactly what backfills every pre-existing row as free chat. The index
    // is created here (not in the exec block) so it never precedes the column.
    const msgCols = sqliteDb.prepare('PRAGMA table_info(messages)').all().map(c => c.name);
    if (!msgCols.includes('kind')) sqliteDb.exec("ALTER TABLE messages ADD COLUMN kind TEXT NOT NULL DEFAULT 'chat'");
    sqliteDb.exec("CREATE INDEX IF NOT EXISTS idx_messages_session_kind ON messages(session_id, kind, timestamp)");
    // reports.user_message / context / resolved_at (trust rails) — see the pg
    // block above. All three are nullable, so pre-existing reports simply read
    // back as open reports with no captured context.
    const reportCols = sqliteDb.prepare('PRAGMA table_info(reports)').all().map(c => c.name);
    if (!reportCols.includes('user_message')) sqliteDb.exec('ALTER TABLE reports ADD COLUMN user_message TEXT DEFAULT NULL');
    if (!reportCols.includes('context'))      sqliteDb.exec('ALTER TABLE reports ADD COLUMN context TEXT DEFAULT NULL');
    if (!reportCols.includes('resolved_at'))  sqliteDb.exec('ALTER TABLE reports ADD COLUMN resolved_at INTEGER DEFAULT NULL');
    // images.turn_key / turn_anchor / turn_reply (photo re-attach) — see the
    // pg block above.
    const imageCols = sqliteDb.prepare('PRAGMA table_info(images)').all().map(c => c.name);
    if (!imageCols.includes('turn_key'))    sqliteDb.exec('ALTER TABLE images ADD COLUMN turn_key TEXT DEFAULT NULL');
    if (!imageCols.includes('turn_anchor')) sqliteDb.exec('ALTER TABLE images ADD COLUMN turn_anchor TEXT DEFAULT NULL');
    if (!imageCols.includes('turn_reply'))  sqliteDb.exec('ALTER TABLE images ADD COLUMN turn_reply TEXT DEFAULT NULL');
    // usage.answered (AUD-31) — see the pg block above.
    const usageCols = sqliteDb.prepare('PRAGMA table_info(usage)').all().map(c => c.name);
    if (!usageCols.includes('answered')) sqliteDb.exec('ALTER TABLE usage ADD COLUMN answered INTEGER DEFAULT NULL');
    // usage.bytes (a stored photo's size) — see the pg block above.
    if (!usageCols.includes('bytes')) sqliteDb.exec('ALTER TABLE usage ADD COLUMN bytes INTEGER DEFAULT NULL');
    // usage.first_token_ms / held_back (retention measurement) — see the pg
    // block above.
    if (!usageCols.includes('first_token_ms')) sqliteDb.exec('ALTER TABLE usage ADD COLUMN first_token_ms INTEGER DEFAULT NULL');
    if (!usageCols.includes('held_back')) sqliteDb.exec('ALTER TABLE usage ADD COLUMN held_back INTEGER DEFAULT NULL');
    // The call log's columns — see CALL_LOG_COLUMNS.
    for (const [name, type] of CALL_LOG_COLUMNS) {
      if (!usageCols.includes(name)) sqliteDb.exec(`ALTER TABLE usage ADD COLUMN ${name} ${type} DEFAULT NULL`);
    }
    // daily_debate_attempts.under13_at (D9) — see the pg block above.
    const ddAttemptCols = sqliteDb.prepare('PRAGMA table_info(daily_debate_attempts)').all().map(c => c.name);
    if (!ddAttemptCols.includes('under13_at')) sqliteDb.exec('ALTER TABLE daily_debate_attempts ADD COLUMN under13_at INTEGER DEFAULT NULL');
  }

  // Privacy: the name columns are dead (no reader or writer remains in the
  // server), so any value still sitting in them is retained personal data
  // with no purpose. Scrub on every boot until the columns are dropped. A
  // scrub failure is logged loudly but never blocks boot — an unavailable
  // app protects nobody.
  try {
    const scrubbed = await scrubLegacyNames();
    if (scrubbed > 0) logger.info({ scrubbed }, 'scrubLegacyNames: cleared legacy name columns');
  } catch (e) {
    logger.error({ err: e }, 'scrubLegacyNames failed');
  }
}

// ─── Legacy name scrub (privacy) ───
// NULLs sessions.display_name / sessions.student_name wherever either is set.
// Returns the number of rows touched (0 when already clean). Idempotent; runs
// at the end of initSchema and is exported for the tests and ops scripts.
async function scrubLegacyNames() {
  const sql = 'UPDATE sessions SET display_name = NULL, student_name = NULL WHERE display_name IS NOT NULL OR student_name IS NOT NULL';
  if (USE_PG) {
    const r = await pool.query(sql);
    return r.rowCount || 0;
  }
  return sqliteDb.prepare(sql).run().changes;
}

// ─── Raw access (scripts/migrate.mjs only) ───
// Two thin escape hatches so the migration runner can share this file's
// driver selection (DATABASE_URL → pg, else better-sqlite3 at SQLITE_PATH)
// instead of duplicating it. Application code must use the typed API below.
//
//   runRaw(sql)          → execute a possibly multi-statement SQL string with
//                          NO parameters, atomically: Postgres runs a
//                          multi-statement simple query in one implicit
//                          transaction; SQLite wraps exec() in an explicit one.
//                          The string must therefore not contain its own
//                          BEGIN/COMMIT. Resolves to undefined.
//   queryRaw(sql, params) → one statement with `?` placeholders; resolves to
//                          the result rows ([] for mutations on SQLite).
async function runRaw(sql) {
  if (USE_PG) {
    await pool.query(sql);
    return;
  }
  sqliteDb.transaction(() => { sqliteDb.exec(sql); })();
}

async function queryRaw(sql, params = []) {
  return await query(sql, params);
}

// Coerce a driver value (pg returns COUNT/SUM(bigint) as strings) to a number.
function num(v) {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
}

// Like num() but keeps NULL as null (nullable integer columns such as
// lesson_events.unit or reports.resolved_at).
function numOrNull(v) {
  return v == null ? null : num(v);
}

// A practice_jobs row with its BIGINT columns as numbers (pg gives strings).
function practiceJobRow(row) {
  if (!row) return null;
  return { ...row, lease_until: num(row.lease_until), deadline_at: num(row.deadline_at), created_at: num(row.created_at), updated_at: num(row.updated_at) };
}

// Run one mutation and return how many rows it touched (pg rowCount / SQLite
// changes). query() deliberately returns [] for mutations, so the callers
// that need the count (resolveReport, the purge helpers) come through here.
async function execCount(sql, params = []) {
  if (USE_PG) {
    let idx = 0;
    const res = await pool.query(sql.replace(/\?/g, () => `$${++idx}`), params);
    return res.rowCount || 0;
  }
  return sqliteDb.prepare(sql).run(...params).changes;
}

// Run one INSERT and return the new row's integer id (SERIAL on pg,
// AUTOINCREMENT rowid on SQLite). `sql` must not already carry RETURNING.
async function insertReturningId(sql, params = []) {
  if (USE_PG) {
    let idx = 0;
    const res = await pool.query(sql.replace(/\?/g, () => `$${++idx}`) + ' RETURNING id', params);
    return res.rows[0] ? num(res.rows[0].id) : null;
  }
  const info = sqliteDb.prepare(sql).run(...params);
  return info.lastInsertRowid != null ? Number(info.lastInsertRowid) : null;
}

// Delete every row of `table` matching `whereSql` in batches of PURGE_BATCH
// (so a first-ever purge of a year of messages never holds one giant
// transaction / lock), returning the total deleted. A failure mid-way is
// logged and RETHROWN with `err.deletedSoFar` set, so the scheduler records
// it (lastError + the Discord summary) instead of reporting a clean sweep.
// `idCol IN (SELECT idCol … LIMIT n)` is the one batching idiom both drivers
// accept (SQLite has no DELETE … LIMIT without a compile flag).
const PURGE_BATCH = 1000;
async function purgeBatched(label, table, idCol, whereSql, params) {
  let total = 0;
  try {
    for (;;) {
      const n = await execCount(
        `DELETE FROM ${table} WHERE ${idCol} IN (SELECT ${idCol} FROM ${table} WHERE ${whereSql} LIMIT ${PURGE_BATCH})`,
        params,
      );
      total += n;
      if (n < PURGE_BATCH) break;
    }
  } catch (e) {
    logger.error({ err: e, table, deletedSoFar: total }, `${label} failed`);
    if (e && typeof e === 'object') e.deletedSoFar = total;
    throw e;
  }
  return total;
}

// ─── Curriculum progress helpers ───
// Lesson ids are 'uN_lM', unit ids 'unit_N' (ios/…/Curriculum.swift).
// Deep-dive (u1_l3, unit_1) and Basics (b1_l3, basics_1) ids; lib/schemas is the gate.
const PROGRESS_ID_RE = /^(?:[ub]\d+_l\d+|(?:unit|basics)_\d+)$/;
// `CASE <col> WHEN 'completed' THEN 1 WHEN 'mastered' THEN 2 ELSE 0 END` —
// the forward-only comparison, generated from PROGRESS_STATUS_RANK (a fixed
// code-level map, never request input) so SQL and validator agree.
function rankSql(col) {
  const arms = Object.entries(PROGRESS_STATUS_RANK).map(([s, r]) => `WHEN '${s}' THEN ${Number(r)}`).join(' ');
  return `CASE ${col} ${arms} ELSE 0 END`;
}

// ─── Daily Debate row mappers (pg returns BIGINT as strings) ───
function ddAttemptRow(r) {
  return {
    sessionId: r.session_id,
    puzzleNumber: num(r.puzzle_number),
    topicId: r.topic_id,
    side: r.side,
    status: r.status,
    tiles: r.tiles || '',
    fallbackRounds: num(r.fallback_rounds),
    score: numOrNull(r.score),
    modelCalls: num(r.model_calls),
    client: r.client || null,
    productDay: r.product_day,
    startedAt: num(r.started_at),
    completedAt: numOrNull(r.completed_at),
    under13At: numOrNull(r.under13_at),
  };
}
function ddRoundRow(r) {
  return {
    round: num(r.round),
    argument: r.argument,
    rebuttal: r.rebuttal,
    reason: r.reason,
    tile: r.tile,
    notice: r.notice || null,
    fallback: num(r.fallback) === 1,
    wellDone: r.well_done || null,
    tryTomorrow: r.try_tomorrow || null,
    state: r.state,
    claimedAt: num(r.claimed_at),
    completedAt: numOrNull(r.completed_at),
  };
}

// ─── Streak day boundary ───
// The product is US-first, so the streak "day" is anchored to a fixed product
// timezone (default America/New_York, override with STREAK_TZ) instead of the
// server's UTC date — with UTC the day flips at 5-8pm local (prime
// after-school time), letting a streak tick twice in one evening while the
// next-morning session earns nothing. The day comes from lib/productDay
// (YYYY-MM-DD, the same string shape last_session_date has always stored),
// which the daily quotas and the spend cap share, so a streak day and a
// student's daily allowance turn over at the same midnight.
function streakDay(now = new Date()) {
  return productDay.dayKey(now.getTime());
}

// The cost of an erased session's usage rows → [[start of product day, usd], …].
const ERASED_COLUMNS = '(ts, route, kind, cost_usd, status, answered)';
function erasedCosts(rows) {
  const days = new Map();
  for (const r of rows || []) {
    const usd = num(r.cost_usd);
    if (!(usd > 0)) continue;
    const day = productDay.startOfDayMs(num(r.ts));
    days.set(day, (days.get(day) || 0) + usd);
  }
  return [...days];
}

// ─── Recently erased ids ───
// A model call still in flight when its session is erased settles its usage
// row and lesson event afterwards, and neither table has a foreign key to
// refuse the write: for a while after an erasure those rows drop the id.
// The images and reports tables have no foreign key either, so a photo or a
// report still being written when its session is erased (a multi-megabyte
// write takes a while) would outlive the erasure under the erased id:
// erasedSince() catches those.
//
// One note per id covers every erasure of it: how many are running, when
// the last one started, and when the last one that succeeded committed.
// "Delete my data" is safe to retry and a retry can overlap the first try,
// so one erasure's outcome must never undo another's: a retry that fails
// leaves the earlier success on record, and an erasure that commits while
// another of the same id still runs leaves it running.
const ERASED_TTL_MS = 10 * 60_000;
const recentlyErased = new Map(); // session id → { running, startedAt, doneAt (last success, or null) }
function noteFresh(e, now) {
  return e.running > 0 ? now - e.startedAt < ERASED_TTL_MS : e.doneAt != null && now - e.doneAt < ERASED_TTL_MS;
}
function noteErased(sessionId) {
  const now = Date.now();
  for (const [id, e] of recentlyErased) if (!noteFresh(e, now)) recentlyErased.delete(id);
  const e = recentlyErased.get(sessionId) || { running: 0, startedAt: now, doneAt: null };
  e.running += 1;
  e.startedAt = now;
  recentlyErased.set(sessionId, e);
}
function noteErasureEnded(sessionId, committed) {
  const e = recentlyErased.get(sessionId);
  if (!e) return;
  e.running = Math.max(0, e.running - 1);
  if (committed) e.doneAt = Date.now();
  // An erasure that failed erased nothing: with no other running and none
  // done, nothing about the id is erased.
  else if (e.running === 0 && e.doneAt == null) recentlyErased.delete(sessionId);
}
function wasErased(sessionId) {
  const e = sessionId == null ? undefined : recentlyErased.get(String(sessionId));
  return e !== undefined && noteFresh(e, Date.now());
}
// True when an erasure of the session was still running at `sinceMs` or
// finished after it: a write whose request began at `sinceMs` may have seen
// the session before its rows went, so it must not be kept. A request that
// began after the erasure finished found no session and started a new one
// under the id (the phone keeps its id after an emailed erasure), so its
// writes are kept as usual.
function erasedSince(sessionId, sinceMs) {
  if (!wasErased(sessionId)) return false;
  const e = recentlyErased.get(String(sessionId));
  return e.running > 0 || !(e.doneAt < Number(sinceMs));
}

// ─── Retention measurement (admin stats + daily snapshot) ───
// Everything here is bucketed by PRODUCT day (lib/productDay, STREAK_TZ),
// the day the streaks, quotas and budget already use. The day edges are
// computed in JS and handed to SQL as a VALUES list, so both drivers bucket
// identically with no driver-specific date functions.
//
// ACTIVITY (DAU, WAU, cohorts, returns) is any of:
//   - a usage row with a session id that is not a refusal: a model call of
//     any kind (chat, lesson, helper; answered, failed or stopped — the
//     student was there and asked);
//   - a lesson_events row (start / turn / complete).
// A refused turn (usage.status 'refused') is NOT activity: a student turned
// away by the spend cap, the kill switch or a limit was not served, so they
// neither count as active that day nor enter a cohort. Nor is a stored photo
// upload (kind 'image'): /api/images is not behind the kill switch, the
// spend cap or the turn limits, so a student who attaches a photo and is
// then refused every turn was not served either. Streaks agree: the chat
// handler advances the streak only once the model call is admitted (after
// claudeCall's atomic quota re-check), never on a refused turn. The user's
// message is still saved to `messages` before that re-check (a transcript,
// like a turn whose model call failed), which is one reason the `messages`
// table is no longer read for activity (it is also purged at 30 days and
// only ever held chat and lesson turns); perDay.userMessages counts it.
//
// INSTALL COHORT: a session belongs to the cohort of the product day of its
// FIRST activity (as far back as the ledger goes: usage and lesson_events
// are kept 400 days). Not sessions.created_at: a session row is created on
// first contact, before the gate, so a student refused on their first
// message used to enter the cohort with nothing to return to. Now they enter
// it on the day they are first served, and their refusals are counted
// separately (refusals.beforeFirstActivity).
//
// dN RETAINED: the session has activity on cohort day + N (exactly that
// product day, as before; not "on or after").
// Ledger kinds that are never activity: network rows ('session', 'report',
// 'debate_web_start'), stored photo uploads ('image') and what erased sessions
// cost ('erased'). A Daily Debate round ('debate' / 'debate_web') IS activity
// (plan decision 16). One list, used by every activity test
// (DAU, cohorts, refusals before first activity).
const NON_ACTIVITY_KINDS = "('session', 'report', 'image', 'erased', 'debate_web_start')";
const ACTIVITY_USAGE_WHERE = `session_id IS NOT NULL AND status <> 'refused' AND kind NOT IN ${NON_ACTIVITY_KINDS}`;
const RETENTION_DAYS_N = [1, 7, 30];
const COHORT_LOOKBACK_DAYS = 30;

// `days` = [{ start, end }] (contiguous, oldest first) → a VALUES CTE
// `days(idx, s, e)`. Every value is an integer computed here (never request
// input), so it is inlined.
//
// Bucketing a row into its day is an EQUALITY join, not a range join (a
// range join compares every row with every day: ~26 s for a 366-day window
// on 240k rows). A product day's midnight sits within an hour of the
// uniform 24 h grid from the first day's start (only DST moves it), so
// g = (ts - first start) / 86400000 is the right day or a neighbour, and
// dayIdxSql picks the right one by comparing with g's own edges. One
// sentinel row past the end covers a g that lands there.
function daysCte(days) {
  const last = days[days.length - 1];
  const rows = days.map((d, i) => `(${i}, ${Math.round(Number(d.start))}, ${Math.round(Number(d.end))})`);
  rows.push(`(${days.length}, ${Math.round(Number(last.end))}, ${Math.round(Number(last.end)) + 86400000})`);
  return `days(idx, s, e) AS (VALUES ${rows.join(', ')})`;
}
// The join and the day index for a timestamp column `ts` (rows must also be
// filtered to [days[0].start, last end)).
function dayJoinSql(days, ts) {
  return `JOIN days d ON d.idx = (${ts} - ${Math.round(Number(days[0].start))}) / 86400000`;
}
function dayIdxSql(ts) {
  return `CASE WHEN ${ts} < d.s THEN d.idx - 1 WHEN ${ts} >= d.e THEN d.idx + 1 ELSE d.idx END`;
}

// Activity per product day over `days` (contiguous, oldest first).
//   → { dau: Map idx → n, cohorts: Map idx → { cohort, r1, r7, r30 },
//       distinct(fromIdx, toIdx) → Promise<n> }
async function activityByDay(days) {
  const lo = days[0].start;
  const hi = days[days.length - 1].end;
  const base = `WITH ${daysCte(days)},
    act AS (
      SELECT session_id, ts FROM usage WHERE ${ACTIVITY_USAGE_WHERE} AND ts >= ? AND ts < ?
      UNION ALL
      SELECT session_id, ts FROM lesson_events WHERE ts >= ? AND ts < ?
    ),
    sd AS (SELECT DISTINCT a.session_id AS session_id, ${dayIdxSql('a.ts')} AS idx FROM act a ${dayJoinSql(days, 'a.ts')})`;
  const params = [lo, hi, lo, hi];

  const dauRows = await query(`${base} SELECT idx, COUNT(*) AS n FROM sd GROUP BY idx`, params);
  const dau = new Map(dauRows.map((r) => [num(r.idx), num(r.n)]));

  // Each cohort member (first activity in range, none before it) joined to
  // its own active days at +1 / +7 / +30: an equi-join on the session, so it
  // stays linear (sd holds one row per session and day, so each return day
  // matches at most once).
  const returned = (n) => `SUM(CASE WHEN r.idx = c.cidx + ${n} THEN 1 ELSE 0 END) AS r${n}`;
  const cohortRows = await query(
    `${base},
    firsts AS (SELECT session_id, MIN(idx) AS cidx FROM sd GROUP BY session_id),
    cohort AS (
      SELECT f.session_id, f.cidx FROM firsts f
       WHERE NOT EXISTS (SELECT 1 FROM usage u WHERE u.session_id = f.session_id AND u.ts < ? AND u.status <> 'refused' AND u.kind NOT IN ${NON_ACTIVITY_KINDS})
         AND NOT EXISTS (SELECT 1 FROM lesson_events e WHERE e.session_id = f.session_id AND e.ts < ?)
    )
    SELECT c.cidx AS cidx, COUNT(DISTINCT c.session_id) AS cohort, ${RETENTION_DAYS_N.map(returned).join(', ')}
      FROM cohort c
      LEFT JOIN sd r ON r.session_id = c.session_id AND r.idx IN (${RETENTION_DAYS_N.map((n) => `c.cidx + ${n}`).join(', ')})
     GROUP BY c.cidx`,
    [...params, lo, lo],
  );
  const cohorts = new Map(cohortRows.map((r) => [num(r.cidx), {
    cohort: num(r.cohort),
    ...Object.fromEntries(RETENTION_DAYS_N.map((n) => [`r${n}`, num(r[`r${n}`])])),
  }]));

  async function distinct(fromIdx, toIdx) {
    const r = await queryOne(`${base} SELECT COUNT(DISTINCT session_id) AS n FROM sd WHERE idx >= ? AND idx <= ?`, [...params, fromIdx, toIdx]);
    return r ? num(r.n) : 0;
  }
  return { dau, cohorts, distinct };
}

// Nearest-rank percentiles of usage.first_token_ms in [startMs, endMs),
// optionally for one held_back value. → { n, p50, p90 } (ms; null when n = 0).
async function ttftPercentiles(startMs, endMs, heldBack = null) {
  const where = `first_token_ms IS NOT NULL AND ts >= ? AND ts < ?${heldBack === null ? '' : ' AND held_back = ?'}`;
  const params = heldBack === null ? [startMs, endMs] : [startMs, endMs, heldBack ? 1 : 0];
  const c = await queryOne(`SELECT COUNT(*) AS n FROM usage WHERE ${where}`, params);
  const n = c ? num(c.n) : 0;
  const at = async (p) => {
    if (n === 0) return null;
    const offset = Math.max(0, Math.ceil(p * n) - 1);
    const r = await queryOne(`SELECT first_token_ms AS v FROM usage WHERE ${where} ORDER BY first_token_ms ASC LIMIT 1 OFFSET ?`, [...params, offset]);
    return r ? num(r.v) : null;
  };
  return { n, p50: await at(0.5), p90: await at(0.9) };
}

// TTFT for a window: every streamed turn, then split by the hold-back.
async function ttftStats(startMs, endMs) {
  return {
    all: await ttftPercentiles(startMs, endMs),
    streamed: await ttftPercentiles(startMs, endMs, false),
    heldBack: await ttftPercentiles(startMs, endMs, true),
  };
}

// Refused turns in [startMs, endMs): by code, desc; and how many came
// before the student's first served turn (an unseen session, refused before
// its row existed, has no session id and always counts).
async function refusalStats(startMs, endMs) {
  const byCode = await query(
    "SELECT error_kind, COUNT(*) AS count FROM usage WHERE status = 'refused' AND ts >= ? AND ts < ? GROUP BY error_kind ORDER BY count DESC, error_kind",
    [startMs, endMs],
  );
  const first = await queryOne(
    `SELECT COUNT(*) AS n FROM usage r
      WHERE r.status = 'refused' AND r.ts >= ? AND r.ts < ?
        AND (r.session_id IS NULL OR (
              NOT EXISTS (SELECT 1 FROM usage u WHERE u.session_id = r.session_id AND u.ts < r.ts AND u.status <> 'refused' AND u.kind NOT IN ${NON_ACTIVITY_KINDS})
          AND NOT EXISTS (SELECT 1 FROM lesson_events e WHERE e.session_id = r.session_id AND e.ts < r.ts)))`,
    [startMs, endMs],
  );
  const list = byCode.map((r) => ({ code: r.error_kind ?? 'unknown', count: num(r.count) }));
  return {
    total: list.reduce((a, b) => a + b.count, 0),
    byCode: list,
    beforeFirstActivity: first ? num(first.n) : 0,
  };
}

// The daily snapshot for the product day holding `dayMs`: the same
// definitions as getAdminStats, for that one day. Cohorts are anchored on
// the RETURN day: d1 = students first active the day before and back on
// this day, d7 = first active 7 days before, d30 = 30 days before. WAU is
// the 7 product days ending with this one.
async function computeDailySnapshot(dayMs) {
  const days = productDay.daysEndingAt(dayMs, COHORT_LOOKBACK_DAYS + 1);
  const last = days.length - 1;
  const target = days[last];
  const act = await activityByDay(days);
  const cohort = (idx) => act.cohorts.get(idx) || { cohort: 0, r1: 0, r7: 0, r30: 0 };
  const refusals = await refusalStats(target.start, target.end);
  const ttft = await ttftStats(target.start, target.end);
  const lessons = await queryOne(
    `SELECT COALESCE(SUM(CASE WHEN event = 'start' THEN 1 ELSE 0 END), 0) AS started,
            COALESCE(SUM(CASE WHEN event = 'complete' THEN 1 ELSE 0 END), 0) AS completed
       FROM lesson_events WHERE ts >= ? AND ts < ?`,
    [target.start, target.end],
  );
  const cost = await queryOne('SELECT COALESCE(SUM(cost_usd), 0) AS usd FROM usage WHERE ts >= ? AND ts < ?', [target.start, target.end]);
  return {
    day: target.key,
    dayStart: target.start,
    timeZone: productDay.timeZone(),
    dau: act.dau.get(last) || 0,
    wau: await act.distinct(last - 6, last),
    newStudents: cohort(last).cohort,
    d1: { cohort: cohort(last - 1).cohort, retained: cohort(last - 1).r1 },
    d7: { cohort: cohort(last - 7).cohort, retained: cohort(last - 7).r7 },
    d30: { cohort: cohort(last - 30).cohort, retained: cohort(last - 30).r30 },
    refusals: refusals.total,
    refusalsByCode: Object.fromEntries(refusals.byCode.map((r) => [r.code, r.count])),
    ttft,
    lessonsStarted: lessons ? num(lessons.started) : 0,
    lessonsCompleted: lessons ? num(lessons.completed) : 0,
    costUsd: cost ? num(cost.usd) : 0,
  };
}

function snapshotFromRow(r) {
  let byCode = {};
  try { byCode = JSON.parse(r.refusals_by_code || '{}'); } catch { byCode = {}; }
  const rate = (c, k) => (num(c) > 0 ? num(k) / num(c) : null);
  return {
    day: r.day,
    dayStart: num(r.day_start),
    timeZone: r.time_zone,
    generatedAt: num(r.generated_at),
    dau: num(r.dau),
    wau: num(r.wau),
    newStudents: num(r.new_students),
    retention: {
      d1: { cohortSize: num(r.d1_cohort), retained: num(r.d1_retained), rate: rate(r.d1_cohort, r.d1_retained) },
      d7: { cohortSize: num(r.d7_cohort), retained: num(r.d7_retained), rate: rate(r.d7_cohort, r.d7_retained) },
      d30: { cohortSize: num(r.d30_cohort), retained: num(r.d30_retained), rate: rate(r.d30_cohort, r.d30_retained) },
    },
    refusals: num(r.refusals),
    refusalsByCode: byCode,
    ttft: {
      n: num(r.ttft_n),
      p50: numOrNull(r.ttft_p50_ms),
      p90: numOrNull(r.ttft_p90_ms),
      streamed: { p50: numOrNull(r.ttft_streamed_p50_ms), p90: numOrNull(r.ttft_streamed_p90_ms) },
      heldBack: { p50: numOrNull(r.ttft_held_p50_ms), p90: numOrNull(r.ttft_held_p90_ms) },
    },
    lessonsStarted: num(r.lessons_started),
    lessonsCompleted: num(r.lessons_completed),
    costUsd: num(r.cost_usd),
  };
}

// ─── Exported async API (same interface as before, but now async) ───
module.exports = {
  // 'pg' | 'sqlite' — reported by the boot alert.
  driver: USE_PG ? 'pg' : 'sqlite',
  // What /api/health says about it: nothing in production.
  healthStore: DEPLOYED ? null : USE_PG ? 'postgres' : 'sqlite',
  initSchema,
  scrubLegacyNames,
  runRaw,
  queryRaw,

  async getOrCreateSession(sessionId) {
    const now = Date.now();
    const existing = await queryOne('SELECT * FROM sessions WHERE session_id = ?', [sessionId]);
    if (existing) {
      await query('UPDATE sessions SET last_active = ? WHERE session_id = ?', [now, sessionId]);
      return existing;
    }
    // ON CONFLICT DO NOTHING (both drivers support it) makes the
    // SELECT-then-INSERT race-safe: two near-simultaneous first-contact
    // requests with the same brand-new sessionId both reach the INSERT, and
    // without it the loser throws duplicate-key — an unhandled rejection.
    await query('INSERT INTO sessions (session_id, created_at, last_active) VALUES (?, ?, ?) ON CONFLICT (session_id) DO NOTHING', [sessionId, now, now]);
    return await queryOne('SELECT * FROM sessions WHERE session_id = ?', [sessionId]);
  },

  async sessionExists(sessionId) {
    return Boolean(await queryOne('SELECT 1 AS one FROM sessions WHERE session_id = ?', [sessionId]));
  },

  // getOrCreateSession + "did this call create it": the per-IP new-session
  // quota keys off `created`, which the timestamp-equality heuristic it
  // replaces got wrong whenever a first turn errored before any write.
  async ensureSession(sessionId) {
    // `created` comes from the INSERT itself, so two concurrent first
    // contacts for one id count as one new session, not two.
    const now = Date.now();
    const inserted = await execCount(
      'INSERT INTO sessions (session_id, created_at, last_active) VALUES (?, ?, ?) ON CONFLICT (session_id) DO NOTHING',
      [sessionId, now, now],
    );
    if (!inserted) await query('UPDATE sessions SET last_active = ? WHERE session_id = ?', [now, sessionId]);
    const row = await queryOne('SELECT * FROM sessions WHERE session_id = ?', [sessionId]);
    return { row, created: inserted > 0 };
  },

  // ─── Messages ───
  // Every persisted turn carries a `kind` so readers can pick the slice of
  // history that belongs to them instead of replaying a session's lifetime:
  //   'chat'   — free-chat turns (the default; every row that predates the
  //              column is free chat and was backfilled as such).
  //   'lesson' — curriculum turns, which the quiz / report-card / concept-map
  //              helpers must NOT ingest.
  // Contract:
  //   saveMessage(sessionId, role, content, kind = 'chat')
  //       → `kind` is coerced to 'chat' | 'lesson'; anything else (undefined,
  //         a typo, an old 3-arg caller) is stored as 'chat', never rejected.
  //   getMessages(sessionId, limit = 50, { kind } = {})
  //       → the most RECENT `limit` rows, in chronological order, as
  //         [{ role, content }] — exactly the shape the Anthropic messages
  //         array takes, so no extra columns are ever returned. With `kind`
  //         set, only rows of that kind are considered (the window is applied
  //         AFTER the filter, so 50 lesson turns never crowd out chat turns).
  //   saveMessage(…, { at })  → `at` (ms) is the row's timestamp when given:
  //         an answer-first reply is done (answer_done) before its card
  //         finishes streaming, and a question sent meanwhile must read after
  //         it (getMessages orders by timestamp).
  async saveMessage(sessionId, role, content, kind = 'chat', { at } = {}) {
    const now = Date.now();
    const k = kind === 'lesson' ? 'lesson' : 'chat';
    const ts = Number.isFinite(at) && at > 0 && at <= now ? at : now;
    await query('INSERT INTO messages (session_id, role, content, timestamp, kind) VALUES (?, ?, ?, ?, ?)', [sessionId, role, content, ts, k]);
    await query('UPDATE sessions SET message_count = message_count + 1, last_active = ? WHERE session_id = ?', [now, sessionId]);
    return ts;
  },

  // Takes back the message saveMessage just wrote (`ts` is what it returned):
  // the model said its writer is under 13.
  async removeMessage(sessionId, role, ts) {
    await query('DELETE FROM messages WHERE session_id = ? AND role = ? AND timestamp = ?', [sessionId, role, ts]);
    await query('UPDATE sessions SET message_count = CASE WHEN message_count > 0 THEN message_count - 1 ELSE 0 END WHERE session_id = ?', [sessionId]);
  },

  // ─── Images (v3 image upload) ───
  // Persist an uploaded image's bytes + metadata. `data` is a Node Buffer
  // (stored as BYTEA on Postgres, BLOB on SQLite). `id` is an opaque random
  // token generated by the caller; it doubles as the retrieval capability.
  // `createdAt` must be when the upload's request began (before it looked
  // the session up). Resolves true when stored, false when the session was
  // erased while the upload was under way: the photo is then not kept (or
  // removed again if the erasure landed during the write), because the
  // images table has no foreign key to refuse it.
  async saveImage({ id, sessionId, contentType, fileName, sizeBytes, data, createdAt }) {
    if (erasedSince(sessionId, createdAt)) return false;
    await query(
      'INSERT INTO images (id, session_id, content_type, file_name, size_bytes, data, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [id, sessionId, contentType, fileName ?? null, sizeBytes, data, createdAt],
    );
    if (erasedSince(sessionId, createdAt)) {
      await query('DELETE FROM images WHERE id = ?', [id]);
      return false;
    }
    return true;
  },

  // Fetch an image row by id. Returns null if absent. `data` comes back as a
  // Buffer on both drivers.
  async getImage(id) {
    return await queryOne(
      'SELECT id, session_id, content_type, file_name, size_bytes, data, created_at FROM images WHERE id = ?',
      [id],
    );
  },

  // Delete one photo of this session (its reply is finished). True when a row
  // went; false for an unknown id or another session's.
  async deleteImage(id, sessionId) {
    return (await execCount('DELETE FROM images WHERE id = ? AND session_id = ?', [id, sessionId])) > 0;
  },

  // Photo re-attach (AUD-10, lib/photoReattach). Contract:
  //   linkImageTurn(id, sessionId, { turnKey, anchorKey, replyKey })
  //       → true when the row exists AND belongs to sessionId (the keys are
  //         then stored, replacing earlier ones); false otherwise, or when
  //         turnKey / anchorKey is not a string. replyKey is optional (NULL).
  //         An UPDATE only: a link landing after an erasure finds no row and
  //         writes nothing.
  //   linkedImages(sessionId, { sinceMs, limit = 20 })
  //       → that session's linked images created at or after sinceMs, newest
  //         first (created_at DESC, id DESC), metadata only — never the bytes:
  //         [{ id, turnKey, anchorKey, replyKey, sizeBytes, createdAt }] with
  //         numbers as numbers on both drivers and replyKey null when unset.
  //         `limit` is clamped to 1..50.
  async linkImageTurn(id, sessionId, { turnKey, anchorKey, replyKey = null } = {}) {
    if (typeof turnKey !== 'string' || typeof anchorKey !== 'string') return false;
    const n = await execCount(
      'UPDATE images SET turn_key = ?, turn_anchor = ?, turn_reply = ? WHERE id = ? AND session_id = ?',
      [turnKey, anchorKey, typeof replyKey === 'string' ? replyKey : null, id, sessionId],
    );
    return n > 0;
  },

  async linkedImages(sessionId, { sinceMs = 0, limit = 20 } = {}) {
    const lim = Math.min(50, Math.max(1, Math.round(Number(limit)) || 20));
    const rows = await query(
      'SELECT id, turn_key, turn_anchor, turn_reply, size_bytes, created_at FROM images'
        + ' WHERE session_id = ? AND turn_key IS NOT NULL AND created_at >= ?'
        + ' ORDER BY created_at DESC, id DESC LIMIT ?',
      [sessionId, num(sinceMs), lim],
    );
    return rows.map((r) => ({
      id: r.id,
      turnKey: r.turn_key,
      anchorKey: r.turn_anchor,
      replyKey: r.turn_reply ?? null,
      sizeBytes: num(r.size_bytes),
      createdAt: num(r.created_at),
    }));
  },

  // ─── Content reports (App Store Guideline 1.2 + admin review queue) ───
  // A student flags an AI reply; an admin reviews it and resolves it. Contract:
  //   saveReport({ sessionId, content, reason, userMessage, context, createdAt })
  //       → { id }. `content` is the reported AI text, `userMessage` the
  //         student's preceding turn (optional), `context` an object stored as
  //         a JSON string (a string is stored verbatim; null/undefined → NULL).
  //         `createdAt` defaults to now; the route passes when its request
  //         began (before it looked the session up). Old 4-key callers keep
  //         working. → { id: null } when the session was erased while the
  //         report was under way: like images, the table has no foreign key,
  //         so the report is not kept (or removed again if the erasure
  //         landed during the write).
  //   listReports({ limit = 50, since = null, unresolvedOnly = false })
  //       → newest first (created_at DESC, id DESC), as
  //         [{ id, session_id, content, reason, user_message, context,
  //            created_at, resolved_at }] with `context` parsed back to an
  //         object (null when absent or unparseable) and resolved_at null
  //         while the report is open. `since` filters created_at >= since;
  //         `limit` is clamped to 1..500.
  //   resolveReport(id) → true when the row existed AND was still open (the
  //         first resolution time is kept as the audit record, so a second
  //         call for the same id returns false rather than overwriting it).
  async saveReport({ sessionId, content, reason, userMessage, context, createdAt } = {}) {
    let contextJson = null;
    if (context != null) contextJson = typeof context === 'string' ? context : JSON.stringify(context);
    const tsRaw = Number(createdAt);
    const ts = Number.isFinite(tsRaw) && tsRaw > 0 ? Math.round(tsRaw) : Date.now();
    if (erasedSince(sessionId, ts)) return { id: null };
    const id = await insertReturningId(
      'INSERT INTO reports (session_id, content, reason, user_message, context, created_at) VALUES (?, ?, ?, ?, ?, ?)',
      [sessionId, content, reason ?? null, userMessage ?? null, contextJson, ts],
    );
    if (erasedSince(sessionId, ts)) {
      await execCount('DELETE FROM reports WHERE id = ?', [id]);
      return { id: null };
    }
    return { id };
  },

  async listReports({ limit = 50, since = null, unresolvedOnly = false } = {}) {
    let sql = 'SELECT id, session_id, content, reason, user_message, context, created_at, resolved_at FROM reports';
    const where = [];
    const params = [];
    if (since != null && Number.isFinite(Number(since))) { where.push('created_at >= ?'); params.push(num(since)); }
    if (unresolvedOnly) where.push('resolved_at IS NULL');
    if (where.length) sql += ' WHERE ' + where.join(' AND ');
    sql += ' ORDER BY created_at DESC, id DESC LIMIT ?';
    const lim = Math.round(Number(limit));
    params.push(Number.isFinite(lim) ? Math.min(Math.max(lim, 1), 500) : 50);
    const rows = await query(sql, params);
    return rows.map((r) => {
      let context = null;
      if (r.context != null) {
        try {
          const parsed = JSON.parse(r.context);
          context = parsed != null && typeof parsed === 'object' ? parsed : null;
        } catch { context = null; }
      }
      return {
        id: num(r.id),
        session_id: r.session_id,
        content: r.content,
        reason: r.reason ?? null,
        user_message: r.user_message ?? null,
        context,
        created_at: num(r.created_at),
        resolved_at: numOrNull(r.resolved_at),
      };
    });
  },

  async resolveReport(id) {
    const n = Math.round(Number(id));
    if (!Number.isFinite(n)) return false;
    const changed = await execCount('UPDATE reports SET resolved_at = ? WHERE id = ? AND resolved_at IS NULL', [Date.now(), n]);
    return changed > 0;
  },

  // ─── Lesson funnel events ───
  // One row per lesson start / turn / complete, written from the lesson
  // stream handler. Contract:
  //   recordLessonEvent({ ts, sessionId, unit, lesson, lessonId, event, turnIndex })
  //       → never throws (a lost analytics row must never fail a student's
  //         turn); resolves true when written, false when dropped (logged).
  //         `event` must be 'start' | 'turn' | 'complete' and `sessionId` is
  //         required — anything else is dropped. `ts` defaults to now.
  //         `lessonId` ('u1_l3') is derived from unit+lesson when absent, and
  //         unit/lesson are parsed from a 'uN_lM' (Deep dive) or 'bN_lM'
  //         (Basics) lessonId when absent, so a caller may pass either form.
  //         A Basics row must pass its lessonId: unit+lesson alone derive a
  //         Deep-dive 'u' id.
  //         A 'complete' is recorded once per ATTEMPT: when the same session +
  //         lesson_id already has a 'complete' at or after its latest 'start'
  //         (ts 0 when there is none), the row is skipped (false, not logged).
  //         The client keeps a passed lesson's thread open, so every later turn
  //         would otherwise count as another completion; a re-take (a new
  //         'start') can complete again.
  //   lessonEventsSince(tsMs) → [{ id, ts, session_id, unit, lesson,
  //         lesson_id, event, turn_index }] with ts >= tsMs, oldest first.
  //   lastLessonMilestone(sessionId, lessonId) → { event, turnIndex, ts } of
  //         the session's latest 'start' or 'complete' row for that lesson
  //         (latest by ts, then id), or null when it has neither. server.js
  //         decides from it whether an answered turn starts an attempt.
  async recordLessonEvent(row = {}) {
    try {
      const event = String(row.event || '');
      if (!['start', 'turn', 'complete'].includes(event)) {
        logger.warn({ event: row.event }, 'recordLessonEvent: unknown event (row dropped)');
        return false;
      }
      const sessionId = row.sessionId != null && row.sessionId !== '' ? String(row.sessionId) : null;
      if (!sessionId) {
        logger.warn({ event }, 'recordLessonEvent: missing sessionId (row dropped)');
        return false;
      }
      if (wasErased(sessionId)) return false;
      const optInt = (v) => { const n = Number(v); return v != null && v !== '' && Number.isFinite(n) ? Math.round(n) : null; };
      let unit = optInt(row.unit);
      let lesson = optInt(row.lesson);
      let lessonId = row.lessonId != null && row.lessonId !== '' ? String(row.lessonId) : null;
      if (lessonId == null && unit != null && lesson != null) lessonId = `u${unit}_l${lesson}`;
      if (lessonId != null && (unit == null || lesson == null)) {
        const m = /^[ub](\d+)_l(\d+)$/.exec(lessonId);
        if (m) { if (unit == null) unit = Number(m[1]); if (lesson == null) lesson = Number(m[2]); }
      }
      const tsRaw = Number(row.ts);
      const ts = Number.isFinite(tsRaw) && tsRaw > 0 ? Math.round(tsRaw) : Date.now();
      if (event === 'complete' && lessonId != null) {
        const startRow = await queryOne(
          "SELECT COALESCE(MAX(ts), 0) AS ts FROM lesson_events WHERE session_id = ? AND lesson_id = ? AND event = 'start'",
          [sessionId, lessonId],
        );
        const done = await queryOne(
          "SELECT 1 AS one FROM lesson_events WHERE session_id = ? AND lesson_id = ? AND event = 'complete' AND ts >= ? LIMIT 1",
          [sessionId, lessonId, startRow ? num(startRow.ts) : 0],
        );
        if (done) return false;
      }
      await query(
        'INSERT INTO lesson_events (ts, session_id, unit, lesson, lesson_id, event, turn_index) VALUES (?, ?, ?, ?, ?, ?, ?)',
        [ts, sessionId, unit, lesson, lessonId, event, optInt(row.turnIndex)],
      );
      return true;
    } catch (e) {
      logger.error({ err: e, event: row && row.event }, 'recordLessonEvent failed (row dropped)');
      return false;
    }
  },

  async lastLessonMilestone(sessionId, lessonId) {
    const r = await queryOne(
      "SELECT event, turn_index, ts FROM lesson_events WHERE session_id = ? AND lesson_id = ? AND event IN ('start', 'complete') ORDER BY ts DESC, id DESC LIMIT 1",
      [String(sessionId), String(lessonId)],
    );
    return r ? { event: r.event, turnIndex: numOrNull(r.turn_index), ts: num(r.ts) } : null;
  },

  async lessonEventsSince(tsMs) {
    const rows = await query(
      'SELECT id, ts, session_id, unit, lesson, lesson_id, event, turn_index FROM lesson_events WHERE ts >= ? ORDER BY ts ASC, id ASC',
      [num(tsMs)],
    );
    return rows.map((r) => ({
      id: num(r.id),
      ts: num(r.ts),
      session_id: r.session_id,
      unit: numOrNull(r.unit),
      lesson: numOrNull(r.lesson),
      lesson_id: r.lesson_id ?? null,
      event: r.event,
      turn_index: numOrNull(r.turn_index),
    }));
  },

  // ─── Curriculum progress (Phase 3A server-synced progress) ───
  // The server-side mirror of the iOS CurriculumProgressStore: which lessons
  // are completed and which units are mastered, keyed by the anonymous
  // session id so a reinstall (Keychain id survives) or a second device gets
  // its progress back. Contract:
  //   getProgress(sessionId) →
  //       { curriculumVersion, lessons: [{ id, status, updatedAt }],
  //         units: [{ id, status, updatedAt }] }
  //       curriculumVersion is the highest version any row was confirmed at,
  //       null (with empty arrays) for a session with no rows. Never creates
  //       a session row. Items are ordered by id.
  //   upsertProgress(sessionId, { curriculumVersion, items: [{ id, type, status }] }, now = Date.now())
  //       → the merged state (same shape as getProgress). FORWARD-ONLY: a
  //         stored status is replaced only by a strictly higher-ranked one
  //         (PROGRESS_STATUS_RANK in lib/schemas.js: completed < mastered),
  //         never downgraded, never deleted — an offline device replaying an
  //         old snapshot cannot undo a newer pass. The rank comparison is in
  //         the SQL itself (ON CONFLICT … WHERE), so two concurrent pushes
  //         for one session can't interleave into a downgrade. updated_at
  //         moves only when the status actually changes; curriculum_version
  //         only ever rises. `curriculumVersion` omitted/invalid → the
  //         session's highest stored version, else 1 (the server's own
  //         [LESSON_COMPLETE] write has no client version in hand); a value
  //         above INT4_MAX (Postgres INTEGER) counts as invalid, not clamped.
  //         Items with an unknown status/type or a malformed id are skipped —
  //         the route schema is the real gate, this is belt and braces. The
  //         session row must exist (FK): a write for an erased or never-seen
  //         session throws, which the fire-and-forget caller swallows.
  async getProgress(sessionId) {
    const rows = await query(
      'SELECT item_id, item_type, status, curriculum_version, updated_at FROM curriculum_progress WHERE session_id = ? ORDER BY item_type, item_id',
      [sessionId],
    );
    const out = { curriculumVersion: null, lessons: [], units: [] };
    for (const r of rows) {
      const v = num(r.curriculum_version);
      if (out.curriculumVersion == null || v > out.curriculumVersion) out.curriculumVersion = v;
      const item = { id: r.item_id, status: r.status, updatedAt: num(r.updated_at) };
      (r.item_type === 'unit' ? out.units : out.lessons).push(item);
    }
    return out;
  },

  async upsertProgress(sessionId, { curriculumVersion, items } = {}, now = Date.now()) {
    const tsRaw = Number(now);
    const ts = Number.isFinite(tsRaw) && tsRaw > 0 ? Math.round(tsRaw) : Date.now();
    let version = Math.round(Number(curriculumVersion));
    if (!Number.isFinite(version) || version < 1 || version > INT4_MAX) {
      const r = await queryOne('SELECT MAX(curriculum_version) AS v FROM curriculum_progress WHERE session_id = ?', [sessionId]);
      version = r && r.v != null ? Math.max(1, num(r.v)) : 1;
    }
    const list = Array.isArray(items) ? items : [];
    for (const it of list) {
      if (!it || typeof it !== 'object') continue;
      const id = typeof it.id === 'string' ? it.id : '';
      const type = it.type === 'unit' ? 'unit' : it.type === 'lesson' ? 'lesson' : null;
      const status = typeof it.status === 'string' && Object.prototype.hasOwnProperty.call(PROGRESS_STATUS_RANK, it.status) ? it.status : null;
      if (!type || !status || id.length > 64 || !PROGRESS_ID_RE.test(id)) continue;
      // The rank CASE is built from the same map the schema exports, so the
      // SQL can never rank a status differently from the validator.
      await query(
        `INSERT INTO curriculum_progress (session_id, item_id, item_type, status, curriculum_version, updated_at)
         VALUES (?, ?, ?, ?, ?, ?)
         ON CONFLICT (session_id, item_id) DO UPDATE SET
           status = CASE WHEN ${rankSql('excluded.status')} > ${rankSql('curriculum_progress.status')} THEN excluded.status ELSE curriculum_progress.status END,
           updated_at = CASE WHEN ${rankSql('excluded.status')} > ${rankSql('curriculum_progress.status')} THEN excluded.updated_at ELSE curriculum_progress.updated_at END,
           curriculum_version = CASE WHEN excluded.curriculum_version > curriculum_progress.curriculum_version THEN excluded.curriculum_version ELSE curriculum_progress.curriculum_version END
         WHERE ${rankSql('excluded.status')} > ${rankSql('curriculum_progress.status')}
            OR excluded.curriculum_version > curriculum_progress.curriculum_version`,
        [sessionId, id, type, status, version, ts],
      );
    }
    return this.getProgress(sessionId);
  },

  // ─── Settings (persistent runtime key/value) ───
  // Small string-valued switches an admin flips at runtime and that must
  // survive a restart (the in-memory lib/killSwitch flag does not). Values
  // are stored as TEXT; callers parse. Contract:
  //   getSetting(key)        → string | null (null when unset)
  //   setSetting(key, value) → upsert; `value` is coerced with String()
  async getSetting(key) {
    const r = await queryOne('SELECT value FROM settings WHERE key = ?', [key]);
    return r ? String(r.value) : null;
  },

  async setSetting(key, value) {
    await query(
      'INSERT INTO settings (key, value, updated_at) VALUES (?, ?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
      [key, String(value), Date.now()],
    );
  },

  // ─── Usage ledger (per-call cost accounting) ───
  // One row per Anthropic call (or per refusal, when the caller records one),
  // and one per stored photo upload (kind 'image', $0, its size in `bytes`).
  // The spend cap, per-session throttles and admin stats all read from here,
  // so it is the single source of truth for "what did we spend and on whom".
  //
  //   recordUsage(row) → never throws: a failed ledger write is logged and
  //                      swallowed, because losing one accounting row must
  //                      never fail the student's request. Resolves true when
  //                      written, false when swallowed. Row keys are camelCase
  //                      (sessionId, ipHash, inputTokens, …); the snake_case
  //                      column names are accepted too. `ts` defaults to now;
  //                      route/kind/status default to 'unknown' rather than
  //                      violating NOT NULL. `status` is 'ok' for a completed
  //                      call; any other value counts as an error in
  //                      usageSummarySince, classified by `error_kind`.
  //   sumCostSince(tsMs)                → number: USD summed over rows with
  //                                       ts >= tsMs (0 when none).
  //   sessionUsageSince(sessionId, tsMs) → [{ kind, count, usd }] per kind,
  //                                       for per-session throttles. `count`
  //                                       is the turns used (rows with
  //                                       answered = 0 don't count, AUD-31);
  //                                       `usd` sums every row.
  //   networkUsageSince(ipHash, tsMs)  → { usd, images, imageBytes,
  //                                       newSessions, reports } for one
  //                                       network (the ledger's salted hash
  //                                       of its address): every row's cost,
  //                                       its kind 'image' rows (stored
  //                                       photo uploads) and their bytes,
  //                                       and its kind 'session' (a session
  //                                       it started) and 'report' (a stored
  //                                       content report) rows. Those two
  //                                       carry no session id (answered = 0,
  //                                       so they are never a turn), so an
  //                                       erasure leaves the network's count.
  //   sessionReportsSince(sessionId, tsMs) → number: the session's stored
  //                                       content reports (the reports table)
  //                                       with created_at >= tsMs.
  //   A row's `bytes` is a stored photo's size (kind 'image' rows only).
  //   A row's `answered` (true/false) says whether the call uses a turn (it
  //   gave the student an answer, or a client stopped it before
  //   message_start; a follow-up call on a turn already counted is false);
  //   omitted → NULL, which counts as a turn.
  //   A refused turn (status 'refused', lib/claudeCall.recordRefusal) is a
  //   $0, answered = 0 row: the readers below leave it out, so it never
  //   counts as a turn, a dollar, a photo or a network's sign-up, and
  //   usageSummarySince does not count it as a call or an error.
  //   `firstTokenMs` / `heldBack` (streamed chat/lesson turns only): see the
  //   schema notes in initSchema.
  //   The call log's fields (CALL_LOG_COLUMNS) are optional and come from
  //   lib/claudeCall. `device_hash` is dropped with the session id: a row
  //   that settles after an erasure, or that never had an id, carries none.
  //   usageSummarySince(tsMs)           → { calls, usd, byRoute: [{ route,
  //                                       calls, usd }], errors: [{ route,
  //                                       error_kind, count }] } for the admin
  //                                       stats endpoint.
  async recordUsage(row = {}) {
    try {
      const pick = (camel, snake) => (row[camel] !== undefined ? row[camel] : row[snake]);
      const int = (v) => { const n = Number(v); return Number.isFinite(n) ? Math.round(n) : 0; };
      const optInt = (v) => { const n = Number(v); return v != null && Number.isFinite(n) ? Math.round(n) : null; };
      const optNonNegInt = (v) => { const n = optInt(v); return n != null && n >= 0 ? Math.min(n, INT4_MAX) : null; };
      const str = (v, fallback = null) => (v == null || v === '' ? fallback : String(v));
      // true/1 → 1, false/0 → 0, anything else → NULL (unknown = counted).
      const flag = (v) => (v === true || v === 1 ? 1 : v === false || v === 0 ? 0 : null);
      const tsRaw = Number(row.ts);
      const ts = Number.isFinite(tsRaw) && tsRaw > 0 ? Math.round(tsRaw) : Date.now();
      const cost = Number(pick('costUsd', 'cost_usd'));
      const sessionId = wasErased(pick('sessionId', 'session_id')) ? null : str(pick('sessionId', 'session_id'));
      const camel = (name) => name.replace(/_([a-z])/g, (_, c) => c.toUpperCase());
      const callLog = CALL_LOG_COLUMNS.map(([name, type]) => {
        if (name === 'device_hash' && sessionId === null) return null;
        const value = pick(camel(name), name);
        return type === 'INTEGER' ? optNonNegInt(value) : str(value);
      });
      const columns = ['ts', 'session_id', 'ip_hash', 'route', 'kind', 'model', 'input_tokens', 'output_tokens', 'cache_read_tokens', 'cache_write_tokens', 'cost_usd', 'status', 'error_kind', 'duration_ms', 'trace_id', 'answered', 'bytes', 'first_token_ms', 'held_back', ...CALL_LOG_COLUMNS.map(([name]) => name)];
      await query(
        `INSERT INTO usage (${columns.join(', ')}) VALUES (${columns.map(() => '?').join(', ')})`,
        [
          ts,
          sessionId,
          str(pick('ipHash', 'ip_hash')),
          str(row.route, 'unknown'),
          str(row.kind, 'unknown'),
          str(row.model),
          int(pick('inputTokens', 'input_tokens')),
          int(pick('outputTokens', 'output_tokens')),
          int(pick('cacheReadTokens', 'cache_read_tokens')),
          int(pick('cacheWriteTokens', 'cache_write_tokens')),
          Number.isFinite(cost) ? cost : 0,
          str(row.status, 'unknown'),
          str(pick('errorKind', 'error_kind')),
          optInt(pick('durationMs', 'duration_ms')),
          str(pick('traceId', 'trace_id')),
          flag(row.answered),
          optInt(row.bytes),
          optNonNegInt(pick('firstTokenMs', 'first_token_ms')),
          flag(pick('heldBack', 'held_back')),
          ...callLog,
        ],
      );
      return true;
    } catch (e) {
      logger.error({ err: e, route: row && row.route, kind: row && row.kind }, 'recordUsage failed (row dropped)');
      return false;
    }
  },

  async sumCostSince(tsMs) {
    const r = await queryOne('SELECT COALESCE(SUM(cost_usd), 0) AS usd FROM usage WHERE ts >= ?', [num(tsMs)]);
    return r ? num(r.usd) : 0;
  },

  async sessionUsageSince(sessionId, tsMs) {
    // `count` is the turns used: answered calls only (AUD-31), with a NULL
    // (pre-column) row counted as before. `usd` is every call's cost.
    const rows = await query(
      "SELECT kind, SUM(CASE WHEN answered = 0 THEN 0 ELSE 1 END) AS count, COALESCE(SUM(cost_usd), 0) AS usd FROM usage WHERE session_id = ? AND ts >= ? AND status <> 'refused' GROUP BY kind ORDER BY kind",
      [sessionId, num(tsMs)],
    );
    return rows.map((r) => ({ kind: r.kind, count: num(r.count), usd: num(r.usd) }));
  },

  async networkUsageSince(ipHash, tsMs) {
    // One network's day (the hashed address, never the address): `usd` is
    // every call's cost, `images` / `imageBytes` its stored photo uploads,
    // `newSessions` / `reports` the sessions it started and its reports.
    if (typeof ipHash !== 'string' || ipHash === '') return { usd: 0, images: 0, imageBytes: 0, newSessions: 0, reports: 0, debateUsd: 0, webDebateStarts: 0 };
    const r = await queryOne(
      "SELECT COALESCE(SUM(CASE WHEN kind IN ('debate', 'debate_web') THEN 0 ELSE cost_usd END), 0) AS usd, COALESCE(SUM(CASE WHEN kind = 'image' THEN 1 ELSE 0 END), 0) AS images, COALESCE(SUM(CASE WHEN kind = 'image' THEN COALESCE(bytes, 0) ELSE 0 END), 0) AS image_bytes,"
        + " COALESCE(SUM(CASE WHEN kind = 'session' THEN 1 ELSE 0 END), 0) AS new_sessions, COALESCE(SUM(CASE WHEN kind = 'report' THEN 1 ELSE 0 END), 0) AS reports,"
        + " COALESCE(SUM(CASE WHEN kind IN ('debate', 'debate_web') THEN cost_usd ELSE 0 END), 0) AS debate_usd, COALESCE(SUM(CASE WHEN kind = 'debate_web_start' THEN 1 ELSE 0 END), 0) AS web_debate_starts"
        + " FROM usage WHERE ip_hash = ? AND ts >= ? AND status <> 'refused'",
      [ipHash, num(tsMs)],
    );
    return {
      usd: r ? num(r.usd) : 0,
      images: r ? num(r.images) : 0,
      imageBytes: r ? num(r.image_bytes) : 0,
      newSessions: r ? num(r.new_sessions) : 0,
      reports: r ? num(r.reports) : 0,
      // Daily Debate: its own per-network bucket (not in `usd`) and the web
      // starts (kind 'debate_web_start' network rows).
      debateUsd: r ? num(r.debate_usd) : 0,
      webDebateStarts: r ? num(r.web_debate_starts) : 0,
    };
  },

  // The day's Daily Debate dollars (every debate call, and the web ones),
  // for the debate budgets after a restart (lib/quotas.hydrateDebate).
  async debateCostSince(tsMs) {
    const r = await queryOne(
      "SELECT COALESCE(SUM(cost_usd), 0) AS usd, COALESCE(SUM(CASE WHEN kind = 'debate_web' THEN cost_usd ELSE 0 END), 0) AS web_usd FROM usage WHERE ts >= ? AND kind IN ('debate', 'debate_web') AND status <> 'refused'",
      [num(tsMs)],
    );
    return { usd: r ? num(r.usd) : 0, webUsd: r ? num(r.web_usd) : 0 };
  },

  async sessionReportsSince(sessionId, tsMs) {
    const r = await queryOne('SELECT COUNT(*) AS n FROM reports WHERE session_id = ? AND created_at >= ?', [sessionId, num(tsMs)]);
    return r ? num(r.n) : 0;
  },

  async usageSummarySince(tsMs) {
    const since = num(tsMs);
    const total = await queryOne("SELECT COUNT(*) AS calls, COALESCE(SUM(cost_usd), 0) AS usd FROM usage WHERE ts >= ? AND status <> 'refused'", [since]);
    const byRoute = await query(
      "SELECT route, COUNT(*) AS calls, COALESCE(SUM(cost_usd), 0) AS usd FROM usage WHERE ts >= ? AND status <> 'refused' GROUP BY route ORDER BY calls DESC, route",
      [since],
    );
    const errors = await query(
      "SELECT route, error_kind, COUNT(*) AS count FROM usage WHERE ts >= ? AND status NOT IN ('ok', 'refused') GROUP BY route, error_kind ORDER BY count DESC, route, error_kind",
      [since],
    );
    return {
      calls: total ? num(total.calls) : 0,
      usd: total ? num(total.usd) : 0,
      byRoute: byRoute.map((r) => ({ route: r.route, calls: num(r.calls), usd: num(r.usd) })),
      errors: errors.map((r) => ({ route: r.route, error_kind: r.error_kind ?? null, count: num(r.count) })),
    };
  },

  // ─── Admin stats (the founder's weekly numbers) ───
  // Everything is bucketed by PRODUCT day (STREAK_TZ, lib/productDay; see
  // "Retention measurement" above for the activity and cohort definitions).
  // The window is the `days` most recent product days INCLUDING the
  // (partial) day that contains `now`. Contract:
  //   getAdminStats({ days = 7, now = Date.now() }) →
  //     { windowDays, generatedAt, timeZone,
  //       perDay: [{ day 'YYYY-MM-DD' (product day), dau, userMessages,
  //                  lessonsStarted, lessonsCompleted, costUsd, errors,
  //                  refusals }]  — one row per day in the window, oldest
  //                  first, zero-filled,
  //       wau, costUsdWindow, costPerWau,           — costPerWau null when wau = 0
  //       lessonsStarted, lessonsCompleted, lessonsAbandoned,
  //       newSessions, newStudents,
  //       retention: { d1, d7, d30: { cohortSize, retained, rate } },  — rate
  //                  null when the cohort is empty
  //       refusals: { total, byCode: [{ code, count }], beforeFirstActivity },
  //       ttft: { all, streamed, heldBack: { n, p50, p90 } },  — ms, null when n = 0
  //       topErrors: [{ route, error_kind, count }] (≤10),
  //       topRoutesByCost: [{ route, calls, costUsd }] (≤10),
  //       reportsOpen }
  // Definitions:
  //   DAU / WAU        distinct sessions with ACTIVITY that day / anywhere in
  //                    the window (usage ∪ lesson_events, refusals excluded).
  //   userMessages     messages.role = 'user' rows that day (the 30-day
  //                    transcript table; informational only).
  //   errors/topErrors usage rows with status other than 'ok' and
  //                    'refused', except error_kind 'client_abort' (a
  //                    student's Stop or a closed app: billed, not a
  //                    failure). Refusals are reported on their own.
  //   refusals         refused chat/lesson turns (status 'refused') by code
  //                    (error_kind: spend_cap, service_disabled, daily_limit:
  //                    session, rate_limited, …). beforeFirstActivity = those
  //                    that came before the student's first served turn.
  //   ttft             usage.first_token_ms of streamed chat/lesson turns in
  //                    the window, nearest-rank p50 / p90; `streamed` =
  //                    held_back 0, `heldBack` = held_back 1.
  //   lessonsAbandoned 'start' rows whose 24 h judgement window has closed
  //                    (start.ts + 24 h <= now) with NO 'turn' or 'complete'
  //                    for the same session + lesson_id in [start, start+24 h].
  //                    A 'start' row IS the opener turn (the server writes one
  //                    row per answered turn), so "abandoned" means the student
  //                    never got a turn beyond the opener within 24 h. A start
  //                    younger than 24 h is neither abandoned nor finished
  //                    yet, so it is not counted.
  //   newSessions      sessions rows created in the window (first contact,
  //                    refused or not).
  //   newStudents      sessions whose FIRST activity falls in the window (the
  //                    install cohorts' sizes).
  //   retention.dN     cohort = sessions whose first activity falls on a day
  //                    D such that the return day D+N is a COMPLETE day
  //                    inside the window; retained = activity on D+N.
  //                    Anchoring on the return day (rather than requiring D
  //                    itself to be inside the window) is what keeps d7 and
  //                    d30 populated for the default 7-day window.
  //   reportsOpen      all-time count of reports with resolved_at IS NULL
  //                    (the queue length, not a windowed figure).
  async getAdminStats({ days = 7, now = Date.now() } = {}) {
    const nowRaw = Number(now);
    const nowMs = Number.isFinite(nowRaw) && nowRaw > 0 ? Math.floor(nowRaw) : Date.now();
    const daysRaw = Math.round(Number(days));
    const windowDays = Number.isFinite(daysRaw) ? Math.min(Math.max(daysRaw, 1), 366) : 7;
    // The window plus COHORT_LOOKBACK_DAYS before it, for the cohorts whose
    // return day is in the window. idx 0 is the oldest lookback day.
    const allDays = productDay.daysEndingAt(nowMs, windowDays + COHORT_LOOKBACK_DAYS);
    const firstIdx = COHORT_LOOKBACK_DAYS;
    const todayIdx = allDays.length - 1;
    const windowList = allDays.slice(firstIdx);
    const startMs = windowList[0].start;
    const endMs = windowList[windowList.length - 1].end;
    const cte = `WITH ${daysCte(windowList)}`;

    const perDay = windowList.map((d) => ({ day: d.key, dau: 0, userMessages: 0, lessonsStarted: 0, lessonsCompleted: 0, costUsd: 0, errors: 0, refusals: 0 }));
    const bucket = (idx) => perDay[num(idx)];

    const act = await activityByDay(allDays);
    perDay.forEach((b, i) => { b.dau = act.dau.get(firstIdx + i) || 0; });
    const wau = await act.distinct(firstIdx, todayIdx);

    const msgDays = await query(
      `${cte} SELECT x.idx AS idx, COUNT(*) AS user_messages FROM (
         SELECT ${dayIdxSql('m.timestamp')} AS idx FROM messages m ${dayJoinSql(windowList, 'm.timestamp')}
          WHERE m.role = 'user' AND m.timestamp >= ? AND m.timestamp < ?) x GROUP BY x.idx`,
      [startMs, endMs],
    );
    for (const r of msgDays) { const b = bucket(r.idx); if (b) b.userMessages = num(r.user_messages); }

    const lessonDays = await query(
      `${cte} SELECT x.idx AS idx,
              SUM(CASE WHEN x.event = 'start' THEN 1 ELSE 0 END) AS started,
              SUM(CASE WHEN x.event = 'complete' THEN 1 ELSE 0 END) AS completed
         FROM (SELECT ${dayIdxSql('e.ts')} AS idx, e.event AS event FROM lesson_events e ${dayJoinSql(windowList, 'e.ts')}
                WHERE e.ts >= ? AND e.ts < ?) x GROUP BY x.idx`,
      [startMs, endMs],
    );
    for (const r of lessonDays) { const b = bucket(r.idx); if (b) { b.lessonsStarted = num(r.started); b.lessonsCompleted = num(r.completed); } }

    const usageDays = await query(
      `${cte} SELECT x.idx AS idx, COALESCE(SUM(x.cost_usd), 0) AS usd,
              SUM(CASE WHEN x.status NOT IN ('ok', 'refused') AND COALESCE(x.error_kind, '') <> 'client_abort' THEN 1 ELSE 0 END) AS errors,
              SUM(CASE WHEN x.status = 'refused' THEN 1 ELSE 0 END) AS refusals
         FROM (SELECT ${dayIdxSql('u.ts')} AS idx, u.cost_usd AS cost_usd, u.status AS status, u.error_kind AS error_kind
                 FROM usage u ${dayJoinSql(windowList, 'u.ts')} WHERE u.ts >= ? AND u.ts < ?) x GROUP BY x.idx`,
      [startMs, endMs],
    );
    for (const r of usageDays) { const b = bucket(r.idx); if (b) { b.costUsd = num(r.usd); b.errors = num(r.errors); b.refusals = num(r.refusals); } }

    const costRow = await queryOne('SELECT COALESCE(SUM(u.cost_usd), 0) AS usd FROM usage u WHERE u.ts >= ? AND u.ts < ?', [startMs, endMs]);
    const costUsdWindow = costRow ? num(costRow.usd) : 0;

    const abandonedRow = await queryOne(
      `SELECT COUNT(*) AS c FROM lesson_events s
        WHERE s.event = 'start' AND s.ts >= ? AND s.ts < ? AND s.ts + 86400000 <= ?
          AND NOT EXISTS (
            SELECT 1 FROM lesson_events e
             WHERE e.session_id = s.session_id
               AND COALESCE(e.lesson_id, '') = COALESCE(s.lesson_id, '')
               AND e.event IN ('turn', 'complete')
               AND e.ts >= s.ts AND e.ts <= s.ts + 86400000)`,
      [startMs, endMs, nowMs],
    );

    const retention = {};
    for (const n of RETENTION_DAYS_N) {
      // Return day R = D + n must be complete and inside the window:
      // R ∈ [firstIdx, todayIdx - 1]  ⇒  D ∈ [firstIdx - n, todayIdx - 1 - n].
      let cohortSize = 0, retained = 0;
      for (let d = firstIdx - n; d <= todayIdx - 1 - n; d++) {
        const c = act.cohorts.get(d);
        if (c) { cohortSize += c.cohort; retained += c[`r${n}`]; }
      }
      retention[`d${n}`] = { cohortSize, retained, rate: cohortSize > 0 ? retained / cohortSize : null };
    }
    let newStudents = 0;
    for (let d = firstIdx; d <= todayIdx; d++) newStudents += (act.cohorts.get(d) || { cohort: 0 }).cohort;

    const topErrors = await query(
      `SELECT u.route, u.error_kind, COUNT(*) AS count FROM usage u
        WHERE u.ts >= ? AND u.ts < ? AND u.status NOT IN ('ok', 'refused') AND COALESCE(u.error_kind, '') <> 'client_abort'
        GROUP BY u.route, u.error_kind ORDER BY count DESC, u.route, u.error_kind LIMIT 10`,
      [startMs, endMs],
    );
    const topRoutesByCost = await query(
      `SELECT u.route, COUNT(*) AS calls, COALESCE(SUM(u.cost_usd), 0) AS usd FROM usage u
        WHERE u.ts >= ? AND u.ts < ? AND u.status <> 'refused' GROUP BY u.route ORDER BY usd DESC, calls DESC, u.route LIMIT 10`,
      [startMs, endMs],
    );
    const newRow = await queryOne('SELECT COUNT(*) AS c FROM sessions s WHERE s.created_at >= ? AND s.created_at < ?', [startMs, endMs]);
    const openRow = await queryOne('SELECT COUNT(*) AS c FROM reports WHERE resolved_at IS NULL');

    return {
      windowDays,
      generatedAt: nowMs,
      timeZone: productDay.timeZone(),
      perDay,
      wau,
      costUsdWindow,
      costPerWau: wau > 0 ? costUsdWindow / wau : null,
      lessonsStarted: perDay.reduce((a, b) => a + b.lessonsStarted, 0),
      lessonsCompleted: perDay.reduce((a, b) => a + b.lessonsCompleted, 0),
      lessonsAbandoned: abandonedRow ? num(abandonedRow.c) : 0,
      retention,
      refusals: await refusalStats(startMs, endMs),
      ttft: await ttftStats(startMs, endMs),
      topErrors: topErrors.map((r) => ({ route: r.route, error_kind: r.error_kind ?? null, count: num(r.count) })),
      topRoutesByCost: topRoutesByCost.map((r) => ({ route: r.route, calls: num(r.calls), costUsd: num(r.usd) })),
      newSessions: newRow ? num(newRow.c) : 0,
      newStudents,
      reportsOpen: openRow ? num(openRow.c) : 0,
    };
  },

  // ─── Daily snapshot (one row per product day) ───
  //   writeDailySnapshot(dayMs) → the snapshot of the product day holding
  //     dayMs (computeDailySnapshot), upserted into daily_stats keyed on the
  //     day: running it again for the same day rewrites the same row with
  //     the then-current numbers. Rejects on a query failure (the scheduler
  //     retries).
  //   listDailySnapshots({ limit = 30 }) → newest first, snapshotFromRow shape.
  //   purgeDailyStatsBefore(tsMs) → rows whose day started before tsMs.
  async writeDailySnapshot(dayMs) {
    const snap = await computeDailySnapshot(dayMs);
    const cols = {
      day: snap.day,
      day_start: snap.dayStart,
      time_zone: snap.timeZone,
      generated_at: Date.now(),
      dau: snap.dau,
      wau: snap.wau,
      new_students: snap.newStudents,
      d1_cohort: snap.d1.cohort,
      d1_retained: snap.d1.retained,
      d7_cohort: snap.d7.cohort,
      d7_retained: snap.d7.retained,
      d30_cohort: snap.d30.cohort,
      d30_retained: snap.d30.retained,
      refusals: snap.refusals,
      refusals_by_code: JSON.stringify(snap.refusalsByCode),
      ttft_n: snap.ttft.all.n,
      ttft_p50_ms: snap.ttft.all.p50,
      ttft_p90_ms: snap.ttft.all.p90,
      ttft_streamed_p50_ms: snap.ttft.streamed.p50,
      ttft_streamed_p90_ms: snap.ttft.streamed.p90,
      ttft_held_p50_ms: snap.ttft.heldBack.p50,
      ttft_held_p90_ms: snap.ttft.heldBack.p90,
      lessons_started: snap.lessonsStarted,
      lessons_completed: snap.lessonsCompleted,
      cost_usd: snap.costUsd,
    };
    const names = Object.keys(cols);
    await query(
      `INSERT INTO daily_stats (${names.join(', ')}) VALUES (${names.map(() => '?').join(', ')})
       ON CONFLICT (day) DO UPDATE SET ${names.filter((n) => n !== 'day').map((n) => `${n} = excluded.${n}`).join(', ')}`,
      names.map((n) => cols[n]),
    );
    return snapshotFromRow(cols);
  },

  async listDailySnapshots({ limit = 30 } = {}) {
    const lim = Math.round(Number(limit));
    const rows = await query('SELECT * FROM daily_stats ORDER BY day_start DESC LIMIT ?', [Number.isFinite(lim) && lim > 0 ? Math.min(lim, 400) : 30]);
    return rows.map(snapshotFromRow);
  },

  async purgeDailyStatsBefore(tsMs) {
    return purgeBatched('purgeDailyStatsBefore', 'daily_stats', 'day', 'day_start < ?', [num(tsMs)]);
  },

  // ─── Usage event counts (docs/r2-fixes/EVENTS.md) ───
  //   addUsageEventCounts(day, [{ event, detail, n }]) → adds to that UTC
  //     day's counts. One statement: all of a batch is stored, or none. Rows
  //     go in one fixed order, whatever the batch's: in Postgres two batches
  //     that lock the same rows in different orders can deadlock.
  //   purgeUsageEventsBefore(tsMs) → rows of UTC days that ended by tsMs.
  async addUsageEventCounts(day, counts) {
    if (!counts.length) return;
    const key = (c) => `${c.event}|${c.detail}`;
    const ordered = [...counts].sort((a, b) => (key(a) < key(b) ? -1 : 1));
    await query(
      `INSERT INTO usage_event_counts (day, event, detail, n) VALUES ${ordered.map(() => '(?, ?, ?, ?)').join(', ')}
       ON CONFLICT (day, event, detail) DO UPDATE SET n = usage_event_counts.n + excluded.n`,
      ordered.flatMap((c) => [day, c.event, c.detail, c.n]),
    );
  },

  async purgeUsageEventsBefore(tsMs) {
    return purgeBatched('purgeUsageEventsBefore', 'usage_event_counts', 'day', 'day < ?', [new Date(num(tsMs)).toISOString().slice(0, 10)]);
  },

  // ─── Data retention (minors' data is not kept forever) ───
  // Batched deletes for the retention scheduler. Each purge* helper deletes
  // rows OLDER than `tsMs` (strict <) in batches of 1000 and returns the
  // number deleted; a failure logs and rejects, carrying `deletedSoFar`.
  // Counters on sessions (message_count) are deliberately left alone: they
  // are lifetime tallies, not a mirror of surviving rows.
  //   purgeMessagesBefore(tsMs)      messages.timestamp < tsMs
  //   purgeImagesBefore(tsMs)        images.created_at < tsMs
  //   purgeReportsBefore(tsMs, { resolvedOnly = true })
  //                                  reports.created_at < tsMs; by default only
  //                                  RESOLVED reports go (an open report is an
  //                                  unreviewed safety signal), pass
  //                                  resolvedOnly: false to purge open ones too
  //   purgeUsageBefore(tsMs)         usage.ts < tsMs
  //   purgeNetworkCountsBefore(tsMs) usage rows of kind 'session' / 'report'
  //                                  / 'debate_web_start'
  //                                  (a network's sign-up and report counts)
  //                                  and refused rows with no session id (a
  //                                  turn refused before its session existed,
  //                                  day-stamped like them)
  //                                  with ts < tsMs, but never today's: the
  //                                  cutoff is held to the start of the
  //                                  product day, because a restart still
  //                                  reads today's rows back
  //   purgeLessonEventsBefore(tsMs)  lesson_events.ts < tsMs
  //   purgePracticeJobsBefore(tsMs)  practice_jobs.created_at < tsMs
  //   inactiveSessionIds(beforeTsMs, limit = 200)
  //                                  → session ids with last_active < before,
  //                                    least-recent first, so the scheduler
  //                                    can deleteSession() them in batches.
  //                                    Rejects on a query failure.
  async purgeMessagesBefore(tsMs) {
    return purgeBatched('purgeMessagesBefore', 'messages', 'id', 'timestamp < ?', [num(tsMs)]);
  },

  async purgeImagesBefore(tsMs) {
    return purgeBatched('purgeImagesBefore', 'images', 'id', 'created_at < ?', [num(tsMs)]);
  },

  async purgeReportsBefore(tsMs, { resolvedOnly = true } = {}) {
    const where = resolvedOnly ? 'created_at < ? AND resolved_at IS NOT NULL' : 'created_at < ?';
    return purgeBatched('purgeReportsBefore', 'reports', 'id', where, [num(tsMs)]);
  },

  async purgeUsageBefore(tsMs) {
    return purgeBatched('purgeUsageBefore', 'usage', 'id', 'ts < ?', [num(tsMs)]);
  },

  async purgeNetworkCountsBefore(tsMs) {
    const cutoff = Math.min(num(tsMs), productDay.startOfDayMs());
    const counts = await purgeBatched('purgeNetworkCountsBefore', 'usage', 'id', "(kind IN ('session', 'report') OR (status = 'refused' AND session_id IS NULL)) AND ts < ?", [cutoff]);
    // A network's Daily Debate web starts: the same kind of network row.
    return counts + await purgeBatched('purgeNetworkCountsBefore', 'usage', 'id', "kind = 'debate_web_start' AND ts < ?", [cutoff]);
  },

  async purgeLessonEventsBefore(tsMs) {
    return purgeBatched('purgeLessonEventsBefore', 'lesson_events', 'id', 'ts < ?', [num(tsMs)]);
  },

  async purgePracticeJobsBefore(tsMs) {
    return purgeBatched('purgePracticeJobsBefore', 'practice_jobs', 'job_id', 'created_at < ?', [num(tsMs)]);
  },

  // ─── Daily Debate (lib/dailyDebateRoutes.js) ───
  // Attempts are the record (side, tiles, score); rounds are the transcript.
  // A round is CLAIMED (a 'pending' row) before its model call and becomes
  // 'done' with the result, or is deleted when the claim is released: every
  // exit after a claim does one or the other (the route's rule), and a
  // claim older than staleMs (a crash) can be taken over. Writes that begin
  // before an erasure of the session and land after it are dropped
  // (erasedSince), as for photos and reports.
  //
  //   ddAttempts(sessionId) → [attempt] (every puzzle, oldest first)
  //   ddAttempt(sessionId, n) → attempt | null
  //   ddRounds(sessionId, n) → [round] ('done' rows, by round)
  //   ddInsertAttempt(row, { sinceMs }) → true when this call created it
  //   ddCloseEarlier(sessionId, n) → rows closed (in_progress below n)
  //   ddClaimRound(sessionId, n, round, argument, { now, staleMs, sinceMs })
  //     → { claimed: true, claimedAt } | { claimed: false, done: round }
  //       | { claimed: false, inFlight: true, ageMs }
  //   ddReleaseRound(sessionId, n, round, claimedAt) → true when released
  //   ddMarkUnder13(sessionId, n, now) → true when the attempt was marked
  //     (under13_at, no text; the first mark's time is kept: D9)
  //   ddDeleteRounds(sessionId, n) → rows deleted (every round of one
  //     attempt, done or pending: the under-13 delete, D9)
  //   ddCompleteRound(sessionId, n, round, claimedAt, result) → true when saved
  //   ddUpdateAttempt(sessionId, n, expectedTiles, fields) → true when the
  //     attempt still had expectedTiles (compare-and-set) and was updated
  //   ddUseModelCall(sessionId, n, max) → true when a call was allowed
  //   ddRefundModelCall(sessionId, n) → gives back a slot no call used
  //   ddRecordOutage(n, reason, now) → true when newly recorded
  //   ddOutageNumbers(fromN, toN) → [n]
  //   ddTally(day, event, client) → +1 on the day's anonymous total
  async ddAttempts(sessionId) {
    const rows = await query('SELECT * FROM daily_debate_attempts WHERE session_id = ? ORDER BY puzzle_number ASC', [sessionId]);
    return rows.map(ddAttemptRow);
  },

  async ddAttempt(sessionId, n) {
    const r = await queryOne('SELECT * FROM daily_debate_attempts WHERE session_id = ? AND puzzle_number = ?', [sessionId, num(n)]);
    return r ? ddAttemptRow(r) : null;
  },

  async ddRounds(sessionId, n) {
    const rows = await query("SELECT * FROM daily_debate_rounds WHERE session_id = ? AND puzzle_number = ? AND state = 'done' ORDER BY round ASC", [sessionId, num(n)]);
    return rows.map(ddRoundRow);
  },

  async ddInsertAttempt(row, { sinceMs } = {}) {
    if (sinceMs != null && erasedSince(row.sessionId, sinceMs)) return false;
    const n = await execCount(
      `INSERT INTO daily_debate_attempts (session_id, puzzle_number, topic_id, side, status, tiles, fallback_rounds, model_calls, client, product_day, started_at)
       VALUES (?, ?, ?, ?, 'in_progress', '', 0, 0, ?, ?, ?) ON CONFLICT (session_id, puzzle_number) DO NOTHING`,
      [row.sessionId, num(row.puzzleNumber), row.topicId, row.side, row.client || null, row.productDay, num(row.startedAt)],
    );
    return n > 0;
  },

  async ddCloseEarlier(sessionId, n) {
    return execCount("UPDATE daily_debate_attempts SET status = 'closed' WHERE session_id = ? AND status = 'in_progress' AND puzzle_number < ?", [sessionId, num(n)]);
  },

  async ddClaimRound(sessionId, n, round, argument, { now = Date.now(), staleMs = 60_000, sinceMs } = {}) {
    if (sinceMs != null && erasedSince(sessionId, sinceMs)) return { claimed: false, inFlight: true, ageMs: 0 };
    const inserted = await execCount(
      `INSERT INTO daily_debate_rounds (session_id, puzzle_number, round, argument, fallback, state, claimed_at)
       VALUES (?, ?, ?, ?, 0, 'pending', ?) ON CONFLICT (session_id, puzzle_number, round) DO NOTHING`,
      [sessionId, num(n), num(round), String(argument), num(now)],
    );
    if (inserted > 0) return { claimed: true, claimedAt: num(now) };
    const r = await queryOne('SELECT * FROM daily_debate_rounds WHERE session_id = ? AND puzzle_number = ? AND round = ?', [sessionId, num(n), num(round)]);
    if (!r) return { claimed: false, inFlight: true, ageMs: 0 };
    if (r.state === 'done') return { claimed: false, done: ddRoundRow(r) };
    const age = num(now) - num(r.claimed_at);
    if (age < staleMs) return { claimed: false, inFlight: true, ageMs: age };
    // A claim left by a crash: take it over, if no one else just did.
    const took = await execCount(
      "UPDATE daily_debate_rounds SET claimed_at = ?, argument = ? WHERE session_id = ? AND puzzle_number = ? AND round = ? AND state = 'pending' AND claimed_at = ?",
      [num(now), String(argument), sessionId, num(n), num(round), num(r.claimed_at)],
    );
    return took > 0 ? { claimed: true, claimedAt: num(now) } : { claimed: false, inFlight: true, ageMs: 0 };
  },

  async ddReleaseRound(sessionId, n, round, claimedAt) {
    const k = await execCount(
      "DELETE FROM daily_debate_rounds WHERE session_id = ? AND puzzle_number = ? AND round = ? AND state = 'pending' AND claimed_at = ?",
      [sessionId, num(n), num(round), num(claimedAt)],
    );
    return k > 0;
  },

  async ddMarkUnder13(sessionId, n, now = Date.now()) {
    const k = await execCount(
      'UPDATE daily_debate_attempts SET under13_at = COALESCE(under13_at, ?) WHERE session_id = ? AND puzzle_number = ?',
      [num(now), sessionId, num(n)],
    );
    return k > 0;
  },

  async ddDeleteRounds(sessionId, n) {
    return execCount('DELETE FROM daily_debate_rounds WHERE session_id = ? AND puzzle_number = ?', [sessionId, num(n)]);
  },

  async ddCompleteRound(sessionId, n, round, claimedAt, r) {
    const k = await execCount(
      `UPDATE daily_debate_rounds SET state = 'done', rebuttal = ?, reason = ?, tile = ?, notice = ?, fallback = ?, well_done = ?, try_tomorrow = ?, completed_at = ?
       WHERE session_id = ? AND puzzle_number = ? AND round = ? AND state = 'pending' AND claimed_at = ?`,
      [r.rebuttal, r.reason, r.tile, r.notice || null, r.fallback ? 1 : 0, r.wellDone || null, r.tryTomorrow || null, num(r.completedAt || Date.now()),
        sessionId, num(n), num(round), num(claimedAt)],
    );
    return k > 0;
  },

  async ddUpdateAttempt(sessionId, n, expectedTiles, f) {
    const k = await execCount(
      `UPDATE daily_debate_attempts SET tiles = ?, fallback_rounds = ?, status = ?, score = ?, completed_at = ?
       WHERE session_id = ? AND puzzle_number = ? AND tiles = ?`,
      [f.tiles, num(f.fallbackRounds), f.status, f.score == null ? null : num(f.score), f.completedAt == null ? null : num(f.completedAt),
        sessionId, num(n), expectedTiles],
    );
    return k > 0;
  },

  async ddUseModelCall(sessionId, n, max) {
    const k = await execCount(
      'UPDATE daily_debate_attempts SET model_calls = model_calls + 1 WHERE session_id = ? AND puzzle_number = ? AND model_calls < ?',
      [sessionId, num(n), num(max)],
    );
    return k > 0;
  },

  // A gate refused before any request went out (lib/claudeCall's beginCall
  // threw a QuotaError): the slot bought nothing, so it is given back.
  async ddRefundModelCall(sessionId, n) {
    const k = await execCount(
      'UPDATE daily_debate_attempts SET model_calls = model_calls - 1 WHERE session_id = ? AND puzzle_number = ? AND model_calls > 0',
      [sessionId, num(n)],
    );
    return k > 0;
  },

  async ddRecordOutage(n, reason, now = Date.now()) {
    const k = await execCount(
      'INSERT INTO daily_debate_outages (puzzle_number, first_seen_at, reason) VALUES (?, ?, ?) ON CONFLICT (puzzle_number) DO NOTHING',
      [num(n), num(now), String(reason).slice(0, 32)],
    );
    return k > 0;
  },

  async ddOutageNumbers(fromN, toN) {
    const rows = await query('SELECT puzzle_number FROM daily_debate_outages WHERE puzzle_number >= ? AND puzzle_number <= ? ORDER BY puzzle_number', [num(fromN), num(toN)]);
    return rows.map((r) => num(r.puzzle_number));
  },

  async ddTally(day, event, client) {
    await query(
      `INSERT INTO daily_debate_tallies (day, event, client, count) VALUES (?, ?, ?, 1)
       ON CONFLICT (day, event, client) DO UPDATE SET count = daily_debate_tallies.count + 1`,
      [String(day), String(event), String(client)],
    );
    return true;
  },

  // Daily Debate retention: the transcript (rounds) like messages, the
  // attempts, outages and tallies like the ledger. The tables have composite
  // keys, so each batch is picked by a key column plus the time column.
  async purgeDailyDebateRoundsBefore(tsMs) {
    return execCount('DELETE FROM daily_debate_rounds WHERE claimed_at < ?', [num(tsMs)]);
  },
  async purgeDailyDebateAttemptsBefore(tsMs) {
    return execCount('DELETE FROM daily_debate_attempts WHERE started_at < ?', [num(tsMs)]);
  },
  async purgeDailyDebateOutagesBefore(tsMs) {
    return purgeBatched('purgeDailyDebateOutagesBefore', 'daily_debate_outages', 'puzzle_number', 'first_seen_at < ?', [num(tsMs)]);
  },
  async purgeDailyDebateTalliesBefore(tsMs) {
    return execCount('DELETE FROM daily_debate_tallies WHERE day < ?', [productDay.dayKey(num(tsMs))]);
  },

  // ─── Daily Debate admin numbers (PR F; lib/dailyDebateAdmin.js) ───
  // Raw aggregates only; lib/dailyDebateAdmin.buildStats turns them into
  // rates. Its own function (not part of getAdminStats), so the admin D1
  // funnel work there stays separate. Every value is a count or a sum: no
  // session id, side, argument or reply leaves this function.
  //
  //   ddAdminRaw({ fromN, toN, cohortFromN, days, fromDay, toDay }) →
  //     { puzzles:  [{ n, client, started, completed, closed, scoreSum,
  //                    rounds, green, yellow, gray, fallbackRounds,
  //                    reached: [r1..r5] }]   per (puzzle, surface);
  //                    client is 'ios' | 'mac' | 'web' (a NULL is 'ios', the
  //                    API's default)
  //       cohorts:  [{ n, client, cohort, back2, back7 }]   sessions whose
  //                    FIRST attempt (over the 400 days kept) is puzzle n,
  //                    by the surface of that first attempt; back2 = an
  //                    attempt on n + 1, back7 = an attempt on n + 7
  //       players:  number   distinct sessions with an attempt in [fromN, toN]
  //       activity: [{ idx, debateActive, debateOnly, debateActiveWeb, debateOnlyWeb, usd, webUsd, calls }]
  //                    per product day of `days` (STREAK_TZ, oldest first):
  //                    sessions with a debate model call, those whose only
  //                    activity that day was debate calls (no other ledger
  //                    activity, no lesson events), the …Web counts of those
  //                    with a website ('debate_web') call, and the debate spend
  //       tallies:  [{ day, event, client, count }]   fromDay..toDay
  //       outages:  [{ n, reason, firstSeenAt }] }
  async ddAdminRaw({ fromN, toN, cohortFromN, days, fromDay, toDay }) {
    const lo = num(fromN);
    const hi = num(toN);
    const surface = "COALESCE(client, 'ios')";
    const tileCount = (code) => `SUM(LENGTH(tiles) - LENGTH(REPLACE(tiles, '${code}', '')))`;
    const fallbackBits = [1, 2, 4, 8, 16].map((b) => `CASE WHEN (fallback_rounds & ${b}) <> 0 THEN 1 ELSE 0 END`).join(' + ');
    const reached = [1, 2, 3, 4, 5].map((k) => `SUM(CASE WHEN LENGTH(tiles) >= ${k} THEN 1 ELSE 0 END) AS r${k}`).join(', ');
    const puzzleRows = await query(
      `SELECT puzzle_number AS n, ${surface} AS client, COUNT(*) AS started,
              SUM(CASE WHEN status = 'complete' THEN 1 ELSE 0 END) AS completed,
              SUM(CASE WHEN status = 'closed' THEN 1 ELSE 0 END) AS closed,
              SUM(CASE WHEN status = 'complete' THEN COALESCE(score, 0) ELSE 0 END) AS score_sum,
              SUM(LENGTH(tiles)) AS rounds,
              ${tileCount('G')} AS green, ${tileCount('Y')} AS yellow, ${tileCount('X')} AS gray,
              SUM(${fallbackBits}) AS fallback_rounds,
              ${reached}
         FROM daily_debate_attempts
        WHERE puzzle_number >= ? AND puzzle_number <= ?
        GROUP BY puzzle_number, ${surface}`,
      [lo, hi],
    );
    const puzzles = puzzleRows.map((r) => ({
      n: num(r.n),
      client: r.client,
      started: num(r.started),
      completed: num(r.completed),
      closed: num(r.closed),
      scoreSum: num(r.score_sum),
      rounds: num(r.rounds),
      green: num(r.green),
      yellow: num(r.yellow),
      gray: num(r.gray),
      fallbackRounds: num(r.fallback_rounds),
      reached: [1, 2, 3, 4, 5].map((k) => num(r[`r${k}`])),
    }));

    // Equi-joins on the primary key: each LEFT JOIN matches at most one row.
    const cohortRows = await query(
      `WITH firsts AS (SELECT session_id, MIN(puzzle_number) AS first_n FROM daily_debate_attempts GROUP BY session_id)
       SELECT f.first_n AS n, COALESCE(a0.client, 'ios') AS client, COUNT(*) AS cohort,
              SUM(CASE WHEN a2.session_id IS NULL THEN 0 ELSE 1 END) AS back2,
              SUM(CASE WHEN a7.session_id IS NULL THEN 0 ELSE 1 END) AS back7
         FROM firsts f
         JOIN daily_debate_attempts a0 ON a0.session_id = f.session_id AND a0.puzzle_number = f.first_n
         LEFT JOIN daily_debate_attempts a2 ON a2.session_id = f.session_id AND a2.puzzle_number = f.first_n + 1
         LEFT JOIN daily_debate_attempts a7 ON a7.session_id = f.session_id AND a7.puzzle_number = f.first_n + 7
        WHERE f.first_n >= ? AND f.first_n <= ?
        GROUP BY f.first_n, COALESCE(a0.client, 'ios')`,
      [num(cohortFromN), hi],
    );
    const cohorts = cohortRows.map((r) => ({ n: num(r.n), client: r.client, cohort: num(r.cohort), back2: num(r.back2), back7: num(r.back7) }));

    const p = await queryOne('SELECT COUNT(DISTINCT session_id) AS n FROM daily_debate_attempts WHERE puzzle_number >= ? AND puzzle_number <= ?', [lo, hi]);
    const players = p ? num(p.n) : 0;

    let activity = [];
    if (Array.isArray(days) && days.length) {
      const dlo = days[0].start;
      const dhi = days[days.length - 1].end;
      const cte = `WITH ${daysCte(days)}`;
      // One row per (session, product day): dd is 1 for a debate call, 0
      // for any other activity (the same activity rule as DAU); web is 1
      // for a website debate call (kind 'debate_web'), so the web share of
      // debate DAU can be read apart from the apps'.
      const actRows = await query(
        `${cte},
         act AS (
           SELECT session_id, ts, CASE WHEN kind IN ('debate', 'debate_web') THEN 1 ELSE 0 END AS dd,
                  CASE WHEN kind = 'debate_web' THEN 1 ELSE 0 END AS web
             FROM usage WHERE ${ACTIVITY_USAGE_WHERE} AND ts >= ? AND ts < ?
           UNION ALL
           SELECT session_id, ts, 0 AS dd, 0 AS web FROM lesson_events WHERE ts >= ? AND ts < ?
         )
         SELECT y.idx AS idx, SUM(y.any_dd) AS debate_active, SUM(y.all_dd) AS debate_only,
                SUM(y.any_web) AS debate_active_web, SUM(y.all_dd * y.any_web) AS debate_only_web
           FROM (SELECT x.session_id AS session_id, x.idx AS idx, MAX(x.dd) AS any_dd, MIN(x.dd) AS all_dd, MAX(x.web) AS any_web
                   FROM (SELECT a.session_id AS session_id, ${dayIdxSql('a.ts')} AS idx, a.dd AS dd, a.web AS web
                           FROM act a ${dayJoinSql(days, 'a.ts')}) x
                  GROUP BY x.session_id, x.idx) y
          GROUP BY y.idx`,
        [dlo, dhi, dlo, dhi],
      );
      const spendRows = await query(
        `${cte}
         SELECT x.idx AS idx, COUNT(*) AS calls, COALESCE(SUM(x.cost), 0) AS usd,
                COALESCE(SUM(CASE WHEN x.kind = 'debate_web' THEN x.cost ELSE 0 END), 0) AS web_usd
           FROM (SELECT ${dayIdxSql('u.ts')} AS idx, u.cost_usd AS cost, u.kind AS kind
                   FROM usage u ${dayJoinSql(days, 'u.ts')}
                  WHERE u.kind IN ('debate', 'debate_web') AND u.status <> 'refused' AND u.ts >= ? AND u.ts < ?) x
          GROUP BY x.idx`,
        [dlo, dhi],
      );
      const byIdx = new Map();
      const slot = (idx) => {
        const i = num(idx);
        if (!byIdx.has(i)) byIdx.set(i, { idx: i, debateActive: 0, debateOnly: 0, debateActiveWeb: 0, debateOnlyWeb: 0, usd: 0, webUsd: 0, calls: 0 });
        return byIdx.get(i);
      };
      for (const r of actRows) {
        const s = slot(r.idx);
        s.debateActive = num(r.debate_active);
        s.debateOnly = num(r.debate_only);
        s.debateActiveWeb = num(r.debate_active_web);
        s.debateOnlyWeb = num(r.debate_only_web);
      }
      for (const r of spendRows) { const s = slot(r.idx); s.calls = num(r.calls); s.usd = num(r.usd); s.webUsd = num(r.web_usd); }
      activity = [...byIdx.values()].filter((s) => s.idx >= 0 && s.idx < days.length).sort((a, b) => a.idx - b.idx);
    }

    const tallyRows = fromDay && toDay
      ? await query('SELECT day, event, client, count FROM daily_debate_tallies WHERE day >= ? AND day <= ?', [String(fromDay), String(toDay)])
      : [];
    const tallies = tallyRows.map((r) => ({ day: r.day, event: r.event, client: r.client, count: num(r.count) }));

    const outageRows = await query('SELECT puzzle_number, first_seen_at, reason FROM daily_debate_outages WHERE puzzle_number >= ? AND puzzle_number <= ? ORDER BY puzzle_number', [lo, hi]);
    const outages = outageRows.map((r) => ({ n: num(r.puzzle_number), reason: r.reason, firstSeenAt: num(r.first_seen_at) }));

    return { puzzles, cohorts, players, activity, tallies, outages };
  },

  async inactiveSessionIds(beforeTsMs, limit = 200) {
    try {
      const lim = Math.round(Number(limit));
      const rows = await query(
        'SELECT session_id FROM sessions WHERE last_active < ? ORDER BY last_active ASC, session_id ASC LIMIT ?',
        [num(beforeTsMs), Number.isFinite(lim) && lim > 0 ? lim : 200],
      );
      return rows.map((r) => r.session_id);
    } catch (e) {
      logger.error({ err: e }, 'inactiveSessionIds failed');
      throw e;
    }
  },

  // ─── Practice jobs (lib/practice/jobs.js) ───
  // Every write but the insert is one conditional UPDATE, and says whether it
  // changed the row: only the process that holds the lease of a running job
  // can write to it, and a claim works only on a lease that is over.
  /** → true when the row is new; false when this request already made one. */
  async createPracticeJob({ jobId, sessionId, requestId, requested, request, owner, leaseUntil, deadlineAt, now }) {
    return (await execCount(
      `INSERT INTO practice_jobs (job_id, session_id, request_id, status, requested, request, lease_owner, lease_until, deadline_at, created_at, updated_at)
       VALUES (?, ?, ?, 'running', ?, ?, ?, ?, ?, ?, ?) ON CONFLICT (session_id, request_id) DO NOTHING`,
      [jobId, sessionId, requestId, requested, request, owner, leaseUntil, deadlineAt, now, now],
    )) > 0;
  },

  async getPracticeJob(jobId) {
    return practiceJobRow(await queryOne('SELECT * FROM practice_jobs WHERE job_id = ?', [jobId]));
  },

  async findPracticeJob(sessionId, requestId) {
    return practiceJobRow(await queryOne('SELECT * FROM practice_jobs WHERE session_id = ? AND request_id = ?', [sessionId, requestId]));
  },

  async claimPracticeJob(jobId, owner, now, leaseUntil) {
    return (await execCount(
      "UPDATE practice_jobs SET lease_owner = ?, lease_until = ?, updated_at = ? WHERE job_id = ? AND status = 'running' AND lease_until < ?",
      [owner, leaseUntil, now, jobId, now],
    )) > 0;
  },

  async renewPracticeJob(jobId, owner, leaseUntil) {
    return (await execCount(
      "UPDATE practice_jobs SET lease_until = ? WHERE job_id = ? AND lease_owner = ? AND status = 'running'",
      [leaseUntil, jobId, owner],
    )) > 0;
  },

  async releasePracticeJob(jobId, owner, turnUsed) {
    return (await execCount(
      "UPDATE practice_jobs SET lease_owner = NULL, lease_until = 0, turn_used = ? WHERE job_id = ? AND lease_owner = ? AND status = 'running'",
      [turnUsed ? 1 : 0, jobId, owner],
    )) > 0;
  },

  async savePracticeJob(jobId, owner, { items, dropped, turnUsed, leaseUntil, now }) {
    return (await execCount(
      "UPDATE practice_jobs SET items = ?, dropped = ?, turn_used = ?, lease_until = ?, updated_at = ? WHERE job_id = ? AND lease_owner = ? AND status = 'running'",
      [items, dropped, turnUsed ? 1 : 0, leaseUntil, now, jobId, owner],
    )) > 0;
  },

  async finishPracticeJob(jobId, owner, { status, error, crisis, now }) {
    return (await execCount(
      "UPDATE practice_jobs SET status = ?, error = ?, crisis = ?, request = NULL, lease_owner = NULL, lease_until = 0, updated_at = ? WHERE job_id = ? AND lease_owner = ? AND status = 'running'",
      [status, error, crisis ? 1 : 0, now, jobId, owner],
    )) > 0;
  },

  /** Any process may cancel, for the session that owns the job. */
  async cancelPracticeJob(jobId, sessionId, now) {
    return (await execCount(
      "UPDATE practice_jobs SET status = 'cancelled', request = NULL, lease_owner = NULL, lease_until = 0, updated_at = ? WHERE job_id = ? AND session_id = ? AND status = 'running'",
      [now, jobId, sessionId],
    )) > 0;
  },

  /** Running jobs nobody is working on, oldest first. */
  async idlePracticeJobs(now, limit) {
    const rows = await query("SELECT job_id FROM practice_jobs WHERE status = 'running' AND lease_until < ? ORDER BY created_at LIMIT ?", [now, limit]);
    return rows.map((r) => r.job_id);
  },

  // ─── Health ───
  // ping() → true when `SELECT 1` answers within 2 s, false otherwise (error
  // or timeout). Never throws — it exists for the health endpoint, which must
  // report a dead database rather than hang on it. A ping that times out is
  // left to finish in the background (its rejection is observed by the race,
  // so it can't become an unhandled rejection).
  async ping() {
    let timer;
    const timeout = new Promise((resolve) => { timer = setTimeout(() => resolve(false), 2000); });
    try {
      const ok = await Promise.race([
        (async () => { await query('SELECT 1'); return true; })(),
        timeout,
      ]);
      return ok === true;
    } catch (e) {
      logger.warn({ err: e }, 'db ping failed');
      return false;
    } finally {
      clearTimeout(timer);
    }
  },

  // ─── Right-to-erasure (audit P0-C) ───
  // Delete EVERYTHING keyed to one session, in a single transaction, so the
  // deletion promise on marketing/privacy.html ("Delete my data & start
  // over" erases everything tied to the session ID) is honored by code
  // rather than by hand-run SQL; tests/eraseEverything.test.js checks it
  // table by table. Children are removed before the sessions row
  // to satisfy the FK constraints. Gamification tables (progression, xp_ledger)
  // exist only when GAMIFICATION_ENABLED has run, and student_memory only
  // between a rollback to a pre-removal build and the next boot of this one
  // (initSchema drops it) — probe for those first so a DELETE against
  // a missing table never aborts the transaction. The usage ledger and the
  // lesson_events funnel are session-keyed too, so they are part of the
  // cascade. What the erased calls cost stays, as one total per product day
  // with nothing in it but the day and the dollars (erasedCosts): the day's
  // and the month's caps are read back from the ledger after a restart
  // (sumCostSince). Returns the per-table row counts for an auditable receipt.
  async deleteSession(sessionId) {
    // Child tables first (FK order), then the parent `sessions` row.
    const base = ['daily_debate_rounds', 'daily_debate_attempts', 'messages', 'images', 'reports', 'usage', 'lesson_events', 'curriculum_progress', 'practice_jobs'];
    const optional = ['xp_ledger', 'progression', 'student_memory'];
    noteErased(sessionId);

    if (USE_PG) {
      // A checkout that fails (Postgres unreachable, or every connection
      // busy past connectionTimeoutMillis) erased nothing. End this try in
      // the note, as a rollback does: left "running", it would make the
      // session's photos and reports count as erased for 10 minutes and drop
      // them. An earlier erasure that did succeed stays on record.
      let client;
      try {
        client = await pool.connect();
      } catch (e) {
        noteErasureEnded(sessionId, false);
        throw e;
      }
      let releaseErr;
      try {
        await client.query('BEGIN');
        // Lock the parent row first. Without it a child INSERT (a message, a
        // progress upsert) committed between the child DELETEs and the final
        // sessions DELETE fails that DELETE's FK check and the erasure 500s;
        // with it the child INSERT waits, then fails its own FK check.
        await client.query('SELECT 1 FROM sessions WHERE session_id = $1 FOR UPDATE', [sessionId]);
        const present = [];
        for (const t of optional) {
          const r = await client.query('SELECT to_regclass($1) AS reg', [t]);
          if (r.rows[0] && r.rows[0].reg) present.push(t);
        }
        const deleted = {};
        for (const t of [...present, ...base, 'sessions']) {
          const r = await client.query(`DELETE FROM ${t} WHERE session_id = $1${t === 'usage' ? ' RETURNING ts, cost_usd' : ''}`, [sessionId]);
          deleted[t] = r.rowCount;
          if (t !== 'usage') continue;
          for (const [day, usd] of erasedCosts(r.rows)) {
            const added = await client.query("UPDATE usage SET cost_usd = cost_usd + $1 WHERE kind = 'erased' AND ts = $2", [usd, day]);
            if (!added.rowCount) await client.query(`INSERT INTO usage ${ERASED_COLUMNS} VALUES ($1, 'erased', 'erased', $2, 'ok', 0)`, [day, usd]);
          }
        }
        await client.query('COMMIT');
        noteErasureEnded(sessionId, true);
        return { deleted, sessionExisted: (deleted.sessions || 0) > 0 };
      } catch (e) {
        // A failed ROLLBACK means the connection is broken: discard it
        // rather than hand it back to the pool.
        await client.query('ROLLBACK').catch((rbErr) => { releaseErr = rbErr; });
        noteErasureEnded(sessionId, false);
        throw e;
      } finally {
        client.release(releaseErr);
      }
    }

    // SQLite: better-sqlite3 transactions are synchronous + atomic.
    const existing = sqliteDb
      .prepare("SELECT name FROM sqlite_master WHERE type='table' AND name IN ('xp_ledger','progression')")
      .all()
      .map((r) => r.name);
    const order = [...existing, ...base, 'sessions'];
    const deleted = {};
    const txn = sqliteDb.transaction(() => {
      for (const t of order) {
        if (t === 'usage') {
          const rows = sqliteDb.prepare('DELETE FROM usage WHERE session_id = ? RETURNING ts, cost_usd').all(sessionId);
          deleted.usage = rows.length;
          for (const [day, usd] of erasedCosts(rows)) {
            const added = sqliteDb.prepare("UPDATE usage SET cost_usd = cost_usd + ? WHERE kind = 'erased' AND ts = ?").run(usd, day);
            if (!added.changes) sqliteDb.prepare(`INSERT INTO usage ${ERASED_COLUMNS} VALUES (?, 'erased', 'erased', ?, 'ok', 0)`).run(day, usd);
          }
          continue;
        }
        const info = sqliteDb.prepare(`DELETE FROM ${t} WHERE session_id = ?`).run(sessionId);
        deleted[t] = info.changes;
      }
    });
    try {
      txn();
    } catch (e) {
      noteErasureEnded(sessionId, false);
      throw e;
    }
    noteErasureEnded(sessionId, true);
    return { deleted, sessionExisted: (deleted.sessions || 0) > 0 };
  },

  async getMessages(sessionId, limit = 50, { kind } = {}) {
    // Most RECENT N messages, returned in chronological order. ORDER BY ASC
    // with LIMIT would pin the window to the FIRST N rows ever saved, freezing
    // the model's context once a session outgrows the limit. The `id DESC`
    // tie-break keeps same-millisecond user/assistant pairs ordered correctly.
    // The optional `kind` filter narrows the window to one class of turn
    // (see the Messages contract above saveMessage).
    let sql = 'SELECT role, content FROM messages WHERE session_id = ?';
    const params = [sessionId];
    if (kind != null) { sql += ' AND kind = ?'; params.push(String(kind)); }
    sql += ' ORDER BY timestamp DESC, id DESC LIMIT ?';
    params.push(limit);
    const rows = await query(sql, params);
    return rows.reverse();
  },

  // NOTE: there is deliberately no cross-session reader here. An old
  // getPastSessions() queried OTHER users' sessions as a "memory" fallback and
  // leaked one student's conversation into another's context.

  // One indexed row, the columns GET /api/session reads. (It used to add a
  // COUNT(DISTINCT) over every session, on every app launch, that nothing read.)
  async getSessionStats(sessionId) {
    const session = await queryOne('SELECT streak, last_session_date, message_count, mode FROM sessions WHERE session_id = ?', [sessionId]);
    return { session };
  },

  async getAllSessionIds() {
    const rows = await query('SELECT session_id FROM sessions ORDER BY last_active DESC');
    return rows.map(r => r.session_id);
  },

  async getSessionState(sessionId) {
    return await queryOne('SELECT mode, unlocked, test_state, message_count FROM sessions WHERE session_id = ?', [sessionId]);
  },

  async setMode(sessionId, mode) {
    await query('UPDATE sessions SET mode = ? WHERE session_id = ?', [mode, sessionId]);
  },

  async updateStreak(sessionId) {
    const r = await queryOne('SELECT streak, last_session_date FROM sessions WHERE session_id = ?', [sessionId]);
    if (!r) return 1;
    const today = streakDay();
    if (r.last_session_date === today) return r.streak || 1;
    let newStreak = 1;
    if (r.last_session_date) {
      // Both strings are YYYY-MM-DD, which Date.parse reads as UTC midnight —
      // so the diff is an exact day count and DST never skews it.
      const diffDays = Math.round((Date.parse(today) - Date.parse(r.last_session_date)) / 86400000);
      newStreak = diffDays <= 2 ? (r.streak || 1) + 1 : 1;
    }
    await query('UPDATE sessions SET streak = ?, last_session_date = ? WHERE session_id = ?', [newStreak, today, sessionId]);
    return newStreak;
  },

  async getStreakData(sessionId) {
    const r = await queryOne('SELECT streak, last_session_date, topics, message_count, unlocked FROM sessions WHERE session_id = ?', [sessionId]);
    return {
      streak: r?.streak || 1,
      lastDate: r?.last_session_date,
      topics: (() => { try { return JSON.parse(r?.topics || '[]'); } catch(e){ return []; } })(),
      messageCount: r?.message_count || 0,
      unlocked: !!(r?.unlocked),
    };
  },

  // display_name / student_name are never written any more (the widget stopped
  // asking, and scrubLegacyNames() nulls what was stored). The columns stay
  // only because dropping columns is awkward on SQLite.

  async getEventsFromDB() {
    const row = await queryOne('SELECT data FROM events WHERE id = 1');
    if (!row) return null;
    try { return JSON.parse(row.data); } catch(e) { return null; }
  },

  async setEventsInDB(data) {
    const json = JSON.stringify(data);
    const now = Date.now();
    if (USE_PG) {
      await pool.query(
        'INSERT INTO events (id, data, updated_at) VALUES (1, $1, $2) ON CONFLICT (id) DO UPDATE SET data = $1, updated_at = $2',
        [json, now]
      );
    } else {
      sqliteDb.prepare('INSERT INTO events (id, data, updated_at) VALUES (1, ?, ?) ON CONFLICT(id) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at').run(json, now);
    }
  },

  async getEventsUpdatedAt() {
    const row = await queryOne('SELECT updated_at FROM events WHERE id = 1');
    // pg returns BIGINT as a string; admin.html does new Date(updatedAt).
    return row ? num(row.updated_at) : null;
  },

  // ─────────────────────────────────────────────────────────────────────────
  // Standby gamification (mascot: Mercury) — STANDBY / FLAG-GATED.
  //
  // These tables and helpers exist for the gamification feature flag
  // (GAMIFICATION_ENABLED). `ensureGamificationSchema()` is called from
  // server.js ONLY when that flag is on, so with the flag off — the default and
  // production — the tables are never created and the live schema is
  // byte-identical to before. The helpers below are likewise only reached from
  // the flag-gated /api/progression/* routes.
  //
  // LEVEL ≠ RANK: `progression.rank` is a PLACEHOLDER column. No code here (or
  // anywhere in Phase 1) derives it from xp/level/streak. It defaults to
  // 'copper' at row creation and is never recomputed until the separate
  // Phase-2 competency engine owns it. `updateProgression` deliberately omits
  // it. The canonical production migration is migrations/001_gamification.sql.
  // ─────────────────────────────────────────────────────────────────────────

  async ensureGamificationSchema() {
    if (USE_PG) {
      await pool.query(`
        CREATE TABLE IF NOT EXISTS progression (
          session_id TEXT PRIMARY KEY REFERENCES sessions(session_id),
          xp INTEGER NOT NULL DEFAULT 0,
          level INTEGER NOT NULL DEFAULT 1,
          current_streak INTEGER NOT NULL DEFAULT 0,
          longest_streak INTEGER NOT NULL DEFAULT 0,
          last_active_date TEXT DEFAULT NULL,
          rank TEXT NOT NULL DEFAULT 'copper',
          created_at BIGINT NOT NULL,
          updated_at BIGINT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS xp_ledger (
          id SERIAL PRIMARY KEY,
          session_id TEXT NOT NULL REFERENCES sessions(session_id),
          amount INTEGER NOT NULL,
          reason TEXT NOT NULL,
          source_type TEXT NOT NULL,
          source_id TEXT DEFAULT NULL,
          session_ref TEXT DEFAULT NULL,
          metadata TEXT DEFAULT NULL,
          created_at BIGINT NOT NULL
        );
        CREATE UNIQUE INDEX IF NOT EXISTS idx_xp_ledger_idem ON xp_ledger(session_id, source_type, source_id);
        CREATE INDEX IF NOT EXISTS idx_xp_ledger_session ON xp_ledger(session_id, reason, created_at);
      `);
    } else {
      sqliteDb.exec(`
        CREATE TABLE IF NOT EXISTS progression (
          session_id TEXT PRIMARY KEY,
          xp INTEGER NOT NULL DEFAULT 0,
          level INTEGER NOT NULL DEFAULT 1,
          current_streak INTEGER NOT NULL DEFAULT 0,
          longest_streak INTEGER NOT NULL DEFAULT 0,
          last_active_date TEXT DEFAULT NULL,
          rank TEXT NOT NULL DEFAULT 'copper',
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          FOREIGN KEY (session_id) REFERENCES sessions(session_id)
        );
        CREATE TABLE IF NOT EXISTS xp_ledger (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          session_id TEXT NOT NULL,
          amount INTEGER NOT NULL,
          reason TEXT NOT NULL,
          source_type TEXT NOT NULL,
          source_id TEXT DEFAULT NULL,
          session_ref TEXT DEFAULT NULL,
          metadata TEXT DEFAULT NULL,
          created_at INTEGER NOT NULL,
          FOREIGN KEY (session_id) REFERENCES sessions(session_id)
        );
        CREATE UNIQUE INDEX IF NOT EXISTS idx_xp_ledger_idem ON xp_ledger(session_id, source_type, source_id);
        CREATE INDEX IF NOT EXISTS idx_xp_ledger_session ON xp_ledger(session_id, reason, created_at);
      `);
    }
  },

  // Create the progression row if absent. `rank` is seeded to its placeholder
  // 'copper' here and never touched again by Phase-1 code.
  async ensureProgression(sessionId, now = Date.now()) {
    if (USE_PG) {
      await pool.query(
        `INSERT INTO progression (session_id, xp, level, current_streak, longest_streak, last_active_date, rank, created_at, updated_at)
         VALUES ($1, 0, 1, 0, 0, NULL, 'copper', $2, $2)
         ON CONFLICT (session_id) DO NOTHING`,
        [sessionId, now],
      );
    } else {
      sqliteDb.prepare(
        `INSERT OR IGNORE INTO progression (session_id, xp, level, current_streak, longest_streak, last_active_date, rank, created_at, updated_at)
         VALUES (?, 0, 1, 0, 0, NULL, 'copper', ?, ?)`
      ).run(sessionId, now, now);
    }
  },

  async getProgression(sessionId) {
    return await queryOne(
      'SELECT session_id, xp, level, current_streak, longest_streak, last_active_date, rank, created_at, updated_at FROM progression WHERE session_id = ?',
      [sessionId],
    );
  },

  // Persist a recomputed XP total + Level. Intentionally does NOT write `rank`
  // — keeping the engagement track (xp/level) and the credential track (rank)
  // strictly separate.
  async updateProgression(sessionId, { xp, level, updatedAt = Date.now() }) {
    await query('UPDATE progression SET xp = ?, level = ?, updated_at = ? WHERE session_id = ?', [xp, level, updatedAt, sessionId]);
  },

  // Maintain the progression streak columns (current_streak / longest_streak /
  // last_active_date) — nothing else ever writes them, so without this the
  // /api/progression payload reports streak 0 forever. Day boundary is the UTC
  // calendar date, matching the XP service's startOfUtcDay convention
  // (lib/gamification/xp.js). Same day → no-op; yesterday → extend; any longer
  // gap → reset to 1. Called from /api/progression/event on every XP event.
  async touchProgressionStreak(sessionId, now = Date.now()) {
    const row = await queryOne('SELECT current_streak, longest_streak, last_active_date FROM progression WHERE session_id = ?', [sessionId]);
    if (!row) return;
    const today = new Date(now).toISOString().slice(0, 10);
    if (row.last_active_date === today) return;
    const diffDays = row.last_active_date
      ? Math.round((Date.parse(today) - Date.parse(row.last_active_date)) / 86400000)
      : Infinity;
    const current = diffDays === 1 ? (Number(row.current_streak) || 0) + 1 : 1;
    const longest = Math.max(Number(row.longest_streak) || 0, current);
    await query('UPDATE progression SET current_streak = ?, longest_streak = ?, last_active_date = ?, updated_at = ? WHERE session_id = ?', [current, longest, today, now, sessionId]);
  },

  // Append one awarded event to the ledger. Idempotency is enforced by the
  // unique index on (session_id, source_type, source_id): a replay of a
  // structural event is a no-op. Returns { inserted } so the caller can tell an
  // award from a deduped replay. Branches on the driver because each expresses
  // "insert-or-skip + did-it-insert" differently.
  async recordXpEvent({ sessionId, amount, reason, sourceType, sourceId, sessionRef, metadata, createdAt }) {
    if (USE_PG) {
      const res = await pool.query(
        `INSERT INTO xp_ledger (session_id, amount, reason, source_type, source_id, session_ref, metadata, created_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
         ON CONFLICT (session_id, source_type, source_id) DO NOTHING
         RETURNING id`,
        [sessionId, amount, reason, sourceType, sourceId ?? null, sessionRef ?? null, metadata ?? null, createdAt],
      );
      return { inserted: res.rows.length > 0, ledgerId: res.rows[0] ? res.rows[0].id : null };
    } else {
      const info = sqliteDb.prepare(
        `INSERT OR IGNORE INTO xp_ledger (session_id, amount, reason, source_type, source_id, session_ref, metadata, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`
      ).run(sessionId, amount, reason, sourceType, sourceId ?? null, sessionRef ?? null, metadata ?? null, createdAt);
      return { inserted: info.changes === 1, ledgerId: info.lastInsertRowid != null ? Number(info.lastInsertRowid) : null };
    }
  },

  // Count prior awards of a reason for caps / diminishing returns. Optional
  // filters: `sinceTs` (created_at >= ts, for per-day + rolling-window) and
  // `sessionRef` (per activity-session cap).
  async countXpEvents(sessionId, reason, { sinceTs = null, sessionRef = null } = {}) {
    let sql = 'SELECT COUNT(*) AS c FROM xp_ledger WHERE session_id = ? AND reason = ?';
    const params = [sessionId, reason];
    if (sinceTs != null) { sql += ' AND created_at >= ?'; params.push(sinceTs); }
    if (sessionRef != null) { sql += ' AND session_ref = ?'; params.push(sessionRef); }
    const r = await queryOne(sql, params);
    return r ? Number(r.c) : 0;
  },

  // The append-only ledger is the source of truth for total XP.
  async sumXp(sessionId) {
    const r = await queryOne('SELECT COALESCE(SUM(amount), 0) AS s FROM xp_ledger WHERE session_id = ?', [sessionId]);
    return r ? Number(r.s) : 0;
  },

  async getRecentXpEvents(sessionId, limit = 10) {
    const rows = await query(
      'SELECT amount, reason, source_type, source_id, created_at FROM xp_ledger WHERE session_id = ? ORDER BY created_at DESC LIMIT ?',
      [sessionId, limit],
    );
    // pg returns BIGINT as a string; /api/progression/me hands it out as `at`.
    return rows.map((r) => ({ ...r, amount: num(r.amount), created_at: num(r.created_at) }));
  },
};
