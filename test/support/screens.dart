import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/app_shell.dart';
import 'package:fiscora/core/widgets/app_bottom_nav.dart';
import 'package:fiscora/features/accounts/presentation/screens/account_detail_screen.dart';
import 'package:fiscora/features/accounts/presentation/screens/add_edit_account_sheet.dart';
import 'package:fiscora/features/accounts/presentation/widgets/adjust_balance_sheet.dart';
import 'package:fiscora/features/accounts/presentation/widgets/removed_accounts_sheet.dart';
import 'package:fiscora/features/ai_chat/screens/spendly_ai_chat_screen.dart';
import 'package:fiscora/features/auth/presentation/screens/conflict_resolution_screen.dart';
import 'package:fiscora/features/bills/upcoming_bills_screen.dart';
import 'package:fiscora/features/budget/widgets/budget_category_sheet.dart';
import 'package:fiscora/features/budget/widgets/budget_limit_sheets.dart';
import 'package:fiscora/features/business/business_pnl_screen.dart';
import 'package:fiscora/features/business_card/business_card_screen.dart';
import 'package:fiscora/features/categories/models/category.dart';
import 'package:fiscora/features/categories/screens/manage_categories_screen.dart';
import 'package:fiscora/features/categories/screens/merchant_rules_screen.dart';
import 'package:fiscora/features/categories/services/category_resolver.dart';
import 'package:fiscora/features/categories/widgets/category_picker_sheet.dart';
import 'package:fiscora/features/categories/widgets/edit_category_sheet.dart';
import 'package:fiscora/features/customers/customers_screen.dart';
import 'package:fiscora/features/expenses/screens/add_expense_sheet.dart';
import 'package:fiscora/features/expenses/screens/review_inbox_screen.dart';
import 'package:fiscora/features/expenses/widgets/transaction_sheet.dart';
import 'package:fiscora/features/insights/month_review_screen.dart';
import 'package:fiscora/features/investments/screens/add_investment_sheet.dart';
import 'package:fiscora/features/investments/screens/investment_sheet.dart';
import 'package:fiscora/features/investments/screens/investment_value_sheet.dart';
import 'package:fiscora/features/loans/screens/add_loan_sheet.dart';
import 'package:fiscora/features/loans/screens/loan_sheet.dart';
import 'package:fiscora/features/loans/screens/record_repayment_sheet.dart';
import 'package:fiscora/features/networth/presentation/screens/net_worth_screen.dart';
import 'package:fiscora/features/onboarding/onboarding_screen.dart';
import 'package:fiscora/features/profile/screens/profile_screen.dart';
import 'package:fiscora/features/tax/tax_screen.dart';

import 'package:fiscora/core/services/sms_parser_service.dart';
import 'package:fiscora/core/sync/collections/conflict_record.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/features/ai_chat/widgets/chat_history_sheet.dart';
import 'package:fiscora/features/auth/presentation/screens/login_screen.dart';
import 'package:fiscora/features/expenses/screens/sms_scan_sheet.dart';
import 'package:fiscora/splash_screen.dart';

import 'app_harness.dart';
import 'fakes.dart';

/// One screen or sheet, and what to do before looking at it.
class Shown {
  final Widget Function(World w)? page;
  final Widget Function(World w)? sheet;
  final Future<void> Function(WidgetTester t)? then;

  /// For what needs records the other set does not have.
  final World? only;
  const Shown.page(this.page, {this.then, this.only}) : sheet = null;
  const Shown.sheet(this.sheet, {this.then, this.only}) : page = null;
}

/// A tab in the real shell, with the bottom bar and the add button.
Shown _tab(String tab, {Future<void> Function(WidgetTester t)? then}) => Shown.page(
  (_) => AppShell(user: FakeUser()),
  then: (t) async {
    await t.tap(find.descendant(of: find.byType(AppBottomNav), matching: find.text(tab)));
    await frames(t);
    await then?.call(t);
  },
);

/// Part of the way down, then a little back, so the add button is there.
Future<void> _restMidway(WidgetTester t) async {
  final list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).hitTestable().first;
  await t.drag(list, const Offset(0, -330));
  await frames(t);
  await t.drag(list, const Offset(0, 60));
  await frames(t);
}

Future<void> _swipeAway(WidgetTester t) async {
  for (var i = 0; i < 5 && find.byType(Dismissible).hitTestable().evaluate().isEmpty; i++) {
    await t.drag(find.byType(CustomScrollView).hitTestable().last, const Offset(0, -100));
    await frames(t, 1);
  }
  await t.drag(find.byType(Dismissible).hitTestable().first, const Offset(-600, 0));
  await frames(t);
}

