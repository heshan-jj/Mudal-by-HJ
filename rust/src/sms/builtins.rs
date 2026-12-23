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

use SlotKind::{Account, Amount, Balance, Date, Merchant};
use TemplatePartRef::{Lit, Slot};

const BUILTIN_TEMPLATES: &[BuiltinTemplateSpec] = &[
    // --- Real Sri Lankan bank formats (Sampath Bank, Commercial Bank, ComBank Q+) ---
    BuiltinTemplateSpec {
        sender_pattern: "SAMPATHTXN",
        name: "Sampath POS Debit",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Slot(Amount),
            Lit(" debited from AC "),
            Slot(Account),
            Lit(" via POS at "),
            Slot(Merchant),
            Lit(" "),
            Slot(Date),
            Lit(" To Inq"),
        ],
        sample_body: "LKR 450.00 debited from AC **1234 via POS at CARGILLS - NSBM CO 12345678 12/03/2026 14:22:10 To Inq Call 0112303050 Get protected -Do not Share OTP",
    },
    BuiltinTemplateSpec {
        sender_pattern: "SAMPATHTXN",
        name: "Sampath ATM Withdrawal",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Slot(Amount),
            Lit(" debited from AC "),
            Slot(Account),
            Lit(" via ATM at "),
            Slot(Merchant),
            Lit(" "),
            Slot(Date),
            Lit(" To Inq"),
        ],
        sample_body: "LKR 5,000.00 debited from AC **1234 via ATM at ICBS CASH SET 12/03/2026 14:22:10 To Inq Call 0112303050 Get protected -Do not Share OTP",
    },
    BuiltinTemplateSpec {
        sender_pattern: "SAMPATHTXN",
        name: "Sampath Account Debit",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Slot(Amount),
            Lit(" debited from AC "),
            Slot(Account),
            Lit(" for "),
            Slot(Merchant),
            Lit(" "),
            Slot(Date),
            Lit(" To Inq"),
        ],
        sample_body: "LKR 1,500.00 debited from AC **1234 for TFR Vishwa House-123456 12/03/2026 14:22:10 To Inq Call 0112303050 Get protected -Do not Share OTP",
    },
    BuiltinTemplateSpec {
        sender_pattern: "SAMPATHTXN",
        name: "Sampath Account Credit",
        direction: Direction::Income,
        priority: 30,
        parts: &[
            Slot(Amount),
            Lit(" credited to AC "),
            Slot(Account),
            Lit(" for "),
            Slot(Merchant),
            Lit(" "),
            Slot(Date),
            Lit(" To Inq"),
        ],
        sample_body: "LKR 25,000.00 credited to AC **1234 for IPAY_CT-123456-iPay/1234 12/03/2026 14:22:10 To Inq Call 0112303050 Get protected -Do not Share OTP",
    },
    BuiltinTemplateSpec {
        sender_pattern: "SAMPATHTXN",
        name: "Sampath POS Debit (short)",
        direction: Direction::Expense,
        priority: 25,
        parts: &[
            Slot(Amount),
            Lit(" debited from AC "),
            Slot(Account),
            Lit(" via POS at "),
            Slot(Merchant),
        ],
        sample_body: "LKR 4,850.00 debited from AC **7700 via POS at KEELLS SUPER - NUGEGODA KU 81234567",
    },
    BuiltinTemplateSpec {
        sender_pattern: "SAMPATHTXN",
        name: "Sampath ATM Withdrawal (short)",
        direction: Direction::Expense,
        priority: 25,
        parts: &[
            Slot(Amount),
            Lit(" debited from AC "),
            Slot(Account),
            Lit(" via ATM at "),
            Slot(Merchant),
        ],
        sample_body: "LKR 5,000.00 debited from AC **7700 via ATM at Makumbura MMC - CASH SET",
    },
    BuiltinTemplateSpec {
        sender_pattern: "SAMPATHTXN",
        name: "Sampath Account Debit (short)",
        direction: Direction::Expense,
        priority: 25,
        parts: &[
            Slot(Amount),
            Lit(" debited from AC "),
            Slot(Account),
            Lit(" for "),
            Slot(Merchant),
        ],
        sample_body: "LKR 1,240.00 debited from AC **7700 for eCom BARISTA COFFEE Co 76134439",
    },
    BuiltinTemplateSpec {
        sender_pattern: "SAMPATHTXN",
        name: "Sampath Account Credit (short)",
        direction: Direction::Income,
        priority: 25,
        parts: &[
            Slot(Amount),
            Lit(" credited to AC "),
            Slot(Account),
            Lit(" for "),
            Slot(Merchant),
        ],
        sample_body: "LKR 185,000.00 credited to AC **8758 for SALARY OCTOBER 2026 - 88123456",
    },
    BuiltinTemplateSpec {
        sender_pattern: "SAMPCCTXN",
        name: "Sampath Credit Card Auth Payment",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Lit("Cr Crd no.."),
            Slot(Account),
            Lit(" Auth Pmt "),
            Slot(Amount),
            Lit(" at "),
            Slot(Merchant),
            Lit(" Avl Bal "),
            Slot(Balance),
        ],
        sample_body: "Cr Crd no..**0282 Auth Pmt LKR 1,890.00 at UBER EATS Avl Bal LKR 235,660.00 Enq Call 0112300604 - Sampath Bank 22-OCT",
    },
    BuiltinTemplateSpec {
        sender_pattern: "NationsSMS",
        name: "NTB Card Transaction Approved",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Lit("Transaction Approved on your Card "),
            Slot(Account),
            Lit(" for "),
            Slot(Amount),
            Lit(" at "),
            Slot(Merchant),
            Lit(" Available Bal "),
            Slot(Balance),
        ],
        sample_body: "Transaction Approved on your Card 123456******5678 for LKR 771.51 at PICKME RIDE Available Bal LKR 16730.45  Call 0114315315 for any inquiry.",
    },
    BuiltinTemplateSpec {
        sender_pattern: "NDBALERT",
        name: "NDB POS Debit",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Slot(Amount),
            Lit(" debited from AC "),
            Slot(Account),
            Lit(" as POS TXN on "),
            Slot(Date),
            Lit(" at "),
            Slot(Merchant),
            Lit(". Avl Bal "),
            Slot(Balance),
        ],
        sample_body: "LKR 12,724.00 debited from AC XXXXXXXX7497 as POS TXN on 16 Oct 2026 22.28 at COLOMBAY COLOMBO 2. Avl Bal 2,582.08 Call 94112448888 for info",
    },
    BuiltinTemplateSpec {
        sender_pattern: "NDBALERT",
        name: "NDB Account Debit",
        direction: Direction::Expense,
        priority: 25,
        parts: &[
            Slot(Amount),
            Lit(" debited from AC "),
            Slot(Account),
            Lit(" on "),
            Slot(Date),
            Lit(" as "),
            Slot(Merchant),
            Lit(". Avl Bal "),
            Slot(Balance),
        ],
        sample_body: "LKR 50,000.00 debited from AC XXXXXXXX1097 on 25 Sep 2026 15.52 as CEFTS Outward Transfer. Avl Bal 1,527,728.83 Call 94112448888 for info",
    },
    BuiltinTemplateSpec {
        sender_pattern: "NDBALERT",
        name: "NDB Account Credit",
        direction: Direction::Income,
        priority: 25,
        parts: &[
            Slot(Amount),
            Lit(" credited to AC "),
            Slot(Account),
            Lit(" on "),
            Slot(Date),
            Lit(" as "),
            Slot(Merchant),
            Lit(". Avl Bal "),
            Slot(Balance),
        ],
        sample_body: "LKR 60,076.25 credited to AC XXXXXXXX1427 on 06 Oct 2026 21.53 as CEFTS Inward Transfer. Avl Bal 1,789,349.08 Call 94112448888 for info",
    },
    BuiltinTemplateSpec {
        sender_pattern: "NSB",
        name: "NSB POS Debit",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Slot(Amount),
            Lit(" Debited from your A/c "),
            Slot(Account),
            Lit(" on "),
            Slot(Date),
            Lit(".AvlBal "),
            Slot(Balance),
            Lit(". @ "),
            Slot(Merchant),
            Lit("."),
        ],
        sample_body: "Dear MR SANDBOX USER,LKR 3,216.00 Debited from your A/c XXXXXXXX5678 on 06/10/2026 at 18.42.AvlBal LKR 9,437.61. @ KEELLS SUPER - POLGASOWITA. ATM POS Transaction.Thank you for banking with us.Call Centre 1972.",
    },
    BuiltinTemplateSpec {
        sender_pattern: "NSB",
        name: "NSB Account Credit",
        direction: Direction::Income,
        priority: 25,
        parts: &[
            Slot(Amount),
            Lit(" Credited to your A/c "),
            Slot(Account),
            Lit(" on "),
            Slot(Date),
            Lit(".AvlBal "),
            Slot(Balance),
            Lit(".Transaction "),
            Slot(Merchant),
            Lit("."),
        ],
        sample_body: "Dear MR SANDBOX USER,LKR 10,000.00 Credited to your A/c XXXXXXXX1234 on 06/10/2026 at 09.15.AvlBal LKR 12,653.61.Transaction CEFT Inward Transfer Deposit.Thank you for banking with us.Call Centre 1972.",
    },
    BuiltinTemplateSpec {
        sender_pattern: "COMBANK|COMB",
        name: "ComBank Debit Card Purchase",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Lit("Purchase at "),
            Slot(Merchant),
            Lit(" for "),
            Slot(Amount),
            Lit(" on "),
            Slot(Date),
            Lit(" has been authorised on your debit card ending "),
            Slot(Account),
        ],
        sample_body: "Dear Cardholder, Purchase at PICKME RIDE 12345 LK for LKR 650.00 on 12/03/26 02:15 PM has been authorised on your debit card ending #1234.",
    },
    BuiltinTemplateSpec {
        sender_pattern: "COMBANK|COMB",
        name: "ComBank ATM Withdrawal",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Lit("Withdrawal at "),
            Slot(Merchant),
            Lit(" for "),
            Slot(Amount),
            Lit(" on "),
            Slot(Date),
            Lit(" from card ending "),
            Slot(Account),
        ],
        sample_body: "Withdrawal at ICBS AKUB3 KU BZ3 LK for LKR 1,500.00 on 17/02/26 09:22 AM from card ending #4101.",
    },
    BuiltinTemplateSpec {
        sender_pattern: "COMBANK|COMB",
        name: "ComBank Account Credit",
        direction: Direction::Income,
        priority: 30,
        parts: &[
            Lit("Credit for "),
            Slot(Amount),
            Lit(" to "),
            Slot(Account),
            Lit(" at "),
            Slot(Date),
            Lit(" at "),
            Slot(Merchant),
        ],
        sample_body: "Credit for Rs. 5,000.00 to 1234567890 at 14:30 at DIGITAL BANKING DIVISION",
    },
    BuiltinTemplateSpec {
        sender_pattern: "COMBANK|COMB",
        name: "ComBank JustPay Debit",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Lit("via \""),
            Slot(Merchant),
            Lit("\" for "),
            Slot(Amount),
            Lit(" has been approved"),
        ],
        sample_body: "Dear Customer, your transaction made via \"Justpay\" for Rs.500.00 has been approved sucessfully. Thank you",
    },
    BuiltinTemplateSpec {
        sender_pattern: "ComBank_Q+|ComBank Q+",
        name: "ComBank Q+ Merchant Payment",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Lit("Your Q+ transaction at "),
            Slot(Merchant),
            Lit(" for "),
            Slot(Amount),
            Lit(" has been successful"),
        ],
        sample_body: "Your Q+ transaction at DIALOG INTERNET CARDS for LKR 500.00 has been successful. Reference Number 123456789012 (Mobile Number - 0771234567.)",
    },
    BuiltinTemplateSpec {
        sender_pattern: "ComBank_Q+|ComBank Q+",
        name: "ComBank Q+ Fund Transfer",
        direction: Direction::Expense,
        priority: 30,
        parts: &[
            Lit("Fund Transfer of "),
            Slot(Amount),
            Lit(" to Account Number "),
            Slot(Merchant),
            Lit(" is successful"),
        ],
        sample_body: "Dear Customer,Your Fund Transfer of LKR 5,000.00 to Account Number XXXXXXXX1234 is successful. Reference Number is 123456789012.",
    },
    // --- Additional Sri Lankan bank starter templates ---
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
        direction: Direction::Expense,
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
        direction: Direction::Expense,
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
