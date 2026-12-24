use moneyyyy_core::db::open_in_memory_for_test;
use moneyyyy_core::sms::{
    compute_sms_hash, ingest_sms_batch, is_candidate_bank_sms, match_template, parse_lkr_minor,
    seed_builtin_templates, Direction, RawSms, SlotKind, SmsTemplate, TemplatePart,
};
use rusqlite::params;
use serde::Deserialize;

#[derive(Deserialize)]
struct SyntheticFixtures {
    bank_messages: Vec<BankFixture>,
    ignored_messages: Vec<IgnoredFixture>,
}

#[derive(Deserialize)]
struct BankFixture {
    label: String,
    sender: String,
    body: String,
    received_at_ms: i64,
    expected_direction: String,
    expected_amount_minor: i64,
    expected_balance_minor: Option<i64>,
    expected_merchant: String,
    expected_account_hint: String,
}

#[derive(Deserialize)]
struct IgnoredFixture {
    sender: String,
    body: String,
    received_at_ms: i64,
}

fn load_fixtures() -> SyntheticFixtures {
    let raw = include_str!("fixtures/synthetic_sms.json");
    serde_json::from_str(raw).expect("valid synthetic_sms.json")
}

#[test]
fn dedupe_across_60s_window() {
    let db = open_in_memory_for_test();
    // 1700000040000 / 60000 == 28333334 remainder 0; +4s stays in the same 60s bucket.
    let batch = vec![
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 3,450.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,200.50".to_string(),
            received_at_ms: 1_700_000_040_000,
        },
        RawSms {
            sender: " combank ".to_string(),
            body: "Rs. 3,450.00  debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,200.50".to_string(),
            received_at_ms: 1_700_000_044_000,
        },
    ];

    assert_eq!(
        compute_sms_hash(&batch[0].sender, &batch[0].body, batch[0].received_at_ms),
        compute_sms_hash(&batch[1].sender, &batch[1].body, batch[1].received_at_ms),
    );

    let report = ingest_sms_batch(&db, &batch).expect("ingest batch");
    assert_eq!(report.parsed, 1);
    assert_eq!(report.duplicates, 1);
    assert_eq!(report.ignored, 0);
    assert_eq!(report.queued_unparsed, 0);
}

#[test]
fn filters_otp_promo_personal_and_non_lkr() {
    let db = open_in_memory_for_test();
    let fixtures = load_fixtures();
    let batch: Vec<RawSms> = fixtures
        .ignored_messages
        .into_iter()
        .map(|m| RawSms {
            sender: m.sender,
            body: m.body,
            received_at_ms: m.received_at_ms,
        })
        .collect();

    assert_eq!(batch.len(), 4);

    let report = ingest_sms_batch(&db, &batch).expect("ingest ignored messages");
    assert_eq!(report.ignored, 4);
    assert_eq!(report.queued_unparsed, 0);
    assert_eq!(report.parsed, 0);
    assert_eq!(report.duplicates, 0);

    // Also verify balance-only, failed/declined, and explicitly ignored senders drop cleanly.
    assert!(!is_candidate_bank_sms(
        "COMBANK",
        "Your available balance is LKR 45,200.00",
        &[],
    ));
    assert!(!is_candidate_bank_sms(
        "COMBANK",
        "Transaction of Rs. 2,500.00 declined due to insufficient funds.",
        &[],
    ));
    assert!(!is_candidate_bank_sms(
        "MYBANK",
        "Rs. 1,000.00 debited from A/C 1234 at SHOP",
        &["mybank".to_string()],
    ));
}

#[test]
fn parses_missing_decimals_and_commas() {
    assert_eq!(parse_lkr_minor("Rs. 5,000"), Some(500_000));
    assert_eq!(parse_lkr_minor("Rs 5,000"), Some(500_000));
    assert_eq!(parse_lkr_minor("LKR 3,450.5"), Some(345_050));
    assert_eq!(parse_lkr_minor("LKR 1,200.75"), Some(120_075));
    assert_eq!(parse_lkr_minor("1200.75"), Some(120_075));
    assert_eq!(parse_lkr_minor("Rs. 0.00"), Some(0));
    assert_eq!(parse_lkr_minor("-100"), None);
    assert_eq!(parse_lkr_minor(""), None);
    assert_eq!(parse_lkr_minor("not a number"), None);
    assert_eq!(parse_lkr_minor("99999999999999999999"), None);
}

