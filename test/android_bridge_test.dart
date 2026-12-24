import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyyyy/platform/android_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = AndroidBridge.defaultChannel;
  final calls = <MethodCall>[];
  late AndroidBridge bridge;

  setUp(() {
    calls.clear();
    bridge = AndroidBridge();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'dispatches all bridge methods with expected arguments and types',
    () async {
      final expectedKey = Uint8List.fromList(List<int>.generate(32, (i) => i));

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'getOrCreateDbKey':
                return expectedKey;
              case 'getDbPath':
                return '/data/user/0/com.heshanj.moneyyyy/files/moneyyyy.db';
              case 'hasSmsPermissions':
                return true;
              case 'requestSmsPermissions':
                return false;
              case 'readInboxSms':
                return <Map<String, dynamic>>[
                  {
                    'sender': 'COMBANK',
                    'body': 'Rs. 1,000.00 debited',
                    'receivedAtMs': 1743465600000,
                  },
                ];
              case 'peekQueuedSms':
                return <Map<String, dynamic>>[
                  {
                    'sender': 'HNB',
                    'body': 'ATM withdrawal of Rs. 5,000',
                    'receivedAtMs': 1743469200000,
                  },
                ];
              case 'ackQueuedSms':
                return true;
              case 'saveCsvWithPicker':
                return true;
              case 'shareCsv':
                return true;
              default:
                return null;
            }
          });

      expect(await bridge.getOrCreateDbKey(), expectedKey);
      expect(
        await bridge.getDbPath(),
        '/data/user/0/com.heshanj.moneyyyy/files/moneyyyy.db',
      );
      expect(await bridge.hasSmsPermissions(), isTrue);
      expect(await bridge.requestSmsPermissions(), isFalse);

      final inboxDefault = await bridge.readInboxSms();
      expect(inboxDefault.single['sender'], 'COMBANK');

      final inboxSince = await bridge.readInboxSms(sinceMs: 123456);
      expect(inboxSince.single['receivedAtMs'], 1743465600000);

      final peeked = await bridge.peekQueuedSms();
      expect(peeked.single['sender'], 'HNB');
      await bridge.ackQueuedSms(peeked.length);

      expect(
        await bridge.saveCsvWithPicker('export.csv', 'a,b\r\n1,2'),
        isTrue,
      );
      expect(await bridge.shareCsv('export.csv', 'a,b\r\n1,2'), isTrue);

      expect(calls.map((c) => c.method).toList(), [
        'getOrCreateDbKey',
        'getDbPath',
        'hasSmsPermissions',
        'requestSmsPermissions',
        'readInboxSms',
        'readInboxSms',
        'peekQueuedSms',
        'ackQueuedSms',
        'saveCsvWithPicker',
        'shareCsv',
      ]);
      expect(calls[4].arguments, {'sinceMs': 0});
      expect(calls[5].arguments, {'sinceMs': 123456});
      expect(calls[7].arguments, {'count': 1});
      expect(calls[8].arguments, {
        'filename': 'export.csv',
        'content': 'a,b\r\n1,2',
      });
      expect(calls[9].arguments, {
        'filename': 'export.csv',
        'content': 'a,b\r\n1,2',
      });
    },
  );

  test('rejects invalid DB key length and empty DB path', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getOrCreateDbKey') {
            return Uint8List(16);
          }
          if (call.method == 'getDbPath') {
            return '';
          }
          return null;
        });

    await expectLater(
      bridge.getOrCreateDbKey(),
      throwsA(isA<PlatformException>()),
    );
    await expectLater(bridge.getDbPath(), throwsA(isA<PlatformException>()));
  });

  test('returns empty list when SMS channels return null', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);

    expect(await bridge.readInboxSms(), isEmpty);
    expect(await bridge.peekQueuedSms(), isEmpty);
    expect(await bridge.hasSmsPermissions(), isFalse);
    expect(await bridge.saveCsvWithPicker('a.csv', 'x'), isFalse);
    expect(await bridge.shareCsv('a.csv', 'x'), isFalse);
  });

  test('dispatches notification, drain, and tab routing methods', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'drainQueuedSms':
              return <String, dynamic>{
                'parsed': 1,
                'queuedUnparsed': 0,
                'ignored': 0,
                'duplicates': 0,
              };
            case 'hasNotificationPermission':
              return true;
            case 'requestNotificationPermission':
              return false;
            case 'openNotificationSettings':
              return null;
            case 'consumePendingTab':
              return 'activity';
            default:
              return null;
          }
        });

    expect(await bridge.drainQueuedSms(), {
      'parsed': 1,
      'queuedUnparsed': 0,
      'ignored': 0,
      'duplicates': 0,
    });
    expect(await bridge.hasNotificationPermission(), isTrue);
    expect(await bridge.requestNotificationPermission(), isFalse);
    await bridge.openNotificationSettings();
    expect(await bridge.consumePendingTab(), 'activity');

    expect(calls.map((c) => c.method).toList(), [
      'drainQueuedSms',
      'hasNotificationPermission',
      'requestNotificationPermission',
      'openNotificationSettings',
      'consumePendingTab',
    ]);
  });

  test('drainQueuedSms returns null when skipped and event handlers fire', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);

    expect(await bridge.drainQueuedSms(), isNull);
    expect(await bridge.hasNotificationPermission(), isFalse);
    expect(await bridge.requestNotificationPermission(), isFalse);
    expect(await bridge.consumePendingTab(), isNull);

    var ingestedCount = 0;
    String? requestedTab;
    bridge.setEventHandlers(
      onTransactionsIngested: () => ingestedCount++,
      onOpenTabRequested: (tab) => requestedTab = tab,
    );

    const codec = StandardMethodCodec();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(const MethodCall('onTransactionsIngested')),
          (_) {},
        );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(
            const MethodCall('onOpenTabRequested', 'activity'),
          ),
          (_) {},
        );

    expect(ingestedCount, 1);
    expect(requestedTab, 'activity');
  });
}
