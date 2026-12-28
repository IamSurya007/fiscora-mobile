import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/features/investments/models/investment_model.dart';
import 'package:fiscora/features/investments/screens/add_investment_sheet.dart';
import 'package:fiscora/features/investments/screens/investment_value_sheet.dart';

import '../support/app_harness.dart';
import '../support/form_steps.dart';

/// Investment forms, saving into memory.
void main() {
  setUpForms();
  Investment inv(String id) => sample.investments.firstWhere((i) => i.id == id);

  testWidgets('FORM-08: opening and saving an investment changes nothing', (t) async {
    Investment web(String id, String type, {double monthly = 0, double? value, double maturity = 0}) => Investment(
          id: id,
          type: type,
          name: id,
          monthlyAmount: monthly,
          principal: monthly > 0 ? monthly * 24 : 50000,
          maturityAmount: maturity,
          currentValue: value,
          durationMonths: 24,
          startDate: day(2026, 1, 31),
          maturityDate: day(2028, 1, 31),
          institution: 'Bank',
        );
    for (final i in [
      ...sample.investments,
      web('ppf', 'PPF', maturity: 61234.56),
      web('other', 'OTHER', value: 71500),
      web('fund', 'MF', value: 71500),
      web('oddrd', 'RD', monthly: 1000, maturity: 25999.37),
      web('fdvalue', 'FD', value: 52000, maturity: 58000),
    ]) {
      final m = await openSheet(t, AddInvestmentSheet(investment: i));
      await tapText(t, 'Save changes');
      expect(m.investments.writes, 1, reason: i.id);
      expect(m.investments.rows[i.id]!.toJson(), i.toJson(), reason: i.id);
      await closeApp(t);
    }
  });

  testWidgets('the current value can be updated and cleared, and nothing else changes', (t) async {
    final m = await openSheet(t, InvestmentValueSheet(investment: inv('sip')));
    await t.enterText(fieldNamed('Current value'), '2,40,000');
    await tapText(t, 'Save');
    expect(m.investments.rows['sip']!.toJson(), {...inv('sip').toJson(), 'currentValue': 240000.0});
    await closeApp(t);

    final n = await openSheet(t, AddInvestmentSheet(investment: inv('sip')));
    await t.enterText(fieldNamed('Current value'), '');
    await tapText(t, 'Save changes');
    expect(n.investments.rows['sip']!.currentValue, isNull);
    expect(n.investments.rows['sip']!.maturityAmount, inv('sip').maturityAmount);
    await closeApp(t);
  });

  testWidgets('a failed save keeps the form open with what was typed', (t) async {
    final m = await openSheet(t, InvestmentValueSheet(investment: inv('sip')));
    m.investments.fail = true;
    await t.enterText(fieldNamed('Current value'), '240000');
    await tapText(t, 'Save');
    expect(find.text("Couldn't save. Your changes are still here. Try again."), findsOneWidget);
    m.investments.fail = false;
    await tapText(t, 'Try again');
    expect(m.investments.rows['sip']!.currentValue, 240000);
    await closeApp(t);
  });

  testWidgets('a new recurring deposit is added once', (t) async {
    final m = await openSheet(t, const AddInvestmentSheet());
    await tapText(t, 'Save');
    expect(m.investments.writes, 0);
    await t.enterText(amountField(), '2000');
    await t.enterText(fieldNamed('Name'), 'Post office');
    await t.enterText(fieldNamed('Months'), '12');
    await t.ensureVisible(find.text('Save'));
    await t.tap(find.text('Save'));
    await t.tap(find.text('Save'), warnIfMissed: false);
    await frames(t);
    expect(m.investments.writes, 1);
    final i = m.investments.rows.values.last;
    expect((i.type, i.monthlyAmount, i.principal, i.durationMonths), ('RD', 2000.0, 24000.0, 12));
    expect(i.maturityAmount, greaterThan(24000));
    await closeApp(t);
  });
}
