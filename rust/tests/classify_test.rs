use moneyyyy_core::classify::{
    classify_transaction, detect_transfer_pairs, merge_accounts, normalize_merchant,
    recompute_account_balance, resolve_or_create_account, unlink_transfer_pair,
};
use moneyyyy_core::db::open_in_memory_for_test;
use moneyyyy_core::error::CoreError;
use moneyyyy_core::sms::{ingest_sms_batch, Direction, RawSms};
use rusqlite::{params, Connection};

fn cat_id(conn: &Connection, name: &str) -> i64 {
    conn.query_row(
        "SELECT id FROM categories WHERE name = ?1",
        params![name],
        |r| r.get(0),
    )
    .unwrap_or_else(|e| panic!("missing category {name}: {e}"))
}

fn insert_tx(
    conn: &Connection,
    account_id: i64,
    direction: Direction,
    amount_minor: i64,
    merchant: &str,
    raw_merchant: Option<&str>,
    category_id: Option<i64>,
    balance_after_minor: Option<i64>,
    occurred_at: i64,
    notes: Option<&str>,
) -> i64 {
    conn.execute(
        "INSERT INTO transactions
            (account_id, direction, amount_minor, merchant, raw_merchant, category_id,
             labels_json, balance_after_minor, occurred_at, source, notes)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, '[]', ?7, ?8, 'manual', ?9)",
        params![
            account_id,
            direction.as_str(),
            amount_minor,
            merchant,
            raw_merchant,
            category_id,
            balance_after_minor,
            occurred_at,
            notes,
        ],
    )
    .expect("insert transaction");
    conn.last_insert_rowid()
}

#[test]
fn normalizes_sri_lankan_pos_merchants() {
    assert_eq!(
        normalize_merchant("PAY*CARGILLS FOOD CITY COLOMBO LK"),
        "Cargills Food City"
    );
    assert_eq!(
        normalize_merchant("POS*DIALOG AXIATA TID:12345 LK"),
        "Dialog Axiata"
    );
    assert_eq!(
        normalize_merchant("CRV*KEELLS SUPER SRI LANKA"),
        "Keells Super"
    );
    assert_eq!(
        normalize_merchant("SQ *BARISTA COFFEE #1234"),
        "Barista Coffee"
    );
    assert_eq!(normalize_merchant("HNB COLOMBO 03"), "HNB");
    assert_eq!(normalize_merchant("SLT-MOBITEL COLOMBO 01"), "SLT-Mobitel");
    assert_eq!(
        normalize_merchant("POS ATM WITHDRAWAL BOC #44"),
        "ATM Withdrawal BOC"
    );
    assert_eq!(normalize_merchant("PAY*CEB COLOMBO"), "CEB");
    assert_eq!(normalize_merchant("COLOMBO"), "Colombo");
    assert_eq!(normalize_merchant("   ***   "), "");
    // Words beginning with "tid" must not be stripped as terminal IDs.
    assert_eq!(normalize_merchant("TIDAL MUSIC"), "Tidal Music");
    assert_eq!(normalize_merchant("TIDES CAFE"), "Tides Cafe");
    assert_eq!(normalize_merchant("TIDY HOME"), "Tidy Home");
    assert_eq!(normalize_merchant("SHOP TID:1234"), "Shop");
    assert_eq!(normalize_merchant("SHOP TID 9981"), "Shop");
    assert_eq!(normalize_merchant("SHOP TID1234"), "Shop");
    assert_eq!(normalize_merchant("SHOP #4455"), "Shop");
}

#[test]
fn rule_precedence_user_beats_learned_beats_builtin() {
    let db = open_in_memory_for_test();
    db.with_conn(|conn| {
        let groceries = cat_id(conn, "Groceries");
        let shopping = cat_id(conn, "Shopping");
        let dining = cat_id(conn, "Dining");
        let fuel = cat_id(conn, "Fuel");
        let telecom = cat_id(conn, "Telecom");
        let transport = cat_id(conn, "Transport");
        let bills = cat_id(conn, "Bills & Utilities");
        let subs = cat_id(conn, "Subscriptions");
        let health = cat_id(conn, "Health");
        let atm = cat_id(conn, "ATM & Cash");
        let salary = cat_id(conn, "Salary");
        let income = cat_id(conn, "Income");
        let transfer = cat_id(conn, "Transfer");
        let uncategorized = cat_id(conn, "Uncategorized");

        // 1. Built-in Sri Lankan dictionary
        let builtin = classify_transaction(
            conn,
            "Keells Super",
            None,
            Some("COMBANK"),
            250_000,
            Direction::Expense,
        )?;
        assert_eq!(builtin.category_id, Some(groceries));
        assert_eq!(builtin.merchant, "Keells Super");
        assert!(builtin.labels.is_empty());

        assert_eq!(
            classify_transaction(conn, "PickMe Food", None, None, 100_000, Direction::Expense)?
                .category_id,
            Some(dining)
        );
        assert_eq!(
            classify_transaction(conn, "PickMe Ride", None, None, 100_000, Direction::Expense)?
                .category_id,
            Some(transport)
        );
        assert_eq!(
            classify_transaction(conn, "Dialog Axiata", None, None, 100_000, Direction::Expense)?
                .category_id,
            Some(telecom)
        );
        assert_eq!(
            classify_transaction(conn, "CEB", None, None, 100_000, Direction::Expense)?.category_id,
            Some(bills)
        );
        assert_eq!(
            classify_transaction(conn, "Netflix", None, None, 100_000, Direction::Expense)?
                .category_id,
            Some(subs)
        );
        assert_eq!(
            classify_transaction(conn, "Lanka IOC", None, None, 100_000, Direction::Expense)?
                .category_id,
            Some(fuel)
        );
        assert_eq!(
            classify_transaction(conn, "Pizza Hut", None, None, 100_000, Direction::Expense)?
                .category_id,
            Some(dining)
        );
        assert_eq!(
            classify_transaction(conn, "Asiri Hospital", None, None, 100_000, Direction::Expense)?
                .category_id,
            Some(health)
        );
        assert_eq!(
            classify_transaction(
                conn,
                "HNB",
                Some("HNB Alert: ATM withdrawal of Rs. 5,000"),
                Some("HNB"),
                500_000,
                Direction::Expense
            )?
            .category_id,
            Some(atm)
        );
        assert_eq!(
            classify_transaction(conn, "Acme Salary", None, None, 25_000_000, Direction::Income)?
                .category_id,
            Some(salary)
        );
        assert_eq!(
            classify_transaction(conn, "Acme Lanka Pvt Ltd", None, None, 100_000, Direction::Income)?
                .category_id,
            Some(income)
        );
        assert_eq!(
            classify_transaction(conn, "John Perera", None, None, 100_000, Direction::Transfer)?
                .category_id,
            Some(transfer)
        );
        // Short keywords must not false-match unrelated substrings.
        assert_eq!(
            classify_transaction(conn, "Spare Parts Shop", None, None, 100_000, Direction::Expense)?
                .category_id,
            Some(uncategorized)
        );
        assert_eq!(
            classify_transaction(conn, "Result Store", None, None, 100_000, Direction::Expense)?
                .category_id,
            Some(uncategorized)
        );

        // 2. Learned habit beats built-in (ignoring Uncategorized rows).
        let acc = resolve_or_create_account(conn, "COMBANK", Some("XX1234"), None, 1_700_000_000_000)?;
        insert_tx(
            conn,
            acc,
            Direction::Expense,
            150_000,
            "Keells Super",
            Some("KEELLS SUPER"),
            Some(shopping),
            None,
            1_700_000_010_000,
            None,
        );
        insert_tx(
            conn,
            acc,
            Direction::Expense,
            150_000,
            "Keells Super",
            Some("KEELLS SUPER"),
            Some(uncategorized),
            None,
            1_700_000_020_000,
            None,
        );
        let learned = classify_transaction(
            conn,
            "KEELLS SUPER",
            None,
            Some("COMBANK"),
            250_000,
            Direction::Expense,
        )?;
        assert_eq!(learned.category_id, Some(shopping));

        // 3. Enabled user rules (priority DESC, id DESC) beat learned habit and built-in.
        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, direction_filter, min_amount_minor, max_amount_minor, set_category_id, set_merchant, add_labels_json, priority, is_enabled)
             VALUES ('Low prio', 'merchant', 'keells', 'expense', NULL, NULL, ?1, NULL, '[]', 5, 1)",
            params![fuel],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, direction_filter, min_amount_minor, max_amount_minor, set_category_id, set_merchant, add_labels_json, priority, is_enabled)
             VALUES ('High prio', 'merchant', 'keells', 'expense', 100000, 500000, ?1, 'Keells Weekly', '[\"weekly\"]', 10, 1)",
            params![dining],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, direction_filter, set_category_id, set_merchant, add_labels_json, priority, is_enabled)
             VALUES ('Disabled', 'merchant', 'keells', 'expense', ?1, 'Disabled', '[\"bad\"]', 99, 0)",
            params![fuel],
        )
        .unwrap();

        let ruled = classify_transaction(
            conn,
            "Keells Super",
            None,
            Some("COMBANK"),
            250_000,
            Direction::Expense,
        )?;
        assert_eq!(ruled.category_id, Some(dining));
        assert_eq!(ruled.merchant, "Keells Weekly");
        assert_eq!(ruled.labels, vec!["weekly".to_string()]);

        // Out-of-range amount skips High prio rule and falls through to Low prio rule.
        let low_ruled = classify_transaction(
            conn,
            "Keells Super",
            None,
            Some("COMBANK"),
            900_000,
            Direction::Expense,
        )?;
        assert_eq!(low_ruled.category_id, Some(fuel));

        // raw_sms and sender match fields
        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, add_labels_json, priority, is_enabled)
             VALUES ('Raw SMS rule', 'raw_sms', 'promo code xyz', ?1, '[\"special\"]', 1, 1)",
            params![shopping],
        )
        .unwrap();
        let sms_ruled = classify_transaction(
            conn,
            "Random Shop",
            Some("Paid Rs. 500 promo code XYZ"),
            Some("TESTBANK"),
            50_000,
            Direction::Expense,
        )?;
        assert_eq!(sms_ruled.category_id, Some(shopping));
        assert_eq!(sms_ruled.labels, vec!["special".to_string()]);

        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, priority, is_enabled)
             VALUES ('Sender rule', 'sender', 'specialbank', ?1, 1, 1)",
            params![subs],
        )
        .unwrap();
        let sender_ruled = classify_transaction(
            conn,
            "Random Vendor",
            None,
            Some("SPECIALBANK"),
            50_000,
            Direction::Expense,
        )?;
        assert_eq!(sender_ruled.category_id, Some(subs));

        Ok(())
    })
    .expect("classification precedence");
}

