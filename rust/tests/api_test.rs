use std::sync::Mutex;

use moneyyyy_core::api::{
    add_goal_contribution, auto_guess_sms, close_db, delete_budget, delete_goal, delete_rule,
    delete_template, delete_transaction, export_csv, get_home_summary, get_settings,
    ignore_unparsed, ingest_sms_batch, init_db, list_accounts, list_budgets, list_categories,
    list_goals, list_pending_unparsed, list_rules, list_subscriptions, list_templates,
    merge_accounts, ping, preview_template_matches, query_transactions, refresh_subscriptions,
    save_template_and_backfill, set_setting, set_subscription_status, toggle_template,
    unlink_transfer, update_transaction, upsert_account, upsert_budget, upsert_goal,
    upsert_manual_transaction, upsert_rule, upsert_subscription, AccountUpsertDto,
    BudgetUpsertDto, GoalUpsertDto, LedgerFilterDto, ManualTxInputDto, RawSmsDto, RuleUpsertDto,
    SubscriptionUpsertDto, TxUpdateDto,
};

static TEST_LOCK: Mutex<()> = Mutex::new(());

fn test_db_path(label: &str) -> String {
    let path = std::env::temp_dir().join(format!(
        "moneyyyy_api_{}_{}_{}.db",
        label,
        std::process::id(),
        chrono::Utc::now().timestamp_nanos_opt().unwrap_or(0)
    ));
    let _ = std::fs::remove_file(&path);
    path.to_string_lossy().to_string()
}

fn empty_filter() -> LedgerFilterDto {
    LedgerFilterDto {
        account_id: None,
        category_id: None,
        direction: None,
        search: None,
        from_ms: None,
        to_ms: None,
        uncategorized_only: false,
        limit: None,
        offset: None,
    }
}

fn cleanup(path: &str) {
    let _ = close_db();
    let _ = std::fs::remove_file(path);
    let _ = std::fs::remove_file(format!("{path}-wal"));
    let _ = std::fs::remove_file(format!("{path}-shm"));
}

struct DbCleanup(String);

impl Drop for DbCleanup {
    fn drop(&mut self) {
        cleanup(&self.0);
    }
}

