import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../core/utils/money.dart';
import '../../../../core/widgets/app_controls.dart';
import '../../../../core/widgets/app_fields.dart';
import '../../../../core/widgets/app_sheet.dart';
import '../../models/account_model.dart';
import '../../services/account_providers.dart';

/// The balance as a form starts with it. A card in credit has no minus: its
/// label says so instead.
String openingText(Account a) => a.isBalanceUnknown
    ? ''
    : '${a.currentBalance < 0 && !a.isInCredit ? '-' : ''}${amountInput(a.currentBalance.abs())}';

/// Why a form of an account that is gone could not be saved.
const accountRemovedMessage = 'This account was removed. Add it again from Home to set its balance.';

/// Shown in the forms of a card in credit, to say that it is owed on again.
class InCreditSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  const InCreditSwitch({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => SwitchRow(
        title: 'In credit',
        caption: 'You paid more than you owed',
        value: value,
        onChanged: onChanged,
      );
}

/// Sets the balance to what the bank says now.
class AdjustBalanceSheet extends ConsumerStatefulWidget {
  final Account account;
  const AdjustBalanceSheet({super.key, required this.account});

  @override
  ConsumerState<AdjustBalanceSheet> createState() => _AdjustBalanceSheetState();
}

class _AdjustBalanceSheetState extends ConsumerState<AdjustBalanceSheet> {
  late final String _opened = openingText(widget.account);
  late bool _inCredit = widget.account.isInCredit;
  late final _amount = TextEditingController(text: _opened);
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final typed = parseSignedAmount(_amount.text);
    final value = typed != null && _inCredit ? -typed : typed;
    if (value == null) {
      setState(() => _error = 'Enter an amount, such as 24,500');
      return;
    }
    setState(() => _saving = true);
    final ok = await ref.read(accountNotifierProvider.notifier).updateAccountBalance(widget.account.id, value);
    final removed = !ok && await ref.read(accountRepositoryProvider).isRemoved(widget.account.id);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() {
        _saving = false;
        _error = removed
            ? accountRemovedMessage
            : "Couldn't save the balance. Try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) => AppSheet(
        title: widget.account.isBalanceUnknown ? 'Set balance' : 'Adjust balance',
        isDirty: () => !_saving && (_amount.text != _opened || _inCredit != widget.account.isInCredit),
        footer: SaveButton(label: 'Save', onPressed: _save, busy: _saving),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [AppTextField.amount(
          label: _inCredit
              ? 'In credit now'
              : widget.account.isCreditCard
                  ? 'Amount owed now'
                  : 'Balance now',
          controller: _amount,
          autofocus: true,
          helper: 'Use this when a bank message did not include the balance.',
          error: _error,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (_) => _save(),
        ),
        if (widget.account.isInCredit) ...[
          const SizedBox(height: 6),
          InCreditSwitch(value: _inCredit, onChanged: (v) => setState(() => _inCredit = v)),
        ]]),
      );
}
