import 'dart:io';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/constants/app_theme.dart';
import 'package:fiscora/core/providers/repository_providers.dart';
import 'package:fiscora/core/services/amount_privacy.dart';
import 'package:fiscora/core/utils/dates.dart';
import 'package:fiscora/core/widgets/app_sheet.dart';
import 'package:fiscora/core/widgets/system_bars.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/features/accounts/services/account_providers.dart';
import 'package:fiscora/features/ai_chat/providers/rag_chat_provider.dart';
import 'package:fiscora/features/bills/upcoming_bills_screen.dart';
import 'package:fiscora/features/business/business_pnl_screen.dart';
import 'package:fiscora/features/business_card/business_card.dart';
import 'package:fiscora/features/business_card/business_card_screen.dart';
import 'package:fiscora/features/categories/models/category.dart';
import 'package:fiscora/features/categories/services/category_providers.dart';
import 'package:fiscora/features/customers/customers_screen.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:fiscora/features/expenses/services/expense_providers.dart';
import 'package:fiscora/features/insights/month_review_screen.dart';
import 'package:fiscora/features/investments/models/investment_model.dart';
import 'package:fiscora/features/investments/services/investment_providers.dart';
import 'package:fiscora/features/loans/models/loan_model.dart';
import 'package:fiscora/features/loans/services/loan_providers.dart';
import 'package:fiscora/features/networth/services/networth_providers.dart';
import 'package:fiscora/features/tax/tax_screen.dart';

import '../core/sync/sync_test_fakes.dart';
import 'fakes.dart';
import 'memory_repos.dart';

class FakeUser implements User {
  final String? name;
  final String? photo;
  FakeUser({this.name = 'Venkatasubramanian Krishnamurthy', this.photo});