#[test]
fn end_to_end_api_lifecycle_sms_templates_ledger_plan_and_settings() {
    let _guard = TEST_LOCK.lock().unwrap();
    assert_eq!(ping(), "moneyyyy_core ok");

    // Calling before init returns an explicit error.
    let _ = close_db();
    assert!(list_categories().is_err());

    let db_path = test_db_path("e2e");
    let _db_cleanup = DbCleanup(db_path.clone());
    let key = vec![0x42u8; 32];
    init_db(db_path.clone(), key.clone()).unwrap();

    // Wrong key fails without leaving db unrecoverable.
    assert!(init_db(db_path.clone(), vec![0x99u8; 32]).is_err());

    // Default categories & built-in templates seeded.
    let categories = list_categories().unwrap();
    assert!(categories.iter().any(|c| c.name == "Groceries"));
    let dining_id = categories.iter().find(|c| c.name == "Dining").unwrap().id;
    let templates = list_templates().unwrap();
    assert!(templates.len() >= 10);
    let builtin_id = templates.iter().find(|t| t.is_builtin).unwrap().id;
    assert!(delete_template(builtin_id).is_err());
    toggle_template(builtin_id, false).unwrap();
    toggle_template(builtin_id, true).unwrap();

    // Ingest built-in SMS (including recurring Netflix charges to trigger subscription detection) + unknown bank format + OTP noise.
    let day_ms: i64 = 86_400_000;
    let base_ms: i64 = 1_743_465_600_000; // 2025-04-01T00:00:00Z (2025-04-01 05:30 SLST)
    let report = ingest_sms_batch(vec![
        RawSmsDto {
            sender: "COMBANK".to_string(),
            body: "Rs. 3,450.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,200.50".to_string(),
            received_at_ms: base_ms + 3_600_000,
        },
        RawSmsDto {
            sender: "COMBANK".to_string(),
            body: "Rs. 2,900.00 debited from A/C XX1234 for POS purchase at NETFLIX.COM. Avl Bal Rs. 42,300.50".to_string(),
            received_at_ms: base_ms - 29 * day_ms,
        },
        RawSmsDto {
            sender: "COMBANK".to_string(),
            body: "Rs. 2,900.00 debited from A/C XX1234 for POS purchase at NETFLIX.COM. Avl Bal Rs. 39,400.50".to_string(),
            received_at_ms: base_ms + day_ms,
        },
        RawSmsDto {
            sender: "MYBANK".to_string(),
            body: "MYBANK Alert: Spent LKR 1,500.00 at CAFE MOCHA on card XX7788".to_string(),
            received_at_ms: base_ms + 7_200_000,
        },
        RawSmsDto {
            sender: "MYBANK".to_string(),
            body: "MYBANK Alert: Spent LKR 850.00 at PIZZA CORNER on card XX7788".to_string(),
            received_at_ms: base_ms + 8_200_000,
        },
        RawSmsDto {
            sender: "PROMO".to_string(),
            body: "Your OTP is 123456. Do not share with anyone.".to_string(),
            received_at_ms: base_ms + 9_000_000,
        },
        RawSmsDto {
            sender: "SPAMBANK".to_string(),
            body: "SPAMBANK Alert: Paid Rs. 500.00 ref 9988".to_string(),
            received_at_ms: base_ms + 9_500_000,
        },
    ])
    .unwrap();
    assert_eq!(report.parsed, 3);
    assert_eq!(report.queued_unparsed, 3);
    assert_eq!(report.ignored, 1);

    // Subscription candidate detected automatically when report.parsed > 0.
    let subs = list_subscriptions().unwrap();
    assert!(subs.iter().any(|s| s.display_name.to_lowercase().contains("netflix")));
    let sub_id = subs[0].id;
    set_subscription_status(sub_id, "active".to_string()).unwrap();
    assert!(set_subscription_status(sub_id, "invalid".to_string()).is_err());
    let custom_sub = upsert_subscription(SubscriptionUpsertDto {
        id: None,
        merchant_key: "spotify".to_string(),
        display_name: "Spotify".to_string(),
        amount_minor: 180000,
        cadence: "monthly".to_string(),
        next_due_at_ms: Some(base_ms + 15 * day_ms),
        account_id: None,
        category_id: None,
        status: "active".to_string(),
        last_paid_at_ms: Some(base_ms),
    })
    .unwrap();
    assert!(custom_sub > 0);
    assert_eq!(refresh_subscriptions().unwrap(), 0);

    // Ignore one unparsed row and block its sender; re-ignoring non-pending row fails.
    let pending = list_pending_unparsed().unwrap();
    assert_eq!(pending.len(), 3);
    let spam_row = pending.iter().find(|u| u.sender == "SPAMBANK").unwrap();
    ignore_unparsed(spam_row.id, true).unwrap();
    assert!(ignore_unparsed(spam_row.id, false).is_err());
    assert_eq!(list_pending_unparsed().unwrap().len(), 2);

    let settings = get_settings().unwrap();
    let ignored_entry = settings.iter().find(|s| s.key == "ignored_senders").unwrap();
    assert!(ignored_entry.value_json.contains("SPAMBANK"));
    let reingest = ingest_sms_batch(vec![RawSmsDto {
        sender: "SPAMBANK".to_string(),
        body: "SPAMBANK Alert: Paid Rs. 750.00 ref 9989".to_string(),
        received_at_ms: base_ms + 12_000_000,
    }])
    .unwrap();
    assert_eq!(reingest.ignored, 1);

    // Auto-guess, preview, save template, and backfill both MYBANK messages.
    let sample = pending.iter().find(|u| u.sender == "MYBANK").unwrap();
    let guess = auto_guess_sms(sample.sender.clone(), sample.body.clone()).unwrap();
    assert!(!guess.tokens.is_empty());
    let preview = preview_template_matches(
        sample.sender.clone(),
        sample.body.clone(),
        guess.direction.clone(),
        guess.assignments.clone(),
        Some("".to_string()),
    )
    .unwrap();
    assert_eq!(preview, 2);

    let saved = save_template_and_backfill(
        "MyBank Card Spend".to_string(),
        "MYBANK".to_string(),
        sample.body.clone(),
        guess.direction,
        guess.assignments,
        Some("   ".to_string()),
    )
    .unwrap();
    assert_eq!(saved.backfilled_count, 2);
    assert!(list_pending_unparsed().unwrap().is_empty());
    delete_template(saved.template_id).unwrap();

    // Update transaction + save merchant rule ("Always categorize").
    let all_txs = query_transactions(empty_filter()).unwrap();
    let cafe_tx = all_txs
        .iter()
        .find(|t| t.merchant.to_lowercase().contains("cafe"))
        .unwrap();
    // save_merchant_rule requires category_id; unlinked transfer direction rejected.
    assert!(update_transaction(TxUpdateDto {
        id: cafe_tx.id,
        account_id: cafe_tx.account_id,
        direction: cafe_tx.direction.clone(),
        amount_minor: cafe_tx.amount_minor,
        merchant: "Cafe Mocha".to_string(),
        category_id: None,
        labels: vec![],
        occurred_at_ms: cafe_tx.occurred_at_ms,
        notes: None,
        is_excluded: false,
        save_merchant_rule: true,
    })
    .is_err());
    assert!(update_transaction(TxUpdateDto {
        id: cafe_tx.id,
        account_id: cafe_tx.account_id,
        direction: "transfer".to_string(),
        amount_minor: cafe_tx.amount_minor,
        merchant: "Cafe Mocha".to_string(),
        category_id: Some(dining_id),
        labels: vec![],
        occurred_at_ms: cafe_tx.occurred_at_ms,
        notes: None,
        is_excluded: false,
        save_merchant_rule: false,
    })
    .is_err());
    // SMS rows cannot be edited via upsert_manual_transaction.
    assert!(upsert_manual_transaction(ManualTxInputDto {
        id: Some(cafe_tx.id),
        account_id: cafe_tx.account_id,
        direction: cafe_tx.direction.clone(),
        amount_minor: cafe_tx.amount_minor,
        merchant: "Cafe Mocha".to_string(),
        category_id: Some(dining_id),
        labels: vec![],
        occurred_at_ms: cafe_tx.occurred_at_ms,
        notes: None,
        is_excluded: false,
    })
    .is_err());

    update_transaction(TxUpdateDto {
        id: cafe_tx.id,
        account_id: cafe_tx.account_id,
        direction: cafe_tx.direction.clone(),
        amount_minor: cafe_tx.amount_minor,
        merchant: "Cafe Mocha".to_string(),
        category_id: Some(dining_id),
        labels: vec!["coffee".to_string()],
        occurred_at_ms: cafe_tx.occurred_at_ms,
        notes: Some("Morning latte".to_string()),
        is_excluded: false,
        save_merchant_rule: true,
    })
    .unwrap();

    // Editing amount on an SMS row clears its historical balance_after_minor snapshot.
    let keells_tx = all_txs
        .iter()
        .find(|t| t.merchant.to_lowercase().contains("keells"))
        .unwrap();
    assert!(keells_tx.balance_after_minor.is_some());
    update_transaction(TxUpdateDto {
        id: keells_tx.id,
        account_id: keells_tx.account_id,
        direction: keells_tx.direction.clone(),
        amount_minor: keells_tx.amount_minor + 100,
        merchant: keells_tx.merchant.clone(),
        category_id: keells_tx.category_id,
        labels: keells_tx.labels.clone(),
        occurred_at_ms: keells_tx.occurred_at_ms,
        notes: keells_tx.notes.clone(),
        is_excluded: false,
        save_merchant_rule: false,
    })
    .unwrap();
    let updated_keells = query_transactions(empty_filter())
        .unwrap()
        .into_iter()
        .find(|t| t.id == keells_tx.id)
        .unwrap();
    assert!(updated_keells.balance_after_minor.is_none());

    let rules = list_rules().unwrap();
    assert!(rules.iter().any(|r| r.set_category_id == Some(dining_id)));
    assert!(upsert_rule(RuleUpsertDto {
        id: None,
        name: "Neg Min".to_string(),
        match_field: "merchant".to_string(),
        match_pattern: "pizza".to_string(),
        direction_filter: None,
        min_amount_minor: Some(-1),
        max_amount_minor: None,
        set_category_id: Some(dining_id),
        set_merchant: None,
        add_labels: vec![],
        priority: 1,
        is_enabled: true,
    })
    .is_err());
    let rule_id = upsert_rule(RuleUpsertDto {
        id: None,
        name: "Rule Test".to_string(),
        match_field: "merchant".to_string(),
        match_pattern: "pizza".to_string(),
        direction_filter: Some("expense".to_string()),
        min_amount_minor: Some(100),
        max_amount_minor: Some(500000),
        set_category_id: Some(dining_id),
        set_merchant: Some("Pizza Corner".to_string()),
        add_labels: vec!["treat".to_string()],
        priority: 10,
        is_enabled: true,
    })
    .unwrap();
    delete_rule(rule_id).unwrap();

    // Accounts: create cash account, add manual transaction, delete transaction, merge.
    let cash_id = upsert_account(AccountUpsertDto {
        id: None,
        bank_key: "CASH".to_string(),
        name: "Wallet Cash".to_string(),
        account_hint: None,
        account_type: "cash".to_string(),
        balance_minor: 1_000_000,
        color_hex: Some("#2E7D32".to_string()),
        is_archived: false,
    })
    .unwrap();
    let other_id = upsert_account(AccountUpsertDto {
        id: None,
        bank_key: "CASH".to_string(),
        name: "Pocket".to_string(),
        account_hint: Some("P2".to_string()),
        account_type: "cash".to_string(),
        balance_minor: 0,
        color_hex: None,
        is_archived: false,
    })
    .unwrap();
    assert!(upsert_manual_transaction(ManualTxInputDto {
        id: None,
        account_id: other_id,
        direction: "transfer".to_string(),
        amount_minor: 50_000,
        merchant: "Self".to_string(),
        category_id: None,
        labels: vec![],
        occurred_at_ms: base_ms + 10_000_000,
        notes: None,
        is_excluded: false,
    })
    .is_err());
    let manual_id = upsert_manual_transaction(ManualTxInputDto {
        id: None,
        account_id: other_id,
        direction: "expense".to_string(),
        amount_minor: 50_000,
        merchant: "Tuk Tuk".to_string(),
        category_id: Some(dining_id),
        labels: vec![],
        occurred_at_ms: base_ms + 10_000_000,
        notes: None,
        is_excluded: false,
    })
    .unwrap();
    merge_accounts(other_id, cash_id).unwrap();
    assert_eq!(list_accounts(false).unwrap().iter().filter(|a| a.id == other_id).count(), 0);
    assert_eq!(list_accounts(true).unwrap().iter().filter(|a| a.id == other_id).count(), 1);
    delete_transaction(manual_id).unwrap();

    // Budgets & Goals validation and window filtering.
    assert!(upsert_budget(BudgetUpsertDto {
        id: None,
        name: "Bad OneOff".to_string(),
        period: "one_off".to_string(),
        limit_minor: 100_000,
        category_ids: vec![],
        account_ids: vec![],
        start_at_ms: Some(base_ms),
        end_at_ms: None,
        is_enabled: true,
    })
    .is_err());
    assert!(upsert_budget(BudgetUpsertDto {
        id: None,
        name: "Reversed Window".to_string(),
        period: "monthly".to_string(),
        limit_minor: 100_000,
        category_ids: vec![],
        account_ids: vec![],
        start_at_ms: Some(base_ms + 10 * day_ms),
        end_at_ms: Some(base_ms),
        is_enabled: true,
    })
    .is_err());
    let future_budget_id = upsert_budget(BudgetUpsertDto {
        id: None,
        name: "Future Monthly".to_string(),
        period: "monthly".to_string(),
        limit_minor: 9_000_000,
        category_ids: vec![],
        account_ids: vec![],
        start_at_ms: Some(base_ms + 60 * day_ms),
        end_at_ms: Some(base_ms + 90 * day_ms),
        is_enabled: true,
    })
    .unwrap();
    let budget_id = upsert_budget(BudgetUpsertDto {
        id: None,
        name: "Monthly Overall".to_string(),
        period: "monthly".to_string(),
        limit_minor: 5_000_000,
        category_ids: vec![],
        account_ids: vec![],
        start_at_ms: None,
        end_at_ms: None,
        is_enabled: true,
    })
    .unwrap();
    let budgets = list_budgets(base_ms + 2 * day_ms).unwrap();
    assert_eq!(budgets.len(), 2);
    assert!(budgets.iter().any(|b| b.budget_id == budget_id && b.spent_minor > 0));

    assert!(upsert_goal(GoalUpsertDto {
        id: None,
        name: "Negative".to_string(),
        target_minor: 10_000,
        current_minor: -50,
        target_date_ms: None,
        linked_account_id: None,
        icon_key: None,
        color_hex: None,
        is_completed: false,
    })
    .is_err());
    let goal_id = upsert_goal(GoalUpsertDto {
        id: None,
        name: "Emergency Fund".to_string(),
        target_minor: 10_000_000,
        current_minor: 0,
        target_date_ms: Some(base_ms + 180 * day_ms),
        linked_account_id: None,
        icon_key: Some("savings".to_string()),
        color_hex: Some("#1565C0".to_string()),
        is_completed: false,
    })
    .unwrap();
    add_goal_contribution(goal_id, 2_500_000, Some("April".to_string()), base_ms).unwrap();
    let goals = list_goals(base_ms).unwrap();
    assert_eq!(goals.len(), 1);
    assert_eq!(goals[0].current_minor, 2_500_000);
    delete_goal(goal_id).unwrap();

    // Out-of-window future monthly budget must not override current month's limit.
    let home = get_home_summary(base_ms + 2 * day_ms).unwrap();
    assert_eq!(home.month_budget_limit_minor, Some(5_000_000));
    assert_eq!(home.pending_unparsed_count, 0);
    assert!(home.month_spent_minor > 0);
    assert!(!home.recent_transactions.is_empty());

    let csv = export_csv(empty_filter()).unwrap();
    assert!(csv.starts_with("date,time,direction,amount_lkr,"));
    assert!(csv.contains("Cafe Mocha"));

    delete_budget(future_budget_id).unwrap();
    delete_budget(budget_id).unwrap();

    // Corrupt budget JSON must surface an explicit parse error (not silently treated as overall).
    let conn = rusqlite::Connection::open(&db_path).unwrap();
    let mut hex_key = String::with_capacity(64);
    for b in &key {
        hex_key.push_str(&format!("{b:02x}"));
    }
    conn.execute_batch(&format!("PRAGMA key = \"x'{hex_key}'\";")).unwrap();
    conn.execute(
        "INSERT INTO budgets (name, period, limit_minor, category_ids_json, account_ids_json, is_enabled)
         VALUES ('Corrupt', 'monthly', 1000, '{bad', '[]', 1)",
        [],
    )
    .unwrap();
    drop(conn);
    assert!(get_home_summary(base_ms + 2 * day_ms).is_err());
    assert!(list_budgets(base_ms + 2 * day_ms).is_err());

    // Settings validation.
    assert!(set_setting("theme".to_string(), "not-json".to_string()).is_err());
    assert!(set_setting("ignored_senders".to_string(), "{\"bad\":1}".to_string()).is_err());
    set_setting("ignored_senders".to_string(), "[\"FOO\"]".to_string()).unwrap();
    set_setting("theme".to_string(), "\"dark\"".to_string()).unwrap();
    assert!(get_settings().unwrap().iter().any(|s| s.key == "theme" && s.value_json == "\"dark\""));

    // Transfer unlink error path.
    assert!(unlink_transfer("bad_pair".to_string()).is_err());
}

