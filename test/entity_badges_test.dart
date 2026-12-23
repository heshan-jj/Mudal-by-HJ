import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moneyyyy/src/rust/api.dart';
import 'package:moneyyyy/theme/app_theme.dart';
import 'package:moneyyyy/theme/entity_badges.dart';

LedgerRowDto _tx({
  String merchant = 'Unknown Shop',
  String? rawMerchant,
  String direction = 'expense',
  int? categoryId,
  String categoryName = 'Uncategorized',
  String? transferPairId,
}) {
  return LedgerRowDto(
    id: 1,
    accountId: 1,
    accountName: 'ComBank Savings',
    direction: direction,
    amountMinor: 100000,
    merchant: merchant,
    rawMerchant: rawMerchant,
    categoryId: categoryId,
    categoryName: categoryName,
    labels: const [],
    occurredAtMs: 1743465600000,
    source: 'sms',
    transferPairId: transferPairId,
    isExcluded: false,
  );
}

void main() {
  const categories = <CategoryDto>[
    CategoryDto(
      id: 1,
      name: 'Groceries',
      iconKey: 'shopping_basket',
      colorHex: '#2E7D32',
      isIncome: false,
      isSystem: true,
    ),
    CategoryDto(
      id: 2,
      name: 'Dining',
      iconKey: 'restaurant',
      colorHex: '#EF6C00',
      isIncome: false,
      isSystem: true,
    ),
    CategoryDto(
      id: 3,
      name: 'Transport',
      iconKey: 'directions_car',
      colorHex: '#1565C0',
      isIncome: false,
      isSystem: true,
    ),
    CategoryDto(
      id: 4,
      name: 'Fuel',
      iconKey: 'local_gas_station',
      colorHex: '#D84315',
      isIncome: false,
      isSystem: true,
    ),
    CategoryDto(
      id: 5,
      name: 'Bills & Utilities',
      iconKey: 'receipt_long',
      colorHex: '#6A1B9A',
      isIncome: false,
      isSystem: true,
    ),
    CategoryDto(
      id: 6,
      name: 'Telecom',
      iconKey: 'cell_tower',
      colorHex: '#00838F',
      isIncome: false,
      isSystem: true,
    ),
    CategoryDto(
      id: 7,
      name: 'Subscriptions',
      iconKey: 'autorenew',
      colorHex: '#5E35B1',
      isIncome: false,
      isSystem: true,
    ),
    CategoryDto(
      id: 8,
      name: 'Health',
      iconKey: 'medical_services',
      colorHex: '#C62828',
      isIncome: false,
      isSystem: true,
    ),
    CategoryDto(
      id: 9,
      name: 'Shopping',
      iconKey: 'shopping_bag',
      colorHex: '#AD1457',
      isIncome: false,
      isSystem: true,
    ),
    CategoryDto(
      id: 10,
      name: 'ATM & Cash',
      iconKey: 'local_atm',
      colorHex: '#4E342E',
      isIncome: false,
      isSystem: true,
    ),
    CategoryDto(
      id: 11,
      name: 'Salary',
      iconKey: 'payments',
      colorHex: '#1B5E20',
      isIncome: true,
      isSystem: true,
    ),
    CategoryDto(
      id: 12,
      name: 'Income',
      iconKey: 'trending_up',
      colorHex: '#00695C',
      isIncome: true,
      isSystem: true,
    ),
    CategoryDto(
      id: 13,
      name: 'Transfer',
      iconKey: 'swap_horiz',
      colorHex: '#455A64',
      isIncome: false,
      isSystem: true,
    ),
    CategoryDto(
      id: 14,
      name: 'Uncategorized',
      iconKey: 'help_outline',
      colorHex: '#757575',
      isIncome: false,
      isSystem: true,
    ),
  ];

  group('resolveTransactionBadge', () {
    test('recognizes Sri Lankan and global merchants accurately', () {
      expect(
        resolveTransactionBadge(_tx(merchant: 'Keells Super'), categories).icon,
        Icons.shopping_cart_rounded,
      );
      expect(
        resolveTransactionBadge(_tx(merchant: 'PickMe Food'), categories).icon,
        Icons.restaurant_rounded,
      );
      expect(
        resolveTransactionBadge(_tx(merchant: 'PickMe'), categories).icon,
        Icons.directions_car_rounded,
      );
      expect(
        resolveTransactionBadge(
          _tx(merchant: 'Dialog Axiata'),
          categories,
        ).icon,
        Icons.wifi_rounded,
      );
      expect(
        resolveTransactionBadge(_tx(merchant: 'CEB Bill'), categories).icon,
        Icons.bolt_rounded,
      );
      expect(
        resolveTransactionBadge(_tx(merchant: 'Netflix'), categories).icon,
        Icons.play_circle_rounded,
      );
      expect(
        resolveTransactionBadge(_tx(merchant: 'Spotify'), categories).icon,
        Icons.music_note_rounded,
      );
    });

    test('resolves real bundled logo assets for Sri Lankan & global merchants and banks', () {
      const merchantAssets = <(String, String)>[
        ('Keells Super', 'assets/logos/keells.png'),
        ('Cargills Food City', 'assets/logos/cargills.png'),
        ('Arpico Supercentre', 'assets/logos/arpico.png'),
        ('PickMe', 'assets/logos/pickme.png'),
        ('PickMe Food', 'assets/logos/pickme.png'),
        ('Barista Coffee', 'assets/logos/barista.png'),
        ('Dialog Axiata', 'assets/logos/dialog.png'),
        ('SLT Fiber', 'assets/logos/slt.png'),
        ('CEB Electricity Bill', 'assets/logos/ceb.png'),
        ('NWSDB Water Board', 'assets/logos/nwsdb.png'),
        ('Ceypetco Filling Station', 'assets/logos/ceypetco.png'),
        ('Asiri Pharmacy', 'assets/logos/asiri.png'),
        ('Pizza Hut Colombo', 'assets/logos/pizza_hut.png'),
        ('KFC Rajagiriya', 'assets/logos/kfc.png'),
        ('Netflix', 'assets/logos/netflix.png'),
        ('Spotify', 'assets/logos/spotify.png'),
        ('Uber', 'assets/logos/uber.png'),
        ('Uber Eats', 'assets/logos/uber_eats.png'),
        ('iCloud+', 'assets/logos/apple.png'),
      ];
      for (final (merchant, expectedAsset) in merchantAssets) {
        final visual = resolveTransactionBadge(
          _tx(merchant: merchant),
          categories,
        );
        expect(visual.assetPath, expectedAsset, reason: merchant);
        expect(
          File(expectedAsset).existsSync(),
          isTrue,
          reason: 'Missing file $expectedAsset',
        );
      }

      const bankAssets = <(String, String)>[
        ('COMBANK', 'assets/logos/combank.png'),
        ('SAMPATH', 'assets/logos/sampath.png'),
        ('HNB', 'assets/logos/hnb.png'),
        ('BOC', 'assets/logos/boc.png'),
        ('NTB', 'assets/logos/ntb.png'),
        ('NDB', 'assets/logos/ndb.png'),
        ('NSB', 'assets/logos/nsb.png'),
      ];
      for (final (bankKey, expectedAsset) in bankAssets) {
        final visual = resolveAccountBadge(
          AccountDto(
            id: 1,
            bankKey: bankKey,
            name: bankKey,
            accountType: 'savings',
            balanceMinor: 0,
            isArchived: false,
          ),
        );
        expect(visual.assetPath, expectedAsset, reason: bankKey);
        expect(File(expectedAsset).existsSync(), isTrue);
      }

      // Word-boundary check: Spark/Washed must not falsely match SPAR or Fuel shed.
      expect(
        resolveTransactionBadge(_tx(merchant: 'Spark Electronics'), categories)
            .assetPath,
        isNull,
      );
      expect(
        resolveTransactionBadge(_tx(merchant: 'Washed Laundry'), categories)
            .icon,
        Icons.receipt_long_rounded,
      );
    });

    test('prioritizes transfer badge over merchant keywords', () {
      final badge = resolveTransactionBadge(
        _tx(
          merchant: 'Transfer to PickMe Savings',
          direction: 'transfer',
          transferPairId: 'pair-1',
        ),
        categories,
      );
      expect(badge.icon, Icons.swap_horiz_rounded);
    });

    test('maps all 14 Rust-seeded category icon keys to rounded icons', () {
      final resolvedIcons = <IconData?>{};
      for (final cat in categories) {
        final visual = resolveCategoryBadge(cat);
        expect(visual.icon, isNotNull, reason: 'Missing icon for ${cat.name}');
        resolvedIcons.add(visual.icon);
      }
      expect(resolvedIcons.length, 14);
    });

    test('falls back safely on empty merchant, null category, and invalid hex', () {
      const badCategory = CategoryDto(
        id: 99,
        name: 'Mystery',
        iconKey: 'not_a_real_key',
        colorHex: 'invalid-hex',
        isIncome: false,
        isSystem: false,
      );
      final expenseVisual = resolveTransactionBadge(
        _tx(merchant: '', categoryId: null, categoryName: ''),
        const [badCategory],
      );
      expect(expenseVisual.icon, Icons.receipt_long_rounded);

      final incomeVisual = resolveTransactionBadge(
        _tx(merchant: '', direction: 'income', categoryName: ''),
        const [badCategory],
      );
      expect(incomeVisual.icon, Icons.payments_rounded);

      final badCatVisual = resolveCategoryBadge(badCategory);
      expect(badCatVisual.icon, isNotNull);
    });
  });

  group('resolveAccountBadge', () {
    test('maps known Sri Lankan banks to monograms and cash to wallet icon', () {
      const cases = <(String, String)>[
        ('COMBANK', 'CB'),
        ('SAMPATH', 'SB'),
        ('HNB', 'HN'),
        ('BOC', 'BO'),
        ('NTB', 'NT'),
        ('NDB', 'ND'),
        ('NSB', 'NS'),
      ];
      for (final entry in cases) {
        final visual = resolveAccountBadge(
          AccountDto(
            id: 1,
            bankKey: entry.$1,
            name: entry.$1,
            accountType: 'savings',
            balanceMinor: 0,
            isArchived: false,
          ),
        );
        expect(visual.monogram, entry.$2, reason: 'Bank ${entry.$1}');
      }

      final cash = resolveAccountBadge(
        const AccountDto(
          id: 2,
          bankKey: 'CASH',
          name: 'Wallet',
          accountType: 'cash',
          balanceMinor: 0,
          isArchived: false,
        ),
      );
      expect(cash.icon, Icons.wallet_rounded);

      final custom = resolveAccountBadge(
        const AccountDto(
          id: 3,
          bankKey: 'COMBANK',
          name: 'My ComBank',
          accountType: 'savings',
          balanceMinor: 0,
          colorHex: '#DF5B74',
          isArchived: false,
        ),
      );
      expect(custom.color, const Color(0xFFDF5B74));
    });
  });

  group('EntityBadge dark/OLED contrast', () {
    testWidgets('lifts dark foreground color on OLED surfaces for legibility', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.dark,
            oled: true,
            accent: AccentSeed.cobalt,
          ),
          home: const Scaffold(
            body: EntityBadge(
              visual: BadgeVisual(
                icon: Icons.payments_rounded,
                color: Color(0xFF1B5E20),
              ),
            ),
          ),
        ),
      );

      final icon = tester.widget<Icon>(find.byIcon(Icons.payments_rounded));
      expect(icon.color, isNotNull);
      expect(icon.color!.computeLuminance(), greaterThanOrEqualTo(0.30));
    });

    testWidgets('keeps neutral gray badge neutral on OLED dark surface', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.dark,
            oled: true,
            accent: AccentSeed.cobalt,
          ),
          home: const Scaffold(
            body: EntityBadge(
              visual: BadgeVisual(
                icon: Icons.help_outline_rounded,
                color: Color(0xFF757575),
              ),
            ),
          ),
        ),
      );

      final icon = tester.widget<Icon>(find.byIcon(Icons.help_outline_rounded));
      expect(icon.color, isNotNull);
      expect(icon.color!.computeLuminance(), greaterThanOrEqualTo(0.35));
      expect(HSLColor.fromColor(icon.color!).saturation, lessThan(0.10));
    });

    testWidgets('renders bundled logo Image when assetPath is set', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.dark,
            oled: true,
            accent: AccentSeed.cobalt,
          ),
          home: const Scaffold(
            body: EntityBadge(
              visual: BadgeVisual(
                icon: Icons.shopping_cart_rounded,
                assetPath: 'assets/logos/keells.png',
                color: Color(0xFF2E7D32),
              ),
            ),
          ),
        ),
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(
        image.image,
        const AssetImage('assets/logos/keells.png'),
      );
    });
  });
}
