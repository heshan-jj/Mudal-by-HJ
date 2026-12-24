use chrono::{DateTime, TimeZone, Utc};
use moneyyyy_core::db::{open_in_memory_for_test, query_ledger, Database, LedgerFilter};
use moneyyyy_core::error::CoreError;
use moneyyyy_core::export::{export_transactions_csv, format_minor_lkr_decimal};
use moneyyyy_core::plan::{add_goal_contribution, compute_budget_progress, compute_goal_progress};
use moneyyyy_core::sms::Direction;
use moneyyyy_core::subs::{detect_subscription_candidates, monthly_equivalent_minor, Cadence};

const MS_PER_DAY: i64 = 86_400_000;

fn insert_account(db: &Database, name: &str, balance_minor: i64) -> i64 {
    db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO accounts (bank_key, name, account_type, balance_minor)
             VALUES ('COMB', ?1, 'savings', ?2)",
            rusqlite::params![name, balance_minor],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(conn.last_insert_rowid())
    })
    .expect("insert account")
}

fn category_id(db: &Database, name: &str) -> i64 {
    db.with_conn(|conn| {
        conn.query_row(
            "SELECT id FROM categories WHERE name = ?1",
            rusqlite::params![name],
            |r| r.get(0),
        )
        .map_err(|e| CoreError::Db(e.to_string()))
    })
    .expect("category id")
}

#[allow(clippy::too_many_arguments)]
fn insert_tx(
    db: &Database,
    account_id: i64,
    direction: &str,
    amount_minor: i64,
    merchant: &str,
    raw_merchant: Option<&str>,
    category_id: Option<i64>,
    labels_json: &str,
    balance_after_minor: Option<i64>,
    occurred_at_ms: i64,
    notes: Option<&str>,
    is_excluded: i64,
) -> i64 {
    db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO transactions (
                account_id, direction, amount_minor, merchant, raw_merchant,
                category_id, labels_json, balance_after_minor, occurred_at,
                source, notes, is_excluded
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, 'sms', ?10, ?11)",
            rusqlite::params![
                account_id,
                direction,
                amount_minor,
                merchant,
                raw_merchant,
                category_id,
                labels_json,
                balance_after_minor,
                occurred_at_ms,
                notes,
                is_excluded,
            ],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(conn.last_insert_rowid())
    })
    .expect("insert tx")
}

fn utc_ms(y: i32, m: u32, d: u32, hh: u32, mm: u32, ss: u32) -> i64 {
    let dt: DateTime<Utc> = Utc
        .with_ymd_and_hms(y, m, d, hh, mm, ss)
        .single()
        .expect("valid utc datetime");
    dt.timestamp_millis()
}

