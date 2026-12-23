import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

/// Formats integer minor units (LKR cents) using integer math only.
String formatLkr(int minorUnits, {bool signed = false, bool masked = false}) {
  if (masked) {
    return 'Rs. •••••';
  }
  final isNegative = minorUnits < 0;
  final absUnits = minorUnits.abs();
  final rupees = absUnits ~/ 100;
  final cents = (absUnits % 100).toString().padLeft(2, '0');
  final formattedRupees = _groupThousands(rupees.toString());
  final sign = isNegative ? '-' : (signed && minorUnits > 0 ? '+' : '');
  return '${sign}Rs. $formattedRupees.$cents';
}

String _groupThousands(String digits) {
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final remaining = digits.length - i;
    if (i > 0 && remaining % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

/// Renders an LKR amount with bundled Google Sans and tabular figures.
class MoneyText extends StatelessWidget {
  const MoneyText(
    this.minorUnits, {
    super.key,
    this.style,
    this.signed = false,
    this.masked = false,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
  });

  final int minorUnits;
  final TextStyle? style;
  final bool signed;
  final bool masked;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;

  @override
  Widget build(BuildContext context) {
    final existingFeatures = style?.fontFeatures ?? const <FontFeature>[];
    final hasTabular = existingFeatures.contains(
      const FontFeature.tabularFigures(),
    );
    final mergedFeatures = hasTabular
        ? existingFeatures
        : <FontFeature>[
            ...existingFeatures,
            const FontFeature.tabularFigures(),
          ];

    final resolvedStyle = (style ?? const TextStyle()).copyWith(
      fontFamily: kAppFontFamily,
      fontFeatures: mergedFeatures,
    );

    return Text(
      formatLkr(minorUnits, signed: signed, masked: masked),
      style: resolvedStyle,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      softWrap: softWrap,
    );
  }
}