#[test]
fn merge_accounts_repoints_transactions_and_archives_source() {
    let db = open_in_memory_for_test();
    let (source_id, target_id, third_id) = db
        .with_conn(|conn| {
            let source_id = resolve_or_create_account(
                conn,
                "COMBANK",
                Some("XX1234"),
                Some(2_000_000),
                1_700_000_010_000,
            )?;
            let target_id = resolve_or_create_account(
                conn,
                "COMBANK",
                Some("1234"),
                Some(5_000_000),
                1_700_000_050_000,
            )?;
            let third_id = resolve_or_create_account(
                conn,
                "COMBANK",
                Some("MAIN-1234"),
                Some(4_500_000),
                1_700_000_060_000,
            )?;

            insert_tx(
                conn,
                source_id,
                Direction::Expense,
                100_000,
                "Shop A",
                None,
                None,
                Some(2_000_000),
                1_700_000_010_000,
                None,
            );
            insert_tx(
                conn,
                target_id,
                Direction::Expense,
                200_000,
                "Shop B",
                None,
                None,
                Some(5_000_000),
                1_700_000_050_000,
                None,
            );
            // Subsequent transaction without balance snapshot must adjust recomputed balance.
            insert_tx(
                conn,
                source_id,
                Direction::Expense,
                50_000,
                "Manual Cash",
                None,
                None,
                None,
                1_700_000_055_000,
                None,
            );

            conn.execute(
                "INSERT INTO subscriptions (merchant_key, display_name, amount_minor, cadence, account_id)
                 VALUES ('netflix', 'Netflix', 350000, 'monthly', ?1)",
                params![source_id],
            )
            .unwrap();
            conn.execute(
                "INSERT INTO goals (name, target_minor, linked_account_id)
                 VALUES ('Emergency', 10000000, ?1)",
                params![source_id],
            )
            .unwrap();

            Ok((source_id, target_id, third_id))
        })
        .expect("seed accounts");

    assert!(matches!(
        merge_accounts(&db, source_id, source_id),
        Err(CoreError::InvalidInput(_))
    ));
    assert!(matches!(
        merge_accounts(&db, source_id, 99999),
        Err(CoreError::NotFound(_))
    ));

    merge_accounts(&db, source_id, target_id).expect("merge source into target");

    db.with_conn(|conn| {
        let tx_on_source: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM transactions WHERE account_id = ?1",
                params![source_id],
                |r| r.get(0),
            )
            .unwrap();
        let tx_on_target: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM transactions WHERE account_id = ?1",
                params![target_id],
                |r| r.get(0),
            )
            .unwrap();
        let sub_account: i64 = conn
            .query_row("SELECT account_id FROM subscriptions LIMIT 1", [], |r| r.get(0))
            .unwrap();
        let goal_account: i64 = conn
            .query_row("SELECT linked_account_id FROM goals LIMIT 1", [], |r| r.get(0))
            .unwrap();
        let (is_archived, merged_into_id): (i64, Option<i64>) = conn
            .query_row(
                "SELECT is_archived, merged_into_id FROM accounts WHERE id = ?1",
                params![source_id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        let target_balance: i64 = conn
            .query_row(
                "SELECT balance_minor FROM accounts WHERE id = ?1",
                params![target_id],
                |r| r.get(0),
            )
            .unwrap();

        assert_eq!(tx_on_source, 0);
        assert_eq!(tx_on_target, 3);
        assert_eq!(sub_account, target_id);
        assert_eq!(goal_account, target_id);
        assert_eq!(is_archived, 1);
        assert_eq!(merged_into_id, Some(target_id));
        // 5,000,000 anchor minus 50,000 subsequent expense without balance.
        assert_eq!(target_balance, 4_950_000);
        assert_eq!(recompute_account_balance(conn, target_id)?, 4_950_000);

        // Future SMS for merged (bank_key, account_hint) resolves straight to target_id.
        let resolved = resolve_or_create_account(
            conn,
            "COMBANK",
            Some("XX1234"),
            Some(4_800_000),
            1_700_000_090_000,
        )?;
        assert_eq!(resolved, target_id);
        Ok(())
    })
    .expect("verify merged state");

    // Chained merge: target_id -> third_id; resolving source_id's hint follows chain to third_id.
    merge_accounts(&db, target_id, third_id).expect("chain merge target into third");
    assert!(matches!(
        merge_accounts(&db, third_id, source_id),
        Err(CoreError::InvalidInput(_))
    ));
    db.with_conn(|conn| {
        let resolved = resolve_or_create_account(
            conn,
            "COMBANK",
            Some("XX1234"),
            None,
            1_700_000_100_000,
        )?;
        assert_eq!(resolved, third_id);
        Ok(())
    })
    .expect("verify chained merge resolution");
}

