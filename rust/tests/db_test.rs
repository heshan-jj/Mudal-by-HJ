use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};

use moneyyyy_core::db::{open_encrypted, open_in_memory_for_test};
use moneyyyy_core::error::CoreError;

static COUNTER: AtomicU64 = AtomicU64::new(1);

struct TempDbGuard {
    path: PathBuf,
}

impl TempDbGuard {
    fn new(label: &str) -> Self {
        let id = COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "moneyyyy_db_test_{}_{}_{}.db",
            label,
            std::process::id(),
            id
        ));
        let guard = Self { path };
        guard.cleanup();
        guard
    }

    fn path_str(&self) -> &str {
        self.path.to_str().expect("temp path should be valid UTF-8")
    }

    fn cleanup(&self) {
        let _ = std::fs::remove_file(&self.path);
        let wal = PathBuf::from(format!("{}-wal", self.path.display()));
        let shm = PathBuf::from(format!("{}-shm", self.path.display()));
        let _ = std::fs::remove_file(wal);
        let _ = std::fs::remove_file(shm);
    }
}

impl Drop for TempDbGuard {
    fn drop(&mut self) {
        self.cleanup();
    }
}

#[test]
fn encrypted_roundtrip_and_wrong_key_rejected() {
    let guard = TempDbGuard::new("enc");
    let key_a = [0x11u8; 32];
    let key_b = [0x22u8; 32];
    let short_key = [0x33u8; 16];

    assert!(matches!(
        open_encrypted(guard.path_str(), &short_key),
        Err(CoreError::Crypto(_))
    ));

    {
        let db = open_encrypted(guard.path_str(), &key_a).expect("open with key_a");
        db.with_conn(|conn| {
            conn.execute(
                "INSERT INTO accounts (bank_key, name, account_hint, account_type, balance_minor)
                 VALUES (?1, ?2, ?3, ?4, ?5)",
                rusqlite::params!["hnb", "HNB Savings", "**7812", "savings", 345_000i64],
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;
            Ok(())
        })
        .expect("insert account");
    }

    let raw_bytes = std::fs::read(&guard.path).expect("encrypted db file exists");
    assert!(
        !raw_bytes.starts_with(b"SQLite format 3"),
        "database file header must be encrypted, not plaintext SQLite"
    );

    {
        let db = open_encrypted(guard.path_str(), &key_a).expect("reopen with key_a");
        let (name, balance): (String, i64) = db
            .with_conn(|conn| {
                conn.query_row(
                    "SELECT name, balance_minor FROM accounts WHERE bank_key = 'hnb'",
                    [],
                    |row| Ok((row.get(0)?, row.get(1)?)),
                )
                .map_err(|e| CoreError::Db(e.to_string()))
            })
            .expect("read account back");
        assert_eq!(name, "HNB Savings");
        assert_eq!(balance, 345_000);
    }

    let wrong = open_encrypted(guard.path_str(), &key_b);
    assert!(
        matches!(wrong, Err(CoreError::Crypto(_))),
        "reopening with wrong key must fail eagerly with CoreError::Crypto"
    );
}

#[test]
fn migrations_and_seeds_are_idempotent() {
    let guard = TempDbGuard::new("migrate");
    let key = [0x44u8; 32];

    for _ in 0..2 {
        let db = open_encrypted(guard.path_str(), &key).expect("open encrypted db");
        let (version, cat_count, fk_enabled): (i64, i64, i64) = db
            .with_conn(|conn| {
                let version: i64 = conn
                    .query_row("PRAGMA user_version;", [], |r| r.get(0))
                    .map_err(|e| CoreError::Db(e.to_string()))?;
                let cat_count: i64 = conn
                    .query_row("SELECT COUNT(*) FROM categories;", [], |r| r.get(0))
                    .map_err(|e| CoreError::Db(e.to_string()))?;
                let fk_enabled: i64 = conn
                    .query_row("PRAGMA foreign_keys;", [], |r| r.get(0))
                    .map_err(|e| CoreError::Db(e.to_string()))?;
                Ok((version, cat_count, fk_enabled))
            })
            .expect("query schema metadata");

        assert_eq!(version, 2);
        assert_eq!(cat_count, 14);
        assert_eq!(fk_enabled, 1);
    }

    let db = open_encrypted(guard.path_str(), &key).expect("reopen for fk test");
    let fk_res = db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO transactions (account_id, direction, amount_minor, merchant, occurred_at, source)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            rusqlite::params![9999i64, "expense", 10_000i64, "Test", 1_700_000_000_000i64, "manual"],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(())
    });
    assert!(
        matches!(fk_res, Err(CoreError::Db(_))),
        "inserting transaction for nonexistent account_id must fail foreign key check"
    );
}

