import 'package:flutter_test/flutter_test.dart';
import 'package:moneyyyy/src/rust/api.dart';

void main() {
  test('FRB generates typed ping binding', () {
    final Future<String> Function() fn = ping;
    expect(fn, isA<Future<String> Function()>());
  });
}