#[test]
fn transfer_pair_matches_opposite_directions_across_distinct_accounts() {
    let db = open_in_memory_for_test();
    let base_ts = 1_700_006_400_000_i64; // 2023-11-15T00:00:00Z

    let (exp_fast, inc_fast, exp_cefts, inc_cefts, exp_far, inc_far) = db
        .with_conn(|conn| {
            let acc_a = resolve_or_create_account(conn, "COMBANK", Some("A"), None, base_ts)?;
            let acc_b = resolve_or_create_account(conn, "SAMPATH", Some("B"), None, base_ts)?;
            let acc_c = resolve_or_create_account(conn, "HNB", Some("C"), None, base_ts)?;

            // Pair 1: <= 15 minutes apart, no keyword
            let exp_fast = insert_tx(
                conn,
                acc_a,
                Direction::Expense,
                1_500_000,
                "Account Debit",
                None,
                None,
                None,
                base_ts + 60_000,
                None,
            );
            let inc_fast = insert_tx(
                conn,
                acc_b,
                Direction::Income,
                1_500_000,
                "Account Credit",
                None,
                None,
                None,
                base_ts + 10 * 60_000,
                None,
            );

            // Pair 2: same day (> 15 min apart) WITH CEFTS keyword
            let exp_cefts = insert_tx(
                conn,
                acc_a,
                Direction::Expense,
                2_000_000,
                "CEFTS Out",
                Some("CEFTS TRANSFER"),
                None,
                None,
                base_ts + 3_600_000,
                None,
            );
            let inc_cefts = insert_tx(
                conn,
                acc_c,
                Direction::Income,
                2_000_000,
                "Bank Credit",
                None,
                None,
                None,
                base_ts + 6 * 3_600_000,
                None,
            );

            // Non-pair: same day (> 15 min apart), NO keyword
            let exp_far = insert_tx(
                conn,
                acc_b,
                Direction::Expense,
                750_000,
                "Shop X",
                None,
                None,
                None,
                base_ts + 2 * 3_600_000,
                None,
            );
            let inc_far = insert_tx(
                conn,
                acc_c,
                Direction::Income,
                750_000,
                "Client Y",
                None,
                None,
                None,
                base_ts + 8 * 3_600_000,
                None,
            );

            Ok((exp_fast, inc_fast, exp_cefts, inc_cefts, exp_far, inc_far))
        })
        .expect("seed transfer candidates");

    let paired = detect_transfer_pairs(&db).expect("detect transfer pairs");
    assert_eq!(paired, 2);

    let fast_pair_id = format!("trf_{exp_fast}_{inc_fast}");
    let cefts_pair_id = format!("trf_{exp_cefts}_{inc_cefts}");

    db.with_conn(|conn| {
        let transfer_cat = cat_id(conn, "Transfer");
        for (tx_id, expected_pair) in [
            (exp_fast, fast_pair_id.as_str()),
            (inc_fast, fast_pair_id.as_str()),
            (exp_cefts, cefts_pair_id.as_str()),
            (inc_cefts, cefts_pair_id.as_str()),
        ] {
            let (dir, cat, pair): (String, Option<i64>, Option<String>) = conn
                .query_row(
                    "SELECT direction, category_id, transfer_pair_id FROM transactions WHERE id = ?1",
                    params![tx_id],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                )
                .unwrap();
            assert_eq!(dir, "transfer");
            assert_eq!(cat, Some(transfer_cat));
            assert_eq!(pair.as_deref(), Some(expected_pair));
        }

        for (tx_id, expected_dir) in [(exp_far, "expense"), (inc_far, "income")] {
            let (dir, pair): (String, Option<String>) = conn
                .query_row(
                    "SELECT direction, transfer_pair_id FROM transactions WHERE id = ?1",
                    params![tx_id],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .unwrap();
            assert_eq!(dir, expected_dir);
            assert_eq!(pair, None);
        }
        Ok(())
    })
    .expect("verify paired rows");

    assert!(matches!(
        unlink_transfer_pair(&db, "invalid_id"),
        Err(CoreError::InvalidInput(_))
    ));
    assert!(matches!(
        unlink_transfer_pair(&db, "trf_9999_9998"),
        Err(CoreError::NotFound(_))
    ));

    unlink_transfer_pair(&db, &fast_pair_id).expect("unlink transfer pair");

    db.with_conn(|conn| {
        let transfer_cat = cat_id(conn, "Transfer");
        let (exp_dir, exp_pair, exp_cat): (String, Option<String>, Option<i64>) = conn
            .query_row(
                "SELECT direction, transfer_pair_id, category_id FROM transactions WHERE id = ?1",
                params![exp_fast],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap();
        let (inc_dir, inc_pair, inc_cat): (String, Option<String>, Option<i64>) = conn
            .query_row(
                "SELECT direction, transfer_pair_id, category_id FROM transactions WHERE id = ?1",
                params![inc_fast],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap();

        assert_eq!(exp_dir, "expense");
        assert_eq!(exp_pair, None);
        assert_ne!(exp_cat, Some(transfer_cat));
        assert_eq!(inc_dir, "income");
        assert_eq!(inc_pair, None);
        assert_ne!(inc_cat, Some(transfer_cat));
        Ok(())
    })
    .expect("verify unlinked rows");
}

#[test]
fn same_amount_same_day_same_account_expenses_do_not_pair() {
    let db = open_in_memory_for_test();
    let base_ts = 1_700_006_400_000_i64;

    db.with_conn(|conn| {
        let acc = resolve_or_create_account(conn, "COMBANK", Some("XX1234"), None, base_ts)?;
        insert_tx(
            conn,
            acc,
            Direction::Expense,
            100_000,
            "Pickme",
            Some("PICKME"),
            None,
            None,
            base_ts + 60_000,
            None,
        );
        insert_tx(
            conn,
            acc,
            Direction::Expense,
            100_000,
            "Pickme",
            Some("PICKME"),
            None,
            None,
            base_ts + 120_000,
            None,
        );
        // Same-account refund (opposite direction, same account) must also never pair.
        insert_tx(
            conn,
            acc,
            Direction::Income,
            100_000,
            "Pickme Refund",
            Some("PICKME REFUND"),
            None,
            None,
            base_ts + 180_000,
            None,
        );
        Ok(())
    })
    .expect("seed same-account transactions");

    let paired = detect_transfer_pairs(&db).expect("detect transfer pairs");
    assert_eq!(paired, 0);

    db.with_conn(|conn| {
        let mut stmt = conn
            .prepare("SELECT direction, transfer_pair_id FROM transactions ORDER BY id ASC")
            .unwrap();
        let rows: Vec<(String, Option<String>)> = stmt
            .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap();
        assert_eq!(
            rows,
            vec![
                ("expense".to_string(), None),
                ("expense".to_string(), None),
                ("income".to_string(), None),
            ]
        );
        Ok(())
    })
    .expect("verify no same-account pairing");
}

#[test]
fn ingest_wires_normalization_classification_and_transfer_detection() {
    let db = open_in_memory_for_test();
    let batch = vec![
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 3,450.00 debited from A/C XX1234 for POS purchase at PAY*CARGILLS FOOD CITY COLOMBO LK. Avl Bal Rs. 45,200.50".to_string(),
            received_at_ms: 1_700_000_040_000,
        },
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 10,000.00 debited from A/C XX1234 for POS purchase at OWN ACCOUNT. Avl Bal Rs. 35,200.50".to_string(),
            received_at_ms: 1_700_000_100_000,
        },
        RawSms {
            sender: "SAMPATH".to_string(),
            body: "Your A/C 1001XXXX8910 has been credited with LKR 10,000.00 from COMBANK. Available Balance LKR 50,000.00".to_string(),
            received_at_ms: 1_700_000_160_000,
        },
    ];

    let report = ingest_sms_batch(&db, &batch).expect("ingest batch");
    assert_eq!(report.parsed, 3);

    db.with_conn(|conn| {
        let groceries = cat_id(conn, "Groceries");
        let transfer = cat_id(conn, "Transfer");

        let (merchant, raw_merchant, category_id): (String, Option<String>, Option<i64>) = conn
            .query_row(
                "SELECT merchant, raw_merchant, category_id FROM transactions WHERE amount_minor = 345000",
                [],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap();
        assert_eq!(merchant, "Cargills Food City");
        assert_eq!(
            raw_merchant.as_deref(),
            Some("PAY*CARGILLS FOOD CITY COLOMBO LK")
        );
        assert_eq!(category_id, Some(groceries));

        let mut stmt = conn
            .prepare("SELECT direction, category_id, transfer_pair_id FROM transactions WHERE amount_minor = 1000000 ORDER BY id ASC")
            .unwrap();
        let pairs: Vec<(String, Option<i64>, Option<String>)> = stmt
            .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap();
        assert_eq!(pairs.len(), 2);
        assert_eq!(pairs[0].0, "transfer");
        assert_eq!(pairs[1].0, "transfer");
        assert_eq!(pairs[0].1, Some(transfer));
        assert_eq!(pairs[1].1, Some(transfer));
        assert!(pairs[0].2.is_some());
        assert_eq!(pairs[0].2, pairs[1].2);
        Ok(())
    })
    .expect("verify ingested classification and pairing");
}

#[test]
fn merge_accounts_flattens_into_active_root_when_target_already_merged() {
    let db = open_in_memory_for_test();
    let (acc_a, acc_b, acc_c, archived_d) = db
        .with_conn(|conn| {
            let acc_a = resolve_or_create_account(
                conn,
                "COMBANK",
                Some("A"),
                Some(1_000_000),
                1_700_000_010_000,
            )?;
            let acc_b = resolve_or_create_account(
                conn,
                "COMBANK",
                Some("B"),
                Some(2_000_000),
                1_700_000_020_000,
            )?;
            let acc_c = resolve_or_create_account(
                conn,
                "COMBANK",
                Some("C"),
                Some(3_000_000),
                1_700_000_030_000,
            )?;
            let archived_d =
                resolve_or_create_account(conn, "COMBANK", Some("D"), None, 1_700_000_040_000)?;
            conn.execute(
                "UPDATE accounts SET is_archived = 1 WHERE id = ?1",
                params![archived_d],
            )
            .unwrap();

            insert_tx(
                conn,
                acc_a,
                Direction::Expense,
                100_000,
                "Shop A",
                None,
                None,
                None,
                1_700_000_050_000,
                None,
            );
            insert_tx(
                conn,
                acc_b,
                Direction::Expense,
                200_000,
                "Shop B",
                None,
                None,
                Some(2_000_000),
                1_700_000_020_000,
                None,
            );
            insert_tx(
                conn,
                acc_c,
                Direction::Expense,
                300_000,
                "Shop C",
                None,
                None,
                Some(3_000_000),
                1_700_000_030_000,
                None,
            );
            conn.execute(
                "INSERT INTO subscriptions (merchant_key, display_name, amount_minor, cadence, account_id)
                 VALUES ('spotify', 'Spotify', 150000, 'monthly', ?1)",
                params![acc_a],
            )
            .unwrap();
            conn.execute(
                "INSERT INTO goals (name, target_minor, linked_account_id)
                 VALUES ('Travel', 5000000, ?1)",
                params![acc_a],
            )
            .unwrap();

            Ok((acc_a, acc_b, acc_c, archived_d))
        })
        .expect("seed accounts");

    // Merge B -> C first, then A -> B; A's rows and pointers must land directly on active root C.
    merge_accounts(&db, acc_b, acc_c).expect("merge B into C");
    merge_accounts(&db, acc_a, acc_b).expect("merge A into already-merged B");

    assert!(matches!(
        merge_accounts(&db, acc_c, acc_b),
        Err(CoreError::InvalidInput(_))
    ));
    assert!(matches!(
        merge_accounts(&db, acc_c, archived_d),
        Err(CoreError::InvalidInput(_))
    ));

    db.with_conn(|conn| {
        for archived in [acc_a, acc_b] {
            let tx_count: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM transactions WHERE account_id = ?1",
                    params![archived],
                    |r| r.get(0),
                )
                .unwrap();
            let (is_archived, merged_into_id): (i64, Option<i64>) = conn
                .query_row(
                    "SELECT is_archived, merged_into_id FROM accounts WHERE id = ?1",
                    params![archived],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .unwrap();
            assert_eq!(tx_count, 0);
            assert_eq!(is_archived, 1);
            assert_eq!(merged_into_id, Some(acc_c));
        }

        let tx_on_c: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM transactions WHERE account_id = ?1",
                params![acc_c],
                |r| r.get(0),
            )
            .unwrap();
        let sub_account: i64 = conn
            .query_row("SELECT account_id FROM subscriptions LIMIT 1", [], |r| r.get(0))
            .unwrap();
        let goal_account: i64 = conn
            .query_row("SELECT linked_account_id FROM goals LIMIT 1", [], |r| r.get(0))
            .unwrap();
        let c_balance: i64 = conn
            .query_row(
                "SELECT balance_minor FROM accounts WHERE id = ?1",
                params![acc_c],
                |r| r.get(0),
            )
            .unwrap();

        assert_eq!(tx_on_c, 3);
        assert_eq!(sub_account, acc_c);
        assert_eq!(goal_account, acc_c);
        // 3,000,000 anchor on C minus 100,000 subsequent balance-less expense from A.
        assert_eq!(c_balance, 2_900_000);
        Ok(())
    })
    .expect("verify flattened merge into active root C");
}

#[test]
fn unlinked_transfer_pair_stays_suppressed_and_uses_slst_same_day() {
    let db = open_in_memory_for_test();
    // 2025-04-01T19:00:00Z = 2025-04-02 00:30 SLST
    let apr2_slst_early = 1_743_534_000_000_i64;
    // 2025-04-02T05:00:00Z = 2025-04-02 10:30 SLST (different UTC day, same SLST day)
    let apr2_slst_morning = 1_743_570_000_000_i64;
    // 2025-04-01T17:00:00Z = 2025-04-01 22:30 SLST (same UTC day as apr2_slst_early, different SLST day)
    let apr1_slst_late = 1_743_526_800_000_i64;

    let (exp_same_slst, inc_same_slst, exp_diff_slst, inc_diff_slst) = db
        .with_conn(|conn| {
            let acc_a = resolve_or_create_account(conn, "COMBANK", Some("1"), None, apr1_slst_late)?;
            let acc_b = resolve_or_create_account(conn, "HNB", Some("2"), None, apr1_slst_late)?;

            let exp_same_slst = insert_tx(
                conn,
                acc_a,
                Direction::Expense,
                500_000,
                "CEFTS Transfer",
                Some("CEFTS TRANSFER"),
                None,
                None,
                apr2_slst_early,
                None,
            );
            let inc_same_slst = insert_tx(
                conn,
                acc_b,
                Direction::Income,
                500_000,
                "Bank Credit",
                None,
                None,
                None,
                apr2_slst_morning,
                None,
            );

            // Crosses SLST midnight even though both share UTC date 2025-04-01.
            let exp_diff_slst = insert_tx(
                conn,
                acc_a,
                Direction::Expense,
                777_000,
                "CEFTS Night",
                Some("CEFTS TRANSFER"),
                None,
                None,
                apr1_slst_late,
                None,
            );
            let inc_diff_slst = insert_tx(
                conn,
                acc_b,
                Direction::Income,
                777_000,
                "Bank Credit",
                None,
                None,
                None,
                apr2_slst_early,
                None,
            );

            Ok((exp_same_slst, inc_same_slst, exp_diff_slst, inc_diff_slst))
        })
        .expect("seed slst transfer candidates");

    assert_eq!(detect_transfer_pairs(&db).expect("first detect"), 1);
    let pair_id = format!("trf_{exp_same_slst}_{inc_same_slst}");

    db.with_conn(|conn| {
        let p1: Option<String> = conn
            .query_row(
                "SELECT transfer_pair_id FROM transactions WHERE id = ?1",
                params![exp_same_slst],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(p1.as_deref(), Some(pair_id.as_str()));
        for tx_id in [exp_diff_slst, inc_diff_slst] {
            let p: Option<String> = conn
                .query_row(
                    "SELECT transfer_pair_id FROM transactions WHERE id = ?1",
                    params![tx_id],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(p, None);
        }
        Ok(())
    })
    .expect("verify slst same-day pairing");

    unlink_transfer_pair(&db, &pair_id).expect("unlink pair");
    // Re-running detection must never re-pair explicitly unlinked transactions.
    assert_eq!(detect_transfer_pairs(&db).expect("second detect"), 0);
    db.with_conn(|conn| {
        for tx_id in [exp_same_slst, inc_same_slst] {
            let p: Option<String> = conn
                .query_row(
                    "SELECT transfer_pair_id FROM transactions WHERE id = ?1",
                    params![tx_id],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(p, None);
        }
        Ok(())
    })
    .expect("verify persistent suppression");
}

#[test]
fn recompute_balance_sums_snapshotless_txns_and_honors_manual_anchor() {
    let db = open_in_memory_for_test();
    db.with_conn(|conn| {
        // Account with no SMS snapshot and no manual anchor sums all non-excluded txns.
        let acc = resolve_or_create_account(conn, "NTB", Some("5555"), None, 1_000)?;
        insert_tx(conn, acc, Direction::Income, 1_000_000, "Salary", None, None, None, 2_000, None);
        insert_tx(conn, acc, Direction::Expense, 250_000, "Shop", None, None, None, 3_000, None);
        assert_eq!(recompute_account_balance(conn, acc)?, 750_000);

        // Save manual anchor at t = 4_000; older SMS snapshot (t = 3_500) must not override it.
        conn.execute(
            "INSERT OR REPLACE INTO settings (key, value_json) VALUES ('manual_balance_anchors', ?1)",
            params![format!(r#"{{"{acc}":{{"balance_minor":500000,"anchored_at_ms":4000}}}}"#)],
        )
        .unwrap();
        insert_tx(conn, acc, Direction::Expense, 100_000, "Old Alert", None, None, Some(100_000), 3_500, None);
        assert_eq!(recompute_account_balance(conn, acc)?, 500_000);

        // No-balance txn after manual anchor adjusts from manual anchor.
        insert_tx(conn, acc, Direction::Expense, 50_000, "Coffee", None, None, None, 4_500, None);
        assert_eq!(recompute_account_balance(conn, acc)?, 450_000);

        // Newer SMS snapshot (t = 5_000) supersedes the manual anchor.
        insert_tx(conn, acc, Direction::Expense, 20_000, "New Alert", None, None, Some(900_000), 5_000, None);
        assert_eq!(recompute_account_balance(conn, acc)?, 900_000);
        Ok(())
    })
    .expect("verify unified balance anchor math");
}

#[test]
fn merge_two_snapshotless_manual_accounts_combines_balances() {
    let db = open_in_memory_for_test();
    let (src, tgt) = db
        .with_conn(|conn| {
            let src = resolve_or_create_account(conn, "CASH", Some("A"), None, 1_000)?;
            let tgt = resolve_or_create_account(conn, "CASH", Some("B"), None, 1_000)?;
            conn.execute(
                "INSERT OR REPLACE INTO settings (key, value_json) VALUES ('manual_balance_anchors', ?1)",
                params![format!(
                    r#"{{"{src}":{{"balance_minor":300000,"anchored_at_ms":1000}},"{tgt}":{{"balance_minor":500000,"anchored_at_ms":1000}}}}"#
                )],
            )
            .unwrap();
            insert_tx(conn, src, Direction::Expense, 50_000, "Snack", None, None, None, 2_000, None);
            Ok((src, tgt))
        })
        .expect("seed manual accounts");

    merge_accounts(&db, src, tgt).expect("merge manual wallets");
    db.with_conn(|conn| {
        let bal: i64 = conn
            .query_row(
                "SELECT balance_minor FROM accounts WHERE id = ?1",
                params![tgt],
                |r| r.get(0),
            )
            .unwrap();
        // (500_000) + (300_000 - 50_000) = 750_000.
        assert_eq!(bal, 750_000);
        let anchors_json: String = conn
            .query_row(
                "SELECT value_json FROM settings WHERE key = 'manual_balance_anchors'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert!(!anchors_json.contains(&format!("\"{src}\"")));
        Ok(())
    })
    .expect("verify combined manual balance");
}

#[test]
fn classify_with_meta_sets_subscription_category_and_id_while_user_rule_overrides_category() {
    let db = open_in_memory_for_test();
    db.with_conn(|conn| {
        let subs = cat_id(conn, "Subscriptions");
        let telecom = cat_id(conn, "Telecom");
        let dining = cat_id(conn, "Dining");
        let uncat = cat_id(conn, "Uncategorized");

        conn.execute(
            "INSERT INTO subscriptions (merchant_key, display_name, amount_minor, cadence, category_id, status)
             VALUES ('dialog axiata', 'Dialog Axiata', 250000, 'monthly', ?1, 'active')",
            params![subs],
        )
        .unwrap();
        let sub_id = conn.last_insert_rowid();

        // Without user rule: subscription sets category, id, and source.
        let res = moneyyyy_core::classify::classify_transaction_with_meta(
            conn,
            "Dialog Axiata",
            Some("DIALOG AXIATA PLC"),
            None,
            Some("COMBANK"),
            250_000,
            Direction::Expense,
        )?;
        assert_eq!(res.category_id, Some(subs));
        assert_eq!(res.subscription_id, Some(sub_id));
        assert_eq!(res.category_source, "subscription");

        // User rule overrides category and renames merchant, while subscription_id still links!
        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, set_merchant, priority, is_enabled)
             VALUES ('Dialog Telecom', 'merchant', 'dialog', ?1, 'Home Fiber', 50, 1)",
            params![telecom],
        )
        .unwrap();
        let rule_id = conn.last_insert_rowid();
        let overridden = moneyyyy_core::classify::classify_transaction_with_meta(
            conn,
            "Dialog Axiata",
            Some("DIALOG AXIATA PLC"),
            None,
            Some("COMBANK"),
            250_000,
            Direction::Expense,
        )?;
        assert_eq!(overridden.category_id, Some(telecom));
        assert_eq!(overridden.merchant, "Home Fiber");
        assert_eq!(overridden.category_source, "rule");
        assert_eq!(overridden.matched_rule_id, Some(rule_id));
        assert_eq!(overridden.matched_rule_name.as_deref(), Some("Dialog Telecom"));
        assert_eq!(overridden.subscription_id, Some(sub_id));

        // raw_sms rule sets category_source = 'raw_sms'.
        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, priority, is_enabled)
             VALUES ('Cafe Raw', 'raw_sms', 'espresso bar', ?1, 60, 1)",
            params![dining],
        )
        .unwrap();
        let raw_res = moneyyyy_core::classify::classify_transaction_with_meta(
            conn,
            "Unknown Shop",
            Some("UNKNOWN SHOP"),
            Some("Paid Rs. 800 at ESPRESSO BAR"),
            Some("COMBANK"),
            80_000,
            Direction::Expense,
        )?;
        assert_eq!(raw_res.category_id, Some(dining));
        assert_eq!(raw_res.category_source, "raw_sms");

        // Fallback sets 'auto'.
        let auto_res = moneyyyy_core::classify::classify_transaction_with_meta(
            conn,
            "Mystery Store",
            None,
            None,
            None,
            10_000,
            Direction::Expense,
        )?;
        assert_eq!(auto_res.category_id, Some(uncat));
        assert_eq!(auto_res.category_source, "auto");
        assert_eq!(auto_res.subscription_id, None);

        // Dismissed or paused subscription does not link.
        for status in ["dismissed", "paused"] {
            conn.execute(
                "UPDATE subscriptions SET status = ?1 WHERE id = ?2",
                params![status, sub_id],
            )
            .unwrap();
            let inactive = moneyyyy_core::classify::classify_transaction_with_meta(
                conn,
                "Dialog Axiata",
                Some("DIALOG AXIATA PLC"),
                None,
                None,
                250_000,
                Direction::Expense,
            )?;
            assert_eq!(inactive.subscription_id, None, "status={status} must not link");
        }
        Ok(())
    })
    .expect("verify classify_transaction_with_meta");
}