#[test]
fn update_transaction_guards_linked_transfer_pair() {
    let _guard = TEST_LOCK.lock().unwrap();
    let db_path = test_db_path("transfer_guard");
    let _db_cleanup = DbCleanup(db_path.clone());
    init_db(db_path, vec![0x33u8; 32]).unwrap();

    let a1 = upsert_account(AccountUpsertDto {
        id: None,
        bank_key: "COMBANK".to_string(),
        name: "Savings 1".to_string(),
        account_hint: Some("1111".to_string()),
        account_type: "savings".to_string(),
        balance_minor: 500_000,
        color_hex: None,
        is_archived: false,
    })
    .unwrap();
    let a2 = upsert_account(AccountUpsertDto {
        id: None,
        bank_key: "HNB".to_string(),
        name: "Savings 2".to_string(),
        account_hint: Some("2222".to_string()),
        account_type: "savings".to_string(),
        balance_minor: 100_000,
        color_hex: None,
        is_archived: false,
    })
    .unwrap();

    let base_ms: i64 = 1_743_465_600_000;
    ingest_sms_batch(vec![
        RawSmsDto {
            sender: "COMBANK".to_string(),
            body: "Rs. 10,000.00 debited from A/C 1111 for POS purchase at OWN ACCOUNT. Avl Bal Rs. 490,000.00".to_string(),
            received_at_ms: base_ms,
        },
        RawSmsDto {
            sender: "SAMPATH".to_string(),
            body: "Your A/C 2222 has been credited with LKR 10,000.00 from OWN ACCOUNT. Available Balance LKR 110,000.00".to_string(),
            received_at_ms: base_ms + 60_000,
        },
    ])
    .unwrap();
    let _ = (a1, a2);

    let txs = query_transactions(empty_filter()).unwrap();
    let paired = txs.iter().find(|t| t.transfer_pair_id.is_some()).unwrap();
    assert_eq!(paired.direction, "transfer");

    // Cannot change direction of a linked transfer without unlinking first.
    assert!(update_transaction(TxUpdateDto {
        id: paired.id,
        account_id: paired.account_id,
        direction: "expense".to_string(),
        amount_minor: paired.amount_minor,
        merchant: paired.merchant.clone(),
        category_id: paired.category_id,
        labels: paired.labels.clone(),
        occurred_at_ms: paired.occurred_at_ms,
        notes: paired.notes.clone(),
        is_excluded: false,
        save_merchant_rule: false,
    })
    .is_err());

    // Updating metadata while keeping 'transfer' succeeds.
    update_transaction(TxUpdateDto {
        id: paired.id,
        account_id: paired.account_id,
        direction: "transfer".to_string(),
        amount_minor: paired.amount_minor,
        merchant: paired.merchant.clone(),
        category_id: paired.category_id,
        labels: paired.labels.clone(),
        occurred_at_ms: paired.occurred_at_ms,
        notes: Some("Moved to savings".to_string()),
        is_excluded: false,
        save_merchant_rule: false,
    })
    .unwrap();
}

