import 'package:material_ui/material_ui.dart';

import '../src/rust/api.dart';
import 'app_theme.dart';
import 'formatters.dart';

/// Visual representation for an entity badge (bundled merchant logo, icon, or bank monogram).
@immutable
class BadgeVisual {
  const BadgeVisual({
    this.icon,
    this.monogram,
    this.assetPath,
    required this.color,
  }) : assert(icon != null || monogram != null || assetPath != null);

  final IconData? icon;
  final String? monogram;
  final String? assetPath;
  final Color color;
}

const Color _defaultExpenseColor = Color(0xFF6D675E);
const Color _defaultIncomeColor = Color(0xFF1E7E58);
const Color _defaultTransferColor = Color(0xFF526071);

const Set<String> _wordBoundedKeywords = {'spar', 'shed'};

const List<
  ({List<String> keywords, IconData icon, Color color, String? assetPath})
>
_merchantMatchers = [
  // Multi-word delivery & food chains before generic ride/food keywords
  (
    keywords: ['pickme food'],
    icon: Icons.restaurant_rounded,
    color: Color(0xFFD96B16),
    assetPath: 'assets/logos/pickme.png',
  ),
  (
    keywords: ['uber eats'],
    icon: Icons.restaurant_rounded,
    color: Color(0xFF1B8A5A),
    assetPath: 'assets/logos/uber_eats.png',
  ),
  // Sri Lankan supermarkets & groceries
  (
    keywords: ['keells', 'keels'],
    icon: Icons.shopping_cart_rounded,
    color: Color(0xFF2E7D32),
    assetPath: 'assets/logos/keells.png',
  ),
  (
    keywords: ['cargills', 'food city'],
    icon: Icons.shopping_cart_rounded,
    color: Color(0xFFC62828),
    assetPath: 'assets/logos/cargills.png',
  ),
  (
    keywords: ['arpico'],
    icon: Icons.shopping_cart_rounded,
    color: Color(0xFF1565C0),
    assetPath: 'assets/logos/arpico.png',
  ),
  (
    keywords: ['glomark'],
    icon: Icons.shopping_cart_rounded,
    color: Color(0xFF2E7D32),
    assetPath: 'assets/logos/glomark.png',
  ),
  (
    keywords: ['spar'],
    icon: Icons.shopping_cart_rounded,
    color: Color(0xFF2E7D32),
    assetPath: 'assets/logos/spar.png',
  ),
  (
    keywords: ['laugfs', 'laughfs'],
    icon: Icons.shopping_cart_rounded,
    color: Color(0xFF1565C0),
    assetPath: 'assets/logos/laugfs.png',
  ),
  (
    keywords: ['supermarket', 'minimart', 'mini mart', 'grocery', 'finagle'],
    icon: Icons.shopping_cart_rounded,
    color: Color(0xFF2E7D32),
    assetPath: null,
  ),
  // Coffee, bakeries & dining
  (
    keywords: ['barista'],
    icon: Icons.local_cafe_rounded,
    color: Color(0xFFD9532F),
    assetPath: 'assets/logos/barista.png',
  ),
  (
    keywords: ['perera & sons', 'perera and sons'],
    icon: Icons.local_cafe_rounded,
    color: Color(0xFFD9822B),
    assetPath: 'assets/logos/perera_and_sons.png',
  ),
  (
    keywords: ['coffee', 'cafe', 'bakery', 'bakers', 'delifrance'],
    icon: Icons.local_cafe_rounded,
    color: Color(0xFF8D5524),
    assetPath: null,
  ),
  (
    keywords: ['pizza hut'],
    icon: Icons.restaurant_rounded,
    color: Color(0xFFC62828),
    assetPath: 'assets/logos/pizza_hut.png',
  ),
  (
    keywords: ['kfc'],
    icon: Icons.restaurant_rounded,
    color: Color(0xFFC62828),
    assetPath: 'assets/logos/kfc.png',
  ),
  (
    keywords: ['mcdonald'],
    icon: Icons.restaurant_rounded,
    color: Color(0xFFD9822B),
    assetPath: 'assets/logos/mcdonalds.png',
  ),
  (
    keywords: ['domino'],
    icon: Icons.restaurant_rounded,
    color: Color(0xFF1565C0),
    assetPath: 'assets/logos/dominos.png',
  ),
  (
    keywords: ['burger king'],
    icon: Icons.restaurant_rounded,
    color: Color(0xFFD96B16),
    assetPath: 'assets/logos/burger_king.png',
  ),
  (
    keywords: ['pizza', 'burger', 'popeyes', 'taco', 'restaurant', 'baskin'],
    icon: Icons.restaurant_rounded,
    color: Color(0xFFD96B16),
    assetPath: null,
  ),
  // Transport & ride-hailing
  (
    keywords: ['pickme'],
    icon: Icons.directions_car_rounded,
    color: Color(0xFFD99B00),
    assetPath: 'assets/logos/pickme.png',
  ),
  (
    keywords: ['uber'],
    icon: Icons.directions_car_rounded,
    color: Color(0xFF1A1816),
    assetPath: 'assets/logos/uber.png',
  ),
  (
    keywords: ['kangaroo', 'taxi', 'train', 'expressway', 'highway', 'toll'],
    icon: Icons.directions_car_rounded,
    color: Color(0xFF1D63B8),
    assetPath: null,
  ),
  // Fuel
  (
    keywords: ['ceypetco'],
    icon: Icons.local_gas_station_rounded,
    color: Color(0xFFC84B24),
    assetPath: 'assets/logos/ceypetco.png',
  ),
  (
    keywords: ['lioc', 'ioc'],
    icon: Icons.local_gas_station_rounded,
    color: Color(0xFFD96B16),
    assetPath: 'assets/logos/lioc.png',
  ),
  (
    keywords: ['fuel', 'petrol', 'filling', 'shed'],
    icon: Icons.local_gas_station_rounded,
    color: Color(0xFFC84B24),
    assetPath: null,
  ),
  // Telecom & internet
  (
    keywords: ['dialog'],
    icon: Icons.wifi_rounded,
    color: Color(0xFFB71C1C),
    assetPath: 'assets/logos/dialog.png',
  ),
  (
    keywords: ['slt', 'mobitel'],
    icon: Icons.wifi_rounded,
    color: Color(0xFF007F8C),
    assetPath: 'assets/logos/slt.png',
  ),
  (
    keywords: ['hutch'],
    icon: Icons.wifi_rounded,
    color: Color(0xFFD96B16),
    assetPath: 'assets/logos/hutch.png',
  ),
  (
    keywords: ['airtel'],
    icon: Icons.wifi_rounded,
    color: Color(0xFFC62828),
    assetPath: 'assets/logos/airtel.png',
  ),
  (
    keywords: ['reload', 'topup', 'fiber'],
    icon: Icons.wifi_rounded,
    color: Color(0xFF007F8C),
    assetPath: null,
  ),
  // Utilities
  (
    keywords: ['ceb'],
    icon: Icons.bolt_rounded,
    color: Color(0xFF7B3FA0),
    assetPath: 'assets/logos/ceb.png',
  ),
  (
    keywords: ['leco', 'electricity'],
    icon: Icons.bolt_rounded,
    color: Color(0xFF7B3FA0),
    assetPath: null,
  ),
  (
    keywords: ['nwsdb', 'water board'],
    icon: Icons.water_drop_rounded,
    color: Color(0xFF0277BD),
    assetPath: 'assets/logos/nwsdb.png',
  ),
  // Streaming, music & cloud subscriptions
  (
    keywords: ['netflix'],
    icon: Icons.play_circle_rounded,
    color: Color(0xFFC62828),
    assetPath: 'assets/logos/netflix.png',
  ),
  (
    keywords: ['youtube'],
    icon: Icons.play_circle_rounded,
    color: Color(0xFFC62828),
    assetPath: 'assets/logos/youtube.png',
  ),
  (
    keywords: ['prime video', 'disney'],
    icon: Icons.play_circle_rounded,
    color: Color(0xFF1565C0),
    assetPath: null,
  ),
  (
    keywords: ['spotify'],
    icon: Icons.music_note_rounded,
    color: Color(0xFF1B8A5A),
    assetPath: 'assets/logos/spotify.png',
  ),
  (
    keywords: ['apple music', 'icloud', 'apple'],
    icon: Icons.cloud_rounded,
    color: Color(0xFF526071),
    assetPath: 'assets/logos/apple.png',
  ),
  (
    keywords: ['google one', 'google'],
    icon: Icons.cloud_rounded,
    color: Color(0xFF4285F4),
    assetPath: 'assets/logos/google.png',
  ),
  (
    keywords: ['openai', 'chatgpt'],
    icon: Icons.cloud_rounded,
    color: Color(0xFF1A1816),
    assetPath: 'assets/logos/openai.png',
  ),
  (
    keywords: ['claude'],
    icon: Icons.cloud_rounded,
    color: Color(0xFFD97757),
    assetPath: 'assets/logos/claude.png',
  ),
  (
    keywords: ['cloud'],
    icon: Icons.cloud_rounded,
    color: Color(0xFF5E49C9),
    assetPath: null,
  ),
  // Health & retail
  (
    keywords: ['asiri'],
    icon: Icons.medical_services_rounded,
    color: Color(0xFF1565C0),
    assetPath: 'assets/logos/asiri.png',
  ),
  (
    keywords: ['nawaloka'],
    icon: Icons.medical_services_rounded,
    color: Color(0xFF2E7D32),
    assetPath: 'assets/logos/nawaloka.png',
  ),
  (
    keywords: [
      'pharmacy',
      'hospital',
      'durdans',
      'clinic',
      'medical',
      'health',
      'union chemist',
    ],
    icon: Icons.medical_services_rounded,
    color: Color(0xFFC62828),
    assetPath: null,
  ),
  (
    keywords: ['odel'],
    icon: Icons.shopping_bag_rounded,
    color: Color(0xFF1A1816),
    assetPath: 'assets/logos/odel.png',
  ),
  (
    keywords: ['atm', 'cash withdrawal'],
    icon: Icons.atm_rounded,
    color: Color(0xFF5D4037),
    assetPath: null,
  ),
];