#[test]
fn ingest_persists_subscription_id_and_raw_sms_category_source() {
    let db = open_in_memory_for_test();
    let (dining, subs, sub_id) = db
        .with_conn(|conn| {
            let dining = cat_id(conn, "Dining");
            let subs = cat_id(conn, "Subscriptions");
            conn.execute(
                "INSERT INTO rules (name, match_field, match_pattern, set_category_id, priority, is_enabled)
                 VALUES ('Raw Bakery', 'raw_sms', 'special bake', ?1, 80, 1)",
                params![dining],
            )
            .unwrap();
            conn.execute(
                "INSERT INTO subscriptions (merchant_key, display_name, amount_minor, cadence, category_id, status)
                 VALUES ('netflix.com', 'Netflix', 290000, 'monthly', ?1, 'candidate')",
                params![subs],
            )
            .unwrap();
            Ok((dining, subs, conn.last_insert_rowid()))
        })
        .unwrap();

    let batch = vec![
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 900.00 debited from A/C XX1234 for POS purchase at SPECIAL BAKE. Avl Bal Rs. 40,000.00".to_string(),
            received_at_ms: 1_700_000_040_000,
        },
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 2,900.00 debited from A/C XX1234 for POS purchase at NETFLIX.COM. Avl Bal Rs. 37,100.00".to_string(),
            received_at_ms: 1_700_000_140_000,
        },
    ];
    let report = ingest_sms_batch(&db, &batch).unwrap();
    assert_eq!(report.parsed, 2);

    db.with_conn(|conn| {
        let (c1, s1): (Option<i64>, String) = conn
            .query_row(
                "SELECT category_id, category_source FROM transactions WHERE amount_minor = 90000",
                [],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_eq!(c1, Some(dining));
        assert_eq!(s1, "raw_sms");

        let (c2, s2, linked_sub): (Option<i64>, String, Option<i64>) = conn
            .query_row(
                "SELECT category_id, category_source, subscription_id FROM transactions WHERE amount_minor = 290000",
                [],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap();
        assert_eq!(c2, Some(subs));
        assert_eq!(s2, "subscription");
        assert_eq!(linked_sub, Some(sub_id));
        Ok(())
    })
    .unwrap();
}

#[test]
fn apply_rule_to_existing_protects_manual_raw_sms_transfers_and_exclude_tx_id() {
    let db = open_in_memory_for_test();
    db.with_conn(|conn| {
        let shopping = cat_id(conn, "Shopping");
        let groceries = cat_id(conn, "Groceries");
        let acc = resolve_or_create_account(conn, "COMBANK", Some("1234"), None, 1_000)?;

        // (a) auto expense (should update)
        let tx_a = insert_tx(conn, acc, Direction::Expense, 100_000, "Keells Super", None, Some(groceries), None, 1_000, None);
        conn.execute("UPDATE transactions SET source = 'sms', category_source = 'auto', labels_json = '[\"weekly\"]' WHERE id = ?1", params![tx_a]).unwrap();
        // (b) manual expense (protected)
        let tx_b = insert_tx(conn, acc, Direction::Expense, 200_000, "Keells Super", None, Some(groceries), None, 2_000, None);
        conn.execute("UPDATE transactions SET category_source = 'manual' WHERE id = ?1", params![tx_b]).unwrap();
        // (c) raw_sms expense (protected)
        let tx_c = insert_tx(conn, acc, Direction::Expense, 300_000, "Keells Super", None, Some(groceries), None, 3_000, None);
        conn.execute("UPDATE transactions SET source = 'sms', category_source = 'raw_sms' WHERE id = ?1", params![tx_c]).unwrap();
        // (d) linked transfer (protected)
        let tx_d = insert_tx(conn, acc, Direction::Transfer, 400_000, "Keells Super", None, Some(groceries), None, 4_000, None);
        conn.execute("UPDATE transactions SET transfer_pair_id = 'trf_1_2', category_source = 'auto' WHERE id = ?1", params![tx_d]).unwrap();
        // (e) auto expense excluded via exclude_tx_id (protected)
        let tx_e = insert_tx(conn, acc, Direction::Expense, 500_000, "Keells Super", None, Some(groceries), None, 5_000, None);
        conn.execute("UPDATE transactions SET source = 'sms', category_source = 'auto' WHERE id = ?1", params![tx_e]).unwrap();

        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, add_labels_json, priority, is_enabled)
             VALUES ('Keells Shopping', 'merchant', 'keells', ?1, '[\"groceries-run\"]', 50, 1)",
            params![shopping],
        )
        .unwrap();
        let rule_id = conn.last_insert_rowid();

        let dry = moneyyyy_core::classify::apply_rule_to_existing(conn, rule_id, Some(tx_e), true)?;
        assert_eq!(dry.updated_count, 1);
        assert_eq!(dry.blocked_by_rule_name, None);

        // Dry run must leave tx_a unchanged.
        let cat_a_before: Option<i64> = conn.query_row("SELECT category_id FROM transactions WHERE id = ?1", params![tx_a], |r| r.get(0)).unwrap();
        assert_eq!(cat_a_before, Some(groceries));

        let applied = moneyyyy_core::classify::apply_rule_to_existing(conn, rule_id, Some(tx_e), false)?;
        assert_eq!(applied.updated_count, 1);

        let (cat_a, src_a, labels_a): (Option<i64>, String, String) = conn
            .query_row("SELECT category_id, category_source, labels_json FROM transactions WHERE id = ?1", params![tx_a], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
            .unwrap();
        assert_eq!(cat_a, Some(shopping));
        assert_eq!(src_a, "rule");
        assert!(labels_a.contains("weekly") && labels_a.contains("groceries-run"));

        for protected_id in [tx_b, tx_c, tx_d, tx_e] {
            let cat: Option<i64> = conn.query_row("SELECT category_id FROM transactions WHERE id = ?1", params![protected_id], |r| r.get(0)).unwrap();
            assert_eq!(cat, Some(groceries), "protected tx {protected_id} must not change");
        }
        Ok(())
    })
    .unwrap();
}