#[test]
fn cash_wallet_manual_txns_no_balance_sms_and_manual_override() {
    let _guard = TEST_LOCK.lock().unwrap();
    let db_path = test_db_path("balance_math");
    let _db_cleanup = DbCleanup(db_path.clone());
    init_db(db_path, vec![0x55u8; 32]).unwrap();

    // (a) Cash wallet initial balance + add / edit / delete manual txns.
    let cash_id = upsert_account(AccountUpsertDto {
        id: None,
        bank_key: "CASH".to_string(),
        name: "Cash Wallet".to_string(),
        account_hint: None,
        account_type: "cash".to_string(),
        balance_minor: 1_000_000,
        color_hex: None,
        is_archived: false,
    })
    .unwrap();
    let future_ms = chrono::Utc::now().timestamp_millis() + 10_000;
    let tx_id = upsert_manual_transaction(ManualTxInputDto {
        id: None,
        account_id: cash_id,
        direction: "expense".to_string(),
        amount_minor: 150_000,
        merchant: "Lunch".to_string(),
        category_id: None,
        labels: vec![],
        occurred_at_ms: future_ms,
        notes: None,
        is_excluded: false,
    })
    .unwrap();
    assert_eq!(
        list_accounts(false)
            .unwrap()
            .into_iter()
            .find(|a| a.id == cash_id)
            .unwrap()
            .balance_minor,
        850_000
    );
    upsert_manual_transaction(ManualTxInputDto {
        id: Some(tx_id),
        account_id: cash_id,
        direction: "expense".to_string(),
        amount_minor: 200_000,
        merchant: "Lunch".to_string(),
        category_id: None,
        labels: vec![],
        occurred_at_ms: future_ms,
        notes: None,
        is_excluded: false,
    })
    .unwrap();
    assert_eq!(
        list_accounts(false)
            .unwrap()
            .into_iter()
            .find(|a| a.id == cash_id)
            .unwrap()
            .balance_minor,
        800_000
    );
    delete_transaction(tx_id).unwrap();
    assert_eq!(
        list_accounts(false)
            .unwrap()
            .into_iter()
            .find(|a| a.id == cash_id)
            .unwrap()
            .balance_minor,
        1_000_000
    );

    // (b) No-balance SMS immediately updates account balance.
    let now_ms = chrono::Utc::now().timestamp_millis();
    ingest_sms_batch(vec![RawSmsDto {
        sender: "NTB".to_string(),
        body: "NTB Alert: A/C 2002XXXX3456 debited LKR 1,250.50 at PICKME FOOD".to_string(),
        received_at_ms: now_ms - 60_000,
    }])
    .unwrap();
    let ntb = list_accounts(false)
        .unwrap()
        .into_iter()
        .find(|a| a.bank_key == "NTB")
        .unwrap();
    assert_eq!(ntb.balance_minor, -125_050);

    // (c) Manual balance override survives subsequent no-balance txns and yields to newer SMS snapshot.
    upsert_account(AccountUpsertDto {
        id: Some(ntb.id),
        bank_key: ntb.bank_key.clone(),
        name: ntb.name.clone(),
        account_hint: ntb.account_hint.clone(),
        account_type: ntb.account_type.clone(),
        balance_minor: 5_000_000,
        color_hex: ntb.color_hex.clone(),
        is_archived: false,
    })
    .unwrap();
    let after_override_ms = chrono::Utc::now().timestamp_millis() + 5_000;
    upsert_manual_transaction(ManualTxInputDto {
        id: None,
        account_id: ntb.id,
        direction: "expense".to_string(),
        amount_minor: 100_000,
        merchant: "Snack".to_string(),
        category_id: None,
        labels: vec![],
        occurred_at_ms: after_override_ms,
        notes: None,
        is_excluded: false,
    })
    .unwrap();
    assert_eq!(
        list_accounts(false)
            .unwrap()
            .into_iter()
            .find(|a| a.id == ntb.id)
            .unwrap()
            .balance_minor,
        4_900_000
    );

    ingest_sms_batch(vec![RawSmsDto {
        sender: "NTB".to_string(),
        body: "NTB Alert: A/C 2002XXXX3456 debited LKR 500.00 at CAFE. Avl Bal LKR 42,000.00"
            .to_string(),
        received_at_ms: after_override_ms + 60_000,
    }])
    .unwrap();
    assert_eq!(
        list_accounts(false)
            .unwrap()
            .into_iter()
            .find(|a| a.id == ntb.id)
            .unwrap()
            .balance_minor,
        4_200_000
    );
}

#[test]
fn delete_transaction_unlinks_transfer_sibling_and_blocks_merged_account_edit() {
    let _guard = TEST_LOCK.lock().unwrap();
    let db_path = test_db_path("delete_pair_and_merged");
    let _db_cleanup = DbCleanup(db_path.clone());
    init_db(db_path, vec![0x66u8; 32]).unwrap();

    let base_ms: i64 = 1_743_465_600_000;
    ingest_sms_batch(vec![
        RawSmsDto {
            sender: "COMBANK".to_string(),
            body: "Rs. 10,000.00 debited from A/C 1111 for POS purchase at OWN ACCOUNT. Avl Bal Rs. 90,000.00".to_string(),
            received_at_ms: base_ms,
        },
        RawSmsDto {
            sender: "SAMPATH".to_string(),
            body: "Your A/C 2222 has been credited with LKR 10,000.00 from OWN ACCOUNT. Available Balance LKR 60,000.00".to_string(),
            received_at_ms: base_ms + 60_000,
        },
    ])
    .unwrap();

    let txs = query_transactions(empty_filter()).unwrap();
    let exp_leg = txs
        .iter()
        .find(|t| t.account_name.contains("1111"))
        .unwrap();
    let inc_leg = txs
        .iter()
        .find(|t| t.account_name.contains("2222"))
        .unwrap();
    assert!(exp_leg.transfer_pair_id.is_some());
    assert_eq!(exp_leg.transfer_pair_id, inc_leg.transfer_pair_id);

    delete_transaction(exp_leg.id).unwrap();

    let remaining = query_transactions(empty_filter()).unwrap();
    assert_eq!(remaining.len(), 1);
    let sibling = &remaining[0];
    assert_eq!(sibling.id, inc_leg.id);
    assert_eq!(sibling.direction, "income");
    assert_eq!(sibling.transfer_pair_id, None);
    assert_ne!(sibling.category_name, "Transfer");

    let accounts = list_accounts(false).unwrap();
    let src = accounts.iter().find(|a| a.account_hint.as_deref() == Some("1111")).unwrap();
    let tgt = accounts.iter().find(|a| a.account_hint.as_deref() == Some("2222")).unwrap();
    assert_eq!(src.balance_minor, 0);
    assert_eq!(tgt.balance_minor, 6_000_000);

    // Block editing or un-archiving an already-merged account.
    merge_accounts(src.id, tgt.id).unwrap();
    let err = upsert_account(AccountUpsertDto {
        id: Some(src.id),
        bank_key: src.bank_key.clone(),
        name: "Renamed Merged".to_string(),
        account_hint: src.account_hint.clone(),
        account_type: src.account_type.clone(),
        balance_minor: 0,
        color_hex: None,
        is_archived: false,
    })
    .unwrap_err();
    assert!(err.contains("merged account"), "unexpected error: {err}");
}

