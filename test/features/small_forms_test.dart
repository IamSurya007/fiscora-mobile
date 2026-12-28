import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/repositories/i_category_repository.dart';
import 'package:fiscora/core/services/sms_parser_service.dart';
import 'package:fiscora/features/budget/widgets/budget_limit_sheets.dart';
import 'package:fiscora/features/categories/models/category.dart';
import 'package:fiscora/features/categories/services/category_providers.dart';
import 'package:fiscora/features/categories/services/category_resolver.dart';
import 'package:fiscora/features/categories/widgets/category_picker_sheet.dart';
import 'package:fiscora/features/categories/widgets/edit_category_sheet.dart';
import 'package:fiscora/features/customers/customers_screen.dart';
import 'package:fiscora/features/expenses/screens/sms_scan_sheet.dart';
import 'package:fiscora/features/loans/screens/add_loan_sheet.dart';

import '../core/sync/sync_test_fakes.dart';
import '../support/app_harness.dart';
import '../support/fakes.dart';
import '../support/form_steps.dart';

class _Categories extends Fake implements ICategoryRepository {
  final saved = <Category>[];
  bool fail = false;
  @override
  Future<void> saveCategory(Category category) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (fail) throw StateError('disk full');
    saved.add(category);
  }
}

/// Answers with [answer] instead of the network.
class _Api extends FakeSyncApiClient {
  final sent = <Map<String, dynamic>>[];
  Object Function(RequestOptions) answer = (_) => {'id': '1'};
  @override
  late final Dio dio = Dio(BaseOptions(baseUrl: 'http://test.invalid'))
    ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.method == 'POST') sent.add(Map<String, dynamic>.from(o.data as Map));
      final a = answer(o);
      a is DioException ? h.reject(a) : h.resolve(Response(requestOptions: o, statusCode: 200, data: a));
    }));
}

ParsedSms _message(int i) => ParsedSms(
      amount: 100.0 + i,
      merchant: 'Shop $i',
      account: 'HDFC Bank (xx1234)',
      bankName: 'HDFC Bank',
      isDebit: true,
      date: ago(1).subtract(Duration(minutes: i)),
      body: 'message $i',
    );

