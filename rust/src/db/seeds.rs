use rusqlite::{params, Connection};

use crate::error::CoreError;

struct DefaultCategory {
    name: &'static str,
    icon_key: &'static str,
    color_hex: &'static str,
    is_income: i64,
}

const DEFAULT_CATEGORIES: &[DefaultCategory] = &[
    DefaultCategory { name: "Groceries", icon_key: "shopping_basket", color_hex: "#2E7D32", is_income: 0 },
    DefaultCategory { name: "Dining", icon_key: "restaurant", color_hex: "#EF6C00", is_income: 0 },
    DefaultCategory { name: "Transport", icon_key: "directions_car", color_hex: "#1565C0", is_income: 0 },
    DefaultCategory { name: "Fuel", icon_key: "local_gas_station", color_hex: "#D84315", is_income: 0 },
    DefaultCategory { name: "Bills & Utilities", icon_key: "receipt_long", color_hex: "#6A1B9A", is_income: 0 },
    DefaultCategory { name: "Telecom", icon_key: "cell_tower", color_hex: "#00838F", is_income: 0 },
    DefaultCategory { name: "Subscriptions", icon_key: "autorenew", color_hex: "#5E35B1", is_income: 0 },
    DefaultCategory { name: "Health", icon_key: "medical_services", color_hex: "#C62828", is_income: 0 },
    DefaultCategory { name: "Shopping", icon_key: "shopping_bag", color_hex: "#AD1457", is_income: 0 },
    DefaultCategory { name: "ATM & Cash", icon_key: "local_atm", color_hex: "#4E342E", is_income: 0 },
    DefaultCategory { name: "Salary", icon_key: "payments", color_hex: "#1B5E20", is_income: 1 },
    DefaultCategory { name: "Income", icon_key: "trending_up", color_hex: "#00695C", is_income: 1 },
    DefaultCategory { name: "Transfer", icon_key: "swap_horiz", color_hex: "#455A64", is_income: 0 },
    DefaultCategory { name: "Uncategorized", icon_key: "help_outline", color_hex: "#757575", is_income: 0 },
];

/// Seeds the default Sri Lankan spending and income categories idempotently.
pub fn seed_default_categories(conn: &Connection) -> Result<(), CoreError> {
    let mut stmt = conn
        .prepare_cached(
            "INSERT OR IGNORE INTO categories (name, icon_key, color_hex, is_income, is_system)
             VALUES (?1, ?2, ?3, ?4, 1)",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    for cat in DEFAULT_CATEGORIES {
        stmt.execute(params![cat.name, cat.icon_key, cat.color_hex, cat.is_income])
            .map_err(|e| CoreError::Db(e.to_string()))?;
    }

    Ok(())
}