Category _category(String id) => CategoryResolver.systemById[id]!;

Future<void> _tapText(WidgetTester t, String text) async {
  final f = find.text(text).last;
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await frames(t);
}

Future<void> askChat(WidgetTester t, String question) async {
  await t.enterText(find.byType(TextField).last, question);
  await t.pump();
  await t.tap(find.byTooltip('Send'));
  await frames(t);
}

ConflictRecord _conflict({bool deleted = false}) => ConflictRecord()
  ..entityType = 'expense'
  ..clientId = 'x'
  ..localPayloadJson = jsonEncode({
    'merchant': 'Bharat Sanchar Nigam Limited Broadband',
    'amount': 1234567.5,
    'note': 'Paid ₹500 more than last month',
    'date': '2026-12-28T04:30:00.000Z',
    'categoryId': 'food',
  })
  ..serverPayloadJson = jsonEncode(deleted
      ? {'__serverDeleted': true}
      : {
          'merchant': 'Bharat Sanchar Nigam Limited Broadband',
          'amount': 999.5,
          'note': '',
          'date': '2026-12-27T04:30:00.000Z',
          'categoryId': 'groceries',
        });

final _messages = [
  for (final (i, name) in ['Bharat Sanchar Nigam Limited', 'BigBasket', 'भारत संचार निगम'].indexed)
    ParsedSms(
      amount: 1234567.5 + i,
      merchant: name,
      account: 'HDFC Bank (xx1234)',
      bankName: 'HDFC Bank',
      isDebit: i != 1,
      date: ago(i),
      body: 'm$i',
    ),
];

