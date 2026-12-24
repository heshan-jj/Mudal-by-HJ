CREATE TABLE IF NOT EXISTS accounts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    bank_key TEXT NOT NULL,
    name TEXT NOT NULL,
    account_hint TEXT,
    account_type TEXT NOT NULL CHECK (account_type IN ('savings', 'current', 'cash')),
    balance_minor INTEGER NOT NULL DEFAULT 0,
    balance_updated_at INTEGER,
    color_hex TEXT,
    is_archived INTEGER NOT NULL DEFAULT 0,
    merged_into_id INTEGER REFERENCES accounts(id)
);

CREATE TABLE IF NOT EXISTS sms_templates (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    sender_pattern TEXT NOT NULL,
    name TEXT NOT NULL,
    direction TEXT NOT NULL CHECK (direction IN ('expense', 'income', 'transfer')),
    anchors_json TEXT NOT NULL,
    regex_override TEXT,
    priority INTEGER NOT NULL DEFAULT 0,
    is_builtin INTEGER NOT NULL DEFAULT 0,
    is_enabled INTEGER NOT NULL DEFAULT 1,
    sample_body TEXT,
    created_at INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS unparsed_sms (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    sender TEXT NOT NULL,
    body TEXT NOT NULL,
    received_at INTEGER NOT NULL,
    sms_hash TEXT NOT NULL UNIQUE,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'parsed', 'ignored'))
);

CREATE TABLE IF NOT EXISTS categories (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    icon_key TEXT,
    color_hex TEXT,
    is_income INTEGER NOT NULL DEFAULT 0,
    is_system INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS subscriptions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    merchant_key TEXT NOT NULL,
    display_name TEXT NOT NULL,
    amount_minor INTEGER NOT NULL,
    cadence TEXT NOT NULL CHECK (cadence IN ('weekly', 'monthly', 'quarterly', 'yearly')),
    next_due_at INTEGER,
    account_id INTEGER REFERENCES accounts(id),
    category_id INTEGER REFERENCES categories(id),
    status TEXT NOT NULL DEFAULT 'candidate' CHECK (status IN ('candidate', 'active', 'paused', 'dismissed')),
    last_paid_at INTEGER
);

CREATE TABLE IF NOT EXISTS transactions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    account_id INTEGER NOT NULL REFERENCES accounts(id),
    direction TEXT NOT NULL CHECK (direction IN ('expense', 'income', 'transfer')),
    amount_minor INTEGER NOT NULL,
    merchant TEXT NOT NULL,
    raw_merchant TEXT,
    category_id INTEGER REFERENCES categories(id),
    category_source TEXT NOT NULL DEFAULT 'auto' CHECK (category_source IN ('manual', 'rule', 'raw_sms', 'subscription', 'auto')),
    labels_json TEXT NOT NULL DEFAULT '[]',
    balance_after_minor INTEGER,
    occurred_at INTEGER NOT NULL,
    source TEXT NOT NULL CHECK (source IN ('sms', 'manual')),
    sms_hash TEXT UNIQUE,
    template_id INTEGER REFERENCES sms_templates(id),
    transfer_pair_id TEXT,
    subscription_id INTEGER REFERENCES subscriptions(id),
    notes TEXT,
    is_excluded INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS rules (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    match_field TEXT NOT NULL,
    match_pattern TEXT NOT NULL,
    direction_filter TEXT CHECK (direction_filter IS NULL OR direction_filter IN ('expense', 'income', 'transfer')),
    min_amount_minor INTEGER,
    max_amount_minor INTEGER,
    set_category_id INTEGER REFERENCES categories(id),
    set_merchant TEXT,
    add_labels_json TEXT NOT NULL DEFAULT '[]',
    priority INTEGER NOT NULL DEFAULT 0,
    is_enabled INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE IF NOT EXISTS budgets (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    period TEXT NOT NULL CHECK (period IN ('weekly', 'monthly', 'one_off')),
    limit_minor INTEGER NOT NULL,
    category_ids_json TEXT NOT NULL DEFAULT '[]',
    account_ids_json TEXT NOT NULL DEFAULT '[]',
    start_at INTEGER,
    end_at INTEGER,
    is_enabled INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE IF NOT EXISTS goals (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    target_minor INTEGER NOT NULL,
    current_minor INTEGER NOT NULL DEFAULT 0,
    target_date INTEGER,
    linked_account_id INTEGER REFERENCES accounts(id),
    icon_key TEXT,
    color_hex TEXT,
    is_completed INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS goal_contributions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    goal_id INTEGER NOT NULL REFERENCES goals(id) ON DELETE CASCADE,
    amount_minor INTEGER NOT NULL,
    note TEXT,
    created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS settings (
    key TEXT PRIMARY KEY,
    value_json TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_transactions_occurred_at ON transactions(occurred_at);
CREATE INDEX IF NOT EXISTS idx_transactions_account_id ON transactions(account_id);
CREATE INDEX IF NOT EXISTS idx_transactions_sms_hash ON transactions(sms_hash);
CREATE INDEX IF NOT EXISTS idx_transactions_transfer_pair_id ON transactions(transfer_pair_id);
