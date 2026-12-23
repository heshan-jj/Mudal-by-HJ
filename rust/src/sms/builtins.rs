use rusqlite::{params, Connection};

use crate::error::CoreError;
use crate::sms::{Direction, SlotKind, TemplatePart};

struct BuiltinTemplateSpec {
    sender_pattern: &'static str,
    name: &'static str,
    direction: Direction,
    priority: i32,
    parts: &'static [TemplatePartRef],
    sample_body: &'static str,
}

#[derive(Clone, Copy)]
enum TemplatePartRef {
    Lit(&'static str),
    Slot(SlotKind),
}

use SlotKind::{Account, Amount, Balance, Merchant};
use TemplatePartRef::{Lit, Slot};

const BUILTIN_TEMPLATES: &[BuiltinTemplateSpec] = &[
    BuiltinTemplateSpec {
        sender_pattern: "COMBANK|COMB",
        name: "COMBANK POS Debit (with balance)",
        direction: Direction::Expense,
        priority: 20,
        parts: &[
            Slot(Amount),
            Lit(" debited from A/C "),
            Slot(Account),
            Lit(" for POS purchase at "),
            Slot(Merchant),
            Lit(". Avl Bal "),
            Slot(Balance),
        ],
        sample_body: "Rs. 3,450.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,200.50",
    },
    BuiltinTemplateSpec {
        sender_pattern: "COMBANK|COMB",
        name: "COMBANK POS Debit",
        direction: Direction::Expense,
        priority: 10,
        parts: &[
            Slot(Amount),
            Lit(" debited from A/C "),
            Slot(Account),
            Lit(" for POS purchase at "),
            Slot(Merchant),
        ],
        sample_body: "Rs. 3,450.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER.",
    },
    BuiltinTemplateSpec {
        sender_pattern: "HNB|HNBANK",
        name: "HNB ATM Withdrawal (with balance)",
        direction: Direction::Expense,
        priority: 20,
        parts: &[
            Lit("ATM withdrawal of "),
            Slot(Amount),
            Lit(" from A/C "),
            Slot(Account),
            Lit(" at "),
            Slot(Merchant),
            Lit(". Bal: "),
            Slot(Balance),
        ],
        sample_body: "HNB Alert: ATM withdrawal of Rs. 5,000 from A/C *4567 at HNB COLOMBO 03. Bal: Rs. 12,300",
    },
    BuiltinTemplateSpec {
        sender_pattern: "HNB|HNBANK",
        name: "HNB ATM Withdrawal",
        direction: Direction::Expense,
        priority: 10,
        parts: &[
            Lit("ATM withdrawal of "),
            Slot(Amount),
            Lit(" from A/C "),
            Slot(Account),
            Lit(" at "),
            Slot(Merchant),
        ],
        sample_body: "HNB Alert: ATM withdrawal of Rs. 5,000 from A/C *4567 at HNB COLOMBO 03.",
    },
    BuiltinTemplateSpec {
        sender_pattern: "SAMPATH",
        name: "Sampath Credit (with balance)",
        direction: Direction::Income,
        priority: 20,
        parts: &[
            Lit("A/C "),
            Slot(Account),
            Lit(" has been credited with "),
            Slot(Amount),
            Lit(" from "),
            Slot(Merchant),
            Lit(". Available Balance "),
            Slot(Balance),
        ],
        sample_body: "Your A/C 1001XXXX8910 has been credited with LKR 250,000.00 from ACME LANKA PVT LTD. Available Balance LKR 310,450.75",
    },
    BuiltinTemplateSpec {
        sender_pattern: "SAMPATH",
        name: "Sampath Credit",
        direction: Direction::Income,
        priority: 10,
        parts: &[
            Lit("A/C "),
            Slot(Account),
            Lit(" has been credited with "),
            Slot(Amount),
            Lit(" from "),
            Slot(Merchant),
        ],
        sample_body: "Your A/C 1001XXXX8910 has been credited with LKR 250,000.00 from ACME LANKA PVT LTD.",
    },
    BuiltinTemplateSpec {
        sender_pattern: "BOC",
        name: "BOC Transfer Out (with balance)",
        direction: Direction::Transfer,
        priority: 20,
        parts: &[
            Slot(Amount),
            Lit(" transferred from A/C "),
            Slot(Account),
            Lit(" to "),
            Slot(Merchant),
            Lit(". Bal "),
            Slot(Balance),
        ],
        sample_body: "BOC: LKR 15,000.00 transferred from A/C XX9012 to JOHN PERERA. Bal LKR 82,100.00",
    },
    BuiltinTemplateSpec {
        sender_pattern: "BOC",
        name: "BOC Transfer Out",
        direction: Direction::Transfer,
        priority: 10,
        parts: &[
            Slot(Amount),
            Lit(" transferred from A/C "),
            Slot(Account),
            Lit(" to "),
            Slot(Merchant),
        ],
        sample_body: "BOC: LKR 15,000.00 transferred from A/C XX9012 to JOHN PERERA.",
    },
    BuiltinTemplateSpec {
        sender_pattern: "NTB",
        name: "NTB Debit (with balance)",
        direction: Direction::Expense,
        priority: 20,
        parts: &[
            Lit("A/C "),
            Slot(Account),
            Lit(" debited "),
            Slot(Amount),
            Lit(" at "),
            Slot(Merchant),
            Lit(". Avl Bal "),
            Slot(Balance),
        ],
        sample_body: "NTB Alert: A/C 2002XXXX3456 debited LKR 1,250.50 at PICKME FOOD. Avl Bal LKR 9,800.00",
    },
    BuiltinTemplateSpec {
        sender_pattern: "NTB",
        name: "NTB Debit",
        direction: Direction::Expense,
        priority: 10,
        parts: &[
            Lit("A/C "),
            Slot(Account),
            Lit(" debited "),
            Slot(Amount),
            Lit(" at "),
            Slot(Merchant),
        ],
        sample_body: "NTB Alert: A/C 2002XXXX3456 debited LKR 1,250.50 at PICKME FOOD",
    },
];

/// Seeds declarative built-in Sri Lankan bank SMS templates idempotently without overwriting
/// existing rows (so user edits such as disabling a built-in template are preserved).
pub fn seed_builtin_templates(conn: &Connection) -> Result<(), CoreError> {
    let mut exists_stmt = conn
        .prepare_cached(
            "SELECT 1 FROM sms_templates WHERE is_builtin = 1 AND sender_pattern = ?1 AND name = ?2 LIMIT 1",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let mut insert_stmt = conn
        .prepare_cached(
            "INSERT INTO sms_templates
                (sender_pattern, name, direction, anchors_json, regex_override, priority, is_builtin, is_enabled, sample_body)
             VALUES (?1, ?2, ?3, ?4, NULL, ?5, 1, 1, ?6)",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    for spec in BUILTIN_TEMPLATES {
        let already_exists = exists_stmt
            .exists(params![spec.sender_pattern, spec.name])
            .map_err(|e| CoreError::Db(e.to_string()))?;
        if already_exists {
            continue;
        }

        let parts: Vec<TemplatePart> = spec
            .parts
            .iter()
            .map(|p| match *p {
                Lit(s) => TemplatePart::Literal(s.to_string()),
                Slot(kind) => TemplatePart::Slot(kind),
            })
            .collect();
        let anchors_json =
            serde_json::to_string(&parts).map_err(|e| CoreError::Parse(e.to_string()))?;

        insert_stmt
            .execute(params![
                spec.sender_pattern,
                spec.name,
                spec.direction.as_str(),
                anchors_json,
                spec.priority,
                spec.sample_body,
            ])
            .map_err(|e| CoreError::Db(e.to_string()))?;
    }

    Ok(())
}
