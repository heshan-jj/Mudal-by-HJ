pub mod query;
pub mod seeds;

use std::fmt::Write as _;
use std::sync::Mutex;

use rusqlite::Connection;

use crate::error::CoreError;
pub use query::{query_ledger, LedgerFilter, LedgerRow};
pub use seeds::seed_default_categories;

const SCHEMA_SQL: &str = include_str!("schema.sql");
const CURRENT_SCHEMA_VERSION: i64 = 2;

/// Thread-safe handle to the SQLite database connection.
pub struct Database {
    conn: Mutex<Connection>,
}

impl Database {
    /// Executes `f` while holding the exclusive database connection lock.
    pub fn with_conn<T>(
        &self,
        f: impl FnOnce(&Connection) -> Result<T, CoreError>,
    ) -> Result<T, CoreError> {
        let guard = self
            .conn
            .lock()
            .map_err(|_| CoreError::Db("database mutex poisoned".to_string()))?;
        f(&guard)
    }
}

/// Opens (or creates) an encrypted `sqlite3mc` database at `db_path` using a 32-byte raw key,
/// validates the key immediately, applies migrations, and seeds default categories.
pub fn open_encrypted(db_path: &str, key: &[u8]) -> Result<Database, CoreError> {
    if key.len() != 32 {
        return Err(CoreError::Crypto(format!(
            "encryption key must be 32 bytes, got {}",
            key.len()
        )));
    }

    let conn = Connection::open(db_path).map_err(|e| CoreError::Db(e.to_string()))?;

    let mut hex_key = String::with_capacity(64);
    for b in key {
        let _ = write!(&mut hex_key, "{:02x}", b);
    }

    conn.execute_batch(&format!("PRAGMA key = \"x'{hex_key}'\";"))
        .map_err(|e| CoreError::Crypto(format!("failed to apply database key: {e}")))?;

    // sqlite3mc validates the key lazily on first page read; probe sqlite_master eagerly.
    conn.query_row("SELECT count(*) FROM sqlite_master;", [], |r| {
        r.get::<_, i64>(0)
    })
    .map_err(|e| CoreError::Crypto(format!("invalid database key or unreadable database: {e}")))?;

    conn.execute_batch("PRAGMA journal_mode = WAL;")
        .map_err(|e| CoreError::Db(e.to_string()))?;
    conn.execute_batch("PRAGMA busy_timeout = 5000;")
        .map_err(|e| CoreError::Db(e.to_string()))?;

    initialize_connection(conn)
}

/// Opens an unencrypted in-memory SQLite database with schema migrations and default seeds for tests.
pub fn open_in_memory_for_test() -> Database {
    let conn = Connection::open_in_memory().expect("open in-memory sqlite connection");
    initialize_connection(conn).expect("initialize in-memory database")
}

fn initialize_connection(conn: Connection) -> Result<Database, CoreError> {
    conn.execute_batch("PRAGMA foreign_keys = ON;")
        .map_err(|e| CoreError::Db(e.to_string()))?;

    run_migrations(&conn)?;
    seed_default_categories(&conn)?;

    Ok(Database {
        conn: Mutex::new(conn),
    })
}

fn run_migrations(conn: &Connection) -> Result<(), CoreError> {
    let version: i64 = conn
        .query_row("PRAGMA user_version;", [], |r| r.get(0))
        .map_err(|e| CoreError::Db(e.to_string()))?;

    if version < CURRENT_SCHEMA_VERSION {
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| CoreError::Db(e.to_string()))?;
        if version < 1 {
            tx.execute_batch(SCHEMA_SQL)
                .map_err(|e| CoreError::Db(e.to_string()))?;
        }
        if version < 2 {
            // Ensure schema exists even if a partial v1 DB is opened, then add category_source idempotently.
            let has_col: bool = {
                let mut stmt = tx
                    .prepare("PRAGMA table_info(transactions);")
                    .map_err(|e| CoreError::Db(e.to_string()))?;
                let cols = stmt
                    .query_map([], |r| r.get::<_, String>(1))
                    .map_err(|e| CoreError::Db(e.to_string()))?;
                let mut found = false;
                for col in cols {
                    if col.map_err(|e| CoreError::Db(e.to_string()))? == "category_source" {
                        found = true;
                        break;
                    }
                }
                found
            };
            if !has_col {
                tx.execute_batch(
                    "ALTER TABLE transactions
                     ADD COLUMN category_source TEXT NOT NULL DEFAULT 'auto'
                     CHECK (category_source IN ('manual', 'rule', 'raw_sms', 'subscription', 'auto'));
                     UPDATE transactions
                     SET category_source = 'manual'
                     WHERE source = 'manual'
                       AND category_id IS NOT NULL
                       AND category_id IS NOT (SELECT id FROM categories WHERE name = 'Uncategorized' LIMIT 1);",
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
            }
        }
        tx.execute_batch(&format!("PRAGMA user_version = {CURRENT_SCHEMA_VERSION};"))
            .map_err(|e| CoreError::Db(e.to_string()))?;
        tx.commit().map_err(|e| CoreError::Db(e.to_string()))?;
    }

    Ok(())
}