#[test]
fn user_template_beats_builtin() {
    let db = open_in_memory_for_test();
    db.with_conn(|conn| seed_builtin_templates(conn))
        .expect("seed builtins");

    let anchors = vec![
        TemplatePart::Slot(SlotKind::Amount),
        TemplatePart::Literal(" debited from A/C ".to_string()),
        TemplatePart::Slot(SlotKind::Account),
        TemplatePart::Literal(" for POS purchase at ".to_string()),
        TemplatePart::Slot(SlotKind::Merchant),
        TemplatePart::Literal(". Avl Bal ".to_string()),
        TemplatePart::Slot(SlotKind::Balance),
    ];
    let anchors_json = serde_json::to_string(&anchors).expect("serialize anchors");

    let user_tpl_id: i64 = db
        .with_conn(|conn| {
            conn.execute(
                "INSERT INTO sms_templates (sender_pattern, name, direction, anchors_json, regex_override, priority, is_builtin, is_enabled, sample_body)
                 VALUES (?1, ?2, ?3, ?4, NULL, ?5, 0, 1, ?6)",
                params![
                    "COMBANK",
                    "User Override Transfer",
                    Direction::Transfer.as_str(),
                    anchors_json,
                    1,
                    "sample",
                ],
            )
            .unwrap();
            Ok(conn.last_insert_rowid())
        })
        .expect("insert user template");

    let batch = vec![RawSms {
        sender: "COMBANK".to_string(),
        body: "Rs. 3,450.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,200.50".to_string(),
        received_at_ms: 1_700_000_040_000,
    }];

    let report = ingest_sms_batch(&db, &batch).expect("ingest");
    assert_eq!(report.parsed, 1);

    let (direction, template_id): (String, i64) = db
        .with_conn(|conn| {
            let row = conn
                .query_row(
                    "SELECT direction, template_id FROM transactions LIMIT 1",
                    [],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .unwrap();
            Ok(row)
        })
        .expect("query transaction");

    assert_eq!(direction, "transfer");
    assert_eq!(template_id, user_tpl_id);
}

#[test]
fn unknown_bank_sms_queued_once() {
    let db = open_in_memory_for_test();
    let batch = vec![RawSms {
        sender: "NEWBANK".to_string(),
        body: "Alert: Account ending 7788 charged LKR 2,500.00 at CAFE MOCHA".to_string(),
        received_at_ms: 1_700_000_040_000,
    }];

    let first = ingest_sms_batch(&db, &batch).expect("first ingest");
    assert_eq!(first.queued_unparsed, 1);
    assert_eq!(first.parsed, 0);
    assert_eq!(first.ignored, 0);
    assert_eq!(first.duplicates, 0);

    let status: String = db
        .with_conn(|conn| {
            let s = conn
                .query_row("SELECT status FROM unparsed_sms LIMIT 1", [], |r| r.get(0))
                .unwrap();
            Ok(s)
        })
        .expect("query unparsed_sms");
    assert_eq!(status, "pending");

    let second = ingest_sms_batch(&db, &batch).expect("second ingest");
    assert_eq!(second.duplicates, 1);
    assert_eq!(second.queued_unparsed, 0);
}

#[test]
fn synthetic_fixtures_parse_all_five_bank_styles() {
    let db = open_in_memory_for_test();
    let fixtures = load_fixtures();
    let batch: Vec<RawSms> = fixtures
        .bank_messages
        .iter()
        .map(|m| RawSms {
            sender: m.sender.clone(),
            body: m.body.clone(),
            received_at_ms: m.received_at_ms,
        })
        .collect();

    let report = ingest_sms_batch(&db, &batch).expect("ingest all 5 bank styles");
    assert_eq!(report.parsed, 5);
    assert_eq!(report.queued_unparsed, 0);
    assert_eq!(report.ignored, 0);
    assert_eq!(report.duplicates, 0);

    db.with_conn(|conn| {
        for fx in &fixtures.bank_messages {
            let (direction, amount_minor, balance_after_minor, merchant, account_hint): (
                String,
                i64,
                Option<i64>,
                String,
                Option<String>,
            ) = conn
                .query_row(
                    "SELECT t.direction, t.amount_minor, t.balance_after_minor, t.raw_merchant, a.account_hint
                     FROM transactions t
                     JOIN accounts a ON a.id = t.account_id
                     WHERE t.occurred_at = ?1",
                    params![fx.received_at_ms],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
                )
                .unwrap_or_else(|e| panic!("missing tx for {}: {e}", fx.label));

            assert_eq!(direction, fx.expected_direction, "direction for {}", fx.label);
            assert_eq!(amount_minor, fx.expected_amount_minor, "amount for {}", fx.label);
            assert_eq!(balance_after_minor, fx.expected_balance_minor, "balance for {}", fx.label);
            assert_eq!(merchant, fx.expected_merchant, "merchant for {}", fx.label);
            assert_eq!(
                account_hint.as_deref(),
                Some(fx.expected_account_hint.as_str()),
                "account hint for {}",
                fx.label
            );
        }
        Ok(())
    })
    .expect("verify fixture rows");
}

#[test]
fn match_template_supports_regex_override_and_date_slot() {
    let tpl = SmsTemplate {
        id: 42,
        sender_pattern: "DFCC*".to_string(),
        name: "DFCC Custom".to_string(),
        direction: Direction::Expense,
        anchors_json: "[]".to_string(),
        regex_override: Some(
            r"(?i)paid\s+(?P<amount>LKR\s+[\d,]+(?:\.\d{1,2})?)\s+to\s+(?P<merchant>.+?)\s+on\s+(?P<date>\d{4}-\d{2}-\d{2})\s+acct\s+(?P<account>\S+)(?:\s+bal\s+(?P<balance>LKR\s+[\d,]+(?:\.\d{1,2})?))?"
                .to_string(),
        ),
        priority: 50,
        is_builtin: false,
        is_enabled: true,
        sample_body: String::new(),
    };

    let parsed = match_template(
        &tpl,
        "DFCCBANK",
        "Paid LKR 2,340.50 to DIALOG on 2026-12-23 acct XX9988 bal LKR 10,000.00",
        1_700_000_040_000,
    )
    .expect("regex_override should match");

    assert_eq!(parsed.direction, Direction::Expense);
    assert_eq!(parsed.amount_minor, 234_050);
    assert_eq!(parsed.merchant_raw.as_deref(), Some("DIALOG"));
    assert_eq!(parsed.account_hint.as_deref(), Some("XX9988"));
    assert_eq!(parsed.balance_after_minor, Some(1_000_000));
    assert_eq!(parsed.occurred_at_ms, 1_700_000_040_000);
    assert_eq!(parsed.template_id, Some(42));
}

#[test]
fn rejects_foreign_currency_debit_even_with_lkr_balance_and_symbols() {
    let db = open_in_memory_for_test();
    let batch = vec![
        RawSms {
            sender: "COMBANK".to_string(),
            body: "USD 12.99 debited from A/C XX1234 for POS purchase at NETFLIX. Avl Bal Rs. 45,200.50".to_string(),
            received_at_ms: 1_700_000_040_000,
        },
        RawSms {
            sender: "COMBANK".to_string(),
            body: "$12.99 charged at NETFLIX.COM".to_string(),
            received_at_ms: 1_700_000_100_000,
        },
        RawSms {
            sender: "SAMPATH".to_string(),
            body: "€9.99 charged at SPOTIFY".to_string(),
            received_at_ms: 1_700_000_160_000,
        },
        RawSms {
            sender: "HNB".to_string(),
            body: "£5.00 charged at AMAZON".to_string(),
            received_at_ms: 1_700_000_220_000,
        },
    ];

    let report = ingest_sms_batch(&db, &batch).expect("ingest foreign currency alerts");
    assert_eq!(report.parsed, 0);
    assert_eq!(report.queued_unparsed, 0);
    assert_eq!(report.ignored, 4);

    // Also guard direct match_template calls bypassing is_candidate_bank_sms.
    let tpl = SmsTemplate {
        id: 1,
        sender_pattern: "COMBANK".to_string(),
        name: "COMBANK POS Debit (with balance)".to_string(),
        direction: Direction::Expense,
        anchors_json: serde_json::to_string(&vec![
            TemplatePart::Slot(SlotKind::Amount),
            TemplatePart::Literal(" debited from A/C ".to_string()),
            TemplatePart::Slot(SlotKind::Account),
            TemplatePart::Literal(" for POS purchase at ".to_string()),
            TemplatePart::Slot(SlotKind::Merchant),
            TemplatePart::Literal(". Avl Bal ".to_string()),
            TemplatePart::Slot(SlotKind::Balance),
        ])
        .expect("serialize anchors"),
        regex_override: None,
        priority: 20,
        is_builtin: true,
        is_enabled: true,
        sample_body: String::new(),
    };
    assert_eq!(
        match_template(
            &tpl,
            "COMBANK",
            "USD 12.99 debited from A/C XX1234 for POS purchase at NETFLIX. Avl Bal Rs. 45,200.50",
            1_700_000_040_000,
        ),
        None
    );
    assert_eq!(
        match_template(
            &tpl,
            "COMBANK",
            "Rs. 3,450.00 debited from A/C XX1234 for POS purchase at NETFLIX. Avl Bal USD 500.00",
            1_700_000_040_000,
        ),
        None
    );

    // Verify regex_override bare-digit captures still allow explicit LKR/Rs. prefixes and reject foreign/mid-token ones.
    let bare_override = SmsTemplate {
        id: 2,
        sender_pattern: "TESTBANK".to_string(),
        name: "Bare digits override".to_string(),
        direction: Direction::Expense,
        anchors_json: "[]".to_string(),
        regex_override: Some(r"(?i)(?P<amount>\d+(?:\.\d{1,2})?)".to_string()),
        priority: 10,
        is_builtin: false,
        is_enabled: true,
        sample_body: String::new(),
    };
    assert_eq!(
        match_template(&bare_override, "TESTBANK", "Paid USD12.99", 1_700_000_040_000),
        None
    );
    assert_eq!(
        match_template(&bare_override, "TESTBANK", "Ref REF1234", 1_700_000_040_000),
        None
    );
    assert_eq!(
        match_template(&bare_override, "TESTBANK", "Paid LKR1250.50", 1_700_000_040_000)
            .map(|p| p.amount_minor),
        Some(125_050)
    );
}

#[test]
fn older_sms_does_not_overwrite_newer_account_balance() {
    let db = open_in_memory_for_test();
    let batch = vec![
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 1,000.00 debited from A/C XX1234 for POS purchase at CAFE. Avl Bal Rs. 50,000.00".to_string(),
            received_at_ms: 1_700_000_100_000,
        },
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 500.00 debited from A/C XX1234 for POS purchase at BAKERY. Avl Bal Rs. 10,000.00".to_string(),
            received_at_ms: 1_700_000_040_000,
        },
    ];

    let report = ingest_sms_batch(&db, &batch).expect("ingest out-of-order batch");
    assert_eq!(report.parsed, 2);

    let (balance_minor, balance_updated_at): (i64, i64) = db
        .with_conn(|conn| {
            conn.query_row(
                "SELECT balance_minor, balance_updated_at FROM accounts WHERE bank_key = 'COMBANK' AND account_hint = 'XX1234'",
                [],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .map_err(|e| moneyyyy_core::error::CoreError::Db(e.to_string()))
        })
        .expect("query account balance");

    assert_eq!(balance_minor, 5_000_000);
    assert_eq!(balance_updated_at, 1_700_000_100_000);
}