#[test]
fn init_db_is_idempotent_when_already_initialized() {
    let _guard = TEST_LOCK.lock().unwrap();
    let _ = close_db();
    let path = test_db_path("idempotent_init");
    let _cleanup = DbCleanup(path.clone());
    let key = vec![0x42u8; 32];

    init_db(path.clone(), key.clone()).unwrap();
    upsert_account(AccountUpsertDto {
        id: None,
        bank_key: "COMBANK".to_string(),
        name: "ComBank".to_string(),
        account_hint: Some("1234".to_string()),
        account_type: "savings".to_string(),
        balance_minor: 100_000,
        color_hex: None,
        is_archived: false,
    })
    .unwrap();

    // Second init_db with same path & key must succeed without clobbering the active handle.
    init_db(path.clone(), key).unwrap();
    assert_eq!(list_accounts(false).unwrap().len(), 1);

    // Wrong key must still fail without clobbering the active handle.
    assert!(init_db(path, vec![0x99u8; 32]).is_err());
    assert_eq!(list_accounts(false).unwrap().len(), 1);
}

#[test]
fn ingest_for_notification_skips_before_onboarding() {
    let _guard = TEST_LOCK.lock().unwrap();
    let _ = close_db();
    let path = test_db_path("notif_not_onboarded");
    let _cleanup = DbCleanup(path.clone());
    let key = vec![0x42u8; 32];
    let now_ms = 1_743_465_600_000i64;

    init_db(path.clone(), key.clone()).unwrap();
    let batch = vec![moneyyyy_core::sms::RawSms {
        sender: "COMBANK".to_string(),
        body: "Rs. 1,250.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,000.00".to_string(),
        received_at_ms: now_ms - 60_000,
    }];

    // Missing onboarding_done skips without ingesting.
    let res = moneyyyy_core::api::ingest_sms_for_notification(&path, &key, &batch, now_ms).unwrap();
    assert!(res.skipped_not_onboarded);
    assert!(res.transactions.is_empty());
    assert_eq!(res.report.parsed, 0);
    assert!(query_transactions(empty_filter()).unwrap().is_empty());

    // Explicit false also skips.
    set_setting("onboarding_done".to_string(), "false".to_string()).unwrap();
    let res2 = moneyyyy_core::api::ingest_sms_for_notification(&path, &key, &batch, now_ms).unwrap();
    assert!(res2.skipped_not_onboarded);
    assert!(res2.transactions.is_empty());
    assert!(query_transactions(empty_filter()).unwrap().is_empty());
}

#[test]
fn ingest_for_notification_defaults_notifications_enabled_to_false() {
    let _guard = TEST_LOCK.lock().unwrap();
    let _ = close_db();
    let path = test_db_path("notif_default_false");
    let _cleanup = DbCleanup(path.clone());
    let key = vec![0x42u8; 32];
    let now_ms = 1_743_465_600_000i64;

    init_db(path.clone(), key.clone()).unwrap();
    set_setting("onboarding_done".to_string(), "true".to_string()).unwrap();

    let res = moneyyyy_core::api::ingest_sms_for_notification(&path, &key, &[], now_ms).unwrap();
    assert!(!res.skipped_not_onboarded);
    assert!(!res.notifications_enabled);

    set_setting("notifications_enabled".to_string(), "true".to_string()).unwrap();
    let res2 = moneyyyy_core::api::ingest_sms_for_notification(&path, &key, &[], now_ms).unwrap();
    assert!(!res2.skipped_not_onboarded);
    assert!(res2.notifications_enabled);
}

#[test]
fn ingest_for_notification_filters_old_backlog_to_10_minutes_and_handles_transfers() {
    let _guard = TEST_LOCK.lock().unwrap();
    let _ = close_db();
    let path = test_db_path("notif_recency_transfer");
    let _cleanup = DbCleanup(path.clone());
    let key = vec![0x42u8; 32];
    let now_ms = 1_743_465_600_000i64;

    init_db(path.clone(), key.clone()).unwrap();
    set_setting("onboarding_done".to_string(), "true".to_string()).unwrap();
    set_setting("notifications_enabled".to_string(), "true".to_string()).unwrap();

    let batch = vec![
        // 15 minutes old: persisted, excluded from notification list.
        moneyyyy_core::sms::RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 500.00 debited from A/C XX1234 for POS purchase at OLD SHOP. Avl Bal Rs. 99,500.00".to_string(),
            received_at_ms: now_ms - 15 * 60_000,
        },
        // Recent transfer pair (2 minutes old).
        moneyyyy_core::sms::RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 10,000.00 debited from A/C 1111 for POS purchase at OWN ACCOUNT. Avl Bal Rs. 90,000.00".to_string(),
            received_at_ms: now_ms - 120_000,
        },
        moneyyyy_core::sms::RawSms {
            sender: "SAMPATH".to_string(),
            body: "Your A/C 2222 has been credited with LKR 10,000.00 from OWN ACCOUNT. Available Balance LKR 60,000.00".to_string(),
            received_at_ms: now_ms - 110_000,
        },
        // Recent expense (1 minute old).
        moneyyyy_core::sms::RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 1,250.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 98,250.00".to_string(),
            received_at_ms: now_ms - 60_000,
        },
        // Future clock-skew > 60s: persisted, excluded from notification list.
        moneyyyy_core::sms::RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 700.00 debited from A/C XX1234 for POS purchase at FUTURE SHOP. Avl Bal Rs. 97,550.00".to_string(),
            received_at_ms: now_ms + 120_000,
        },
    ];

    let res = moneyyyy_core::api::ingest_sms_for_notification(&path, &key, &batch, now_ms).unwrap();
    assert!(!res.skipped_not_onboarded);
    assert!(res.notifications_enabled);
    assert_eq!(res.report.parsed, 5);
    assert_eq!(query_transactions(empty_filter()).unwrap().len(), 5);

    // Only the 3 recent transactions (within 10 min and <= now + 60s) should notify.
    assert_eq!(res.transactions.len(), 3);
    assert!(res.transactions.iter().any(|t| t.amount_minor == 125_000 && t.direction == "expense"));
    let transfers: Vec<_> = res
        .transactions
        .iter()
        .filter(|t| t.amount_minor == 1_000_000)
        .collect();
    assert_eq!(transfers.len(), 2);
    for t in transfers {
        assert_eq!(t.direction, "transfer");
        assert_eq!(t.category_name, "Transfer");
    }
}

