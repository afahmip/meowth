CREATE TABLE IF NOT EXISTS transaction_amounts (
	id INTEGER PRIMARY KEY AUTOINCREMENT,
	transaction_id INTEGER NOT NULL REFERENCES transactions(id),
	currency TEXT NOT NULL,
	amount REAL NOT NULL,
	created_at TEXT NOT NULL DEFAULT (datetime('now')),
	deleted_at TEXT
);

CREATE INDEX IF NOT EXISTS idx_transaction_amounts_transaction ON transaction_amounts(transaction_id)