BadgeVisual? _matchMerchantKeywords(String text) {
  final lower = text.trim().toLowerCase();
  if (lower.isEmpty) return null;
  for (final matcher in _merchantMatchers) {
    for (final kw in matcher.keywords) {
      if (_containsKeyword(lower, kw)) {
        return BadgeVisual(
          icon: matcher.icon,
          assetPath: matcher.assetPath,
          color: matcher.color,
        );
      }
    }
  }
  return null;
}

bool _containsKeyword(String haystack, String keyword) {
  // Short acronyms and ambiguous words require word boundaries to avoid false matches.
  if ((keyword.length <= 3 && !keyword.contains(' ')) ||
      _wordBoundedKeywords.contains(keyword)) {
    final pattern = RegExp(
      '(^|[^a-z0-9])${RegExp.escape(keyword)}([^a-z0-9]|\$)',
    );
    return pattern.hasMatch(haystack);
  }
  return haystack.contains(keyword);
}

IconData _iconForCategoryKey(String? iconKey, {required bool isIncome}) {
  return switch (iconKey) {
    'shopping_basket' => Icons.shopping_basket_rounded,
    'restaurant' => Icons.restaurant_rounded,
    'directions_car' => Icons.directions_car_rounded,
    'local_gas_station' => Icons.local_gas_station_rounded,
    'receipt_long' => Icons.receipt_long_rounded,
    'cell_tower' => Icons.cell_tower_rounded,
    'autorenew' => Icons.autorenew_rounded,
    'medical_services' => Icons.medical_services_rounded,
    'shopping_bag' => Icons.shopping_bag_rounded,
    'local_atm' => Icons.local_atm_rounded,
    'payments' => Icons.payments_rounded,
    'trending_up' => Icons.trending_up_rounded,
    'swap_horiz' => Icons.swap_horiz_rounded,
    'help_outline' => Icons.help_outline_rounded,
    _ => isIncome ? Icons.payments_rounded : Icons.label_rounded,
  };
}