#[test]
fn apply_rule_to_existing_reports_higher_priority_blocking_rule() {
    let db = open_in_memory_for_test();
    db.with_conn(|conn| {
        let groceries = cat_id(conn, "Groceries");
        let dining = cat_id(conn, "Dining");
        let acc = resolve_or_create_account(conn, "COMBANK", Some("1234"), None, 1_000)?;
        let tx = insert_tx(conn, acc, Direction::Expense, 100_000, "Keells Super", None, Some(groceries), None, 1_000, None);
        conn.execute("UPDATE transactions SET source = 'sms', category_source = 'auto' WHERE id = ?1", params![tx]).unwrap();

        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, priority, is_enabled)
             VALUES ('Keells Groceries', 'merchant', 'keells', ?1, 100, 1)",
            params![groceries],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, priority, is_enabled)
             VALUES ('Keells Dining', 'merchant', 'keells', ?1, 50, 1)",
            params![dining],
        )
        .unwrap();
        let low_rule_id = conn.last_insert_rowid();

        let res = moneyyyy_core::classify::apply_rule_to_existing(conn, low_rule_id, None, false)?;
        assert_eq!(res.blocked_by_rule_name.as_deref(), Some("Keells Groceries"));
        let cat: Option<i64> = conn.query_row("SELECT category_id FROM transactions WHERE id = ?1", params![tx], |r| r.get(0)).unwrap();
        assert_eq!(cat, Some(groceries));
        Ok(())
    })
    .unwrap();
}

