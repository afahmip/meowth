CREATE TABLE IF NOT EXISTS budget_plans (
	id INTEGER PRIMARY KEY AUTOINCREMENT,
	name TEXT NOT NULL,
	notes TEXT NOT NULL DEFAULT '',
	currency TEXT NOT NULL,
	created_by INTEGER REFERENCES users(id),
	created_at TEXT NOT NULL DEFAULT (datetime('now')),
	updated_at TEXT NOT NULL DEFAULT (datetime('now')),
	deleted_at TEXT
);

-- amount is the price of one unit in the plan's currency. position keeps the order the items were entered in.
CREATE TABLE IF NOT EXISTS budget_plan_items (
	id INTEGER PRIMARY KEY AUTOINCREMENT,
	plan_id INTEGER NOT NULL REFERENCES budget_plans(id),
	description TEXT NOT NULL,
	amount REAL NOT NULL,
	quantity INTEGER NOT NULL DEFAULT 1,
	category_id INTEGER REFERENCES categories(id),
	position INTEGER NOT NULL DEFAULT 0,
	created_at TEXT NOT NULL DEFAULT (datetime('now')),
	deleted_at TEXT
);

CREATE INDEX IF NOT EXISTS idx_budget_plan_items_plan ON budget_plan_items(plan_id)