  @override
  String get uid => 'u1';
  @override
  String? get displayName => name;
  @override
  String? get email => 'venkatasubramanian.krishnamurthy@example.com';
  @override
  String? get photoURL => photo;
  @override
  String? get phoneNumber => null;
  @override
  UserMetadata get metadata =>
      UserMetadata(DateTime(2025).millisecondsSinceEpoch, DateTime(2026).millisecondsSinceEpoch);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// The clock of the checks: 28 December 2026, 10:00 in India.
final testNow = fromIst(2026, 12, 28, 10);
DateTime day(int y, int m, int d, [int h = 9, int min = 12]) => fromIst(y, m, d, h, min);
DateTime ago(int days) => day(2026, 12, 28).subtract(Duration(days: days));

Expense tx(
  String id,
  double amount,
  String merchant,
  String category, {
  String sub = '',
  int days = 0,
  DateTime? on,
  String account = 'hdfc',
  String to = '',
  bool counted = true,
  String scope = 'personal',
  bool review = false,
  String source = 'sms',
  String note = '',
  String method = 'upi',
  List<SplitLine> splits = const [],
  int spread = 1,
}) => Expense(
  id: id,
  amount: amount,
  category: category,
  categoryId: category,
  subcategoryId: sub,
  merchant: merchant,
  note: note,
  date: on ?? ago(days),
  createdAt: on ?? ago(days),
  source: source,
  method: method,
  accountId: account,
  transferAccountId: to,
  isCountedAsSpend: counted,
  scope: scope,
  needsReview: review,
  splits: splits,
  spreadMonths: spread,
);

Account account(
  String id,
  String name,
  AccountType type,
  double balance, {
  double limit = 0,
  DateTime? asOf,
  String own = 'personal',
}) => Account(
  id: id,
  name: name,
  type: type,
  institution: name,
  currentBalance: balance,
  creditLimit: limit,
  balanceAsOf: asOf,
  colorValue: type.defaultColor.toARGB32(),
  createdAt: ago(60),
  ownership: own,
);

/// What a person has in the app.
class World {
  final List<Expense> txs;
  final List<Account> accounts;
  final List<Loan> loans;
  final List<Investment> investments;
  final Map<String, Map<String, dynamic>> budget;
  const World({
    this.txs = const [],
    this.accounts = const [],
    this.loans = const [],
    this.investments = const [],
    this.budget = const {},
  });
}

/// Long names and large amounts: what breaks a layout.
final dense = World(
  txs: [
    tx(
      '1',
      1249.50,
      'Bharat Sanchar Nigam Limited Broadband',
      'bills',
      review: true,
      note: 'Imported from SMS · Ref 612345678901',
    ),
    tx('2', -1285000.75, 'Acme Technologies Private Limited', 'income', review: true),
    tx('3', 25000, 'Self', 'transfers', to: 'card'),
    tx('4', 78450, 'Office rent', 'housing', scope: 'business'),
    tx('5', 480, 'Ravi', 'food', counted: false),
    tx('6', 1562340.25, 'Tata Motors', 'transport'),
  ],
  accounts: [
    account('hdfc', 'HDFC Bank Salary Account (xx1234)', AccountType.bank_account, 12345678.90, asOf: ago(0)),
    account('card', 'ICICI Bank (xx9003)', AccountType.credit_card, 234567.80, limit: 1000000),
    account('sms_acc_sbi_777', 'SBI (xx777)', AccountType.bank_account, 0),
  ],
  loans: [
    Loan(
      id: 'l1',
      type: 'taken',
      name: 'Venkatasubramanian Krishnamurthy',
      principal: 4500000,
      total: 8250000.50,
      interestRate: 9.25,
      repaymentDate: ago(-12),
      createdAt: ago(90),
      isEmi: true,
      emiAmount: 41234.55,
      tenureMonths: 240,
      emiStartDate: DateTime(2026, 9, 29),
      emiDayOfMonth: 5,
      notes: 'Home loan',
    ),
    Loan(
      id: 'l2',
      type: 'given',
      name: 'Ravi',
      principal: 5000,
      total: 5000,
      repaymentDate: ago(5),
      createdAt: ago(30),
    ),
  ],
  investments: [
    for (final t in ['sip', 'fd', 'rd'])
      Investment(
        id: t,
        type: t,
        name: 'Parag Parikh Flexi Cap Fund Direct Growth Plan',
        monthlyAmount: t == 'fd' ? 0 : 25000,
        principal: 1500000,
        maturityAmount: 12345678,
        currentValue: t == 'sip' ? 1987654.32 : null,
        durationMonths: 120,
        startDate: ago(400),
        maturityDate: ago(-3000),
        institution: 'State Bank of India',
      ),
  ],
  budget: const {
    'transport': {'limit': 1200000.0},
    'food': {'limit': 15000.0},
    'bills': {'limit': 0.0},
  },
);

/// The data of the design's own pictures (cards.html).
final sample = World(
  accounts: [
    account('hdfc', 'HDFC Salary', AccountType.bank_account, 184250.75, asOf: ago(0)),
    account('card', 'ICICI Amazon Pay', AccountType.credit_card, 23456.80, limit: 200000),
    account('biz', 'Kotak Current', AccountType.bank_account, 92000, own: 'business'),
  ],
  txs: [
    tx('t1', 2310.50, 'BigBasket', 'groceries', review: true),
    tx('t2', 460, 'Third Wave Coffee', 'food', source: 'manual'),
    tx(
      't3',
      4310,
      'DMart',
      'groceries',
      days: 1,
      source: 'manual',
      note: 'Monthly stock up',
      splits: const [
        SplitLine(categoryId: 'groceries', subcategoryId: '', amount: 2860),
        SplitLine(categoryId: 'shopping', subcategoryId: '', amount: 1450),
      ],
    ),
    tx('t4', 10000, 'Self', 'transfers', sub: 'transfers.self', to: 'card', days: 1),
    tx('t5', -125000, 'Acme Technologies', 'income', days: 2),
    tx('t6', 1200, 'Ravi', 'food', days: 2, counted: false),
    tx('t7', 1500, 'BigBasket', 'groceries', days: 5),
    tx('t8', 1310, 'BigBasket', 'groceries', days: 9),
    tx('t9', 1000, 'BigBasket', 'groceries', days: 14),
    tx('t10', 32000, 'Rent', 'housing', days: 20),
    tx('t11', 6499, 'Office chairs', 'shopping', days: 3, scope: 'business', account: 'biz'),
    tx('t12', 900, 'BigBasket', 'groceries', on: day(2026, 11, 30)),
  ],
  loans: [
    Loan(
      id: 'car',
      type: 'taken',
      name: 'HDFC car loan',
      principal: 700000,
      total: 861688.11,
      interestRate: 8.5,
      createdAt: day(2025, 4, 1),
      isEmi: true,
      emiAmount: 14362,
      tenureMonths: 60,
      emiStartDate: DateTime(2025, 4, 26),
      emiDayOfMonth: 26,
      repayments: [
        for (var i = 0; i < 20; i++) LoanRepayment(id: 'r$i', date: DateTime(2025, 4 + i, 26), amount: 14362),
      ],
    ),
    Loan(
      id: 'personal',
      type: 'taken',
      name: 'Bajaj personal loan',
      principal: 200000,
      total: 230472,
      interestRate: 14,
      createdAt: day(2026, 9, 5),
      isEmi: true,
      emiAmount: 9603,
      tenureMonths: 24,
      emiStartDate: DateTime(2026, 10, 5),
      emiDayOfMonth: 5,
    ),
    Loan(
      id: 'amma',
      type: 'taken',
      name: 'Amma',
      principal: 50000,
      total: 50000,
      createdAt: day(2026, 6, 1),
      repayments: [LoanRepayment(id: 'a1', date: DateTime(2026, 9, 1), amount: 20000)],
    ),
    Loan(
      id: 'ravi',
      type: 'given',
      name: 'Ravi',
      principal: 15000,
      total: 15000,
      createdAt: day(2026, 8, 1),
      repaymentDate: day(2026, 12, 20),
      notes: 'For the bike',
      repayments: [LoanRepayment(id: 'v1', date: DateTime(2026, 10, 1), amount: 5000)],
    ),
    Loan(
      id: 'old',
      type: 'taken',
      name: 'Phone EMI',
      principal: 24000,
      total: 24000,
      createdAt: day(2025, 6, 1),
      status: 'paid',
      repayments: [LoanRepayment(id: 'p1', date: DateTime(2026, 6, 1), amount: 24000)],
    ),
  ],
  investments: [
    Investment(
      id: 'sip',
      type: 'SIP',
      name: 'Flexi cap fund',
      monthlyAmount: 10000,
      principal: 1200000,
      maturityAmount: 2323391,
      currentValue: 226400,
      durationMonths: 120,
      startDate: day(2025, 4, 5),
      maturityDate: day(2035, 4, 5),
      institution: 'PPFAS',
    ),
    Investment(
      id: 'sip2',
      type: 'SIP',
      name: 'Nifty index fund',
      monthlyAmount: 5000,
      principal: 300000,
      maturityAmount: 300000,
      durationMonths: 60,
      startDate: day(2026, 1, 10),
      maturityDate: day(2031, 1, 10),
      institution: '',
    ),
    Investment(
      id: 'fd',
      type: 'FD',
      name: 'SBI deposit',
      monthlyAmount: 0,
      principal: 200000,
      maturityAmount: 214800,
      durationMonths: 12,
      startDate: day(2026, 7, 1),
      maturityDate: day(2027, 7, 1),
      institution: 'SBI',
    ),
    Investment(
      id: 'fd2',
      type: 'FD',
      name: 'HDFC deposit',
      monthlyAmount: 0,
      principal: 100000,
      maturityAmount: 107200,
      durationMonths: 12,
      startDate: day(2025, 12, 3),
      maturityDate: day(2026, 12, 3),
      institution: 'HDFC',
    ),
    Investment(
      id: 'rd',
      type: 'RD',
      name: 'Post office RD',
      monthlyAmount: 3000,
      principal: 36000,
      maturityAmount: 37380,
      durationMonths: 12,
      startDate: day(2026, 1, 15),
      maturityDate: day(2027, 1, 15),
      institution: 'India Post',
    ),
    Investment(
      id: 'mf',
      type: 'MF',
      name: 'ELSS tax saver',
      monthlyAmount: 0,
      principal: 60000,
      maturityAmount: 60000,
      currentValue: 71500,
      durationMonths: 36,
      startDate: day(2025, 3, 1),
      maturityDate: day(2028, 3, 1),
      institution: 'Axis',
    ),
  ],
  budget: const {
    'housing': {'limit': 35000.0},
    'groceries': {'limit': 10000.0},
    'food': {'limit': 8000.0},
    'shopping': {'limit': 1300.0},
    'health': {'limit': 0.0},
  },
);

const card = BusinessCard(
  name: 'Venkatasubramanian Krishnamurthy',
  title: 'Proprietor and head of catering',
  businessName: 'Krishnamurthy & Sons Traditional Caterers',
  tagline: 'Home-style catering for weddings, offices and small events',
  phone: '9876543210',
  email: 'venkatasubramanian.krishnamurthy@example.com',
  website: 'https://www.example.com/',
  address: '14/2, 3rd Cross, Hubli, Karnataka 580020',
  gstin: '29ABCDE1234F1Z5',
  isPublic: true,
  url: 'https://app.example.com/c/AbCdEfGhIjKlMnOp',
);

final monthReview = <String, dynamic>{
  'spent': 1563589.75,
  'income': 1285000.75,
  'net': -278589,
  'savingsRate': -22,
  'spentChangePct': 18,
  'incomeChangePct': null,
  'comparedWith': 'sameDays',
  'daysElapsed': 23,
  'dailyAverage': 67982.16,
  'noSpendDays': 9,
  'biggestUp': {'name': 'Bills & Utilities', 'spent': 23390.5, 'change': 16429.5},
  'biggestDown': null,
  'topCategories': [
    {'name': 'Transport', 'spent': 1562340.25},
  ],
  'biggest': [
    {
      'merchant': 'Tata Motors Passenger Vehicles Limited',
      'date': '2026-12-12',
      'category': 'Transport',
      'amount': 1562340.25,
    },
  ],
};

/// The records of [w], fixed. See Memory for ones that change.
const _rules = {
  'Bharat Sanchar Nigam Limited Broadband': CategorySelection('bills', 'bills.internet'),
  'BigBasket': CategorySelection('groceries'),
  'பாரத் சஞ்சார்': CategorySelection('bills'),
};

List<Override> recordsOf(World w) => [
  expenseRepositoryProvider.overrideWithValue(MemoryExpenses(w.txs, budget: w.budget)..rules.addAll(_rules)),
  accountRepositoryProvider.overrideWithValue(MemoryAccounts(w.accounts)),
  accountsStreamProvider.overrideWith((ref) => Stream.value(w.accounts)),
  expensesStreamProvider.overrideWith((ref) => Stream.value(w.txs)),
  loansStreamProvider.overrideWith((ref) => Stream.value(w.loans)),
  investmentsStreamProvider.overrideWith((ref) => Stream.value(w.investments)),
  budgetProvider.overrideWith((ref) async => w.budget),
    ];

List<Override> overridesFor(World w, {bool hidden = false, FakeSyncApiClient? api, FakeRag? rag}) => [
  syncApiClientProvider.overrideWithValue(
    api ??
        (FakeSyncApiClient()
          ..removed = [
            for (final (i, name) in ['SBI (xx4124)', 'Bharat Cooperative Bank Salary Account'].indexed)
              {'id': 'r$i', 'name': name, 'removedAt': '2026-12-2${7 - i}T05:00:00Z', 'transactionCount': 1 + i * 1234},
          ]),
  ),
  hideAmountsProvider.overrideWith((ref) => hidden),
  ragApiServiceProvider.overrideWithValue(rag ?? FakeRag()),
  userCategoriesStreamProvider.overrideWith((ref) => Stream.value(const [])),
  businessCardProvider.overrideWith((ref) async => card),
  monthReviewProvider.overrideWith((ref, month) async => monthReview),
  netWorthRemoteProvider.overrideWith((ref) async => null),
  upcomingBillsProvider.overrideWith(
    (ref) async => [
      for (final kind in ['card', 'loan', 'subscription'])
        UpcomingBill.fromJson({
          'kind': kind,
          'name': 'Bharat Sanchar Nigam Limited Broadband',
          'amount': 1234567.5,
          'dueDate': '2026-12-30',
          'cadence': 'monthly',
        }),
    ],
  ),
  partiesProvider.overrideWith(
    (ref) async => [
      for (final b in [1234567.5, -500, 0])
        Party.fromJson({'id': '$b', 'name': 'Venkatasubramanian Krishnamurthy', 'phone': '9876543210', 'balance': b}),
    ],
  ),
  businessPnlProvider.overrideWith(
    (ref, month) async => BusinessPnl.fromJson(const {
      'revenue': 12345678,
      'expenses': 2345678,
      'netProfit': 10000000,
      'ownerDraws': 500000,
      'owedToYou': 78450,
      'expensesByCategory': [
        {'categoryId': 'housing', 'category': 'Rent, utilities and maintenance', 'total': 2345678, 'count': 3},
      ],
    }),
  ),
  taxSummaryProvider.overrideWith(
    (ref, fy) async => <String, dynamic>{
      'receipts': {'gross': 12345678, 'count': 42, 'cashShare': 0.04},
      'setAside': {'amount': 2469135, 'percent': 20},
      'presumptiveIncome': 740740,
      'regime': '44AD',
      'tds': {'total': 12345},
      'meters': [
        {
          'label': 'GST registration (goods and services turnover)',
          'percent': 92,
          'value': 3680000,
          'limit': 4000000,
          'level': 'warning',
          'message': 'Close to the limit. Plan your registration.',
        },
      ],
      'advanceTax': {
        'estimatedAnnualTax': 123456,
        'presumptiveRule': true,
        'next': {'date': '2027-03-15'},
        'schedule': [
          {'date': '2026-12-15', 'cumulativePercent': 75},
          {'date': '2027-03-15', 'cumulativePercent': 100},
        ],
      },
    },
  ),
];

/// A phone to draw on.
typedef Device = ({String name, Size size, double text, EdgeInsets insets});
const Device small = (name: '320', size: Size(320, 640), text: 1, insets: EdgeInsets.zero);
const Device usual = (name: '360', size: Size(360, 780), text: 1, insets: EdgeInsets.zero);
const Device large = (name: '360 text x1.4', size: Size(360, 780), text: 1.4, insets: EdgeInsets.zero);
const Device hardest = (name: '320 text x1.4', size: Size(320, 640), text: 1.4, insets: EdgeInsets.zero);
const Device wide = (name: '390', size: Size(390, 844), text: 1, insets: EdgeInsets.zero);

/// Shows a whole page at once.
const Device tall = (name: 'tall', size: Size(400, 3000), text: 1, insets: EdgeInsets.zero);

/// With a status bar and a gesture bar, as on a real phone.
const Device notch = (
  name: '360 with bars',
  size: Size(360, 780),
  text: 1,
  insets: EdgeInsets.only(top: 32, bottom: 24),
);

Future<void> loadFonts() async {
  Future<ByteData> read(File f) async => ByteData.sublistView(await f.readAsBytes());
  Future<void> load(String family, Iterable<File> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      if (f.existsSync()) loader.addFont(read(f));
    }
    await loader.load();
  }