#[test]
fn seed_builtin_templates_is_idempotent_and_preserves_disabled_row() {
    let db = open_in_memory_for_test();
    db.with_conn(|conn| {
        seed_builtin_templates(conn)?;
        let initial_count: i64 = conn
            .query_row("SELECT COUNT(*) FROM sms_templates WHERE is_builtin = 1", [], |r| r.get(0))
            .unwrap();
        let target_id: i64 = conn
            .query_row("SELECT id FROM sms_templates WHERE is_builtin = 1 LIMIT 1", [], |r| r.get(0))
            .unwrap();

        conn.execute(
            "UPDATE sms_templates SET is_enabled = 0 WHERE id = ?1",
            params![target_id],
        )
        .unwrap();

        seed_builtin_templates(conn)?;

        let after_count: i64 = conn
            .query_row("SELECT COUNT(*) FROM sms_templates WHERE is_builtin = 1", [], |r| r.get(0))
            .unwrap();
        let is_enabled: i64 = conn
            .query_row("SELECT is_enabled FROM sms_templates WHERE id = ?1", params![target_id], |r| r.get(0))
            .unwrap();

        assert_eq!(after_count, initial_count);
        assert_eq!(is_enabled, 0);
        Ok(())
    })
    .expect("verify idempotent seeding");
}

