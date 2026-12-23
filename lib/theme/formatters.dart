import 'package:material_ui/material_ui.dart';

import '../src/rust/api.dart';

const int _maxWholeRupees = 92233720368547758;
const List<String> _monthsShort = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
final RegExp _digitsOnly = RegExp(r'^[0-9]+$');
final RegExp _currencyPrefix = RegExp(r'^(rs\.?|lkr)\s*', caseSensitive: false);

/// Parses user-entered LKR text into exact non-negative integer minor units.
/// Uses string splitting and integer math only so floats never touch money.
int? parseLkrMinor(String raw) {
  var cleaned = raw
      .trim()
      .replaceFirst(_currencyPrefix, '')
      .replaceAll(',', '');
  cleaned = cleaned.trim();
  if (cleaned.isEmpty) return null;

  final parts = cleaned.split('.');
  if (parts.length > 2) return null;

  final wholeStr = parts[0];
  final fracStr = parts.length == 2 ? parts[1] : '';
  if (wholeStr.isEmpty && fracStr.isEmpty) return null;
  if (wholeStr.isNotEmpty && !_digitsOnly.hasMatch(wholeStr)) return null;
  if (fracStr.isNotEmpty &&
      (!_digitsOnly.hasMatch(fracStr) || fracStr.length > 2)) {
    return null;
  }

  final whole = wholeStr.isEmpty ? 0 : int.tryParse(wholeStr);
  if (whole == null) return null;
  final cents = fracStr.isEmpty ? 0 : int.parse(fracStr.padRight(2, '0'));
  if (whole > _maxWholeRupees || (whole == _maxWholeRupees && cents > 7)) {
    return null;
  }
  return whole * 100 + cents;
}

/// Formats integer minor units as editable text with thousands commas (e.g. `1,240.00`).
String formatMinorInput(int minorUnits) {
  final absUnits = minorUnits.abs();
  final rupees = absUnits ~/ 100;
  final cents = (absUnits % 100).toString().padLeft(2, '0');
  return '$rupees.$cents';
}

/// Formats integer minor units with thousands commas for large editor displays.
String formatMinorDisplay(int minorUnits) {
  final absUnits = minorUnits.abs();
  final rupees = (absUnits ~/ 100).toString();
  final cents = (absUnits % 100).toString().padLeft(2, '0');
  final buffer = StringBuffer();
  for (var i = 0; i < rupees.length; i++) {
    final remaining = rupees.length - i;
    if (i > 0 && remaining % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(rupees[i]);
  }
  return '$buffer.$cents';
}

final RegExp _maskChunk = RegExp(r'(?:[•*xX]{2,}\s*)?([0-9A-Za-z*xX•]+)$');
final RegExp _trailingMaskInName = RegExp(
  r'\s*(?:[•*]+\s*[\d•*xX]*|[xX]{2,}\s*[\d•*xX]*|\.{2,}|…)\s*$',
);
final RegExp _digitsTail = RegExp(r'(\d{3,4})$');

/// Collapses raw masked account hints (e.g. `XXXXXXXX1097`, `••XXXX1097`) to `••1097`.
String? formatAccountLast4(String? rawHint, {String? fallbackName}) {
  String? extract(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final digitMatch = _digitsTail.firstMatch(trimmed);
    if (digitMatch != null) return digitMatch.group(1);
    final chunkMatch = _maskChunk.firstMatch(trimmed);
    final chunk = (chunkMatch?.group(1) ?? trimmed)
        .replaceAll(RegExp(r'[xX*•]'), '')
        .trim();
    if (chunk.isEmpty) return null;
    return chunk.length > 4 ? chunk.substring(chunk.length - 4) : chunk;
  }

  return extract(rawHint) ?? extract(fallbackName);
}

String _cleanBankPrefix(String raw) {
  final upper = raw.trim().toUpperCase();
  if (upper == 'NDBALERT' || upper == 'NDB BANK' || upper == 'NDB') {
    return 'NDB Bank';
  }
  if (upper == 'COMBANK' || upper == 'COMMERCIAL' || upper == 'COMB') {
    return 'Commercial Bank';
  }
  if (upper == 'SAMPATH' || upper == 'SAMPATHBANK') {
    return 'Sampath Bank';
  }
  if (upper == 'NTB' || upper == 'NATIONS TRUST') {
    return 'Nations Trust';
  }
  if (upper == 'BOC' || upper == 'BANK OF CEYLON') {
    return 'BOC';
  }
  if (upper == 'HNB') return 'HNB';
  if (upper == 'NSB') return 'NSB';
  if (upper == 'SEYLAN') return 'Seylan Bank';
  if (upper == 'DFCC') return 'DFCC Bank';
  if (upper == 'PEOPLES' || upper == "PEOPLE'S BANK") return "People's Bank";
  return raw.trim();
}

/// Clean human-readable account title with raw `XXXXXXXX` masks and duplicate suffixes removed.
String formatAccountTitle(AccountDto account) {
  var name = account.name.replaceAll(_trailingMaskInName, '').trim();
  if (name.isEmpty) {
    name = _cleanBankPrefix(account.bankKey);
  }
  final upper = name.toUpperCase();
  if (upper == 'NDBALERT' || upper.startsWith('NDBALERT ')) {
    name = 'NDB Bank';
  } else if (upper == 'COMBALT' || upper == 'COMBANK') {
    name = 'Commercial Bank';
  }
  return name;
}

/// Compact account label for tight rows and chips (e.g. `Sampath ••7700`, `NDB ••1097`).
String formatAccountCompact(AccountDto account) {
  final title = formatAccountTitle(account);
  final short = switch (title.toLowerCase()) {
    'commercial bank' => 'ComBank',
    'sampath bank' => 'Sampath',
    'ndb bank' => 'NDB',
    'nations trust' => 'NTB',
    'seylan bank' => 'Seylan',
    'dfcc bank' => 'DFCC',
    "people's bank" => "People's",
    _ => title,
  };
  final last4 = formatAccountLast4(
    account.accountHint,
    fallbackName: account.name,
  );
  return last4 == null ? short : '$short ••$last4';
}

/// Clean account type label (`Savings`, `Current`, `Cash`).
String formatAccountTypeLabel(String type) => switch (type) {
  'current' => 'Current',
  'cash' => 'Cash',
  _ => 'Savings',
};

/// Clean account subtitle combining type and collapsed `••1097` suffix.
String formatAccountSubtitle(AccountDto account, {bool includeType = true}) {
  final last4 = formatAccountLast4(
    account.accountHint,
    fallbackName: account.name,
  );
  final type = formatAccountTypeLabel(account.accountType);
  if (!includeType) {
    return last4 == null ? '' : '••$last4';
  }
  return last4 == null ? type : '$type · ••$last4';
}

/// Converts raw regex-style sender patterns (e.g. `ComBank_Q+|ComBank Q+`) into friendly deduplicated text.
String formatSenderPattern(String pattern) {
  final stripped = pattern.replaceAll(RegExp(r'[\^\$\\()]'), '');
  final parts = stripped.split(RegExp(r'\s*[|,]\s*'));
  final seen = <String>{};
  final unique = <String>[];
  for (final raw in parts) {
    final cleaned = raw.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) continue;
    final key = cleaned.toLowerCase();
    if (seen.add(key)) {
      unique.add(cleaned);
    }
  }
  return unique.isEmpty ? pattern : unique.join(', ');
}