/// Resolves a category's icon and tint from Rust-seeded metadata.
BadgeVisual resolveCategoryBadge(CategoryDto category) {
  final fallbackColor = category.isIncome
      ? _defaultIncomeColor
      : _defaultExpenseColor;
  final color = parseHexColor(category.colorHex, fallbackColor);
  final icon = _iconForCategoryKey(
    category.iconKey ?? _inferKeyFromCategoryName(category.name),
    isIncome: category.isIncome,
  );
  return BadgeVisual(icon: icon, color: color);
}

String? _inferKeyFromCategoryName(String name) {
  final lower = name.trim().toLowerCase();
  if (lower.contains('grocer')) return 'shopping_basket';
  if (lower.contains('din') || lower.contains('food')) return 'restaurant';
  if (lower.contains('transport') || lower.contains('travel')) {
    return 'directions_car';
  }
  if (lower.contains('fuel')) return 'local_gas_station';
  if (lower.contains('bill') || lower.contains('utilit')) return 'receipt_long';
  if (lower.contains('telecom') || lower.contains('mobile')) {
    return 'cell_tower';
  }
  if (lower.contains('subscrip')) return 'autorenew';
  if (lower.contains('health') || lower.contains('medic')) {
    return 'medical_services';
  }
  if (lower.contains('shop')) return 'shopping_bag';
  if (lower.contains('atm') || lower.contains('cash')) return 'local_atm';
  if (lower.contains('salary')) return 'payments';
  if (lower.contains('income')) return 'trending_up';
  if (lower.contains('transfer')) return 'swap_horiz';
  return null;
}