#[test]
fn apply_rule_to_existing_skips_raw_sms_rules_and_matches_sender_via_bank_key() {
    let db = open_in_memory_for_test();
    db.with_conn(|conn| {
        let shopping = cat_id(conn, "Shopping");
        let uncat = cat_id(conn, "Uncategorized");
        let combank = resolve_or_create_account(conn, "COMBANK", Some("1234"), None, 1_000)?;
        let hnb = resolve_or_create_account(conn, "HNB", Some("5678"), None, 1_000)?;
        let tx_comb = insert_tx(conn, combank, Direction::Expense, 10_000, "Mystery A", None, Some(uncat), None, 1_000, None);
        let tx_hnb = insert_tx(conn, hnb, Direction::Expense, 20_000, "Mystery B", None, Some(uncat), None, 2_000, None);
        conn.execute("UPDATE transactions SET source = 'sms', category_source = 'auto' WHERE id IN (?1, ?2)", params![tx_comb, tx_hnb]).unwrap();

        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, priority, is_enabled)
             VALUES ('Raw Ignore', 'raw_sms', 'mystery', ?1, 50, 1)",
            params![shopping],
        )
        .unwrap();
        let raw_rule_id = conn.last_insert_rowid();
        assert_eq!(moneyyyy_core::classify::apply_rule_to_existing(conn, raw_rule_id, None, false)?.updated_count, 0);

        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, priority, is_enabled)
             VALUES ('ComBank Shop', 'sender', 'COMBANK', ?1, 50, 1)",
            params![shopping],
        )
        .unwrap();
        let sender_rule_id = conn.last_insert_rowid();
        let res = moneyyyy_core::classify::apply_rule_to_existing(conn, sender_rule_id, None, false)?;
        assert_eq!(res.updated_count, 1);

        let c_comb: Option<i64> = conn.query_row("SELECT category_id FROM transactions WHERE id = ?1", params![tx_comb], |r| r.get(0)).unwrap();
        let c_hnb: Option<i64> = conn.query_row("SELECT category_id FROM transactions WHERE id = ?1", params![tx_hnb], |r| r.get(0)).unwrap();
        assert_eq!(c_comb, Some(shopping));
        assert_eq!(c_hnb, Some(uncat));
        Ok(())
    })
    .unwrap();
}

