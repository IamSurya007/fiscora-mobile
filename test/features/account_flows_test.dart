import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/features/accounts/presentation/screens/account_detail_screen.dart';
import 'package:fiscora/features/accounts/presentation/screens/add_edit_account_sheet.dart';
import 'package:fiscora/features/accounts/presentation/widgets/accounts_card.dart';
import 'package:fiscora/features/accounts/presentation/widgets/adjust_balance_sheet.dart';
import 'package:fiscora/features/networth/presentation/screens/net_worth_screen.dart';

import '../support/app_harness.dart';
import '../support/form_steps.dart';
import '../support/memory_repos.dart';

/// Accounts and cards, saving into memory.
void main() {
  setUpForms();

  Account card(double owed) => account('card', 'ICICI Card', AccountType.credit_card, owed, limit: 200000).copyWith(dueDay: () => 18);
  World withCard(double owed) => World(
        accounts: [account('hdfc', 'HDFC Salary', AccountType.bank_account, 50000), card(owed)],
        txs: const [],
      );
  final credit = withCard(-13024);

  group('A card in credit', () {
    Future<void> page(WidgetTester t, World w, Widget page) => pumpApp(t, page: Scaffold(body: page), world: w);

    testWidgets('Home says so in words, without a minus; 0 is still owed', (t) async {
      await page(t, credit, ListView(children: const [AccountsCard()]));
      expect(find.text('Card, in credit. Limit ₹2,00,000'), findsOneWidget);
      expect(find.text('₹13,024'), findsOneWidget);
      expect(find.textContaining('owed'), findsNothing);
      await closeApp(t);

      for (final (owed, text) in [(0.0, '₹0'), (-0.001, '₹0'), (13024.0, '₹13,024')]) {
        await page(t, withCard(owed), ListView(children: const [AccountsCard()]));
        expect(find.text('Card, amount owed. Limit ₹2,00,000'), findsOneWidget);
        expect(find.text(text), findsOneWidget);
        await closeApp(t);
      }
    });

    testWidgets('Account detail', (t) async {
      await page(t, credit, AccountDetailScreen(account: credit.accounts[1]));
      expect(find.text('In credit'), findsOneWidget);
      expect(find.text('₹13,024'), findsOneWidget);
      expect(find.text('Amount owed'), findsNothing);
      await closeApp(t);
      await page(t, withCard(0), AccountDetailScreen(account: withCard(0).accounts[1]));
      expect(find.text('Amount owed'), findsOneWidget);
      await closeApp(t);
    });

    testWidgets('Net worth: same sums, clear words', (t) async {
      await page(t, credit, const NetWorthScreen());
      expect(find.text('₹63,024'), findsOneWidget, reason: 'net worth is worked out as before');
      expect(find.text('Credit card, in credit'), findsOneWidget);
      expect(find.text('₹13,024'), findsNWidgets(2));
      expect(find.textContaining('-₹'), findsNothing);
      await closeApp(t);
    });

    testWidgets('opening Edit and saving leaves the balance alone', (t) async {
      final m = await openSheet(t, AddEditAccountSheet(account: credit.accounts[1]), world: credit);
      expect(t.widget<TextField>(fieldNamed('In credit')).controller!.text, '13,024');
      await tapText(t, 'Save changes');
      expect(m.accounts.rows['card']!.toJson(), credit.accounts[1].toJson());
      expect(m.accounts.balances, isEmpty);
      await closeApp(t);
    });

    testWidgets('a new amount stays in credit, or is owed when the switch is off', (t) async {
      final m = await openSheet(t, AddEditAccountSheet(account: credit.accounts[1]), world: credit);
      await t.enterText(fieldNamed('In credit'), '500');
      await tapText(t, 'Save changes');
      expect(m.accounts.balances, {'card': -500.0});
      await closeApp(t);

      final n = await openSheet(t, AdjustBalanceSheet(account: credit.accounts[1]), world: credit);
      await t.tap(find.byType(Switch));
      await frames(t);
      expect(find.text('Amount owed now'), findsOneWidget);
      await tapText(t, 'Save');
      expect(n.accounts.balances, {'card': 13024.0});
      await closeApp(t);

      final o = await openSheet(t, AdjustBalanceSheet(account: credit.accounts[1]), world: credit);
      await tapText(t, 'Save');
      expect(o.accounts.balances, {'card': -13024.0});
      await closeApp(t);
    });
  });

  testWidgets('FORM-08: opening and saving an account changes nothing', (t) async {
    final world = World(accounts: [
      ...sample.accounts,
      account('red', 'Overdraft', AccountType.bank_account, -2500.5, own: 'mixed'),
    ], txs: const []);
    for (final a in world.accounts) {
      final m = await openSheet(t, AddEditAccountSheet(account: a), world: world);
      await tapText(t, 'Save changes');
      expect(m.accounts.rows[a.id]!.toJson(), a.toJson(), reason: a.id);
      expect(m.accounts.balances, isEmpty, reason: a.id);
      await closeApp(t);
    }
  });

  testWidgets('clearing the payment due day clears it', (t) async {
    final w = withCard(100);
    final m = await openSheet(t, AddEditAccountSheet(account: w.accounts[1]), world: w);
    await t.enterText(fieldNamed('Due day'), '');
    await tapText(t, 'Save changes');
    expect(m.accounts.rows['card']!.dueDay, isNull);
    await closeApp(t);
  });

  testWidgets('a new account: mistakes named, then added once in an unused colour', (t) async {
    final m = await openSheet(t, const AddEditAccountSheet());
    await t.enterText(fieldNamed('Balance'), 'abc');
    await tapText(t, 'Save');
    expect(find.text('Enter a name'), findsOneWidget);
    expect(find.text('Enter an amount, such as 24,500'), findsOneWidget);
    await t.enterText(fieldNamed('Name'), 'SBI');
    await t.enterText(fieldNamed('Balance'), '24500');
    m.accounts.fail = true;
    await tapText(t, 'Save');
    m.accounts.fail = false;
    await t.tap(find.text('Try again'));
    await t.tap(find.text('Try again'), warnIfMissed: false);
    await frames(t);
    expect(m.accounts.rows, hasLength(sample.accounts.length + 1));
    final a = m.accounts.rows.values.last;
    expect((a.name, a.currentBalance, a.ownership), ('SBI', 24500.0, 'personal'));
    expect(sample.accounts.map((x) => x.colorValue), isNot(contains(a.colorValue)));
    await closeApp(t);
  });

  group('An account that was removed', () {
    const gone = 'This account was removed. Add it again from Home to set its balance.';

    testWidgets('Set balance and Edit say so and keep what was typed', (t) async {
      final hdfc = credit.accounts[0];
      var m = await openSheet(t, AdjustBalanceSheet(account: hdfc), world: credit);
      m.accounts.rows.remove('hdfc');
      await t.enterText(find.byType(TextField), '5000');
      await tapText(t, 'Save');
      expect(find.text(gone), findsOneWidget);
      expect(find.text('5,000'), findsOneWidget);
      await closeApp(t);

      m = await openSheet(t, AddEditAccountSheet(account: hdfc), world: credit);
      m.accounts.rows.remove('hdfc');
      await tapText(t, 'Save changes');
      expect(find.text(gone), findsOneWidget);
      expect(find.byType(AddEditAccountSheet), findsOneWidget);
      expect(m.accounts.writes, 0);
      await closeApp(t);
    });

    testWidgets('its page says so when it goes while open', (t) async {
      final m = Memory(credit);
      await pumpApp(t, page: AccountDetailScreen(account: credit.accounts[0]), world: credit, records: m.overrides);
      expect(find.text('This account was removed'), findsNothing);
      await t.runAsync(() => m.accounts.remove('hdfc'));
      await frames(t);
      expect(find.text('This account was removed'), findsOneWidget);
      expect(find.text('Go back'), findsOneWidget);
      expect(find.byTooltip('Edit account'), findsNothing);
      await closeApp(t);
    });
  });
}
