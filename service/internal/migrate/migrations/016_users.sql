CREATE TABLE IF NOT EXISTS users (
	id INTEGER PRIMARY KEY AUTOINCREMENT,
	name TEXT NOT NULL UNIQUE,
	created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

INSERT OR IGNORE INTO users (name) VALUES ('Fahmi'), ('Salsa');

ALTER TABLE transactions ADD COLUMN created_by INTEGER REFERENCES users(id);
ALTER TABLE analyzed_receipt_images ADD COLUMN created_by INTEGER REFERENCES users(id);
ALTER TABLE analyzed_receipt_emails ADD COLUMN created_by INTEGER REFERENCES users(id);
ALTER TABLE receipt_jobs ADD COLUMN created_by INTEGER REFERENCES users(id);

-- Everything recorded before users existed was entered by its sole owner.
UPDATE transactions SET created_by = (SELECT id FROM users WHERE name = 'Fahmi') WHERE created_by IS NULL;
UPDATE analyzed_receipt_images SET created_by = (SELECT id FROM users WHERE name = 'Fahmi') WHERE created_by IS NULL;
UPDATE analyzed_receipt_emails SET created_by = (SELECT id FROM users WHERE name = 'Fahmi') WHERE created_by IS NULL;
UPDATE receipt_jobs SET created_by = (SELECT id FROM users WHERE name = 'Fahmi') WHERE created_by IS NULL