#[test]
fn reapply_all_rules_preserves_manual_raw_sms_and_paused_subscriptions() {
    let db = open_in_memory_for_test();
    db.with_conn(|conn| {
        let shopping = cat_id(conn, "Shopping");
        let dining = cat_id(conn, "Dining");
        let groceries = cat_id(conn, "Groceries");
        let uncat = cat_id(conn, "Uncategorized");
        let acc = resolve_or_create_account(conn, "COMBANK", Some("1234"), None, 1_000)?;

        conn.execute(
            "INSERT INTO subscriptions (merchant_key, display_name, amount_minor, cadence, category_id, status)
             VALUES ('paused club', 'Paused Club', 50000, 'monthly', ?1, 'paused')",
            params![shopping],
        )
        .unwrap();
        let paused_sub_id = conn.last_insert_rowid();

        let tx_manual = insert_tx(conn, acc, Direction::Expense, 10_000, "Burger Place", None, Some(shopping), None, 1_000, None);
        conn.execute("UPDATE transactions SET category_source = 'manual' WHERE id = ?1", params![tx_manual]).unwrap();

        let tx_raw = insert_tx(conn, acc, Direction::Expense, 20_000, "Burger Place", None, Some(shopping), None, 2_000, None);
        conn.execute("UPDATE transactions SET source = 'sms', category_source = 'raw_sms' WHERE id = ?1", params![tx_raw]).unwrap();

        let tx_rule = insert_tx(conn, acc, Direction::Expense, 30_000, "Burger Place", None, Some(uncat), None, 3_000, None);
        conn.execute("UPDATE transactions SET source = 'sms', category_source = 'auto' WHERE id = ?1", params![tx_rule]).unwrap();

        let tx_paused = insert_tx(conn, acc, Direction::Expense, 50_000, "Paused Club", None, Some(shopping), None, 4_000, None);
        conn.execute("UPDATE transactions SET source = 'sms', category_source = 'auto', subscription_id = ?2 WHERE id = ?1", params![tx_paused, paused_sub_id]).unwrap();

        let tx_builtin = insert_tx(conn, acc, Direction::Expense, 40_000, "Keells Super", None, Some(uncat), None, 5_000, None);
        conn.execute("UPDATE transactions SET source = 'sms', category_source = 'auto' WHERE id = ?1", params![tx_builtin]).unwrap();

        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, priority, is_enabled)
             VALUES ('Burger Dining', 'merchant', 'burger', ?1, 50, 1)",
            params![dining],
        )
        .unwrap();

        let dry = moneyyyy_core::classify::reapply_all_rules(conn, true)?;
        assert_eq!(dry, 2); // tx_rule + tx_builtin

        let applied = moneyyyy_core::classify::reapply_all_rules(conn, false)?;
        assert_eq!(applied, 2);

        let cat = |id: i64| -> Option<i64> {
            conn.query_row("SELECT category_id FROM transactions WHERE id = ?1", params![id], |r| r.get(0)).unwrap()
        };
        assert_eq!(cat(tx_manual), Some(shopping));
        assert_eq!(cat(tx_raw), Some(shopping));
        assert_eq!(cat(tx_rule), Some(dining));
        assert_eq!(cat(tx_builtin), Some(groceries));
        let paused_link: Option<i64> = conn.query_row("SELECT subscription_id FROM transactions WHERE id = ?1", params![tx_paused], |r| r.get(0)).unwrap();
        assert_eq!(paused_link, Some(paused_sub_id));
        Ok(())
    })
    .unwrap();
}

