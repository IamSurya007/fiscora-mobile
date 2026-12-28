import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/constants/app_text_styles.dart';
import '../../core/providers/repository_providers.dart';
import '../../core/widgets/app_controls.dart';
import '../../core/widgets/app_dialogs.dart';
import '../../core/widgets/app_fields.dart';
import '../../core/widgets/page_parts.dart';
import '../../core/widgets/section_card.dart';
import 'business_card.dart';

/// Kept on the server, so loading and editing need a connection.
final businessCardProvider = FutureProvider.autoDispose<BusinessCard>((ref) async {
  final res = await ref.read(syncApiClientProvider).dio.get('/business-card');
  return BusinessCard.fromJson(Map<String, dynamic>.from(res.data as Map));
});

String _message(Object e, String fallback) {
  if (e is DioException) {
    if (e.response == null) return "You're offline. Connect to the internet and try again.";
    final data = e.response!.data;
    final msg = data is Map ? data['message'] : null;
    if (e.response!.statusCode == 400) {
      if (msg is String) return msg;
      if (msg is List && msg.isNotEmpty) return '${msg.first}';
    }
  }
  return fallback;
}

/// Digital visiting card: show the QR code, share it, or edit it.
class BusinessCardScreen extends ConsumerStatefulWidget {
  const BusinessCardScreen({super.key});

  @override
  ConsumerState<BusinessCardScreen> createState() => _BusinessCardScreenState();
}

class _BusinessCardScreenState extends ConsumerState<BusinessCardScreen> {
  bool _busy = false;

  void _say(String text) => showAppToast(context, text);

  Future<void> _edit(BusinessCard card) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => EditBusinessCardScreen(card: card)),
    );
    if (saved == true) ref.invalidate(businessCardProvider);
  }

  Future<void> _setPublic(bool on) async {
    setState(() => _busy = true);
    try {
      await ref.read(syncApiClientProvider).dio.put('/business-card', data: {'isPublic': on});
      ref.invalidate(businessCardProvider);
      await ref.read(businessCardProvider.future);
      if (mounted) _say(on ? 'Your card is live' : 'Link turned off');
    } catch (e) {
      if (mounted) _say(_message(e, "Couldn't change sharing. Try again."));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareContact(BusinessCard card) async {
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/business-card.vcf');
      await file.writeAsString(card.toVCard());
      await Share.shareXFiles([XFile(file.path, mimeType: 'text/x-vcard')]);
    } catch (_) {
      if (mounted) _say("Couldn't share the contact. Try again.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(businessCardProvider);
    final card = async.valueOrNull;
    return PushedPage(
      title: 'Business card',
      actions: [
        if (card != null && card.saved)
          IconButton(tooltip: 'Edit card', icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(card)),
      ],
      body: card != null
          ? _body(card)
          : async.hasError
              ? PageMessage.error(
                  title: "Couldn't load your card.",
                  message: _message(async.error!, 'Check your connection.'),
                  onAction: () => ref.invalidate(businessCardProvider),
                )
              : const SkeletonList(rows: 2),
    );
  }

  Widget _body(BusinessCard card) {
    final link = card.url;
    return ListView(
      padding: EdgeInsets.only(top: 4, bottom: pageEnd(context)),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
          child: BusinessCardFace(card: card),
        ),
        const SizedBox(height: AppSpacing.cardGap),
        if (!card.saved)
          PageMessage(
            icon: Icons.contact_page_outlined,
            title: 'Set up your card',
            message: 'We started this from your business profile. Add your details and save to get your QR code.',
            actionLabel: 'Set up my card',
            onAction: () => _edit(card),
            inCard: true,
          )
        else ...[
          AppCard(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              children: [
                QrImageView(
                  data: link ?? card.toVCard(),
                  size: 200,
                  padding: EdgeInsets.zero,
                  semanticsLabel: 'QR code for your business card',
                  errorStateBuilder: (_, __) => Center(
                    child: Text('Too much text for a QR code. Shorten your card.',
                        style: AppTextStyles.caption, textAlign: TextAlign.center),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  link != null ? 'Scan to open your card' : 'Scan to save your contact. No internet needed.',
                  style: AppTextStyles.caption,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Share.share(card.toShareText(), subject: card.heading),
                        child: const Text('Share', maxLines: 1),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _shareContact(card),
                        child: const FittedBox(child: Text('Save contact', maxLines: 1)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.cardGap),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchRow(
                  title: 'Share with a link',
                  caption:
                      'Anyone with the link can see everything on this card. Your accounts and transactions stay private.',
                  value: card.isPublic,
                  onChanged: _busy ? null : _setPublic,
                  horizontalPadding: AppSpacing.cardPadding,
                ),
                if (link != null) ...[
                  const RowDivider(indent: AppSpacing.cardPadding),
                  AppRow(
                    title: link,
                    titleStyle: AppTextStyles.label,
                    titleLines: 2,
                    trailing: IconButton(
                      tooltip: 'Copy link',
                      icon: const Icon(Icons.copy_outlined, size: 20),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: link));
                        if (mounted) _say('Link copied');
                      },
                    ),
                  ),
                ] else if (card.isPublic)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Text('Your card is live. Open Business card in the web app to copy its link.',
                        style: AppTextStyles.caption),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// The card as other people see it.
class BusinessCardFace extends StatelessWidget {
  final BusinessCard card;
  const BusinessCardFace({super.key, required this.card});

  @override
  Widget build(BuildContext context) {
    final t = card.theme;
    final muted = AppTextStyles.label.copyWith(color: t.muted);
    final body = AppTextStyles.bodyMedium.copyWith(color: t.text);
    Widget row(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: t.muted)),
              const SizedBox(width: 8),
              Expanded(child: Text(text, style: body)),
            ],
          ),
        );
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [t.from, t.to], begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(AppSpacing.sheetRadius),
        border: Border.all(color: AppColors.primaryNavy.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (card.name != null && card.businessName != null) Text(card.businessName!, style: muted),
          Text(card.heading, style: AppTextStyles.h1.copyWith(color: t.text)),
          if (card.title != null) Text(card.title!, style: muted),
          if (card.tagline != null) ...[const SizedBox(height: 10), Text(card.tagline!, style: body)],
          const SizedBox(height: AppSpacing.md),
          if (card.phone != null) row(Icons.phone_outlined, '+91 ${card.phone}'),
          if (card.email != null) row(Icons.mail_outlined, card.email!),
          if (card.website != null)
            row(Icons.language_outlined, card.website!.replaceFirst(RegExp(r'^https?://(www\.)?'), '').replaceFirst(RegExp(r'/$'), '')),
          if (card.address != null) row(Icons.place_outlined, card.address!),
          if (card.gstin != null) ...[const SizedBox(height: 10), Text('GSTIN ${card.gstin}', style: muted)],
        ],
      ),
    );
  }
}

