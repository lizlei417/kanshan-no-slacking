CREATE TABLE IF NOT EXISTS answer_gate (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  day TEXT NOT NULL DEFAULT '',
  calls INTEGER NOT NULL DEFAULT 0,
  lease TEXT NOT NULL DEFAULT '',
  lease_until INTEGER NOT NULL DEFAULT 0
);
INSERT OR IGNORE INTO answer_gate(id) VALUES (1);

CREATE TABLE IF NOT EXISTS answer_clients (
  fingerprint TEXT PRIMARY KEY,
  expires INTEGER NOT NULL,
  used INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS answer_clients_expires ON answer_clients(expires);