#[test]
fn ingest_for_notification_deduplicates_identical_sms() {
    let _guard = TEST_LOCK.lock().unwrap();
    let _ = close_db();
    let path = test_db_path("notif_dedupe");
    let _cleanup = DbCleanup(path.clone());
    let key = vec![0x42u8; 32];
    let now_ms = 1_743_465_600_000i64;

    init_db(path.clone(), key.clone()).unwrap();
    set_setting("onboarding_done".to_string(), "true".to_string()).unwrap();

    let batch = vec![moneyyyy_core::sms::RawSms {
        sender: "COMBANK".to_string(),
        body: "Rs. 1,250.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,000.00".to_string(),
        received_at_ms: now_ms - 60_000,
    }];

    let first = moneyyyy_core::api::ingest_sms_for_notification(&path, &key, &batch, now_ms).unwrap();
    assert_eq!(first.transactions.len(), 1);
    let second = moneyyyy_core::api::ingest_sms_for_notification(&path, &key, &batch, now_ms).unwrap();
    assert_eq!(second.report.duplicates, 1);
    assert!(second.transactions.is_empty());
}

#[test]
fn get_widget_snapshot_computes_slst_today_spend_and_top_three_goals() {
    let _guard = TEST_LOCK.lock().unwrap();
    let _ = close_db();
    let path = test_db_path("widget_snapshot");
    let _cleanup = DbCleanup(path.clone());
    let key = vec![0x42u8; 32];
    init_db(path, key).unwrap();

    let acc_id = upsert_account(AccountUpsertDto {
        id: None,
        bank_key: "CASH".to_string(),
        name: "Wallet".to_string(),
        account_hint: None,
        account_type: "cash".to_string(),
        balance_minor: 500_000,
        color_hex: None,
        is_archived: false,
    })
    .unwrap();

    // 2025-04-01T19:00:00Z is 2025-04-02 00:30:00 SLST (+05:30).
    let slst_midnight_ms = 1_743_532_200_000i64; // 2025-04-01T18:30:00Z == 2025-04-02T00:00:00+05:30
    let now_ms = slst_midnight_ms + 30 * 60_000;

    // Yesterday SLST (1ms before midnight) -> excluded from today.
    upsert_manual_transaction(ManualTxInputDto {
        id: None,
        account_id: acc_id,
        direction: "expense".to_string(),
        amount_minor: 99_900,
        merchant: "Yesterday".to_string(),
        category_id: None,
        labels: vec![],
        occurred_at_ms: slst_midnight_ms - 1,
        notes: None,
        is_excluded: false,
    })
    .unwrap();
    // Today SLST included expense.
    upsert_manual_transaction(ManualTxInputDto {
        id: None,
        account_id: acc_id,
        direction: "expense".to_string(),
        amount_minor: 150_000,
        merchant: "Lunch".to_string(),
        category_id: None,
        labels: vec![],
        occurred_at_ms: slst_midnight_ms,
        notes: None,
        is_excluded: false,
    })
    .unwrap();
    // Today SLST excluded expense.
    upsert_manual_transaction(ManualTxInputDto {
        id: None,
        account_id: acc_id,
        direction: "expense".to_string(),
        amount_minor: 50_000,
        merchant: "Ignored".to_string(),
        category_id: None,
        labels: vec![],
        occurred_at_ms: slst_midnight_ms + 1_000,
        notes: None,
        is_excluded: true,
    })
    .unwrap();
    // Today SLST income (ignored for spend).
    upsert_manual_transaction(ManualTxInputDto {
        id: None,
        account_id: acc_id,
        direction: "income".to_string(),
        amount_minor: 200_000,
        merchant: "Refund".to_string(),
        category_id: None,
        labels: vec![],
        occurred_at_ms: slst_midnight_ms + 2_000,
        notes: None,
        is_excluded: false,
    })
    .unwrap();

    // 4 goals: 1 completed (100%), 3 incomplete at 80%, 20%, 50%.
    for (name, current, target, completed) in [
        ("Done", 100_000, 100_000, true),
        ("Low", 20_000, 100_000, false),
        ("High", 80_000, 100_000, false),
        ("Mid", 50_000, 100_000, false),
    ] {
        upsert_goal(GoalUpsertDto {
            id: None,
            name: name.to_string(),
            target_minor: target,
            current_minor: current,
            target_date_ms: None,
            linked_account_id: None,
            icon_key: None,
            color_hex: None,
            is_completed: completed,
        })
        .unwrap();
    }

    let snap = moneyyyy_core::api::get_widget_snapshot(now_ms).unwrap();
    assert_eq!(snap.today_date_slst, "2025-04-02");
    assert_eq!(snap.today_spent_minor, 150_000);
    assert_eq!(snap.goals.len(), 3);
    assert_eq!(snap.goals[0].name, "High");
    assert_eq!(snap.goals[1].name, "Mid");
    assert_eq!(snap.goals[2].name, "Low");
}

#[test]
fn run_jni_safe_json_catches_panics_and_returns_error_json() {
    let out = moneyyyy_core::api::run_jni_safe_json(
        || -> Result<String, moneyyyy_core::error::CoreError> {
            panic!("simulated unexpected panic");
        },
    );
    let val: serde_json::Value = serde_json::from_str(&out).expect("valid error json");
    assert!(val["error"].as_str().unwrap_or("").contains("panic"));
}

