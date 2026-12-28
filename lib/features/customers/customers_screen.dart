import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/providers/repository_providers.dart';
import '../../core/services/amount_privacy.dart';
import '../../core/widgets/app_dialogs.dart';
import '../../core/widgets/app_fields.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/page_parts.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/sheet_form.dart';

/// A customer in the business credit ledger (udhaar). [balance] is
/// sum(gave) - sum(got): positive means they owe you.
class Party {
  final String id;
  final String name;
  final String? phone;
  final String? gstin;
  final double balance;

  const Party({required this.id, required this.name, this.phone, this.gstin, required this.balance});

  factory Party.fromJson(Map<String, dynamic> j) => Party(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        phone: j['phone'] as String?,
        gstin: j['gstin'] as String?,
        balance: switch (j['balance']) {
          num n => n.toDouble(),
          String s => double.tryParse(s) ?? 0,
          _ => 0,
        },
      );
}

/// Total the customers owe you (ignores advances).
double totalReceivable(List<Party> parties) =>
    parties.fold(0.0, (s, p) => p.balance > 0 ? s + p.balance : s);

/// Total customers paid ahead.
double totalAdvance(List<Party> parties) => parties.fold(0.0, (s, p) => p.balance < 0 ? s - p.balance : s);

/// The ledger lives on the server (no offline copy), so this needs a connection.
final partiesProvider = FutureProvider.autoDispose<List<Party>>((ref) async {
  final dio = ref.read(syncApiClientProvider).dio;
  final res = await dio.get('/parties');
  final list = (res.data as List).cast<Map<String, dynamic>>();
  return list.map(Party.fromJson).toList();
});

/// What the server said about the input, or [fallback]. Never a raw error.
String _apiMessage(Object e, String fallback) {
  if (e is DioException) {
    final code = e.response?.statusCode ?? 0;
    final msg = e.response?.data is Map ? (e.response!.data as Map)['message'] : null;
    if (code == 400 || code == 409) {
      if (msg is String) return msg;
      if (msg is List && msg.isNotEmpty) return msg.first.toString();
    }
    if (e.response == null) return "You're offline. Connect to the internet and try again.";
  }
  return fallback;
}

class CustomersScreen extends ConsumerWidget {
  const CustomersScreen({super.key});

  Future<void> _remind(BuildContext context, WidgetRef ref, Party p) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final res = await ref.read(syncApiClientProvider).dio.get('/parties/${p.id}/reminder');
      await Clipboard.setData(ClipboardData(text: (res.data as Map)['message'] as String));
      toastOn(messenger, 'Reminder copied. Paste it in WhatsApp to +91 ${p.phone}.');
    } catch (e) {
      toastOn(messenger, _apiMessage(e, "Couldn't create the reminder. Try again."));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void add() => showAppSheet(context, (_) => const AddCustomerSheet());
    return PushedPage(
      title: 'Customers',
      actions: [
        IconButton(tooltip: 'Add customer', icon: const Icon(Icons.person_add_alt_outlined), onPressed: add),
      ],
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(partiesProvider.future).then((_) {}, onError: (_) {}),
        child: ref.watch(partiesProvider).when(
              loading: () => const SkeletonList(),
              error: (_, __) => ScrollableMessage(
                child: PageMessage.offline(
                  message: 'Your customers are kept on the server. Check your connection.',
                  onAction: () => ref.invalidate(partiesProvider),
                ),
              ),
              data: (list) => list.isEmpty
                  ? ScrollableMessage(
                      child: PageMessage(
                        icon: Icons.people_outlined,
                        title: 'No customers yet',
                        message: 'Add the people you give goods or credit to, and track what they owe you.',
                        actionLabel: 'Add customer',
                        onAction: add,
                      ),
                    )
                  : _content(context, ref, list),
            ),
      ),
    );
  }

  Widget _content(BuildContext context, WidgetRef ref, List<Party> list) {
    final money = ref.watch(moneyProvider);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: 4, bottom: pageEnd(context)),
      children: [
        AppCard(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: StatRow([
            (label: 'You will get', value: money(totalReceivable(list)), color: null),
            (label: 'Advance received', value: money(totalAdvance(list)), color: null),
          ]),
        ),
        const SizedBox(height: AppSpacing.cardGap),
        SectionCard.rows(
          icon: Icons.people_outlined,
          title: list.length == 1 ? '1 customer' : '${list.length} customers',
          child: CardRows(children: [for (final p in list) _row(context, ref, money, p)]),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, Money money, Party p) {
    final owes = p.balance > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppRow(
          leading: IconBox(letter: initialOf(p.name)),
          title: p.name,
          caption: owes
              ? 'You will get'
              : p.balance < 0
                  ? 'Advance received'
                  : 'Settled',
          value: money(p.balance.abs()),
          valueColor: p.balance == 0 ? AppColors.textSecondary : null,
        ),
        if (owes && p.phone != null)
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.rowIndent - 12),
            child: TextButton(
              onPressed: () => _remind(context, ref, p),
              child: Text('Remind', semanticsLabel: 'Remind ${p.name}'),
            ),
          ),
      ],
    );
  }
}