/// Every screen and sheet of the app that needs nothing from the phone.
final shown = <String, Shown>{
  'home': _tab('Home'),
  'home_midway': _tab('Home', then: _restMidway),
  'budget': _tab('Transactions', then: (t) => _tapText(t, 'Budget')),
  'transactions': _tab('Transactions'),
  'transactions_midway': _tab('Transactions', then: _restMidway),
  'transactions_undo': _tab('Transactions', then: _swipeAway),
  'loans': _tab('Loans'),
  'investments': _tab('Invest'),
  'profile': Shown.page((_) => ProfileScreen(user: FakeUser())),
  'ai_chat': Shown.page((_) => const SpendlyAiChatScreen()),
  'upcoming_bills': Shown.page((_) => const UpcomingBillsScreen()),
  'tax_helper': Shown.page((_) => const TaxScreen()),
  'business_pnl': Shown.page((_) => const BusinessPnlScreen()),
  'net_worth': Shown.page((_) => const NetWorthScreen()),
  'customers': Shown.page((_) => const CustomersScreen()),
  'merchant_rules': Shown.page((_) => const MerchantRulesScreen()),
  'manage_categories': Shown.page((_) => const ManageCategoriesScreen()),
  'review_inbox': Shown.page((_) => const ReviewInboxScreen()),
  'account_detail': Shown.page((w) => AccountDetailScreen(account: w.accounts.first)),
  'card_detail': Shown.page((w) => AccountDetailScreen(account: w.accounts[1])),
  'business_card': Shown.page((_) => const BusinessCardScreen()),
  'edit_card': Shown.page((_) => const EditBusinessCardScreen(card: card)),
  'month_review': Shown.page((_) => const MonthReviewScreen()),
  'sync_conflicts': Shown.page((_) => const ConflictResolutionScreen()),
  'onboarding': Shown.page((_) => OnboardingScreen(onDone: () {})),

  // Details.
  'tx_review': Shown.sheet((w) => TransactionSheet(expense: w.txs[0])),
  'tx_second': Shown.sheet((w) => TransactionSheet(expense: w.txs[1])),
  'tx_split': Shown.sheet((w) => TransactionSheet(expense: w.txs[2])),
  'tx_transfer': Shown.sheet((w) => TransactionSheet(expense: w.txs[3])),
  'tx_income': Shown.sheet((w) => TransactionSheet(expense: w.txs.firstWhere((t) => t.amount < 0))),
  'loan': Shown.sheet((w) => LoanSheet(loan: w.loans.first)),
  'loan_schedule': Shown.sheet(
    (w) => LoanSheet(loan: w.loans.first),
    then: (t) async {
      final row = find.textContaining('Schedule, ').first;
      await t.ensureVisible(row);
      await t.pump();
      await t.tap(row);
      await frames(t);
    },
  ),
  'loan_plain': Shown.sheet((w) => LoanSheet(loan: w.loans.firstWhere((l) => !l.isEmi))),
  'loan_lent': Shown.sheet((w) => LoanSheet(loan: w.loans.firstWhere((l) => l.type == 'given'))),
  'investment': Shown.sheet((w) => InvestmentSheet(investment: w.investments[0])),
  'investment_second': Shown.sheet((w) => InvestmentSheet(investment: w.investments[1])),
  'investment_third': Shown.sheet((w) => InvestmentSheet(investment: w.investments[2])),
  'investment_matured': Shown.sheet((w) => InvestmentSheet(investment: w.investments[3]), only: sample),
  'budget_category': Shown.sheet(
    (w) => BudgetCategorySheet(categoryId: w.budget.keys.elementAt(1), month: DateTime(2026, 12)),
  ),

  // Forms.
  'add_expense': Shown.sheet((_) => const AddExpenseSheet()),
  'add_expense_more': Shown.sheet((_) => const AddExpenseSheet(), then: (t) => _tapText(t, 'More details')),
  'add_expense_errors': Shown.sheet((_) => const AddExpenseSheet(), then: (t) => _tapText(t, 'Save')),
  'add_transfer': Shown.sheet((_) => const AddExpenseSheet(), then: (t) => _tapText(t, 'Transfer')),
  'edit_expense': Shown.sheet((w) => AddExpenseSheet(expense: w.txs[1])),
  'edit_split': Shown.sheet((w) => AddExpenseSheet(expense: w.txs[2])),
  'add_loan': Shown.sheet((_) => const AddLoanSheet()),
  'edit_loan_emi': Shown.sheet((w) => AddLoanSheet(loan: w.loans.first)),
  'edit_loan': Shown.sheet((w) => AddLoanSheet(loan: w.loans.firstWhere((l) => !l.isEmi))),
  'record_repayment': Shown.sheet((w) => RecordRepaymentSheet(loan: w.loans.last), only: dense),
  'record_repayment_late': Shown.sheet((w) => RecordRepaymentSheet(loan: w.loans[1]), only: sample),
  'add_investment': Shown.sheet((_) => const AddInvestmentSheet()),
  'edit_investment': Shown.sheet((w) => AddInvestmentSheet(investment: w.investments[0])),
  'edit_deposit': Shown.sheet((w) => AddInvestmentSheet(investment: w.investments[1])),
  'investment_value': Shown.sheet((w) => InvestmentValueSheet(investment: w.investments[0])),
  'add_account': Shown.sheet((_) => const AddEditAccountSheet()),
  'removed_accounts': Shown.sheet(
    (_) => const RemovedAccountsSheet(),
    then: (t) async {
      // It syncs first, which needs real time.
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await frames(t);
    },
  ),
  'edit_account_card': Shown.sheet((w) => AddEditAccountSheet(account: w.accounts[1])),
  'adjust_balance': Shown.sheet((w) => AdjustBalanceSheet(account: w.accounts.first)),
  'budget_limits': Shown.sheet((_) => const BudgetLimitsSheet()),
  'budget_limit': Shown.sheet((_) => BudgetLimitSheet(category: _category('groceries'), limit: 10000)),
  'category_picker': Shown.sheet((_) => const CategoryPickerSheet()),
  'add_category': Shown.sheet((_) => const EditCategorySheet()),
  'edit_category': Shown.sheet((_) => EditCategorySheet(existing: _category('food'))),
  'edit_account_credit': Shown.sheet(
    (_) => AddEditAccountSheet(account: account('c', 'ICICI Card', AccountType.credit_card, -13024, limit: 200000)),
  ),
  'add_customer_more': Shown.sheet((_) => const AddCustomerSheet(), then: (t) => _tapText(t, 'More details')),
  'scan_sms': Shown.sheet((_) => SmsScanSheet(parser: FakeSmsParser(found: _messages), sync: () async => true)),
  'scan_sms_blocked': Shown.sheet((_) => SmsScanSheet(parser: FakeSmsParser(allowed: false), sync: () async => true)),
  'chat_history': Shown.sheet((_) => const ChatHistorySheet()),
  'chat_answer': Shown.page((_) => const SpendlyAiChatScreen(), then: (t) => askChat(t, 'Where did my money go?')),
  'conflict': Shown.sheet((_) => ConflictSheet(conflict: _conflict())),
  'conflict_deleted': Shown.sheet((_) => ConflictSheet(conflict: _conflict(deleted: true))),
  'login': Shown.page((_) => LoginScreen(repository: FakeAuth())),
  'splash': Shown.page((_) => const SplashScreen()),
  'add_customer': Shown.sheet((_) => const AddCustomerSheet()),
};