#[test]
fn update_transaction_preserves_category_source_on_note_only_edit_and_marks_manual_on_category_change() {
    let _guard = TEST_LOCK.lock().unwrap();
    let _ = close_db();
    let path = test_db_path("tx_cat_source");
    let _cleanup = DbCleanup(path.clone());
    let key = vec![0x42u8; 32];
    init_db(path, key).unwrap();

    let cats = list_categories().unwrap();
    let shopping = cats.iter().find(|c| c.name == "Shopping").unwrap().id;
    let uncat = cats.iter().find(|c| c.name == "Uncategorized").unwrap().id;
    let groceries = cats.iter().find(|c| c.name == "Groceries").unwrap().id;

    ingest_sms_batch(vec![RawSmsDto {
        sender: "COMBANK".to_string(),
        body: "Rs. 1,500.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,000.00".to_string(),
        received_at_ms: 1_743_465_600_000,
    }])
    .unwrap();
    let tx = query_transactions(empty_filter()).unwrap().remove(0);
    assert_eq!(tx.category_id, Some(groceries));

    // Edit note only -> category_source stays 'auto'.
    let _ = update_transaction(TxUpdateDto {
        id: tx.id,
        account_id: tx.account_id,
        direction: tx.direction.clone(),
        amount_minor: tx.amount_minor,
        merchant: tx.merchant.clone(),
        category_id: tx.category_id,
        labels: tx.labels.clone(),
        occurred_at_ms: tx.occurred_at_ms,
        notes: Some("weekly shop".to_string()),
        is_excluded: tx.is_excluded,
        save_merchant_rule: false,
    })
    .unwrap();

    // Verify note-only edit kept category_source = 'auto' (so reapply_all_rules updates it!).
    let rule_id = upsert_rule(RuleUpsertDto {
        id: None,
        name: "Force Shopping".to_string(),
        match_field: "merchant".to_string(),
        match_pattern: "keells".to_string(),
        direction_filter: Some("expense".to_string()),
        min_amount_minor: None,
        max_amount_minor: None,
        set_category_id: Some(shopping),
        set_merchant: None,
        add_labels: vec![],
        priority: 90,
        is_enabled: true,
    })
    .unwrap();
    assert_eq!(moneyyyy_core::api::reapply_all_rules(false).unwrap(), 1);
    assert_eq!(query_transactions(empty_filter()).unwrap()[0].category_id, Some(shopping));

    // Disable that rule, reset to Groceries manually (category_source = 'manual'), re-enable rule to Force Shopping:
    // manual edit must stay protected!
    let _ = update_transaction(TxUpdateDto {
        id: tx.id,
        account_id: tx.account_id,
        direction: tx.direction.clone(),
        amount_minor: tx.amount_minor,
        merchant: tx.merchant.clone(),
        category_id: Some(groceries),
        labels: tx.labels.clone(),
        occurred_at_ms: tx.occurred_at_ms,
        notes: Some("manual pick".to_string()),
        is_excluded: tx.is_excluded,
        save_merchant_rule: false,
    })
    .unwrap();
    upsert_rule(RuleUpsertDto {
        id: Some(rule_id),
        name: "Force Shopping".to_string(),
        match_field: "merchant".to_string(),
        match_pattern: "keells".to_string(),
        direction_filter: Some("expense".to_string()),
        min_amount_minor: None,
        max_amount_minor: None,
        set_category_id: Some(shopping),
        set_merchant: None,
        add_labels: vec![],
        priority: 90,
        is_enabled: true,
    })
    .unwrap();
    assert_eq!(moneyyyy_core::api::reapply_all_rules(false).unwrap(), 0);
    assert_eq!(query_transactions(empty_filter()).unwrap()[0].category_id, Some(groceries));

    // Resetting to Uncategorized clears 'manual' back to 'auto' so reapply_all_rules picks it up again.
    let _ = update_transaction(TxUpdateDto {
        id: tx.id,
        account_id: tx.account_id,
        direction: tx.direction.clone(),
        amount_minor: tx.amount_minor,
        merchant: tx.merchant.clone(),
        category_id: Some(uncat),
        labels: tx.labels.clone(),
        occurred_at_ms: tx.occurred_at_ms,
        notes: None,
        is_excluded: tx.is_excluded,
        save_merchant_rule: false,
    })
    .unwrap();
    assert_eq!(moneyyyy_core::api::reapply_all_rules(false).unwrap(), 1);
    assert_eq!(query_transactions(empty_filter()).unwrap()[0].category_id, Some(shopping));

    // save_merchant_rule with Uncategorized must fail.
    assert!(update_transaction(TxUpdateDto {
        id: tx.id,
        account_id: tx.account_id,
        direction: tx.direction.clone(),
        amount_minor: tx.amount_minor,
        merchant: tx.merchant.clone(),
        category_id: Some(uncat),
        labels: vec![],
        occurred_at_ms: tx.occurred_at_ms,
        notes: None,
        is_excluded: false,
        save_merchant_rule: true,
    })
    .is_err());
}

#[test]
fn update_transaction_save_merchant_rule_previews_and_bulk_updates_with_exclude_tx_id() {
    let _guard = TEST_LOCK.lock().unwrap();
    let _ = close_db();
    let path = test_db_path("tx_bulk_preview");
    let _cleanup = DbCleanup(path.clone());
    let key = vec![0x42u8; 32];
    init_db(path, key).unwrap();

    let cats = list_categories().unwrap();
    let dining = cats.iter().find(|c| c.name == "Dining").unwrap().id;
    let shopping = cats.iter().find(|c| c.name == "Shopping").unwrap().id;
    let groceries = cats.iter().find(|c| c.name == "Groceries").unwrap().id;

    ingest_sms_batch(vec![
        RawSmsDto {
            sender: "COMBANK".to_string(),
            body: "Rs. 1,000.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 40,000.00".to_string(),
            received_at_ms: 1_743_465_600_000,
        },
        RawSmsDto {
            sender: "COMBANK".to_string(),
            body: "Rs. 2,000.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 38,000.00".to_string(),
            received_at_ms: 1_743_552_000_000,
        },
        RawSmsDto {
            sender: "COMBANK".to_string(),
            body: "Rs. 3,000.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 35,000.00".to_string(),
            received_at_ms: 1_743_638_400_000,
        },
    ])
    .unwrap();
    let acc_id = list_accounts(false).unwrap()[0].id;
    let manual_id = upsert_manual_transaction(ManualTxInputDto {
        id: None,
        account_id: acc_id,
        direction: "expense".to_string(),
        amount_minor: 400_000,
        merchant: "Keells Super".to_string(),
        category_id: Some(groceries),
        labels: vec![],
        occurred_at_ms: 1_743_724_800_000,
        notes: None,
        is_excluded: false,
    })
    .unwrap();

    let txs = query_transactions(empty_filter()).unwrap();
    let tx1 = txs.iter().find(|t| t.amount_minor == 100_000).unwrap();

    let preview = moneyyyy_core::api::preview_merchant_rule_matches(
        tx1.id,
        "expense".to_string(),
        Some(dining),
        tx1.merchant.clone(),
    )
    .unwrap();
    assert_eq!(preview.updated_count, 2);
    assert_eq!(preview.blocked_by_rule_name, None);

    let res = update_transaction(TxUpdateDto {
        id: tx1.id,
        account_id: tx1.account_id,
        direction: "expense".to_string(),
        amount_minor: tx1.amount_minor,
        merchant: tx1.merchant.clone(),
        category_id: Some(dining),
        labels: vec![],
        occurred_at_ms: tx1.occurred_at_ms,
        notes: None,
        is_excluded: false,
        save_merchant_rule: true,
    })
    .unwrap();
    assert_eq!(res.updated_count, 2);
    assert_eq!(res.blocked_by_rule_name, None);

    let after = query_transactions(empty_filter()).unwrap();
    assert_eq!(after.iter().filter(|t| t.category_id == Some(dining)).count(), 3);
    assert_eq!(after.iter().find(|t| t.id == manual_id).unwrap().category_id, Some(groceries));

    // Higher-priority rule blocks sibling rows, while tx1 keeps user's chosen Shopping.
    upsert_rule(RuleUpsertDto {
        id: None,
        name: "High Prio Keells".to_string(),
        match_field: "merchant".to_string(),
        match_pattern: "keells".to_string(),
        direction_filter: Some("expense".to_string()),
        min_amount_minor: None,
        max_amount_minor: None,
        set_category_id: Some(groceries),
        set_merchant: None,
        add_labels: vec![],
        priority: 100,
        is_enabled: true,
    })
    .unwrap();
    let blocked_res = update_transaction(TxUpdateDto {
        id: tx1.id,
        account_id: tx1.account_id,
        direction: "expense".to_string(),
        amount_minor: tx1.amount_minor,
        merchant: tx1.merchant.clone(),
        category_id: Some(shopping),
        labels: vec![],
        occurred_at_ms: tx1.occurred_at_ms,
        notes: None,
        is_excluded: false,
        save_merchant_rule: true,
    })
    .unwrap();
    assert_eq!(blocked_res.blocked_by_rule_name.as_deref(), Some("High Prio Keells"));
    let final_tx1 = query_transactions(empty_filter()).unwrap().into_iter().find(|t| t.id == tx1.id).unwrap();
    assert_eq!(final_tx1.category_id, Some(shopping));

    // Subsequent reapply_all_rules must NOT overwrite tx1 (stamped 'manual' because it was blocked).
    let _ = moneyyyy_core::api::reapply_all_rules(false).unwrap();
    let after_reapply_tx1 = query_transactions(empty_filter()).unwrap().into_iter().find(|t| t.id == tx1.id).unwrap();
    assert_eq!(after_reapply_tx1.category_id, Some(shopping));

    // Disabled high-priority existing rule matching spec must be reused in preview (not hardcoded priority 50).
    let dining_rule_id = list_rules()
        .unwrap()
        .into_iter()
        .find(|r| r.name == "Always categorize Keells Super")
        .unwrap()
        .id;
    upsert_rule(RuleUpsertDto {
        id: Some(dining_rule_id),
        name: "Always categorize Keells Super".to_string(),
        match_field: "merchant".to_string(),
        match_pattern: "Keells Super".to_string(),
        direction_filter: Some("expense".to_string()),
        min_amount_minor: None,
        max_amount_minor: None,
        set_category_id: Some(dining),
        set_merchant: Some("Keells Super".to_string()),
        add_labels: vec![],
        priority: 120,
        is_enabled: false,
    })
    .unwrap();
    let preview_reused = moneyyyy_core::api::preview_merchant_rule_matches(
        tx1.id,
        "expense".to_string(),
        Some(dining),
        "Keells Super".to_string(),
    )
    .unwrap();
    // Because the disabled rule has priority 120 (> 100), it beats "High Prio Keells" in preview too!
    assert_eq!(preview_reused.blocked_by_rule_name, None);
    assert_eq!(preview_reused.updated_count, 2);
}

