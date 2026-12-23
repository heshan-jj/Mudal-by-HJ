use moneyyyy_core::db::open_in_memory_for_test;
use moneyyyy_core::error::CoreError;
use moneyyyy_core::sms::{
    auto_guess_sms, compile_template_from_spans, compute_sms_hash, match_template, parse_lkr_minor,
    preview_template_matches, save_template_and_backfill, tokenize_sms, Direction, FieldRole,
    SmsTemplate, SpanAssignment,
};
use rusqlite::params;

fn span_text<'a>(body: &'a str, assignments: &[SpanAssignment], role: FieldRole) -> Option<&'a str> {
    assignments
        .iter()
        .find(|a| a.role == role)
        .map(|a| &body[a.start..a.end])
}

fn seed_unparsed(db: &moneyyyy_core::db::Database, sender: &str, body: &str, received_at: i64) {
    let hash = compute_sms_hash(sender, body, received_at);
    db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO unparsed_sms (sender, body, received_at, sms_hash, status)
             VALUES (?1, ?2, ?3, ?4, 'pending')",
            params![sender, body, received_at, hash],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(())
    })
    .expect("seed unparsed_sms");
}

#[test]
fn autoguess_pos_sms_with_balance() {
    let db = open_in_memory_for_test();
    let body = "POS purchase of LKR 3,450.00 at KEELLS SUPER using card **7812 Bal: LKR 52,110.00";
    let tokens = tokenize_sms(body);
    assert_eq!(tokens.first().map(|t| t.text.as_str()), Some("POS"));
    assert_eq!(tokens.last().map(|t| t.text.as_str()), Some("52,110.00"));
    for (idx, tok) in tokens.iter().enumerate() {
        assert_eq!(tok.index, idx);
        assert_eq!(&body[tok.start..tok.end], tok.text);
    }

    let guess = auto_guess_sms(&db, "COMBANK", body).expect("auto_guess_sms");
    assert_eq!(guess.direction, Direction::Expense);
    assert_eq!(guess.tokens, tokens);

    let amount_str = span_text(body, &guess.assignments, FieldRole::Amount).expect("amount span");
    assert_eq!(parse_lkr_minor(amount_str), Some(345_000));
    assert_eq!(
        span_text(body, &guess.assignments, FieldRole::Merchant),
        Some("KEELLS SUPER")
    );
    assert_eq!(
        span_text(body, &guess.assignments, FieldRole::Account),
        Some("**7812")
    );
    let balance_str =
        span_text(body, &guess.assignments, FieldRole::Balance).expect("balance span");
    assert_eq!(parse_lkr_minor(balance_str), Some(5_211_000));
    assert_eq!(guess.match_count, 0);
}