#[test]
fn detects_monthly_subscription_with_fx_drift() {
    let db = open_in_memory_for_test();
    let acc = insert_account(&db, "COMB Main", 5_000_000);
    let subs_cat = category_id(&db, "Subscriptions");

    let t1 = utc_ms(2026, 1, 5, 10, 0, 0);
    let t2 = t1 + 30 * MS_PER_DAY;
    let t3 = t2 + 31 * MS_PER_DAY;

    insert_tx(&db, acc, "expense", 295_000, "Netflix", Some("NETFLIX.COM"), Some(subs_cat), "[]", None, t1, None, 0);
    insert_tx(&db, acc, "expense", 301_000, "netflix", Some("NETFLIX.COM"), Some(subs_cat), "[]", None, t2, None, 0);
    insert_tx(&db, acc, "expense", 298_000, "NETFLIX", Some("NETFLIX.COM"), Some(subs_cat), "[]", None, t3, None, 0);

    // Out-of-tolerance (>10%) duplicate merchant should not be detected.
    insert_tx(&db, acc, "expense", 100_000, "WildBill", None, None, "[]", None, t1, None, 0);
    insert_tx(&db, acc, "expense", 150_000, "WildBill", None, None, "[]", None, t2, None, 0);

    let created = detect_subscription_candidates(&db).expect("detect candidates");
    assert_eq!(created, 1);

    let (sub_id, cadence, status, amount, last_paid, next_due): (i64, String, String, i64, i64, i64) =
        db.with_conn(|conn| {
            conn.query_row(
                "SELECT id, cadence, status, amount_minor, last_paid_at, next_due_at
                 FROM subscriptions WHERE merchant_key = 'netflix'",
                [],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?)),
            )
            .map_err(|e| CoreError::Db(e.to_string()))
        })
        .expect("fetch netflix subscription");

    assert_eq!(cadence, "monthly");
    assert_eq!(status, "candidate");
    assert_eq!(amount, 298_000);
    assert_eq!(last_paid, t3);
    assert_eq!(next_due, t3 + Cadence::Monthly.interval_days() * MS_PER_DAY);

    // Adding a newer charge updates candidate's last_paid_at/next_due_at without creating a duplicate.
    let t4 = t3 + 30 * MS_PER_DAY;
    insert_tx(&db, acc, "expense", 299_000, "Netflix", Some("NETFLIX.COM"), Some(subs_cat), "[]", None, t4, None, 0);
    let created_again = detect_subscription_candidates(&db).expect("re-detect candidates");
    assert_eq!(created_again, 0);

    let updated_last_paid: i64 = db
        .with_conn(|conn| {
            conn.query_row(
                "SELECT last_paid_at FROM subscriptions WHERE id = ?1",
                rusqlite::params![sub_id],
                |r| r.get(0),
            )
            .map_err(|e| CoreError::Db(e.to_string()))
        })
        .expect("fetch updated last_paid_at");
    assert_eq!(updated_last_paid, t4);

    // Dismissing prevents recreation or resurrection on re-run.
    db.with_conn(|conn| {
        conn.execute(
            "UPDATE subscriptions SET status = 'dismissed' WHERE id = ?1",
            rusqlite::params![sub_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))
    })
    .expect("dismiss subscription");

    let created_after_dismiss = detect_subscription_candidates(&db).expect("detect after dismiss");
    assert_eq!(created_after_dismiss, 0);

    let count_and_status: (i64, String) = db
        .with_conn(|conn| {
            conn.query_row(
                "SELECT COUNT(*), MIN(status) FROM subscriptions WHERE merchant_key = 'netflix'",
                [],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .map_err(|e| CoreError::Db(e.to_string()))
        })
        .expect("count netflix rows");
    assert_eq!(count_and_status, (1, "dismissed".to_string()));

    assert_eq!(monthly_equivalent_minor(100_000, Cadence::Weekly), 433_333);
    assert_eq!(monthly_equivalent_minor(298_000, Cadence::Monthly), 298_000);
    assert_eq!(monthly_equivalent_minor(300_000, Cadence::Quarterly), 100_000);
    assert_eq!(monthly_equivalent_minor(1_200_000, Cadence::Yearly), 100_000);
}

