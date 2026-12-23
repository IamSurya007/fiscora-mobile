import 'dart:io';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/providers/repository_providers.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/constants/app_theme.dart';
import 'package:fiscora/core/widgets/app_bottom_nav.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/features/accounts/presentation/screens/account_detail_screen.dart';
import 'package:fiscora/features/accounts/services/account_providers.dart';
import 'package:fiscora/features/business_card/business_card.dart';
import 'package:fiscora/features/business_card/business_card_screen.dart';
import 'package:fiscora/features/insights/month_review_screen.dart';
import 'package:fiscora/features/categories/services/category_providers.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:fiscora/features/expenses/screens/add_expense_sheet.dart';
import 'package:fiscora/features/expenses/screens/expenses_screen.dart';
import 'package:fiscora/features/expenses/screens/review_inbox_screen.dart';
import 'package:fiscora/features/expenses/services/expense_providers.dart';
import 'package:fiscora/features/home/presentation/screens/home_screen.dart';
import 'package:fiscora/features/investments/models/investment_model.dart';
import 'package:fiscora/features/investments/screens/add_investment_sheet.dart';
import 'package:fiscora/features/investments/screens/investments_screen.dart';
import 'package:fiscora/features/investments/services/investment_providers.dart';
import 'package:fiscora/features/loans/models/loan_model.dart';
import 'package:fiscora/features/loans/screens/add_loan_sheet.dart';
import 'package:fiscora/features/loans/screens/loans_screen.dart';
import 'package:fiscora/features/loans/services/loan_providers.dart';
import 'package:fiscora/features/networth/services/networth_providers.dart';
import 'package:fiscora/features/profile/screens/profile_screen.dart';

import 'core/sync/sync_test_fakes.dart';
import 'test_isar.dart';