#[test]
fn promo_filter_allows_real_purchases_at_discount_merchants() {
    assert!(is_candidate_bank_sms(
        "COMBANK",
        "Rs. 1,500.00 debited from A/C XX1234 at DISCOUNT MART",
        &[],
    ));
    assert!(is_candidate_bank_sms(
        "COMBANK",
        "Rs. 900.00 paid at VOUCHER HUB",
        &[],
    ));
    assert!(is_candidate_bank_sms(
        "COMBANK",
        "Rs. 600.00 paid at COUPON CORNER",
        &[],
    ));
    assert!(is_candidate_bank_sms(
        "COMBANK",
        "Rs. 1,100.00 paid at PROMO PRINT",
        &[],
    ));
    assert!(!is_candidate_bank_sms(
        "COMBANK",
        "Get 50% OFF up to Rs. 2,500 promo voucher",
        &[],
    ));
    assert!(!is_candidate_bank_sms(
        "COMBANK",
        "Exclusive offer! Use promo code SAVE50 for Rs. 500 cashback offer",
        &[],
    ));

    let db = open_in_memory_for_test();
    let report = ingest_sms_batch(
        &db,
        &[
            RawSms {
                sender: "COMBANK".to_string(),
                body: "Rs. 1,500.00 debited from A/C XX1234 for POS purchase at DISCOUNT MART. Avl Bal Rs. 20,000.00".to_string(),
                received_at_ms: 1_700_000_040_000,
            },
            RawSms {
                sender: "SAMPATH".to_string(),
                body: "Get 50% OFF up to Rs. 2,500 promo voucher".to_string(),
                received_at_ms: 1_700_000_100_000,
            },
        ],
    )
    .expect("ingest discount mart and promo");
    assert_eq!(report.parsed, 1);
    assert_eq!(report.ignored, 1);
}