#[test]
fn account_type_rejects_credit_card() {
    let db = open_in_memory_for_test();

    let cc_res = db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO accounts (bank_key, name, account_type) VALUES ('sampath', 'Visa', 'credit_card')",
            [],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(())
    });
    assert!(
        matches!(cc_res, Err(CoreError::Db(_))),
        "credit_card account_type must be rejected by CHECK constraint"
    );

    db.with_conn(|conn| {
        for (i, acct_type) in ["savings", "current", "cash"].iter().enumerate() {
            conn.execute(
                "INSERT INTO accounts (bank_key, name, account_type) VALUES (?1, ?2, ?3)",
                rusqlite::params![format!("bank_{i}"), format!("Acct {i}"), acct_type],
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;
        }
        Ok(())
    })
    .expect("savings, current, and cash account types should succeed");
}

#[test]
fn v1_to_v2_migration_adds_category_source_and_backfills_manual_rows() {
    let guard = TempDbGuard::new("v1_to_v2");
    let key = [0x55u8; 32];
    let mut hex_key = String::new();
    for b in key {
        use std::fmt::Write as _;
        let _ = write!(&mut hex_key, "{:02x}", b);
    }

    // Create an encrypted v1 database without transactions.category_source.
    {
        let conn = rusqlite::Connection::open(guard.path_str()).expect("open raw v1 db");
        conn.execute_batch(&format!(
            "PRAGMA key = \"x'{hex_key}'\";
             CREATE TABLE accounts (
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
             CREATE TABLE categories (
                 id INTEGER PRIMARY KEY AUTOINCREMENT,
                 name TEXT NOT NULL UNIQUE,
                 icon_key TEXT,
                 color_hex TEXT,
                 is_income INTEGER NOT NULL DEFAULT 0,
                 is_system INTEGER NOT NULL DEFAULT 0
             );
             CREATE TABLE subscriptions (
                 id INTEGER PRIMARY KEY AUTOINCREMENT,
                 merchant_key TEXT NOT NULL,
                 display_name TEXT NOT NULL,
                 amount_minor INTEGER NOT NULL,
                 cadence TEXT NOT NULL,
                 next_due_at INTEGER,
                 account_id INTEGER REFERENCES accounts(id),
                 category_id INTEGER REFERENCES categories(id),
                 status TEXT NOT NULL DEFAULT 'candidate',
                 last_paid_at INTEGER
             );
             CREATE TABLE sms_templates (
                 id INTEGER PRIMARY KEY AUTOINCREMENT,
                 sender_pattern TEXT NOT NULL,
                 name TEXT NOT NULL,
                 direction TEXT NOT NULL,
                 anchors_json TEXT NOT NULL,
                 regex_override TEXT,
                 priority INTEGER NOT NULL DEFAULT 0,
                 is_builtin INTEGER NOT NULL DEFAULT 0,
                 is_enabled INTEGER NOT NULL DEFAULT 1,
                 sample_body TEXT,
                 created_at INTEGER NOT NULL DEFAULT 0
             );
             CREATE TABLE transactions (
                 id INTEGER PRIMARY KEY AUTOINCREMENT,
                 account_id INTEGER NOT NULL REFERENCES accounts(id),
                 direction TEXT NOT NULL CHECK (direction IN ('expense', 'income', 'transfer')),
                 amount_minor INTEGER NOT NULL,
                 merchant TEXT NOT NULL,
                 raw_merchant TEXT,
                 category_id INTEGER REFERENCES categories(id),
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
             INSERT INTO accounts (bank_key, name, account_type) VALUES ('CASH', 'Cash', 'cash');
             INSERT INTO categories (name, is_income, is_system) VALUES ('Groceries', 0, 1);
             INSERT INTO categories (name, is_income, is_system) VALUES ('Uncategorized', 0, 1);
             INSERT INTO transactions (account_id, direction, amount_minor, merchant, category_id, occurred_at, source)
                 VALUES (1, 'expense', 1000, 'Manual Groceries', 1, 1000, 'manual');
             INSERT INTO transactions (account_id, direction, amount_minor, merchant, category_id, occurred_at, source)
                 VALUES (1, 'expense', 2000, 'Manual Uncat', 2, 2000, 'manual');
             INSERT INTO transactions (account_id, direction, amount_minor, merchant, category_id, occurred_at, source)
                 VALUES (1, 'expense', 3000, 'Sms Groceries', 1, 3000, 'sms');
             PRAGMA user_version = 1;"
        ))
        .expect("seed v1 schema");
    }

    // Reopen through open_encrypted to trigger v1 -> v2 migration.
    let db = open_encrypted(guard.path_str(), &key).expect("open & migrate v1 -> v2");
    db.with_conn(|conn| {
        let ver: i64 = conn
            .query_row("PRAGMA user_version;", [], |r| r.get(0))
            .map_err(|e| CoreError::Db(e.to_string()))?;
        assert_eq!(ver, 2);

        let src_for = |merchant: &str| -> String {
            conn.query_row(
                "SELECT category_source FROM transactions WHERE merchant = ?1",
                rusqlite::params![merchant],
                |r| r.get(0),
            )
            .unwrap()
        };
        assert_eq!(src_for("Manual Groceries"), "manual");
        assert_eq!(src_for("Manual Uncat"), "auto");
        assert_eq!(src_for("Sms Groceries"), "auto");

        // CHECK constraint must reject bogus category_source.
        let bad = conn.execute(
            "INSERT INTO transactions (account_id, direction, amount_minor, merchant, occurred_at, source, category_source)
             VALUES (1, 'expense', 500, 'Bad', 4000, 'manual', 'bogus')",
            [],
        );
        assert!(bad.is_err());
        Ok(())
    })
    .expect("verify migrated db");
}

#[test]
fn v1_to_v2_migration_backfills_manual_rows_when_uncategorized_missing() {
    let guard = TempDbGuard::new("v1_to_v2_no_uncat");
    let key = [0x56u8; 32];
    let mut hex_key = String::new();
    for b in key {
        use std::fmt::Write as _;
        let _ = write!(&mut hex_key, "{:02x}", b);
    }

    // Create a v1 database WITHOUT an 'Uncategorized' row in categories.
    {
        let conn = rusqlite::Connection::open(guard.path_str()).expect("open raw v1 db");
        conn.execute_batch(&format!(
            "PRAGMA key = \"x'{hex_key}'\";
             CREATE TABLE accounts (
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
             CREATE TABLE categories (
                 id INTEGER PRIMARY KEY AUTOINCREMENT,
                 name TEXT NOT NULL UNIQUE,
                 icon_key TEXT,
                 color_hex TEXT,
                 is_income INTEGER NOT NULL DEFAULT 0,
                 is_system INTEGER NOT NULL DEFAULT 0
             );
             CREATE TABLE subscriptions (
                 id INTEGER PRIMARY KEY AUTOINCREMENT,
                 merchant_key TEXT NOT NULL,
                 display_name TEXT NOT NULL,
                 amount_minor INTEGER NOT NULL,
                 cadence TEXT NOT NULL,
                 next_due_at INTEGER,
                 account_id INTEGER REFERENCES accounts(id),
                 category_id INTEGER REFERENCES categories(id),
                 status TEXT NOT NULL DEFAULT 'candidate',
                 last_paid_at INTEGER
             );
             CREATE TABLE sms_templates (
                 id INTEGER PRIMARY KEY AUTOINCREMENT,
                 sender_pattern TEXT NOT NULL,
                 name TEXT NOT NULL,
                 direction TEXT NOT NULL,
                 anchors_json TEXT NOT NULL,
                 regex_override TEXT,
                 priority INTEGER NOT NULL DEFAULT 0,
                 is_builtin INTEGER NOT NULL DEFAULT 0,
                 is_enabled INTEGER NOT NULL DEFAULT 1,
                 sample_body TEXT,
                 created_at INTEGER NOT NULL DEFAULT 0
             );
             CREATE TABLE transactions (
                 id INTEGER PRIMARY KEY AUTOINCREMENT,
                 account_id INTEGER NOT NULL REFERENCES accounts(id),
                 direction TEXT NOT NULL CHECK (direction IN ('expense', 'income', 'transfer')),
                 amount_minor INTEGER NOT NULL,
                 merchant TEXT NOT NULL,
                 raw_merchant TEXT,
                 category_id INTEGER REFERENCES categories(id),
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
             INSERT INTO accounts (bank_key, name, account_type) VALUES ('CASH', 'Cash', 'cash');
             INSERT INTO categories (name, is_income, is_system) VALUES ('Groceries', 0, 1);
             INSERT INTO transactions (account_id, direction, amount_minor, merchant, category_id, occurred_at, source)
                 VALUES (1, 'expense', 1000, 'Manual Groceries', 1, 1000, 'manual');
             INSERT INTO transactions (account_id, direction, amount_minor, merchant, category_id, occurred_at, source)
                 VALUES (1, 'expense', 2000, 'Manual Null', NULL, 2000, 'manual');
             INSERT INTO transactions (account_id, direction, amount_minor, merchant, category_id, occurred_at, source)
                 VALUES (1, 'expense', 3000, 'Sms Groceries', 1, 3000, 'sms');
             PRAGMA user_version = 1;"
        ))
        .expect("seed v1 schema without Uncategorized");
    }

    let db = open_encrypted(guard.path_str(), &key).expect("open & migrate v1 -> v2");
    db.with_conn(|conn| {
        let src_for = |merchant: &str| -> String {
            conn.query_row(
                "SELECT category_source FROM transactions WHERE merchant = ?1",
                rusqlite::params![merchant],
                |r| r.get(0),
            )
            .unwrap()
        };
        assert_eq!(src_for("Manual Groceries"), "manual");
        assert_eq!(src_for("Manual Null"), "auto");
        assert_eq!(src_for("Sms Groceries"), "auto");
        Ok(())
    })
    .expect("verify migrated db without Uncategorized");
}
