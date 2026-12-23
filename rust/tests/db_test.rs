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

        assert_eq!(version, 1);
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
