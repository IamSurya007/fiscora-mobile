import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/constants/app_colors.dart';
import 'package:fiscora/core/utils/dates.dart';
import 'package:fiscora/core/utils/money.dart';
import 'package:fiscora/core/widgets/amount_text.dart';
import 'package:fiscora/core/widgets/transaction_tile.dart';
import 'package:fiscora/features/ai_chat/screens/spendly_ai_chat_screen.dart';
import 'package:fiscora/features/onboarding/onboarding_screen.dart';

import 'support/app_harness.dart';
import 'support/fakes.dart';
import 'support/form_steps.dart';

/// Rules that hold everywhere: amounts, colours, dates, consent, the chat.
void main() {
  setUpForms();

  test('ALL-01: the seed amounts', () {
    expect([
      for (final v in [0, 0.01, 0.5, 999, 1000, 99999, 100000, 1234567.5, 123456789.99, -500, -0.001]) formatInr(v.toDouble()),
    ], [
      '₹0', '₹0.01', '₹0.50', '₹999', '₹1,000', '₹99,999', '₹1,00,000', '₹12,34,567.50', '₹12,34,56,789.99', '-₹500', '₹0', //
    ]);
  });

  testWidgets('ALL-02: signs and colours of a row', (t) async {
    for (final (row, text, color) in [
      (tx('a', 500, 'Shop', 'food'), '₹500', AppColors.primaryNavy),
      (tx('b', -500, 'Work', 'income'), '+₹500', AppColors.incomeGreen),
      (tx('c', 500, 'Self', 'transfers', to: 'card'), '₹500', AppColors.textSecondary),
      (tx('d', 500, 'Shop', 'food', counted: false), '₹500', AppColors.textSecondary),
    ]) {
      await pumpApp(t, page: Scaffold(body: TransactionTile(expense: row)), world: sample);
      final amount = t.widget<AmountText>(find.byType(AmountText));
      expect((amount.text, amount.style?.color ?? AppColors.primaryNavy), (text, color), reason: row.id);
      expect(amount.style?.decoration, anyOf(isNull, TextDecoration.none));
      await closeApp(t);
    }
  });

  test('MOB-20: months and days change at midnight in India', () {
    for (final (now, month, day) in [
      (DateTime.utc(2026, 12, 31, 18, 29), DateTime(2026, 12), -1),
      (DateTime.utc(2026, 12, 31, 18, 40), DateTime(2027, 1), 0),
    ]) {
      clockForTesting = () => now;
      expect(currentMonth(), month);
      expect(daysUntil(fromIst(2027, 1, 1, 9)), -day, reason: '$now');
    }
    expect(inMonth(fromIst(2026, 12, 31, 23, 45), DateTime(2026, 12)), isTrue);
    expect(inMonth(fromIst(2027, 1, 1, 0, 15), DateTime(2027, 1)), isTrue);
    expect(inMonth(fromIst(2027, 1, 1, 0, 15), DateTime(2026, 12)), isFalse);
  });

  testWidgets('MOB-31: both boxes are needed to continue', (t) async {
    await pumpApp(t, page: OnboardingScreen(onDone: () async {}), world: sample);
    bool enabled() => t.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;
    expect(find.byType(Checkbox), findsNWidgets(2));
    expect(enabled(), isFalse);
    await t.tap(find.byType(Checkbox).first);
    await frames(t);
    expect(enabled(), isFalse);
    await t.tap(find.byType(Checkbox).last);
    await frames(t);
    expect(enabled(), isTrue);
    await closeApp(t);
  });

  testWidgets('MOB-29: too short is not sent; a failure keeps the question and can be tried again', (t) async {
    final rag = FakeRag()..error = StateError('Exception: socket');
    await pumpApp(t, page: const SpendlyAiChatScreen(), world: sample, rag: rag);
    await t.enterText(find.byType(TextField), 'hi');
    await frames(t);
    await t.tap(find.byTooltip('Send'), warnIfMissed: false);
    await frames(t);
    expect(rag.asked, isEmpty);

    await t.enterText(find.byType(TextField), 'Where did it go?');
    await frames(t);
    await t.tap(find.byTooltip('Send'));
    await frames(t);
    expect(find.text('Where did it go?'), findsOneWidget);
    expect(find.textContaining(RegExp('Exception|StateError|socket')), findsNothing);
    rag.error = null;
    await tapText(t, 'Try again');
    expect(rag.asked, ['Where did it go?', 'Where did it go?']);
    expect(find.text('Try again'), findsNothing);
    expect(find.byType(Image), findsNothing, reason: 'pictures in an answer are never loaded');
    await closeApp(t);
  });
}