#[test]
fn budget_excludes_transfers_and_income() {
    let db = open_in_memory_for_test();
    let acc = insert_account(&db, "COMB Main", 10_000_000);
    let groceries = category_id(&db, "Groceries");
    let dining = category_id(&db, "Dining");
    let now = utc_ms(2026, 3, 15, 12, 0, 0);

    // Within March 2026
    insert_tx(&db, acc, "expense", 1_000_000, "Keells", None, Some(groceries), "[]", None, now - 2 * MS_PER_DAY, None, 0);
    insert_tx(&db, acc, "income", 10_000_000, "Salary", None, None, "[]", None, now - MS_PER_DAY, None, 0);
    insert_tx(&db, acc, "transfer", 2_000_000, "Self Transfer", None, None, "[]", None, now, None, 0);
    // Excluded expense should be ignored
    insert_tx(&db, acc, "expense", 500_000, "Refunded", None, Some(groceries), "[]", None, now, None, 1);
    // Previous month expense should be ignored
    insert_tx(&db, acc, "expense", 700_000, "Keells Feb", None, Some(groceries), "[]", None, utc_ms(2026, 2, 20, 10, 0, 0), None, 0);

    db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO budgets (name, period, limit_minor, category_ids_json, account_ids_json, is_enabled)
             VALUES ('March Total', 'monthly', 5_000_000, '[]', '[]', 1)",
            [],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        conn.execute(
            "INSERT INTO budgets (name, period, limit_minor, category_ids_json, account_ids_json, is_enabled)
             VALUES ('Dining Only', 'monthly', 200_000, ?1, '[]', 1)",
            rusqlite::params![format!("[{dining}]")],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        conn.execute(
            "INSERT INTO budgets (name, period, limit_minor, category_ids_json, account_ids_json, is_enabled)
             VALUES ('Disabled', 'monthly', 100_000, '[]', '[]', 0)",
            [],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(())
    })
    .expect("insert budgets");

    let progress = compute_budget_progress(&db, now).expect("compute budget progress");
    assert_eq!(progress.len(), 2);

    let total = &progress[0];
    assert_eq!(total.name, "March Total");
    assert_eq!(total.spent_minor, 1_000_000);
    assert_eq!(total.remaining_minor, 4_000_000);
    assert!(!total.is_over);
    assert!(total.pace_ratio.is_finite() && total.pace_ratio > 0.0 && total.pace_ratio < 1.0);

    let dining_budget = &progress[1];
    assert_eq!(dining_budget.name, "Dining Only");
    assert_eq!(dining_budget.spent_minor, 0);
    assert_eq!(dining_budget.remaining_minor, 200_000);

    // Pace ratio stays finite at exact start of a one-off budget.
    let start = utc_ms(2026, 4, 1, 0, 0, 0);
    db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO budgets (name, period, limit_minor, start_at, end_at, is_enabled)
             VALUES ('Trip', 'one_off', 1_000_000, ?1, ?2, 1)",
            rusqlite::params![start, start + 10 * MS_PER_DAY],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(())
    })
    .expect("insert one_off budget");
    let at_start = compute_budget_progress(&db, start).expect("budget at start");
    assert!(at_start.iter().all(|b| b.pace_ratio.is_finite()));
}