  await load('Inter', Directory('assets/fonts').listSync().whereType<File>().where((f) => f.path.endsWith('.ttf')));
  // The SDK that runs the tests ships the Material fonts.
  var dir = File(Platform.resolvedExecutable).parent;
  while (!Directory('${dir.path}/material_fonts').existsSync() && dir.parent.path != dir.path) {
    dir = dir.parent;
  }
  await load('MaterialIcons', [File('${dir.path}/material_fonts/materialicons-regular.otf')]);
  await load('Roboto', [File('${dir.path}/material_fonts/roboto-regular.ttf')]);
  // Category icons come from a package.
  final config = File('.dart_tool/package_config.json').readAsStringSync();
  final root = RegExp(r'"rootUri":\s*"(file:[^"]*phosphor_flutter[^"]*)"').firstMatch(config)?.group(1);
  if (root != null) {
    for (final style in ['Fill', 'Regular', 'Bold', 'Light', 'Thin', 'Duotone']) {
      final suffix = style == 'Regular' ? '' : '-$style';
      await load('packages/phosphor_flutter/Phosphor${style == 'Regular' ? '' : style}', [
        File('${Uri.parse(root).toFilePath()}/lib/fonts/Phosphor$suffix.ttf'),
      ]);
    }
  }
}

/// Answers of the phone: SMS access is granted, notification access is not.
void mockChannels() {
  for (final (channel, reply) in <(String, Object?)>[
    ('flutter.baseflow.com/permissions/methods', 1),
    ('com.surya.fiscora/sms_channel', false),
    (
      'dev.fluttercommunity.plus/package_info',
      {'appName': 'Fiscora', 'packageName': 'x', 'version': '1.4.0', 'buildNumber': '10'},
    ),
  ]) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(channel),
      (_) async => reply,
    );
  }
}