#[test]
fn autoguess_and_compile_multi_word_merchant_and_missing_decimals() {
    let db = open_in_memory_for_test();
    let sample = "Paid Rs. 5,000 at PIZZA HUT COLOMBO 03 on 23/12";
    seed_unparsed(&db, "HNB-ALERT", sample, 1_700_000_040_000);

    let guess = auto_guess_sms(&db, "HNB-ALERT", sample).expect("auto_guess_sms");
    assert_eq!(guess.direction, Direction::Expense);
    assert_eq!(guess.match_count, 1);

    let amount_str =
        span_text(sample, &guess.assignments, FieldRole::Amount).expect("amount span");
    assert_eq!(parse_lkr_minor(amount_str), Some(500_000));
    assert_eq!(
        span_text(sample, &guess.assignments, FieldRole::Merchant),
        Some("PIZZA HUT COLOMBO 03")
    );
    assert_eq!(
        span_text(sample, &guess.assignments, FieldRole::Date),
        Some("23/12")
    );

    let parts = compile_template_from_spans(sample, &guess.assignments).expect("compile template");
    let tpl = SmsTemplate {
        id: 99,
        sender_pattern: "HNB-ALERT".to_string(),
        name: "HNB Paid".to_string(),
        direction: guess.direction,
        anchors_json: serde_json::to_string(&parts).expect("serialize parts"),
        regex_override: None,
        priority: 100,
        is_builtin: false,
        is_enabled: true,
        sample_body: sample.to_string(),
    };

    let matched_sample =
        match_template(&tpl, "HNB-ALERT", sample, 1_700_000_040_000).expect("match sample");
    assert_eq!(matched_sample.amount_minor, 500_000);
    assert_eq!(
        matched_sample.merchant_raw.as_deref(),
        Some("PIZZA HUT COLOMBO 03")
    );
    assert_eq!(matched_sample.balance_after_minor, None);

    let varied = "Paid Rs. 1,250.50 at CARGILLS FOOD CITY on 24/12";
    let matched_varied =
        match_template(&tpl, "HNB-ALERT", varied, 1_700_000_100_000).expect("match varied");
    assert_eq!(matched_varied.amount_minor, 125_050);
    assert_eq!(
        matched_varied.merchant_raw.as_deref(),
        Some("CARGILLS FOOD CITY")
    );
    assert_eq!(matched_varied.balance_after_minor, None);

    let boundary_cases = [
        (
            "POS purchase of LKR 3,450.00 at KEELLS SUPER using card **7812 Bal: LKR 52,110.00",
            345_000,
            "KEELLS SUPER",
            Some(5_211_000),
            None,
            "POS purchase of LKR 950 at ARPICO SUPER CENTRE using card **9901 Bal: LKR 40,000",
            95_000,
            "ARPICO SUPER CENTRE",
            Some(4_000_000),
        ),
        (
            "Paid Rs. 5,000 at SINGER MEGA ref TX8899",
            500_000,
            "SINGER MEGA",
            None,
            Some("TX8899"),
            "Paid Rs. 2,750.50 at ABANS SHOWROOM ref AB4321",
            275_050,
            "ABANS SHOWROOM",
            None,
        ),
        (
            "Paid Rs. 5,000 at NOLIMIT COLOMBO Bal:Rs. 12,000",
            500_000,
            "NOLIMIT COLOMBO",
            Some(1_200_000),
            None,
            "Paid Rs. 3,100.25 at ODEL MOUNT LAVINIA Bal: Rs. 15,500",
            310_025,
            "ODEL MOUNT LAVINIA",
            Some(1_550_000),
        ),
        (
            "Paid Rs. 5,000 at NOLIMIT COLOMBO Bal: Rs. 15,500",
            500_000,
            "NOLIMIT COLOMBO",
            Some(1_550_000),
            None,
            "Paid Rs. 2,400 at KELLY FELDER Bal:Rs. 12,000",
            240_000,
            "KELLY FELDER",
            Some(1_200_000),
        ),
        (
            "Paid Rs. 5,000 at SOFTLOGIC GLOMARK Avl LKR 8,500",
            500_000,
            "SOFTLOGIC GLOMARK",
            Some(850_000),
            None,
            "Paid Rs. 1,800.75 at LAUGFS SUPER MARKET Avl LKR 6,250.50",
            180_075,
            "LAUGFS SUPER MARKET",
            Some(625_050),
        ),
    ];

    for (
        sample_msg,
        exp_amt,
        exp_merchant,
        exp_bal,
        ignore_tok,
        other_msg,
        other_amt,
        other_merchant,
        other_bal,
    ) in boundary_cases
    {
        let mut g = auto_guess_sms(&db, "HNB-ALERT", sample_msg).expect("auto_guess keyword boundary");
        assert_eq!(
            span_text(sample_msg, &g.assignments, FieldRole::Merchant),
            Some(exp_merchant),
            "merchant mismatch for {sample_msg}"
        );
        let amt = span_text(sample_msg, &g.assignments, FieldRole::Amount).expect("amount span");
        assert_eq!(
            parse_lkr_minor(amt),
            Some(exp_amt),
            "amount mismatch for {sample_msg}"
        );
        let bal = span_text(sample_msg, &g.assignments, FieldRole::Balance).and_then(parse_lkr_minor);
        assert_eq!(bal, exp_bal, "balance mismatch for {sample_msg}");

        if let Some(tok) = ignore_tok {
            let start = sample_msg.find(tok).unwrap();
            g.assignments.push(SpanAssignment {
                start,
                end: start + tok.len(),
                role: FieldRole::Ignore,
            });
        }

        let compiled_parts =
            compile_template_from_spans(sample_msg, &g.assignments).expect("compile keyword boundary");
        let case_tpl = SmsTemplate {
            id: 101,
            sender_pattern: "HNB-ALERT".to_string(),
            name: "Boundary Case".to_string(),
            direction: g.direction,
            anchors_json: serde_json::to_string(&compiled_parts).expect("serialize parts"),
            regex_override: None,
            priority: 100,
            is_builtin: false,
            is_enabled: true,
            sample_body: sample_msg.to_string(),
        };

        let matched = match_template(&case_tpl, "HNB-ALERT", other_msg, 1_700_000_160_000)
            .unwrap_or_else(|| panic!("template from '{sample_msg}' did not match '{other_msg}'"));
        assert_eq!(matched.amount_minor, other_amt, "compiled amount for {other_msg}");
        assert_eq!(
            matched.merchant_raw.as_deref(),
            Some(other_merchant),
            "compiled merchant for {other_msg}"
        );
        assert_eq!(
            matched.balance_after_minor, other_bal,
            "compiled balance for {other_msg}"
        );
    }
}