#[test]
fn goal_contribution_updates_current_and_required_monthly() {
    let db = open_in_memory_for_test();
    let now = utc_ms(2026, 1, 1, 0, 0, 0);
    let six_months_ahead = utc_ms(2026, 7, 2, 0, 0, 0);
    let linked_acc = insert_account(&db, "Savings Goal Acc", 2_500_000);

    let (goal_id, linked_goal_id): (i64, i64) = db
        .with_conn(|conn| {
            conn.execute(
                "INSERT INTO goals (name, target_minor, current_minor, target_date)
                 VALUES ('Emergency Fund', 12_000_000, 0, ?1)",
                rusqlite::params![six_months_ahead],
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;
            let g1 = conn.last_insert_rowid();

            conn.execute(
                "INSERT INTO goals (name, target_minor, current_minor, target_date, linked_account_id)
                 VALUES ('Laptop', 5_000_000, 0, ?1, ?2)",
                rusqlite::params![six_months_ahead, linked_acc],
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;
            let g2 = conn.last_insert_rowid();
            Ok((g1, g2))
        })
        .expect("insert goals");

    add_goal_contribution(&db, goal_id, 6_000_000, Some("Bonus"), now).expect("add contribution");
    add_goal_contribution(&db, linked_goal_id, 500_000, Some("Top up"), now).expect("add linked contribution");
    assert!(matches!(
        add_goal_contribution(&db, 9999, 100_000, None, now),
        Err(CoreError::NotFound(_))
    ));

    let goals = compute_goal_progress(&db, now).expect("compute goal progress");
    assert_eq!(goals.len(), 2);

    let g1 = &goals[0];
    assert_eq!(g1.current_minor, 6_000_000);
    assert!((g1.percent - 50.0).abs() < 0.01);
    assert!(!g1.is_completed);
    let req = g1.required_monthly_minor.expect("required monthly");
    assert!(
        (980_000..=1_020_000).contains(&req),
        "expected ~1_000_000, got {req}"
    );

    let g2 = &goals[1];
    assert_eq!(g2.current_minor, 3_000_000);
    assert!((g2.percent - 60.0).abs() < 0.01);
    assert!(!g2.is_completed);

    let (db_current, db_completed): (i64, i64) = db
        .with_conn(|conn| {
            conn.query_row(
                "SELECT current_minor, is_completed FROM goals WHERE id = ?1",
                rusqlite::params![linked_goal_id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .map_err(|e| CoreError::Db(e.to_string()))
        })
        .expect("fetch linked goal columns");
    assert_eq!(db_current, g2.current_minor);
    assert_eq!(db_completed, 0);

    add_goal_contribution(&db, linked_goal_id, 2_000_000, Some("Finish laptop"), now + MS_PER_DAY)
        .expect("complete linked goal");
    let (db_current_done, db_completed_done): (i64, i64) = db
        .with_conn(|conn| {
            conn.query_row(
                "SELECT current_minor, is_completed FROM goals WHERE id = ?1",
                rusqlite::params![linked_goal_id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .map_err(|e| CoreError::Db(e.to_string()))
        })
        .expect("fetch completed linked goal columns");
    assert_eq!(db_current_done, 5_000_000);
    assert_eq!(db_completed_done, 1);

    add_goal_contribution(&db, goal_id, 6_000_000, Some("Final"), now + MS_PER_DAY)
        .expect("complete goal");
    let goals_after = compute_goal_progress(&db, now).expect("compute after completion");
    assert!(goals_after[0].is_completed);
    assert_eq!(goals_after[0].required_monthly_minor, None);
    assert!((goals_after[0].percent - 100.0).abs() < 0.01);
    assert_eq!(goals_after[1].current_minor, 5_000_000);
    assert!(goals_after[1].is_completed);
}

#[test]
fn budget_bounds_use_slst_midnight() {
    let db = open_in_memory_for_test();
    let acc = insert_account(&db, "COMB Main", 10_000_000);
    // 2026-02-28 20:00:00 UTC == 2026-03-01 01:30:00 SLST (+05:30)
    let tx_ts = utc_ms(2026, 2, 28, 20, 0, 0);
    insert_tx(&db, acc, "expense", 400_000, "Midnight Cafe", None, None, "[]", None, tx_ts, None, 0);

    db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO budgets (name, period, limit_minor, is_enabled)
             VALUES ('Monthly', 'monthly', 1_000_000, 1)",
            [],
        )
        .map_err(|e| CoreError::Db(e.to_string()))
    })
    .expect("insert monthly budget");

    let feb_progress = compute_budget_progress(&db, utc_ms(2026, 2, 28, 12, 0, 0)).expect("feb budget");
    let mar_progress = compute_budget_progress(&db, utc_ms(2026, 3, 1, 6, 0, 0)).expect("mar budget");
    assert_eq!(feb_progress[0].spent_minor, 0);
    assert_eq!(mar_progress[0].spent_minor, 400_000);
}

#[test]
fn csv_export_rfc4180_unicode_and_exact_decimals() {
    assert_eq!(format_minor_lkr_decimal(345_005), "3450.05");
    assert_eq!(format_minor_lkr_decimal(0), "0.00");
    assert_eq!(format_minor_lkr_decimal(-1250), "-12.50");
    assert_eq!(format_minor_lkr_decimal(-5), "-0.05");
    assert_eq!(
        format_minor_lkr_decimal(i64::MIN),
        "-92233720368547758.08"
    );

    let db = open_in_memory_for_test();
    let acc = insert_account(&db, "HNB, \"Main\"", 0);
    let groceries = category_id(&db, "Groceries");

    // 2026-03-01 19:00:00 UTC == 2026-03-02 00:30:00 SLST (+05:30)
    let ts1 = utc_ms(2026, 3, 1, 19, 0, 0);
    let ts2 = ts1 - 60_000;
    let ts3 = ts2 - 60_000;

    insert_tx(
        &db,
        acc,
        "expense",
        345_005,
        "සුපර්, \"Store\"",
        Some("RAW\nLINE"),
        Some(groceries),
        "[\"groceries\",\"home\"]",
        Some(-1250),
        ts1,
        Some("note with \"quotes\"\nand newline"),
        0,
    );
    insert_tx(
        &db,
        acc,
        "income",
        0,
        "Zero Check",
        None,
        None,
        "[]",
        Some(0),
        ts2,
        None,
        0,
    );
    insert_tx(
        &db,
        acc,
        "transfer",
        -1250,
        "Adjustment",
        None,
        None,
        "[]",
        None,
        ts3,
        None,
        0,
    );

    let filtered = query_ledger(
        &db,
        &LedgerFilter {
            direction: Some(Direction::Expense),
            search: Some("store".to_string()),
            ..LedgerFilter::default()
        },
    )
    .expect("query ledger");
    assert_eq!(filtered.len(), 1);
    assert_eq!(filtered[0].merchant, "සුපර්, \"Store\"");
    assert_eq!(filtered[0].labels, vec!["groceries", "home"]);
    assert_eq!(filtered[0].category_name, "Groceries");

    let csv = export_transactions_csv(&db, &LedgerFilter::default()).expect("export csv");
    let expected_header =
        "date,time,direction,amount_lkr,merchant,raw_merchant,category,labels,account,balance_after_lkr,notes,source";
    assert!(csv.starts_with(expected_header));
    assert!(csv.contains("2026-03-02,00:30:00,expense,3450.05,\"සුපර්, \"\"Store\"\"\",\"RAW\nLINE\",Groceries,groceries;home,\"HNB, \"\"Main\"\"\",-12.50,\"note with \"\"quotes\"\"\nand newline\",sms"));
    assert!(csv.contains(",income,0.00,Zero Check,,Uncategorized,,\"HNB, \"\"Main\"\"\",0.00,,sms"));
    assert!(csv.contains(",transfer,-12.50,Adjustment,,Uncategorized,,\"HNB, \"\"Main\"\"\",,,sms"));

    let rows = parse_rfc4180(&csv);
    assert_eq!(rows.len(), 4);
    assert!(rows.iter().all(|r| r.len() == 12));
    assert_eq!(rows[1][4], "සුපර්, \"Store\"");
    assert_eq!(rows[1][5], "RAW\nLINE");
    assert_eq!(rows[1][9], "-12.50");
    assert_eq!(rows[1][10], "note with \"quotes\"\nand newline");
    assert_eq!(rows[2][3], "0.00");
    assert_eq!(rows[3][3], "-12.50");
}

fn parse_rfc4180(input: &str) -> Vec<Vec<String>> {
    let mut rows = Vec::new();
    let mut row = Vec::new();
    let mut field = String::new();
    let mut chars = input.chars().peekable();
    let mut in_quotes = false;

    while let Some(ch) = chars.next() {
        if in_quotes {
            if ch == '"' {
                if chars.peek() == Some(&'"') {
                    chars.next();
                    field.push('"');
                } else {
                    in_quotes = false;
                }
            } else {
                field.push(ch);
            }
        } else {
            match ch {
                '"' => in_quotes = true,
                ',' => {
                    row.push(std::mem::take(&mut field));
                }
                '\r' => {
                    if chars.peek() == Some(&'\n') {
                        chars.next();
                    }
                    row.push(std::mem::take(&mut field));
                    rows.push(std::mem::take(&mut row));
                }
                '\n' => {
                    row.push(std::mem::take(&mut field));
                    rows.push(std::mem::take(&mut row));
                }
                _ => field.push(ch),
            }
        }
    }

    assert!(!in_quotes, "unterminated quoted CSV field");
    if !field.is_empty() || !row.is_empty() {
        row.push(field);
        rows.push(row);
    }
    rows
}

#[test]
fn query_ledger_uncategorized_only_matches_null_and_uncategorized_category() {
    let db = open_in_memory_for_test();
    let acc = insert_account(&db, "COMB Main", 5_000_000);
    let uncat = category_id(&db, "Uncategorized");
    let groceries = category_id(&db, "Groceries");
    let t = utc_ms(2026, 3, 1, 10, 0, 0);

    insert_tx(&db, acc, "expense", 10_000, "NullCat", None, None, "[]", None, t, None, 0);
    insert_tx(&db, acc, "expense", 20_000, "SeededUncat", None, Some(uncat), "[]", None, t + 1000, None, 0);
    insert_tx(&db, acc, "expense", 30_000, "Keells", None, Some(groceries), "[]", None, t + 2000, None, 0);

    let rows = query_ledger(
        &db,
        &LedgerFilter {
            uncategorized_only: true,
            ..LedgerFilter::default()
        },
    )
    .expect("query uncategorized");

    let merchants: Vec<&str> = rows.iter().map(|r| r.merchant.as_str()).collect();
    assert_eq!(merchants, vec!["SeededUncat", "NullCat"]);
}

#[test]
fn detect_subscription_moves_auto_rows_to_subscriptions_and_protects_manual_raw_sms_and_rules() {
    let db = open_in_memory_for_test();
    let acc = insert_account(&db, "COMB Main", 5_000_000);
    let subs_cat = category_id(&db, "Subscriptions");
    let uncat = category_id(&db, "Uncategorized");
    let shopping = category_id(&db, "Shopping");
    let dining = category_id(&db, "Dining");
    let t1 = utc_ms(2026, 1, 10, 10, 0, 0);

    let r1 = insert_tx(&db, acc, "expense", 150_000, "Spotify", None, Some(uncat), "[]", None, t1, None, 0);
    let r2 = insert_tx(&db, acc, "expense", 150_000, "Spotify", None, Some(shopping), "[]", None, t1 + 30 * MS_PER_DAY, None, 0);
    let r3 = insert_tx(&db, acc, "expense", 150_000, "Spotify", None, Some(dining), "[]", None, t1 + 60 * MS_PER_DAY, None, 0);
    let r4 = insert_tx(&db, acc, "expense", 150_000, "Spotify", None, Some(dining), "[]", None, t1 + 90 * MS_PER_DAY, None, 0);

    db.with_conn(|conn| {
        conn.execute("UPDATE transactions SET category_source = 'auto' WHERE id = ?1", rusqlite::params![r1]).unwrap();
        conn.execute("UPDATE transactions SET category_source = 'manual' WHERE id = ?1", rusqlite::params![r2]).unwrap();
        conn.execute("UPDATE transactions SET category_source = 'raw_sms' WHERE id = ?1", rusqlite::params![r3]).unwrap();
        conn.execute("UPDATE transactions SET category_source = 'rule' WHERE id = ?1", rusqlite::params![r4]).unwrap();
        conn.execute(
            "INSERT INTO rules (name, match_field, match_pattern, set_category_id, priority, is_enabled)
             VALUES ('Spotify Dining', 'merchant', 'spotify', ?1, 50, 1)",
            rusqlite::params![dining],
        )
        .unwrap();
        Ok(())
    })
    .unwrap();

    let created = detect_subscription_candidates(&db).expect("detect spotify");
    assert_eq!(created, 1);

    db.with_conn(|conn| {
        let (sub_id, sub_cat): (i64, Option<i64>) = conn
            .query_row("SELECT id, category_id FROM subscriptions WHERE merchant_key = 'spotify'", [], |r| Ok((r.get(0)?, r.get(1)?)))
            .unwrap();
        assert_eq!(sub_cat, Some(subs_cat));

        let row = |id: i64| -> (Option<i64>, String, Option<i64>) {
            conn.query_row(
                "SELECT category_id, category_source, subscription_id FROM transactions WHERE id = ?1",
                rusqlite::params![id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap()
        };
        assert_eq!(row(r1), (Some(uncat), "auto".to_string(), Some(sub_id)));
        assert_eq!(row(r2), (Some(shopping), "manual".to_string(), Some(sub_id)));
        assert_eq!(row(r3), (Some(dining), "raw_sms".to_string(), Some(sub_id)));
        assert_eq!(row(r4), (Some(dining), "rule".to_string(), Some(sub_id)));
        // Verify without overriding rule, auto row moves to Subscriptions.
        conn.execute("UPDATE rules SET is_enabled = 0", []).unwrap();
        conn.execute("UPDATE transactions SET subscription_id = NULL WHERE id = ?1", rusqlite::params![r1]).unwrap();
        moneyyyy_core::subs::sync_subscription_transactions(conn, sub_id, false)?;
        assert_eq!(row(r1), (Some(subs_cat), "subscription".to_string(), Some(sub_id)));
        assert_eq!(row(r4), (Some(dining), "rule".to_string(), Some(sub_id)));
        Ok(())
    })
    .unwrap();
}

#[test]
fn detect_subscription_links_renamed_merchant_via_raw_merchant() {
    let db = open_in_memory_for_test();
    let acc = insert_account(&db, "COMB Main", 5_000_000);
    let subs_cat = category_id(&db, "Subscriptions");
    let uncat = category_id(&db, "Uncategorized");
    let t1 = utc_ms(2026, 1, 10, 10, 0, 0);

    let r1 = insert_tx(&db, acc, "expense", 290_000, "Home Stream", Some("NETFLIX.COM"), Some(uncat), "[]", None, t1, None, 0);
    let r2 = insert_tx(&db, acc, "expense", 290_000, "Home Stream", Some("NETFLIX.COM"), Some(uncat), "[]", None, t1 + 30 * MS_PER_DAY, None, 0);

    let sub_id = db
        .with_conn(|conn| {
            conn.execute(
                "INSERT INTO subscriptions (merchant_key, display_name, amount_minor, cadence, category_id, status)
                 VALUES ('netflix.com', 'Netflix', 290000, 'monthly', ?1, 'active')",
                rusqlite::params![subs_cat],
            )
            .unwrap();
            let sub_id = conn.last_insert_rowid();
            moneyyyy_core::subs::sync_subscription_transactions(conn, sub_id, false)?;
            Ok(sub_id)
        })
        .unwrap();

    db.with_conn(|conn| {
        for id in [r1, r2] {
            let linked: Option<i64> = conn
                .query_row("SELECT subscription_id FROM transactions WHERE id = ?1", rusqlite::params![id], |r| r.get(0))
                .unwrap();
            assert_eq!(linked, Some(sub_id));
        }
        Ok(())
    })
    .unwrap();
}

#[test]
fn dismiss_subscription_clears_all_rows_before_reclassifying_without_learned_leak() {
    let db = open_in_memory_for_test();
    let acc = insert_account(&db, "COMB Main", 5_000_000);
    let telecom = category_id(&db, "Telecom");
    let shopping = category_id(&db, "Shopping");
    let t1 = utc_ms(2026, 1, 10, 10, 0, 0);

    let r1 = insert_tx(&db, acc, "expense", 250_000, "Dialog Axiata", None, Some(telecom), "[]", None, t1, None, 0);
    let r2 = insert_tx(&db, acc, "expense", 250_000, "Dialog Axiata", None, Some(telecom), "[]", None, t1 + 30 * MS_PER_DAY, None, 0);
    let r3 = insert_tx(&db, acc, "expense", 250_000, "Dialog Axiata", None, Some(telecom), "[]", None, t1 + 60 * MS_PER_DAY, None, 0);
    // Manual row linked via raw_merchant so its Shopping override doesn't alter Dialog Axiata's learned habit.
    let r4 = insert_tx(&db, acc, "expense", 250_000, "Dialog Fiber", Some("DIALOG AXIATA"), Some(shopping), "[]", None, t1 + 90 * MS_PER_DAY, None, 0);

    db.with_conn(|conn| {
        for id in [r1, r2, r3] {
            conn.execute("UPDATE transactions SET category_source = 'auto' WHERE id = ?1", rusqlite::params![id]).unwrap();
        }
        conn.execute("UPDATE transactions SET category_source = 'manual' WHERE id = ?1", rusqlite::params![r4]).unwrap();
        Ok(())
    })
    .unwrap();

    assert_eq!(detect_subscription_candidates(&db).unwrap(), 1);

    db.with_conn(|conn| {
        let sub_id: i64 = conn
            .query_row("SELECT id FROM subscriptions WHERE merchant_key = 'dialog axiata'", [], |r| r.get(0))
            .unwrap();
        conn.execute("UPDATE subscriptions SET status = 'dismissed' WHERE id = ?1", rusqlite::params![sub_id]).unwrap();
        moneyyyy_core::subs::dismiss_subscription_transactions(conn, sub_id)?;

        let row = |id: i64| -> (Option<i64>, String, Option<i64>) {
            conn.query_row(
                "SELECT category_id, category_source, subscription_id FROM transactions WHERE id = ?1",
                rusqlite::params![id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap()
        };
        for id in [r1, r2, r3] {
            assert_eq!(row(id), (Some(telecom), "auto".to_string(), None));
        }
        assert_eq!(row(r4), (Some(shopping), "manual".to_string(), None));
        Ok(())
    })
    .unwrap();
}

#[test]
fn dismiss_subscription_does_not_wipe_linked_transfer_category() {
    let db = open_in_memory_for_test();
    let acc = insert_account(&db, "COMB Main", 5_000_000);
    let transfer_cat = category_id(&db, "Transfer");
    let subs_cat = category_id(&db, "Subscriptions");
    let t1 = utc_ms(2026, 2, 1, 10, 0, 0);

    let trf_tx = insert_tx(&db, acc, "transfer", 200_000, "Netflix", None, Some(transfer_cat), "[]", None, t1, None, 0);
    db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO subscriptions (merchant_key, display_name, amount_minor, cadence, category_id, status)
             VALUES ('netflix', 'Netflix', 200000, 'monthly', ?1, 'dismissed')",
            rusqlite::params![subs_cat],
        )
        .unwrap();
        let sub_id = conn.last_insert_rowid();
        conn.execute(
            "UPDATE transactions SET transfer_pair_id = 'trf_1_2', category_source = 'subscription', subscription_id = ?2 WHERE id = ?1",
            rusqlite::params![trf_tx, sub_id],
        )
        .unwrap();
        moneyyyy_core::subs::dismiss_subscription_transactions(conn, sub_id)?;

        let (cat, sub_link): (Option<i64>, Option<i64>) = conn
            .query_row("SELECT category_id, subscription_id FROM transactions WHERE id = ?1", rusqlite::params![trf_tx], |r| Ok((r.get(0)?, r.get(1)?)))
            .unwrap();
        assert_eq!(cat, Some(transfer_cat));
        assert_eq!(sub_link, None);
        Ok(())
    })
    .unwrap();
}
