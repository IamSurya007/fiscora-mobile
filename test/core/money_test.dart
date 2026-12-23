import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/utils/money.dart';

void main() {
  test('paise show only when there are any, with Indian grouping', () {
    const f = MoneyFormat();
    expect(f.format(123456), '1,23,456');
    expect(f.format(123456.7), '1,23,456.70');
    expect(f.format(0), '0');
    expect(f.format(-0.001), '0');
    expect(f.format(0.1 + 0.2), '0.30');
    expect(f.format(12345678.9), '1,23,45,678.90');
  });
  test('negative amounts put the sign before the symbol', () {
    expect(formatInr(-1250), '-₹1,250');
    expect(formatInr(99.5), '₹99.50');
  });
}