#[test]
fn reapply_all_rules_matches_template_sender_pattern_as_well_as_bank_key() {
    let db = open_in_memory_for_test();
    db.with_conn(|conn| {
        let telecom = cat_id(conn, "Telecom");
        let subs = cat_id(conn, "Subscriptions");
        let acc = resolve_or_create_account(conn, "COMBANK", Some("1234"), None, 1_000)?;
        conn.execute(
            "INSERT INTO sms_templates (sender_pattern, name, direction, anchors_json, priority, is_builtin, is_enabled)
             VALUES ('COMB-8822', 'Custom ComBank', 'expense', '[]', 10, 0, 1)",
            [],
        )
        .unwrap();
        let tpl_id = conn.last_insert_rowid();
        conn.execute(
            "INSERT INTO subscriptions (merchant_key, display_name, amount_minor, cadence, category_id, status)
             VALUES ('mystery service', 'Mystery Service', 50000, 'monthly', ?1, 'active')",
            params![subs],
        )
        .unwrap();
        let tx = insert_tx(conn, acc, Direction::Expense, 50_000, "Mystery Service", None, Some(telecom), None, 1_000, None);
        conn.execute(
            "UPDATE transactions SET source = 'sms', category_source = 'rule', template_id = ?2 WHERE id = ?1",
            params![tx, tpl_id],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, priority, is_enabled)
             VALUES ('Sender 8822', 'sender', '8822', ?1, 60, 1)",
            params![telecom],
        )
        .unwrap();

        let changed = moneyyyy_core::classify::reapply_all_rules(conn, false)?;
        // Only subscription_id should link; sender rule must still win category over Subscriptions!
        assert_eq!(changed, 1);
        let (cat, src): (Option<i64>, String) = conn
            .query_row("SELECT category_id, category_source FROM transactions WHERE id = ?1", params![tx], |r| Ok((r.get(0)?, r.get(1)?)))
            .unwrap();
        assert_eq!(cat, Some(telecom));
        assert_eq!(src, "rule");
        Ok(())
    })
    .unwrap();
}

#[test]
fn reapply_all_rules_dry_run_and_apply_counts_never_diverge_via_learned_category() {
    let db = open_in_memory_for_test();
    db.with_conn(|conn| {
        let dining = cat_id(conn, "Dining");
        let uncat = cat_id(conn, "Uncategorized");
        let acc = resolve_or_create_account(conn, "COMBANK", Some("1234"), None, 1_000)?;

        // Two Uncategorized rows with the same merchant: only the first matches the amount-scoped rule.
        let tx_high = insert_tx(
            conn,
            acc,
            Direction::Expense,
            500_000,
            "Mystery Bistro",
            None,
            Some(uncat),
            None,
            1_000,
            None,
        );
        let tx_low = insert_tx(
            conn,
            acc,
            Direction::Expense,
            100_000,
            "Mystery Bistro",
            None,
            Some(uncat),
            None,
            2_000,
            None,
        );
        conn.execute(
            "UPDATE transactions SET source = 'sms', category_source = 'auto' WHERE id IN (?1, ?2)",
            params![tx_high, tx_low],
        )
        .unwrap();

        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, min_amount_minor, set_category_id, priority, is_enabled)
             VALUES ('Big Bistro', 'merchant', 'mystery bistro', 400000, ?1, 50, 1)",
            params![dining],
        )
        .unwrap();

        let dry = moneyyyy_core::classify::reapply_all_rules(conn, true)?;
        let applied = moneyyyy_core::classify::reapply_all_rules(conn, false)?;
        assert_eq!(dry, 1);
        assert_eq!(applied, dry);

        let (cat_high, src_high): (Option<i64>, String) = conn
            .query_row(
                "SELECT category_id, category_source FROM transactions WHERE id = ?1",
                params![tx_high],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        let (cat_low, src_low): (Option<i64>, String) = conn
            .query_row(
                "SELECT category_id, category_source FROM transactions WHERE id = ?1",
                params![tx_low],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_eq!(cat_high, Some(dining));
        assert_eq!(src_high, "rule");
        assert_eq!(cat_low, Some(uncat));
        assert_eq!(src_low, "auto");
        Ok(())
    })
    .unwrap();
}