/// Resolves the badge for a transaction row: transfer -> merchant -> category -> fallback.
BadgeVisual resolveTransactionBadge(
  LedgerRowDto tx,
  List<CategoryDto> categories,
) {
  if (tx.direction == 'transfer' || tx.transferPairId != null) {
    return const BadgeVisual(
      icon: Icons.swap_horiz_rounded,
      color: _defaultTransferColor,
    );
  }

  final merchantMatch = _matchMerchantKeywords(
    '${tx.merchant} ${tx.rawMerchant ?? ''}',
  );
  if (merchantMatch != null) return merchantMatch;

  CategoryDto? matchedCategory;
  if (tx.categoryId != null) {
    for (final cat in categories) {
      if (cat.id == tx.categoryId) {
        matchedCategory = cat;
        break;
      }
    }
  }
  if (matchedCategory == null && tx.categoryName.trim().isNotEmpty) {
    final target = tx.categoryName.trim().toLowerCase();
    for (final cat in categories) {
      if (cat.name.trim().toLowerCase() == target) {
        matchedCategory = cat;
        break;
      }
    }
  }

  if (matchedCategory != null &&
      matchedCategory.name.trim().toLowerCase() != 'uncategorized') {
    return resolveCategoryBadge(matchedCategory);
  }

  final inferredKey = _inferKeyFromCategoryName(tx.categoryName);
  if (inferredKey != null) {
    return BadgeVisual(
      icon: _iconForCategoryKey(
        inferredKey,
        isIncome: tx.direction == 'income',
      ),
      color: tx.direction == 'income'
          ? _defaultIncomeColor
          : _defaultExpenseColor,
    );
  }

  if (tx.direction == 'income') {
    return const BadgeVisual(
      icon: Icons.payments_rounded,
      color: _defaultIncomeColor,
    );
  }
  return const BadgeVisual(
    icon: Icons.receipt_long_rounded,
    color: _defaultExpenseColor,
  );
}

({String? monogram, IconData? icon, Color color}) _bankSpec(
  String rawKey, {
  bool isCash = false,
  Color fallback = const Color(0xFF4B8AF0),
}) {
  final upper = rawKey.trim().toUpperCase();
  if (isCash || upper == 'CASH' || upper.contains('WALLET')) {
    return (
      monogram: null,
      icon: Icons.wallet_rounded,
      color: const Color(0xFF1E7E58),
    );
  }
  if (upper.contains('COMBANK') ||
      upper.contains('COMBNK') ||
      upper == 'COMB' ||
      upper == 'CBC') {
    return (monogram: 'CB', icon: null, color: const Color(0xFF1E64C8));
  }
  if (upper.contains('SAMPATH') ||
      upper.contains('SAMP') ||
      upper.contains('VISHWA')) {
    return (monogram: 'SB', icon: null, color: const Color(0xFFD96B16));
  }
  if (upper.startsWith('HNB')) {
    return (monogram: 'HN', icon: null, color: const Color(0xFF1565C0));
  }
  if (upper.startsWith('BOC')) {
    return (monogram: 'BO', icon: null, color: const Color(0xFFB87D00));
  }
  if (upper == 'NTB' || upper.contains('NATIONS')) {
    return (monogram: 'NT', icon: null, color: const Color(0xFF6A35A5));
  }
  if (upper == 'NDB' || upper.contains('NDBBANK')) {
    return (monogram: 'ND', icon: null, color: const Color(0xFFB8293D));
  }
  if (upper == 'NSB') {
    return (monogram: 'NS', icon: null, color: const Color(0xFFC88A04));
  }
  if (upper.contains('PEOPLES') || upper == 'PB') {
    return (monogram: 'PB', icon: null, color: const Color(0xFFB71C1C));
  }
  if (upper.contains('SEYLAN')) {
    return (monogram: 'SY', icon: null, color: const Color(0xFF00796B));
  }
  return (monogram: null, icon: Icons.account_balance_rounded, color: fallback);
}