#[test]
fn subscription_status_and_upsert_sync_and_dismiss_via_api() {
    let _guard = TEST_LOCK.lock().unwrap();
    let _ = close_db();
    let path = test_db_path("subs_api_sync");
    let _cleanup = DbCleanup(path.clone());
    let key = vec![0x42u8; 32];
    init_db(path, key).unwrap();

    let cats = list_categories().unwrap();
    let subs_cat = cats.iter().find(|c| c.name == "Subscriptions").unwrap().id;
    let telecom = cats.iter().find(|c| c.name == "Telecom").unwrap().id;

    let day_ms: i64 = 86_400_000;
    let t1 = 1_743_465_600_000i64;
    ingest_sms_batch(vec![
        RawSmsDto {
            sender: "COMBANK".to_string(),
            body: "Rs. 2,500.00 debited from A/C XX1234 for POS purchase at DIALOG AXIATA. Avl Bal Rs. 40,000.00".to_string(),
            received_at_ms: t1,
        },
        RawSmsDto {
            sender: "COMBANK".to_string(),
            body: "Rs. 2,500.00 debited from A/C XX1234 for POS purchase at DIALOG AXIATA. Avl Bal Rs. 37,500.00".to_string(),
            received_at_ms: t1 + 30 * day_ms,
        },
    ])
    .unwrap();

    let subs = list_subscriptions().unwrap();
    assert_eq!(subs.len(), 1);
    let sub = &subs[0];
    assert_eq!(sub.category_id, Some(subs_cat));
    assert!(query_transactions(empty_filter()).unwrap().iter().all(|t| t.category_id == Some(subs_cat) && t.subscription_id == Some(sub.id)));

    // Edit subscription category to Telecom -> resyncs linked subscription-sourced rows.
    upsert_subscription(SubscriptionUpsertDto {
        id: Some(sub.id),
        merchant_key: sub.merchant_key.clone(),
        display_name: sub.display_name.clone(),
        amount_minor: sub.amount_minor,
        cadence: sub.cadence.clone(),
        next_due_at_ms: sub.next_due_at_ms,
        account_id: sub.account_id,
        category_id: Some(telecom),
        status: "active".to_string(),
        last_paid_at_ms: sub.last_paid_at_ms,
    })
    .unwrap();
    assert!(query_transactions(empty_filter()).unwrap().iter().all(|t| t.category_id == Some(telecom)));

    // Dismiss -> unlinks & restores natural category (Telecom via built-in keyword).
    set_subscription_status(sub.id, "dismissed".to_string()).unwrap();
    assert!(query_transactions(empty_filter()).unwrap().iter().all(|t| t.subscription_id.is_none() && t.category_id == Some(telecom)));
}

#[test]
fn update_transaction_single_row_save_merchant_rule_detects_blocking_rule_and_protects_row() {
    let _guard = TEST_LOCK.lock().unwrap();
    let _ = close_db();
    let path = test_db_path("tx_single_row_blocked");
    let _cleanup = DbCleanup(path.clone());
    let key = vec![0x42u8; 32];
    init_db(path, key).unwrap();

    let cats = list_categories().unwrap();
    let groceries = cats.iter().find(|c| c.name == "Groceries").unwrap().id;
    let shopping = cats.iter().find(|c| c.name == "Shopping").unwrap().id;

    // Single transaction for this merchant.
    ingest_sms_batch(vec![RawSmsDto {
        sender: "COMBANK".to_string(),
        body: "Rs. 1,500.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,000.00".to_string(),
        received_at_ms: 1_743_465_600_000,
    }])
    .unwrap();
    let tx = query_transactions(empty_filter()).unwrap().remove(0);

    // Higher-priority rule overrides priority-50 auto-created merchant rule.
    upsert_rule(RuleUpsertDto {
        id: None,
        name: "Top Keells Groceries".to_string(),
        match_field: "merchant".to_string(),
        match_pattern: "keells".to_string(),
        direction_filter: Some("expense".to_string()),
        min_amount_minor: None,
        max_amount_minor: None,
        set_category_id: Some(groceries),
        set_merchant: None,
        add_labels: vec![],
        priority: 100,
        is_enabled: true,
    })
    .unwrap();

    let res = update_transaction(TxUpdateDto {
        id: tx.id,
        account_id: tx.account_id,
        direction: "expense".to_string(),
        amount_minor: tx.amount_minor,
        merchant: tx.merchant.clone(),
        category_id: Some(shopping),
        labels: vec![],
        occurred_at_ms: tx.occurred_at_ms,
        notes: None,
        is_excluded: false,
        save_merchant_rule: true,
    })
    .unwrap();
    assert_eq!(res.updated_count, 0);
    assert_eq!(res.blocked_by_rule_name.as_deref(), Some("Top Keells Groceries"));

    // Because tx was stamped category_source = 'manual', reapply_all_rules must NOT revert it.
    assert_eq!(moneyyyy_core::api::reapply_all_rules(false).unwrap(), 0);
    let after = query_transactions(empty_filter()).unwrap().remove(0);
    assert_eq!(after.category_id, Some(shopping));
}
