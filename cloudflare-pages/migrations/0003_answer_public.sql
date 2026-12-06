-- V0.7.1 opens AI answers to every visitor. Product-side usage caps are removed:
-- no service-wide daily attempt cap, no per-user/device/IP cap, no per-source rate
-- limit, and no reserved free-allowance line. The official allowance is used in full.
--
-- Track in-flight requests for quota coordination. Legacy tables remain so the
-- previous Pages deployment can be restored without rebuilding its schema.
CREATE TABLE IF NOT EXISTS answer_slots (
  lease TEXT PRIMARY KEY,
  expires INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS answer_slots_expires ON answer_slots(expires);
