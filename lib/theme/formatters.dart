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

/// Formats integer minor units as plain editable decimal text (no commas).
String formatMinorInput(int minorUnits) {
  final absUnits = minorUnits.abs();
  final rupees = absUnits ~/ 100;
  final cents = (absUnits % 100).toString().padLeft(2, '0');
  return '$rupees.$cents';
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