void main() {
  setUpForms();
  final food = CategoryResolver.systemById['food']!;

  testWidgets('MOB-09 (B7): 1500.50 stays as it is, and bad text is refused', (t) async {
    final m = await openSheet(t, BudgetLimitSheet(category: food, limit: 1500.50));
    expect(find.text('1,500.50'), findsOneWidget);
    for (final bad in ['abc', '', '.']) {
      await t.enterText(find.byType(TextField), bad);
      await tapText(t, 'Save');
      expect(m.expenses.writes, 0, reason: '"$bad"');
      expect(find.textContaining('Enter a'), findsWidgets);
    }
    await closeApp(t);

    final again = await openSheet(t, BudgetLimitSheet(category: food, limit: 1500.50));
    await tapText(t, 'Save');
    expect(again.expenses.budget['food']!['limit'], 1500.50);
    await closeApp(t);
  });

  testWidgets('FORM-09: a budget limit that fails to save can be tried again', (t) async {
    final m = await openSheet(t, BudgetLimitSheet(category: food, limit: 1500.50));
    m.expenses.fail = true;
    await t.enterText(find.byType(TextField), '2000');
    await tapText(t, 'Save');
    expect(find.text('2,000'), findsOneWidget);
    m.expenses.fail = false;
    await tapText(t, 'Try again');
    expect(m.expenses.budget['food']!['limit'], 2000);
    expect(find.byType(BudgetLimitSheet), findsNothing);
    await closeApp(t);
  });

  Future<_Categories> openCategory(WidgetTester t, Widget sheet) async {
    final repo = _Categories();
    await pumpApp(t, sheet: (_) => sheet, world: sample, overrides: [
      categoryRepositoryProvider.overrideWithValue(repo),
    ]);
    return repo;
  }

  testWidgets('category: a name in use is refused; a failed save is retried once', (t) async {
    final repo = await openCategory(t, const EditCategorySheet());
    await tapText(t, 'Save');
    expect(find.text('Enter a name'), findsOneWidget);
    await t.enterText(find.byType(TextField), ' ${food.name.toUpperCase()} ');
    await tapText(t, 'Save');
    expect(find.text('You already have a category called ${food.name}'), findsOneWidget);

    await t.enterText(find.byType(TextField), 'Pets');
    repo.fail = true;
    await tapText(t, 'Save');
    expect(find.text('Pets'), findsWidgets);
    repo.fail = false;
    await t.tap(find.text('Try again'));
    await t.tap(find.text('Try again'), warnIfMissed: false);
    await frames(t);
    expect(repo.saved.map((c) => c.name), ['Pets']);
    await closeApp(t);
  });

  testWidgets('FORM-19: the picker offers Create only for a new name', (t) async {
    await openCategory(t, const CategoryPickerSheet());
    for (final (query, offered) in [('Coffee & Snacks', false), ('COFFEE & SNACKS', false), ('coffee beans', true)]) {
      await t.enterText(find.byType(TextField), query);
      await frames(t, 3);
      expect(find.text('Create "$query"'), offered ? findsOneWidget : findsNothing, reason: query);
    }
    await closeApp(t);
  });

  testWidgets('customer: checks the number, says offline, and sends the same id again', (t) async {
    final api = _Api();
    await pumpApp(t, sheet: (_) => const AddCustomerSheet(), world: sample, api: api);
    await tapText(t, 'Save');
    expect(find.text('Enter a name'), findsOneWidget);
    await t.enterText(fieldNamed('Name'), 'Meena Stores');
    await t.enterText(fieldNamed('Mobile'), '98765');
    await tapText(t, 'Save');
    expect(find.text('Enter a 10-digit mobile number'), findsOneWidget);
    expect(api.sent, isEmpty);

    api.answer = (o) => DioException(requestOptions: o, type: DioExceptionType.connectionError);
    await t.enterText(fieldNamed('Mobile'), '+91 98765 43210');
    await tapText(t, 'Save');
    expect(find.textContaining("You're offline"), findsOneWidget);
    expect(find.text('Meena Stores'), findsOneWidget);

    api.answer = (_) => {'id': '1'};
    await tapText(t, 'Try again');
    expect(find.byType(AddCustomerSheet), findsNothing);
    expect(api.sent, hasLength(2));
    expect(api.sent[0]['clientId'], api.sent[1]['clientId']);
    expect(api.sent[1]['phone'], '9876543210');
    await closeApp(t);
  });

  testWidgets('FORM-13, FORM-14: the EMI sums, and switching EMI off loses nothing', (t) async {
    final m = await openSheet(t, const AddLoanSheet());
    await t.enterText(amountField(), '700000');
    await t.enterText(fieldNamed('Person'), 'HDFC');
    if (fieldNamed('Months').evaluate().isEmpty) await tapText(t, 'Repaid in monthly EMIs');
    await t.enterText(fieldNamed('Interest'), '8.5');
    await t.enterText(fieldNamed('Months'), '60');
    await frames(t);
    for (final sum in ['14,361.57', '8,61,694.34', '1,61,694.34']) {
      expect(find.textContaining(sum, findRichText: true), findsWidgets, reason: sum);
    }

    await t.enterText(fieldNamed('EMI'), '4000');
    await tapText(t, 'Save');
    expect(m.loans.writes, 0);
    expect(find.text('This EMI does not cover the interest. The loan would never end.'), findsOneWidget);

    await tapText(t, 'Repaid in monthly EMIs');
    expect(fieldNamed('Months'), findsNothing);
    await tapText(t, 'Repaid in monthly EMIs');
    expect(t.widget<TextField>(fieldNamed('Months')).controller!.text, '60');
    expect(t.widget<TextField>(fieldNamed('EMI')).controller!.text, '4,000');
    await closeApp(t);
  });

  group('MOB-28: scan SMS', () {
    Future<FakeSmsParser> scan(WidgetTester t, FakeSmsParser parser) async {
      await pumpApp(t, sheet: (_) => SmsScanSheet(parser: parser, sync: () async => true), world: sample);
      return parser;
    }

    testWidgets('none, denied, blocked, failed: the right words and a way on', (t) async {
      for (final (parser, title, action) in [
        (FakeSmsParser(), 'Nothing new found', 'Scan again'),
        (FakeSmsParser(allowed: false, blocked: false), 'SMS access is off', 'Allow SMS access'),
        (FakeSmsParser(allowed: false), 'SMS access is off', 'Open settings'),
        (FakeSmsParser(error: StateError('x')), "Couldn't read your messages.", 'Try again'),
      ]) {
        await scan(t, parser);
        expect(find.text(title), findsOneWidget);
        expect(find.text(action), findsOneWidget);
        expect(find.textContaining('StateError'), findsNothing);
        await closeApp(t);
      }
    });

    testWidgets('allowed later: scanning again finds them', (t) async {
      final parser = await scan(t, FakeSmsParser(allowed: false, blocked: false, found: [_message(1)]));
      parser.allowed = true;
      await tapText(t, 'Allow SMS access');
      expect(find.text('Shop 1'), findsOneWidget);
      await closeApp(t);
    });

    testWidgets('200 messages: built as they come into view, all can be reached', (t) async {
      await scan(t, FakeSmsParser(found: [for (var i = 0; i < 200; i++) _message(i)]));
      expect(find.byType(Checkbox).evaluate().length, lessThan(40));
      await t.scrollUntilVisible(find.text('Shop 199'), 800,
          maxScrolls: 100,
          scrollable: find.descendant(of: find.byType(SmsScanSheet), matching: find.byType(Scrollable)).last);
      expect(find.text('Shop 199'), findsOneWidget);
      await closeApp(t);
    });
  });
}