#[test]
fn parses_real_sri_lankan_sampath_combank_and_qplus_formats() {
    let db = open_in_memory_for_test();
    let batch = vec![
        // 1. Sampath POS debit with "Get protected -Do not Share OTP" safety footer
        RawSms {
            sender: "SAMPATHTXN".to_string(),
            body: "LKR 450.00 debited from AC **1234 via POS at CARGILLS - NSBM CO 12345678 12/03/2026 14:22:10 To Inq Call 0112303050 Get protected -Do not Share OTP".to_string(),
            received_at_ms: 1_700_100_000_000,
        },
        // 2. Sampath ATM withdrawal
        RawSms {
            sender: "SAMPATHTXN".to_string(),
            body: "LKR 5,000.00 debited from AC **1234 via ATM at ICBS CASH SET 12/03/2026 14:25:00 To Inq Call 0112303050 Get protected -Do not Share OTP".to_string(),
            received_at_ms: 1_700_100_100_000,
        },
        // 3. Sampath Vishwa debit + leading-dot sub-rupee amount (.50)
        RawSms {
            sender: "SAMPATHTXN".to_string(),
            body: "LKR .50 debited from AC **1234 for CEFTLV-12-345678 12/03/2026 14:30:00 To Inq Call 0112303050 Get protected -Do not Share OTP".to_string(),
            received_at_ms: 1_700_100_200_000,
        },
        // 4. Sampath credit
        RawSms {
            sender: "SAMPATHTXN".to_string(),
            body: "LKR 25,000.00 credited to AC **1234 for IPAY_CT-123456-iPay/1234 12/03/2026 14:35:00 To Inq Call 0112303050 Get protected -Do not Share OTP".to_string(),
            received_at_ms: 1_700_100_300_000,
        },
        // 5. ComBank debit card purchase
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Dear Cardholder, Purchase at PICKME RIDE 12345 LK for LKR 650.00 on 12/03/26 02:15 PM has been authorised on your debit card ending #1234.".to_string(),
            received_at_ms: 1_700_100_400_000,
        },
        // 6. ComBank account credit
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Credit for Rs. 5,000.00 to 1234567890 at 14:30 at DIGITAL BANKING DIVISION".to_string(),
            received_at_ms: 1_700_100_500_000,
        },
        // 7. ComBank JustPay debit
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Dear Customer, your transaction made via \"Justpay\" for Rs.500.00 has been approved sucessfully. Thank you".to_string(),
            received_at_ms: 1_700_100_600_000,
        },
        // 8. ComBank Q+ merchant payment (sender with '+')
        RawSms {
            sender: "ComBank_Q+".to_string(),
            body: "Your Q+ transaction at DIALOG INTERNET CARDS for LKR 500.00 has been successful. Reference Number 123456789012 (Mobile Number - 0771234567.)".to_string(),
            received_at_ms: 1_700_100_700_000,
        },
        // 9. ComBank Q+ fund transfer
        RawSms {
            sender: "ComBank_Q+".to_string(),
            body: "Dear Customer,Your Fund Transfer of LKR 5,000.00 to Account Number XXXXXXXX1234 is successful. Reference Number is 123456789012.".to_string(),
            received_at_ms: 1_700_100_800_000,
        },
        // 10. ComBank ATM withdrawal
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Withdrawal at ICBS AKUB3 KU BZ3 LK for LKR 1,500.00 on 17/02/26 09:22 AM from card ending #4101.".to_string(),
            received_at_ms: 1_700_100_850_000,
        },
        // Ignored: real OTP from sampathotp
        RawSms {
            sender: "sampathotp".to_string(),
            body: "Sampath Vishwa OTP 123456 to pay your HUTCH Bill, Ref: 998877 for LKR 500.00".to_string(),
            received_at_ms: 1_700_100_900_000,
        },
        // Ignored: ComBank cancelled card transaction
        RawSms {
            sender: "COMBANK".to_string(),
            body: "YOUR TRANSACTION AT UBER ON YOUR CARD ENDING WITH 1234 HAS BEEN CANCELLED.".to_string(),
            received_at_ms: 1_700_101_000_000,
        },
        // Ignored: ComBank Q+ cashback promo
        RawSms {
            sender: "ComBank Q+".to_string(),
            body: "Enjoy 15% Cashback on EVERY Expressway toll payment via Q+ App. (Max Rs. 500/-). *T&C Apply. *StopAd? SMS NO ComBank Q+ to 011234567".to_string(),
            received_at_ms: 1_700_101_100_000,
        },
        // Ignored: Sampath Thagi Wasi draw promo
        RawSms {
            sender: "SAMPATHTXN".to_string(),
            body: "You have earned 1 entry to the Monthly Draw in the \"Sampath Debit Thagi Wasi\" promotion. Spend Rs. 10,000.00 more to earn your next entry.".to_string(),
            received_at_ms: 1_700_101_200_000,
        },
    ];

    let report = ingest_sms_batch(&db, &batch).expect("ingest real SL bank formats");
    assert_eq!(report.parsed, 10, "expected all 10 real bank txns parsed: {report:?}");
    assert_eq!(report.queued_unparsed, 0, "expected 0 unparsed: {report:?}");
    assert_eq!(report.ignored, 4, "expected 4 OTP/cancelled/promo ignored: {report:?}");

    assert_eq!(parse_lkr_minor("LKR .50"), Some(50));

    // Verify smart Sri Lankan merchant normalization & friendly account naming.
    use moneyyyy_core::classify::normalize_merchant;
    assert_eq!(normalize_merchant("CEFTLV-01-22312167-02-6010"), "CEFTS Transfer");
    assert_eq!(normalize_merchant("TRRR/000000554871/14-10-2026 13:20:43/IF"), "Transfer Inward");
    assert_eq!(normalize_merchant("VSRPMT-000018281730"), "Visa Recurring Payment");
    assert_eq!(normalize_merchant("IPAY_CT-12345-iPay/1234"), "iPay Transfer");
    assert_eq!(normalize_merchant("Interest: 1xxx9786:Int.Pd:20-08-2026"), "Bank Interest");
    assert_eq!(normalize_merchant("TFR Vishwa netflix-000090444609"), "Netflix");
    assert_eq!(normalize_merchant("eCom Google Spotify Music Mo MASTTERM"), "Spotify");
    assert_eq!(normalize_merchant("eCom/REV Microsoft*Store MASTTERM"), "Microsoft Store (Refund)");
    assert_eq!(normalize_merchant("eCom Dialog Axiata PLC Co T7064677"), "Dialog Axiata");
    assert_eq!(normalize_merchant("PERERA - SONS BAKERS ( MA 51001413"), "Perera & Sons Bakers");
    assert_eq!(normalize_merchant("Finagle Minimart _ NSBM CHomagama LK"), "Finagle Minimart - NSBM");
}

#[test]
fn ingest_sms_batch_detailed_returns_inserted_tx_ids_and_skips_duplicates() {
    let db = open_in_memory_for_test();
    let batch = vec![
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 3,450.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,200.50".to_string(),
            received_at_ms: 1_700_000_040_000,
        },
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 3,450.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,200.50".to_string(),
            received_at_ms: 1_700_000_044_000,
        },
    ];
    let detail = moneyyyy_core::sms::ingest_sms_batch_detailed(&db, &batch).unwrap();
    assert_eq!(detail.report.parsed, 1);
    assert_eq!(detail.report.duplicates, 1);
    assert_eq!(detail.inserted.len(), 1);
    assert!(detail.inserted[0].id > 0);
    assert_eq!(detail.inserted[0].received_at_ms, 1_700_000_040_000);
}