/// Renders the main screens on small phones and with larger system text, with
/// long names and big amounts. Any overflow fails the test.
///
/// Set SCREENSHOT_DIR to also write a PNG of each.
class FakeUser implements User {
  @override
  String get uid => 'u1';
  @override
  String? get displayName => 'Venkatasubramanian Krishnamurthy';
  @override
  String? get email => 'venkatasubramanian.krishnamurthy@example.com';
  @override
  String? get photoURL => null;
  @override
  String? get phoneNumber => null;
  @override
  UserMetadata get metadata => UserMetadata(DateTime(2025).millisecondsSinceEpoch, DateTime(2026).millisecondsSinceEpoch);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final now = DateTime.now();
DateTime ago(int days) => DateTime(now.year, now.month, now.day, 9, 30).subtract(Duration(days: days));

Expense tx(String id, double amount, String merchant, String category,
        {String sub = '', int days = 0, String account = 'hdfc', String to = '', bool counted = true, String scope = 'personal', bool review = false}) =>
    Expense(
      id: id, amount: amount, category: category, categoryId: category, subcategoryId: sub, merchant: merchant,
      note: 'Imported from SMS · Ref 612345678901', date: ago(days), createdAt: ago(days), source: 'sms',
      accountId: account, transferAccountId: to, isCountedAsSpend: counted, scope: scope, needsReview: review,
    );

final expenses = [
  tx('1', 1249.50, 'Bharat Sanchar Nigam Limited Broadband', 'bills', review: true),
  tx('2', -1285000.75, 'Acme Technologies Private Limited', 'income', review: true),
  tx('3', 25000, 'Self', 'transfers', to: 'card'),
  tx('4', 78450, 'Office rent', 'housing', scope: 'business'),
  tx('5', 480, 'Ravi', 'food', counted: false),
  tx('6', 1562340.25, 'Tata Motors', 'transport'),
];

Account account(String id, String name, AccountType type, double balance, {double limit = 0, DateTime? asOf}) => Account(
    id: id, name: name, type: type, institution: name, currentBalance: balance, creditLimit: limit, balanceAsOf: asOf,
    colorValue: type.defaultColor.toARGB32(), createdAt: ago(60));

final accounts = [
  account('hdfc', 'HDFC Bank Salary Account (xx1234)', AccountType.bank_account, 12345678.90, asOf: ago(0)),
  account('card', 'ICICI Bank (xx9003)', AccountType.credit_card, 234567.80, limit: 1000000),
  account('sms_acc_sbi_777', 'SBI (xx777)', AccountType.bank_account, 0),
];

final loans = [
  Loan(id: 'l1', type: 'taken', name: 'Venkatasubramanian Krishnamurthy', principal: 4500000, total: 8250000.50,
      interestRate: 9.25, repaymentDate: ago(-12), createdAt: ago(90), isEmi: true, emiAmount: 41234.55, tenureMonths: 240,
      emiStartDate: ago(90), emiDayOfMonth: 5, notes: 'Home loan'),
  Loan(id: 'l2', type: 'given', name: 'Ravi', principal: 5000, total: 5000, repaymentDate: ago(5), createdAt: ago(30)),
];
final investments = [
  for (final t in ['sip', 'fd', 'rd'])
    Investment(id: t, type: t, name: 'Parag Parikh Flexi Cap Fund Direct Growth Plan', monthlyAmount: 25000, principal: 1500000,
        maturityAmount: 12345678, currentValue: 1987654.32, durationMonths: 120, startDate: ago(400), maturityDate: ago(-3000),
        institution: 'State Bank of India'),
];

const card = BusinessCard(
  name: 'Venkatasubramanian Krishnamurthy', title: 'Proprietor and head of catering', businessName: 'Krishnamurthy & Sons Traditional Caterers',
  tagline: 'Home-style catering for weddings, offices and small events', phone: '9876543210',
  email: 'venkatasubramanian.krishnamurthy@example.com', website: 'https://www.example.com/', address: '14/2, 3rd Cross, Hubli, Karnataka 580020',
  gstin: '29ABCDE1234F1Z5', isPublic: true, url: 'https://app.example.com/c/AbCdEfGhIjKlMnOp',
);

final review = <String, dynamic>{
  'spent': 1563589.75, 'income': 1285000.75, 'net': -278589, 'savingsRate': -22, 'spentChangePct': 18, 'incomeChangePct': null,
  'comparedWith': 'sameDays', 'daysElapsed': 23, 'dailyAverage': 67982.16, 'noSpendDays': 9,
  'biggestUp': {'name': 'Bills & Utilities', 'spent': 23390.5, 'change': 16429.5}, 'biggestDown': null,
  'topCategories': [{'name': 'Transport', 'spent': 1562340.25}],
  'biggest': [{'merchant': 'Tata Motors Passenger Vehicles Limited', 'date': '2026-12-12', 'category': 'Transport', 'amount': 1562340.25}],
};

final screens = <String, Widget>{
  'home': HomeScreen(user: FakeUser(), onSeeAll: () {}, onProfileTap: () {}),
  'budget': const ExpensesScreen(initialTab: 0),
  'transactions': const ExpensesScreen(initialTab: 1),
  'loans': const LoansScreen(),
  'investments': const InvestmentsScreen(),
  'profile': ProfileScreen(user: FakeUser()),
  'review_inbox': const ReviewInboxScreen(),
  'account_detail': AccountDetailScreen(account: accounts.first),
  'card_detail': AccountDetailScreen(account: accounts[1]),
  'add_expense': const Align(alignment: Alignment.bottomCenter, child: AddExpenseSheet()),
  'business_card': const BusinessCardScreen(),
  'edit_card': EditBusinessCardScreen(card: card),
  'month_review': const MonthReviewScreen(),
  'add_loan': const Align(alignment: Alignment.bottomCenter, child: AddLoanSheet()),
  'add_investment': const Align(alignment: Alignment.bottomCenter, child: AddInvestmentSheet()),
};

Future<void> loadFonts() async {
  Future<ByteData> read(File f) async => ByteData.sublistView(await f.readAsBytes());
  final inter = FontLoader('Inter');
  for (final f in Directory('assets/fonts').listSync().whereType<File>().where((f) => f.path.endsWith('.ttf'))) {
    inter.addFont(read(f));
  }
  await inter.load();
  // The SDK that runs the tests ships the Material fonts.
  var dir = File(Platform.resolvedExecutable).parent;
  while (!Directory('${dir.path}/material_fonts').existsSync() && dir.parent.path != dir.path) {
    dir = dir.parent;
  }
  for (final (family, name) in [('MaterialIcons', 'materialicons-regular.otf'), ('Roboto', 'roboto-regular.ttf')]) {
    final file = File('${dir.path}/material_fonts/$name');
    if (file.existsSync()) await (FontLoader(family)..addFont(read(file))).load();
  }
}

void main() {
  late Directory dir;
  final shots = Platform.environment['SCREENSHOT_DIR'];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    dir = await openTestIsar();
    SyncEngine.instanceForTesting = SyncEngine.forTesting(FakeSyncApiClient());
    for (final (channel, reply) in <(String, Object?)>[
      ('flutter.baseflow.com/permissions/methods', 1),
      ('com.surya.fiscora/sms_channel', false),
      ('dev.fluttercommunity.plus/package_info',
          {'appName': 'Fiscora', 'packageName': 'x', 'version': '1.3.0', 'buildNumber': '9'}),
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(channel), (_) async => reply);
    }
  });
  tearDownAll(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  final overrides = [
    syncApiClientProvider.overrideWithValue(FakeSyncApiClient()),
    expensesStreamProvider.overrideWith((ref) => Stream.value(expenses)),
    accountsStreamProvider.overrideWith((ref) => Stream.value(accounts)),
    loansStreamProvider.overrideWith((ref) => Stream.value(loans)),
    investmentsStreamProvider.overrideWith((ref) => Stream.value(investments)),
    userCategoriesStreamProvider.overrideWith((ref) => Stream.value(const [])),
    businessCardProvider.overrideWith((ref) async => card),
    monthReviewProvider.overrideWith((ref, month) async => review),
    netWorthRemoteProvider.overrideWith((ref) async => null),
    budgetProvider.overrideWith((ref) async => {
          'transport': {'limit': 1200000.0},
          'food': {'limit': 15000.0},
          'bills': {'limit': 0.0},
        }),
  ];

  for (final MapEntry(key: name, value: screen) in screens.entries) {
    for (final (size, scale) in [(const Size(320, 640), 1.0), (const Size(360, 780), 1.0), (const Size(360, 780), 1.4)]) {
      final label = '$name ${size.width.toInt()}px text x$scale';
      testWidgets(label, (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        addTearDown(tester.view.reset);

        final problems = <String>{};
        final previous = FlutterError.onError;
        FlutterError.onError = (d) => problems.add(d.exceptionAsString().split('\n').first +
            (d.informationCollector == null
                ? ''
                : ' @ ${d.informationCollector!().map((n) => n.toString()).firstWhere((s) => s.contains('file:'), orElse: () => '').split('lib/').last.trim()}'));

        final key = GlobalKey();
        await tester.pumpWidget(ProviderScope(
          overrides: overrides,
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(
              theme: buildAppTheme(),
              debugShowCheckedModeBanner: false,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                extendBody: true,
                body: screen,
                bottomNavigationBar: name.contains('_') ? null : AppBottomNav(currentIndex: 1, onTap: (_) {}),
              ),
            ),
          ),
        ));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }

        if (shots != null) {
          await tester.runAsync(() async {
            final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            await File('$shots/${label.replaceAll(' ', '_')}.png').writeAsBytes(png!.buffer.asUint8List());
          });
        }

        // Scroll through the page so everything below the fold is laid out too.
        final scrollable = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
        if (scrollable.evaluate().isNotEmpty) {
          for (var i = 0; i < 6; i++) {
            await tester.drag(scrollable.first, const Offset(0, -400), warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 100));
          }
          if (shots != null) {
            await tester.runAsync(() async {
              final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
              final png = await image.toByteData(format: ui.ImageByteFormat.png);
              await File('$shots/${label.replaceAll(' ', '_')}_end.png').writeAsBytes(png!.buffer.asUint8List());
            });
          }
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 6));
        FlutterError.onError = previous;
        expect(problems, isEmpty);
      });
    }
  }
}