class AddCustomerSheet extends ConsumerStatefulWidget {
  const AddCustomerSheet({super.key});

  @override
  ConsumerState<AddCustomerSheet> createState() => _AddCustomerSheetState();
}

class _AddCustomerSheetState extends ConsumerState<AddCustomerSheet> with SheetForm {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _gstin = TextEditingController();
  bool _showMore = false;

  /// Fixed for this form, so the server adds one customer however often it is
  /// sent.
  final _id = const Uuid().v4();

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _gstin.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving) return;
    final name = _name.text.trim();
    final phone = _phone.text.replaceAll(RegExp(r'[\s-]'), '').replaceFirst(RegExp(r'^(\+91|0)'), '');
    final gstin = _gstin.text.trim().toUpperCase();
    final found = {
      if (name.isEmpty) 'name': 'Enter a name',
      if (phone.isNotEmpty && !RegExp(r'^\d{10}$').hasMatch(phone)) 'phone': 'Enter a 10-digit mobile number',
      if (gstin.isNotEmpty && !RegExp(r'^[0-9A-Z]{15}$').hasMatch(gstin)) 'gstin': 'Enter the 15 characters of the GSTIN',
    };
    if (found.containsKey('gstin')) _showMore = true;
    if (!check(found)) return;
    String? why;
    final ok = await store(() async {
      try {
        await ref.read(syncApiClientProvider).dio.post('/parties', data: {
          'clientId': _id,
          'name': name,
          if (phone.isNotEmpty) 'phone': phone,
          if (gstin.isNotEmpty) 'gstin': gstin,
        });
        return true;
      } catch (e) {
        why = _apiMessage(e, couldNotSave);
        return false;
      }
    });
    if (!mounted) return;
    if (!ok) {
      setState(() => failure = why);
      return;
    }
    ref.invalidate(partiesProvider);
    showAppToast(context, 'Customer added');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AppSheet(
        title: 'Add customer',
        busy: saving,
        isDirty: () => [_name, _phone, _gstin].any((c) => c.text.isNotEmpty),
        footer: footer(onSave: _save),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            at(
              'name',
              AppTextField(
                label: 'Name',
                controller: _name,
                focusNode: focusOf('name'),
                autofocus: true,
                capitalization: TextCapitalization.words,
                error: errors['name'],
                onChanged: changed('name'),
              ),
            ),
            fieldGap,
            at(
              'phone',
              AppTextField(
                label: 'Mobile',
                controller: _phone,
                focusNode: focusOf('phone'),
                optional: true,
                prefix: '+91 ',
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                error: errors['phone'],
                onChanged: changed('phone'),
              ),
            ),
            const SizedBox(height: 4),
            MoreDetails(open: _showMore, onTap: () => setState(() => _showMore = !_showMore)),
            if (_showMore)
              at(
                'gstin',
                AppTextField(
                  label: 'GSTIN',
                  controller: _gstin,
                  focusNode: focusOf('gstin'),
                  optional: true,
                  capitalization: TextCapitalization.characters,
                  maxLength: 15,
                  textInputAction: TextInputAction.done,
                  error: errors['gstin'],
                  onChanged: changed('gstin'),
                ),
              ),
          ],
        ),
      );
}
