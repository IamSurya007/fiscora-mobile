import 'package:flutter/material.dart';

import '../../../../core/widgets/app_fields.dart';
import '../../../../core/widgets/app_row.dart';
import '../../../../core/widgets/app_sheet.dart';
import '../../models/account_model.dart';

/// Asks which account. People name accounts themselves and may have many, so
/// this is a list, not chips.
Future<PickOption<String>?> pickAccount(
  BuildContext context,
  List<Account> accounts, {
  String title = 'Choose account',
  String? selectedId,
  List<PickOption<String>> before = const [],
}) =>
    pickOption<String>(
      context,
      title: title,
      selected: selectedId,
      options: [
        ...before,
        for (final a in accounts)
          PickOption(
            a.id,
            a.name,
            caption: a.type.displayName,
            leading: IconBox(icon: a.type.icon, color: Color(a.colorValue)),
          ),
      ],
    );

/// An account in a form.
class AccountField extends StatelessWidget {
  final String label;
  final List<Account> accounts;
  final String? selectedId;
  final ValueChanged<String> onChanged;
  final String emptyText;
  final String? error;

  const AccountField({
    super.key,
    required this.label,
    required this.accounts,
    required this.selectedId,
    required this.onChanged,
    this.emptyText = 'No accounts yet',
    this.error,
  });

  @override
  Widget build(BuildContext context) {
    final account = accounts.where((a) => a.id == selectedId).firstOrNull;
    // The cash account is created when it is first used.
    final name = account?.name ?? (selectedId == 'default_cash' ? 'Cash' : null);
    return SelectField(
      label: label,
      value: name,
      placeholder: accounts.isEmpty ? emptyText : 'Choose account',
      error: error,
      onTap: () async {
        if (accounts.isEmpty) return;
        final picked = await pickAccount(context, accounts, selectedId: selectedId);
        if (picked != null) onChanged(picked.value);
      },
    );
  }
}
