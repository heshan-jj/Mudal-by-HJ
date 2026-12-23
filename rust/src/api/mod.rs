pub fn ping() -> String {
    "moneyyyy_core ok".to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ping_returns_ok() {
        assert_eq!(ping(), "moneyyyy_core ok");
    }

    #[test]
    fn sqlite3mc_cipher_and_key_active() {
        let path = std::env::temp_dir().join(format!("moneyyyy_mc_{}.db", std::process::id()));
        let _ = std::fs::remove_file(&path);
        {
            let conn = rusqlite::Connection::open(&path).unwrap();
            let cipher: String = conn
                .query_row("PRAGMA cipher;", [], |row| row.get(0))
                .unwrap();
            assert!(!cipher.is_empty(), "expected active sqlite3mc cipher");
            conn.execute_batch(
                "PRAGMA key = \"x'00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff'\";
                 CREATE TABLE t(x INTEGER);
                 INSERT INTO t VALUES (42);",
            )
            .unwrap();
        }
        {
            let wrong = rusqlite::Connection::open(&path).unwrap();
            wrong
                .execute_batch(
                    "PRAGMA key = \"x'ffeeddccbbaa99887766554433221100ffeeddccbbaa99887766554433221100'\";",
                )
                .unwrap();
            assert!(wrong.query_row("SELECT x FROM t;", [], |r| r.get::<_, i64>(0)).is_err());
        }
        {
            let right = rusqlite::Connection::open(&path).unwrap();
            right
                .execute_batch(
                    "PRAGMA key = \"x'00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff'\";",
                )
                .unwrap();
            let v: i64 = right.query_row("SELECT x FROM t;", [], |r| r.get(0)).unwrap();
            assert_eq!(v, 42);
        }
        let _ = std::fs::remove_file(&path);
    }
}