/// Cleans an account display name that may only be known as a plain string (e.g. `LedgerRowDto.accountName`).
String formatAccountNameString(String rawName, {bool includeMask = true}) {
  final stripped = rawName.replaceAll(_trailingMaskInName, '').trim();
  final last4 = formatAccountLast4(null, fallbackName: rawName);
  final base = switch (stripped.toUpperCase()) {
    'NDBALERT' => 'NDB',
    'COMMERCIAL BANK' || 'COMBANK' || 'COMBALT' => 'ComBank',
    'SAMPATH BANK' || 'SAMPATH' => 'Sampath',
    'NATIONS TRUST' || 'NTB' => 'NTB',
    'SEYLAN BANK' => 'Seylan',
    'DFCC BANK' => 'DFCC',
    "PEOPLE'S BANK" => "People's",
    _ => stripped.isEmpty ? rawName.trim() : stripped,
  };
  if (!includeMask || last4 == null) return base;
  return '$base ••$last4';
}

/// Formats an epoch timestamp as `12 Dec 2026`.
String formatShortDate(int epochMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  return '${dt.day} ${_monthsShort[dt.month - 1]} ${dt.year}';
}

/// Formats an epoch timestamp concisely relative to `now`.
String formatRelativeTime(int epochMs, {DateTime? now}) {
  final ref = now ?? DateTime.now();
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final diff = ref.difference(dt);
  if (!diff.isNegative) {
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24 && dt.day == ref.day && dt.month == ref.month) {
      return '${diff.inHours}h ago';
    }
    final yesterday = ref.subtract(const Duration(days: 1));
    if (dt.year == yesterday.year &&
        dt.month == yesterday.month &&
        dt.day == yesterday.day) {
      return 'Yesterday';
    }
  }
  return '${dt.day} ${_monthsShort[dt.month - 1]}';
}

/// Returns the short month label for a 1..12 month number.
String shortMonthLabel(int month) => _monthsShort[(month - 1).clamp(0, 11)];

/// Parses `#RRGGBB` / `RRGGBB` strings into a `Color`, falling back safely.
Color parseHexColor(String? hex, Color fallback) {
  if (hex == null) return fallback;
  final cleaned = hex.trim().replaceFirst('#', '');
  if (cleaned.length != 6 && cleaned.length != 8) return fallback;
  final value = int.tryParse(cleaned, radix: 16);
  if (value == null) return fallback;
  return Color(cleaned.length == 6 ? (0xFF000000 | value) : value);
}

/// Returns a signed minor-unit amount for ledger display.
int signedTxMinor(LedgerRowDto tx) {
  if (tx.direction == 'expense') return -tx.amountMinor;
  return tx.amountMinor;
}