/// Resolves a recognizable Sri Lankan bank monogram or cash wallet icon for an account.
BadgeVisual resolveAccountBadge(AccountDto account, {Color? fallbackColor}) {
  final spec = _bankSpec(
    account.bankKey,
    isCash: account.accountType == 'cash',
    fallback: fallbackColor ?? const Color(0xFF4B8AF0),
  );
  final color = parseHexColor(account.colorHex, spec.color);
  return BadgeVisual(icon: spec.icon, monogram: spec.monogram, color: color);
}

/// Resolves a bank badge from an SMS sender pattern (used in SMS Formats & Unparsed lists).
BadgeVisual resolveBankSenderBadge(
  String senderPattern, {
  Color? fallbackColor,
}) {
  final spec = _bankSpec(
    senderPattern,
    fallback: fallbackColor ?? const Color(0xFF4B8AF0),
  );
  return BadgeVisual(
    icon: spec.icon,
    monogram: spec.monogram,
    color: spec.color,
  );
}

/// Resolves a badge for a recurring subscription via merchant match -> category -> fallback.
BadgeVisual resolveSubscriptionBadge(
  SubscriptionDto sub,
  List<CategoryDto> categories,
) {
  final merchantMatch = _matchMerchantKeywords(
    '${sub.displayName} ${sub.merchantKey}',
  );
  if (merchantMatch != null) return merchantMatch;

  if (sub.categoryId != null) {
    for (final cat in categories) {
      if (cat.id == sub.categoryId) return resolveCategoryBadge(cat);
    }
  }
  return const BadgeVisual(
    icon: Icons.autorenew_rounded,
    color: Color(0xFF5E35B1),
  );
}

/// Resolves a friendly icon badge for a savings goal.
BadgeVisual resolveGoalBadge(GoalProgressDto goal, {Color? fallbackColor}) {
  final lower = goal.name.trim().toLowerCase();
  final baseColor = parseHexColor(
    goal.colorHex,
    fallbackColor ?? const Color(0xFF28966E),
  );
  if (lower.contains('emergency') || lower.contains('safety')) {
    return BadgeVisual(icon: Icons.shield_rounded, color: baseColor);
  }
  if (lower.contains('laptop') ||
      lower.contains('phone') ||
      lower.contains('mac') ||
      lower.contains('pc')) {
    return BadgeVisual(icon: Icons.devices_rounded, color: baseColor);
  }
  if (lower.contains('trip') ||
      lower.contains('travel') ||
      lower.contains('vacation') ||
      lower.contains('flight')) {
    return BadgeVisual(icon: Icons.flight_takeoff_rounded, color: baseColor);
  }
  if (lower.contains('car') ||
      lower.contains('bike') ||
      lower.contains('vehicle')) {
    return BadgeVisual(icon: Icons.directions_car_rounded, color: baseColor);
  }
  if (lower.contains('home') || lower.contains('house')) {
    return BadgeVisual(icon: Icons.home_rounded, color: baseColor);
  }
  if (lower.contains('edu') ||
      lower.contains('degree') ||
      lower.contains('study')) {
    return BadgeVisual(icon: Icons.school_rounded, color: baseColor);
  }
  return BadgeVisual(icon: Icons.savings_rounded, color: baseColor);
}

Color _readableForeground(Color base, bool isDark) {
  if (!isDark) {
    if (base.computeLuminance() > 0.55) {
      final hsl = HSLColor.fromColor(base);
      return hsl
          .withLightness((hsl.lightness - 0.25).clamp(0.2, 0.5))
          .toColor();
    }
    return base;
  }
  // Lift dark colors (e.g. #1B5E20 or #4E342E) so icons stay crisp on dark/OLED cards,
  // while keeping neutral grays (saturation < 0.12) truly neutral.
  var candidate = base;
  final hsl = HSLColor.fromColor(candidate);
  if (candidate.computeLuminance() < 0.35) {
    final targetSat = hsl.saturation < 0.12
        ? hsl.saturation
        : (hsl.saturation * 0.9).clamp(0.25, 0.85);
    var lightness = hsl.lightness < 0.68 ? 0.68 : hsl.lightness;
    while (lightness < 0.92) {
      candidate = hsl
          .withSaturation(targetSat)
          .withLightness(lightness)
          .toColor();
      if (candidate.computeLuminance() >= 0.35) break;
      lightness += 0.05;
    }
  }
  return candidate;
}