class EditBusinessCardScreen extends ConsumerStatefulWidget {
  final BusinessCard card;
  const EditBusinessCardScreen({super.key, required this.card});

  @override
  ConsumerState<EditBusinessCardScreen> createState() => _EditBusinessCardScreenState();
}

class _EditBusinessCardScreenState extends ConsumerState<EditBusinessCardScreen> {
  late final Map<String, TextEditingController> _fields = {
    for (final (key, value) in [
      ('name', widget.card.name),
      ('title', widget.card.title),
      ('businessName', widget.card.businessName),
      ('tagline', widget.card.tagline),
      ('phone', widget.card.phone),
      ('email', widget.card.email),
      ('website', widget.card.website),
      ('address', widget.card.address),
      ('upiId', widget.card.upiId),
      ('gstin', widget.card.gstin),
    ])
      key: TextEditingController(text: value),
  };
  late CardColours _theme = widget.card.theme;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _text(String key) {
    final v = _fields[key]!.text.trim();
    return v.isEmpty ? null : v;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_text('name') == null && _text('businessName') == null) {
      setState(() => _error = 'Add your name or business name');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(syncApiClientProvider).dio.put('/business-card', data: {
        for (final key in _fields.keys) key: _text(key),
        'theme': _theme.name,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = _message(e, "Couldn't save your card. Try again.");
        });
      }
    }
  }

  /// The form as a card, for the preview.
  BusinessCard get _draft => BusinessCard(
        name: _text('name'),
        title: _text('title'),
        businessName: _text('businessName'),
        tagline: _text('tagline'),
        phone: _text('phone'),
        email: _text('email'),
        website: _text('website'),
        address: _text('address'),
        upiId: _text('upiId'),
        gstin: _text('gstin'),
        theme: _theme,
      );

  bool get _dirty {
    final card = widget.card;
    final opened = [
      card.name, card.title, card.businessName, card.tagline, card.phone, //
      card.email, card.website, card.address, card.upiId, card.gstin,
    ];
    return _theme != card.theme || _fields.keys.indexed.any((f) => _text(f.$2) != opened[f.$1]);
  }

  Future<void> _askToLeave() async {
    final ok = await confirmDialog(
      context,
      title: 'Discard changes?',
      message: 'What you changed on this card will be lost.',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep editing',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  Widget _field(String key, String label, int max,
          {TextInputType? type, String? hint, String? helper, TextCapitalization caps = TextCapitalization.none}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: AppTextField(
          label: label,
          controller: _fields[key]!,
          keyboardType: type,
          capitalization: caps,
          hint: hint,
          helper: helper,
          formatters: [LengthLimitingTextInputFormatter(max)],
          onChanged: (_) => setState(() => _error = null),
        ),
      );

  @override
  Widget build(BuildContext context) {
    const words = TextCapitalization.words;
    return PopScope(
      canPop: _saving || !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _askToLeave();
      },
      child: PushedPage(
        title: 'Edit card',
        body: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, 4, AppSpacing.screenPadding, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    BusinessCardFace(card: _draft),
                    const SizedBox(height: 20),
                    LabeledField(
                      label: 'Colour',
                      child: Wrap(
                        spacing: 8,
                        children: [
                          for (final t in CardColours.values)
                            AppChip(label: t.label, selected: _theme == t, onTap: () => setState(() => _theme = t)),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _field('name', 'Your name', 80, caps: words),
                    _field('title', 'Role', 80, hint: 'Owner', caps: words),
                    _field('businessName', 'Business name', 120, caps: words),
                    _field('tagline', 'What you do', 160, caps: TextCapitalization.sentences),
                    _field('phone', 'Mobile', 16, type: TextInputType.phone),
                    _field('email', 'Email', 160, type: TextInputType.emailAddress),
                    _field('website', 'Website', 200, type: TextInputType.url, hint: 'yourshop.in'),
                    _field('address', 'Address', 300, caps: words),
                    _field('upiId', 'UPI ID', 100,
                        type: TextInputType.emailAddress,
                        hint: 'name@bank',
                        helper: 'Lets people pay you from your card link. Leave empty to hide it.'),
                    _field('gstin', 'GSTIN', 15,
                        caps: TextCapitalization.characters, helper: 'Leave empty to hide it.'),
                  ],
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error != null) ...[FormError(_error!), const SizedBox(height: 8)],
                    SaveButton(label: 'Save', onPressed: _save, busy: _saving),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
