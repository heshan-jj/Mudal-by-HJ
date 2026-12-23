import 'package:flutter/services.dart';

/// Typed Dart wrapper around the Android Kotlin OS bridge channel.
class AndroidBridge {
  AndroidBridge({MethodChannel? channel})
    : _channel = channel ?? defaultChannel;

  static const MethodChannel defaultChannel = MethodChannel(
    'com.heshanj.moneyyyy/platform',
  );

  final MethodChannel _channel;

  Future<Uint8List> getOrCreateDbKey() async {
    final result = await _channel.invokeMethod<Uint8List>('getOrCreateDbKey');
    if (result == null || result.length != 32) {
      throw PlatformException(
        code: 'INVALID_KEY',
        message: 'Expected 32-byte DB key, got ${result?.length ?? 0} bytes',
      );
    }
    return result;
  }

  Future<String> getDbPath() async {
    final path = await _channel.invokeMethod<String>('getDbPath');
    if (path == null || path.isEmpty) {
      throw PlatformException(
        code: 'INVALID_PATH',
        message: 'Android bridge returned an empty DB path',
      );
    }
    return path;
  }

  Future<bool> hasSmsPermissions() async {
    return await _channel.invokeMethod<bool>('hasSmsPermissions') ?? false;
  }

  Future<bool> requestSmsPermissions() async {
    return await _channel.invokeMethod<bool>('requestSmsPermissions') ?? false;
  }

  Future<List<Map<String, dynamic>>> readInboxSms({int sinceMs = 0}) async {
    final rows = await _channel.invokeListMethod<dynamic>(
      'readInboxSms',
      <String, dynamic>{'sinceMs': sinceMs},
    );
    return _normalizeSmsList(rows);
  }

  Future<List<Map<String, dynamic>>> peekQueuedSms() async {
    final rows = await _channel.invokeListMethod<dynamic>('peekQueuedSms');
    return _normalizeSmsList(rows);
  }

  Future<void> ackQueuedSms(int count) async {
    await _channel.invokeMethod<void>('ackQueuedSms', <String, dynamic>{
      'count': count,
    });
  }

  Future<bool> saveCsvWithPicker(String filename, String content) async {
    return await _channel.invokeMethod<bool>(
          'saveCsvWithPicker',
          <String, dynamic>{'filename': filename, 'content': content},
        ) ??
        false;
  }

  Future<bool> shareCsv(String filename, String content) async {
    return await _channel.invokeMethod<bool>('shareCsv', <String, dynamic>{
          'filename': filename,
          'content': content,
        }) ??
        false;
  }

  Future<void> updateWidgetSnapshot({
    required int todaySpentMinor,
    required String todayDateSlst,
    required List<Map<String, dynamic>> goals,
  }) async {
    await _channel.invokeMethod<void>(
      'updateWidgetSnapshot',
      <String, dynamic>{
        'todaySpentMinor': todaySpentMinor,
        'todayDateSlst': todayDateSlst,
        'goals': goals,
      },
    );
  }

  static List<Map<String, dynamic>> _normalizeSmsList(List<dynamic>? rows) {
    if (rows == null || rows.isEmpty) {
      return const <Map<String, dynamic>>[];
    }
    return rows
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList(growable: false);
  }
}