/// Rounded-square badge rendering bundled merchant logos, bank monograms, or tinted vector icons.
class EntityBadge extends StatelessWidget {
  const EntityBadge({super.key, required this.visual, this.size = 44});

  final BadgeVisual visual;
  final double size;

  Widget _buildVectorBadge(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = _readableForeground(visual.color, isDark);
    final bg = fg.withValues(alpha: isDark ? 0.20 : 0.13);
    final radius = (size * 0.32).clamp(8.0, 16.0);

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: visual.monogram != null
          ? Text(
              visual.monogram!,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontFamily: kAppFontFamily,
                fontSize: size * 0.36,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: fg,
              ),
            )
          : Icon(
              visual.icon ?? Icons.receipt_long_rounded,
              size: size * 0.52,
              color: fg,
            ),
    );
  }

  static const Set<String> _fullBleedLogos = {
    'assets/logos/arpico.png',
    'assets/logos/barista.png',
    'assets/logos/claude.png',
    'assets/logos/hutch.png',
    'assets/logos/keells.png',
    'assets/logos/laugfs.png',
    'assets/logos/odel.png',
    'assets/logos/pickme.png',
  };

  static const Set<String> _darkTileLogos = {
    'assets/logos/netflix.png',
  };

  @override
  Widget build(BuildContext context) {
    final asset = visual.assetPath;
    if (asset == null) {
      return _buildVectorBadge(context);
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = (size * 0.32).clamp(8.0, 16.0);

    if (_fullBleedLogos.contains(asset)) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: SizedBox(
          width: size,
          height: size,
          child: Image.asset(
            asset,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => _buildVectorBadge(context),
          ),
        ),
      );
    }

    final isDarkTile = _darkTileLogos.contains(asset);
    final tileColor = isDarkTile
        ? const Color(0xFF1A1816)
        : (isDark ? const Color(0xFFECE9E2) : const Color(0xFFF6F4EF));
    final innerPad = (size * 0.14).clamp(3.0, 7.0);

    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(innerPad),
      decoration: BoxDecoration(
        color: tileColor,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Image.asset(
        asset,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _buildVectorBadge(context),
      ),
    );
  }
}

class TransactionBadge extends StatelessWidget {
  const TransactionBadge({
    super.key,
    required this.tx,
    required this.categories,
    this.size = 44,
  });

  final LedgerRowDto tx;
  final List<CategoryDto> categories;
  final double size;

  @override
  Widget build(BuildContext context) {
    return EntityBadge(
      visual: resolveTransactionBadge(tx, categories),
      size: size,
    );
  }
}

class CategoryBadge extends StatelessWidget {
  const CategoryBadge({super.key, required this.category, this.size = 38});

  final CategoryDto category;
  final double size;

  @override
  Widget build(BuildContext context) {
    return EntityBadge(visual: resolveCategoryBadge(category), size: size);
  }
}

class AccountBadge extends StatelessWidget {
  const AccountBadge({super.key, required this.account, this.size = 44});

  final AccountDto account;
  final double size;

  @override
  Widget build(BuildContext context) {
    return EntityBadge(
      visual: resolveAccountBadge(
        account,
        fallbackColor: Theme.of(context).colorScheme.primary,
      ),
      size: size,
    );
  }
}

class SubscriptionBadge extends StatelessWidget {
  const SubscriptionBadge({
    super.key,
    required this.sub,
    required this.categories,
    this.size = 44,
  });

  final SubscriptionDto sub;
  final List<CategoryDto> categories;
  final double size;

  @override
  Widget build(BuildContext context) {
    return EntityBadge(
      visual: resolveSubscriptionBadge(sub, categories),
      size: size,
    );
  }
}

class GoalBadge extends StatelessWidget {
  const GoalBadge({super.key, required this.goal, this.size = 44});

  final GoalProgressDto goal;
  final double size;

  @override
  Widget build(BuildContext context) {
    return EntityBadge(
      visual: resolveGoalBadge(
        goal,
        fallbackColor: Theme.of(context).colorScheme.primary,
      ),
      size: size,
    );
  }
}