#[test]
fn save_and_backfill_converts_pending_unparsed_rows() {
    let db = open_in_memory_for_test();
    let sample = "Paid Rs. 5,000 at PIZZA HUT COLOMBO 03 on 23/12";
    seed_unparsed(&db, "HNB-ALERT", sample, 1_700_000_040_000);
    seed_unparsed(
        &db,
        "HNB-ALERT",
        "Paid Rs. 1,250.50 at CARGILLS FOOD CITY on 24/12",
        1_700_000_100_000,
    );
    seed_unparsed(
        &db,
        "HNB-ALERT",
        "Paid LKR 950 at CAFE MOCHA on 25/12",
        1_700_000_160_000,
    );
    seed_unparsed(
        &db,
        "OTHER",
        "Paid Rs. 750 at OTHER SHOP on 25/12",
        1_700_000_220_000,
    );

    let guess = auto_guess_sms(&db, "HNB-ALERT", sample).expect("auto_guess_sms");
    let preview = preview_template_matches(
        &db,
        "HNB-ALERT",
        sample,
        guess.direction,
        &guess.assignments,
        None,
    )
    .expect("preview matches");
    assert_eq!(preview, 3);

    let saved = save_template_and_backfill(
        &db,
        "HNB Paid Custom",
        "HNB-ALERT",
        sample,
        guess.direction,
        &guess.assignments,
        None,
    )
    .expect("save and backfill");
    assert!(saved.template_id > 0);
    assert_eq!(saved.backfilled_count, 3);

    db.with_conn(|conn| {
        let (is_builtin, is_enabled, priority): (i64, i64, i32) = conn
            .query_row(
                "SELECT is_builtin, is_enabled, priority FROM sms_templates WHERE id = ?1",
                params![saved.template_id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap();
        assert_eq!((is_builtin, is_enabled, priority), (0, 1, 100));

        let tx_count: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM transactions WHERE template_id = ?1",
                params![saved.template_id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(tx_count, 3);

        let parsed_count: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM unparsed_sms WHERE sender = 'HNB-ALERT' AND status = 'parsed'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(parsed_count, 3);

        let other_status: String = conn
            .query_row(
                "SELECT status FROM unparsed_sms WHERE sender = 'OTHER'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(other_status, "pending");
        Ok(())
    })
    .expect("verify backfill DB state");
}

#[test]
fn compile_handles_missing_balance_slot() {
    let body = "Spent LKR 2,100.00 at DIALOG AXIATA ref TX1234";
    let assignments = vec![
        SpanAssignment {
            start: body.find("LKR 2,100.00").unwrap(),
            end: body.find("LKR 2,100.00").unwrap() + "LKR 2,100.00".len(),
            role: FieldRole::Amount,
        },
        SpanAssignment {
            start: body.find("DIALOG AXIATA").unwrap(),
            end: body.find("DIALOG AXIATA").unwrap() + "DIALOG AXIATA".len(),
            role: FieldRole::Merchant,
        },
        SpanAssignment {
            start: body.find("TX1234").unwrap(),
            end: body.find("TX1234").unwrap() + "TX1234".len(),
            role: FieldRole::Ignore,
        },
    ];

    let parts = compile_template_from_spans(body, &assignments).expect("compile without balance");
    let tpl = SmsTemplate {
        id: 100,
        sender_pattern: "TESTBANK".to_string(),
        name: "No Balance".to_string(),
        direction: Direction::Expense,
        anchors_json: serde_json::to_string(&parts).expect("serialize parts"),
        regex_override: None,
        priority: 100,
        is_builtin: false,
        is_enabled: true,
        sample_body: body.to_string(),
    };

    let matched = match_template(
        &tpl,
        "TESTBANK",
        "Spent LKR 4,500 at MOBITEL PLC ref ZZ9999",
        1_700_000_040_000,
    )
    .expect("match future sms without balance");
    assert_eq!(matched.amount_minor, 450_000);
    assert_eq!(matched.merchant_raw.as_deref(), Some("MOBITEL PLC"));
    assert_eq!(matched.balance_after_minor, None);
}

#[test]
fn compile_rejects_missing_amount_or_overlapping_spans() {
    let body = "Paid Rs. 5,000 at KEELLS SUPER";

    let missing_amount = vec![SpanAssignment {
        start: body.find("KEELLS SUPER").unwrap(),
        end: body.find("KEELLS SUPER").unwrap() + "KEELLS SUPER".len(),
        role: FieldRole::Merchant,
    }];
    assert!(matches!(
        compile_template_from_spans(body, &missing_amount),
        Err(CoreError::InvalidInput(_))
    ));

    let overlapping = vec![
        SpanAssignment {
            start: 5,
            end: 14,
            role: FieldRole::Amount,
        },
        SpanAssignment {
            start: 12,
            end: 24,
            role: FieldRole::Merchant,
        },
    ];
    assert!(matches!(
        compile_template_from_spans(body, &overlapping),
        Err(CoreError::InvalidInput(_))
    ));

    let duplicate_role = vec![
        SpanAssignment {
            start: 5,
            end: 14,
            role: FieldRole::Amount,
        },
        SpanAssignment {
            start: 18,
            end: 24,
            role: FieldRole::Amount,
        },
    ];
    assert!(matches!(
        compile_template_from_spans(body, &duplicate_role),
        Err(CoreError::InvalidInput(_))
    ));

    let out_of_bounds = vec![SpanAssignment {
        start: 5,
        end: body.len() + 1,
        role: FieldRole::Amount,
    }];
    assert!(matches!(
        compile_template_from_spans(body, &out_of_bounds),
        Err(CoreError::InvalidInput(_))
    ));
}

#[test]
fn autoguess_avoids_unlinked_transfer_direction() {
    let db = open_in_memory_for_test();
    let outgoing =
        auto_guess_sms(&db, "BOC", "BOC: LKR 15,000.00 transferred from A/C XX9012 to JOHN PERERA")
            .expect("autoguess transfer out");
    assert_eq!(outgoing.direction, Direction::Expense);

    let incoming =
        auto_guess_sms(&db, "HNB", "CEFTS transfer of LKR 15,000.00 credited from JOHN PERERA")
            .expect("autoguess transfer in");
    assert_eq!(incoming.direction, Direction::Income);
}