final shotKey = GlobalKey();

/// Shows [page], or an empty page with [sheet] open on it.
Future<void> pumpApp(
  WidgetTester tester, {
  Widget? page,
  WidgetBuilder? sheet,
  Device device = usual,
  World? world,
  bool hidden = false,
  List<Override>? records,
  List<Override> overrides = const [],
  FakeSyncApiClient? api,
  FakeRag? rag,
  double keyboard = 0,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = device.size
    ..viewInsets = FakeViewPadding(bottom: keyboard)
    ..padding = FakeViewPadding(top: device.insets.top, bottom: device.insets.bottom)
    ..viewPadding = FakeViewPadding(top: device.insets.top, bottom: device.insets.bottom);
  addTearDown(tester.view.reset);
  final app = RepaintBoundary(
    key: shotKey,
    child: MaterialApp(
      theme: buildAppTheme(),
      debugShowCheckedModeBanner: false,
      builder: (context, child) => DefaultSystemBars(
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(device.text)),
          child: child!,
        ),
      ),
      home: page ?? _Opener(sheet!),
    ),
  );
  await tester.pumpWidget(ProviderScope(
    overrides: [
      ...overridesFor(world ?? dense, hidden: hidden, api: api, rag: rag),
      ...records ?? recordsOf(world ?? dense),
      ...overrides,
    ],
    child: app,
  ));
  await frames(tester);
}

/// Lets streams, futures and animations run, without waiting for spinners.
Future<void> frames(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Takes the app down and lets its timers end.
Future<void> closeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 12));
}

/// Writes a picture when SCREENSHOT_DIR is set.
Future<void> saveShot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SCREENSHOT_DIR'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final image = await (shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/${name.replaceAll(' ', '_')}.png').writeAsBytes(png!.buffer.asUint8List());
  });
}

class _Opener extends StatefulWidget {
  final WidgetBuilder sheet;
  const _Opener(this.sheet);
  @override
  State<_Opener> createState() => _OpenerState();
}

class _OpenerState extends State<_Opener> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => showAppSheet<void>(context, widget.sheet));
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}
