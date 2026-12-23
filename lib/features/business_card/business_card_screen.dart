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

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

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
      if (mounted) _say(_message(e, 'Could not change sharing. Try again.'));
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
      if (mounted) _say('Could not share the contact.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(businessCardProvider);
    final card = async.valueOrNull;
    return Scaffold(
      backgroundColor: AppColors.pageBackground,
      appBar: AppBar(
        title: Text('Business card', style: AppTextStyles.h2),
        backgroundColor: AppColors.pageBackground,
        elevation: 0,
        actions: [
          if (card != null && card.saved)
            IconButton(tooltip: 'Edit card', icon: const Icon(Icons.edit_rounded), onPressed: () => _edit(card)),
        ],
      ),
      body: card != null
          ? _body(card)
          : async.hasError
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_message(async.error!, 'Could not load your card.'),
                            style: AppTextStyles.bodyMedium, textAlign: TextAlign.center),
                        const SizedBox(height: AppSpacing.md),
                        OutlinedButton(
                          onPressed: () => ref.invalidate(businessCardProvider),
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : const Center(child: CircularProgressIndicator(color: AppColors.accent)),
    );
  }

  Widget _body(BusinessCard card) {
    final link = card.url;
    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, AppSpacing.sm, AppSpacing.screenPadding, 40),
      children: [
        BusinessCardFace(card: card),
        const SizedBox(height: AppSpacing.lg),
        if (!card.saved) ...[
          Text(
            'We started this from your business profile. Add your details and save to get your QR code.',
            style: AppTextStyles.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton(onPressed: () => _edit(card), child: const Text('Set up my card')),
        ] else ...[
          Center(
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: QrImageView(
                data: link ?? card.toVCard(),
                size: 208,
                padding: EdgeInsets.zero,
                semanticsLabel: 'QR code for your business card',
                errorStateBuilder: (_, __) => Center(
                  child: Text('Too much text for a QR code. Shorten your card.',
                      style: AppTextStyles.caption, textAlign: TextAlign.center),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            link != null ? 'Scan to open your card' : 'Scan to save your contact. No internet needed.',
            style: AppTextStyles.caption,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => Share.share(card.toShareText(), subject: card.heading),
                  icon: const Icon(Icons.share_rounded, size: 18),
                  label: const Text('Share', maxLines: 1),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _shareContact(card),
                  icon: const Icon(Icons.contact_page_rounded, size: 18),
                  label: const Text('Contact', maxLines: 1),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Material(
            color: AppColors.cardSurface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
              side: const BorderSide(color: AppColors.borderLight),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                SwitchListTile(
                  title: Text('Share with a link', style: AppTextStyles.h3),
                  subtitle: Text(
                    'Anyone with the link can see everything on this card. Your accounts and transactions stay private.',
                    style: AppTextStyles.caption,
                  ),
                  activeTrackColor: AppColors.accent,
                  value: card.isPublic,
                  onChanged: _busy ? null : _setPublic,
                ),
                if (link != null)
                  ListTile(
                    title: Text(link, style: AppTextStyles.caption),
                    trailing: const Icon(Icons.copy_rounded, size: 18),
                    onTap: () async {
                      await Clipboard.setData(ClipboardData(text: link));
                      if (mounted) _say('Link copied');
                    },
                  )
                else if (card.isPublic)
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
    final muted = AppTextStyles.bodySmall.copyWith(color: t.muted);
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
        borderRadius: BorderRadius.circular(AppSpacing.largeRadius),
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
          if (card.phone != null) row(Icons.phone_rounded, '+91 ${card.phone}'),
          if (card.email != null) row(Icons.mail_rounded, card.email!),
          if (card.website != null)
            row(Icons.language_rounded, card.website!.replaceFirst(RegExp(r'^https?://(www\.)?'), '').replaceFirst(RegExp(r'/$'), '')),
          if (card.address != null) row(Icons.place_rounded, card.address!),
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
          _error = _message(e, 'Could not save your card. Try again.');
        });
      }
    }
  }

  Widget _field(String key, String label, int max,
      {TextInputType? type, String? hint, String? helper, TextCapitalization caps = TextCapitalization.none}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: TextField(
        controller: _fields[key],
        keyboardType: type,
        textCapitalization: caps,
        inputFormatters: [LengthLimitingTextInputFormatter(max)],
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: helper,
          helperMaxLines: 2,
          filled: true,
          fillColor: AppColors.cardSurface,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppSpacing.chipRadius)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const words = TextCapitalization.words;
    return Scaffold(
      backgroundColor: AppColors.pageBackground,
      appBar: AppBar(
        title: Text('Edit card', style: AppTextStyles.h2),
        backgroundColor: AppColors.pageBackground,
        elevation: 0,
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.screenPadding),
              children: [
                _field('name', 'Your name', 80, caps: words),
                _field('title', 'Role', 80, hint: 'Owner', caps: words),
                _field('businessName', 'Business name', 120, caps: words),
                _field('tagline', 'What you do', 160, caps: TextCapitalization.sentences),
                _field('phone', 'Mobile', 16, type: TextInputType.phone),
                _field('email', 'Email', 160, type: TextInputType.emailAddress),
                _field('website', 'Website', 200, type: TextInputType.url, hint: 'yourshop.in'),
                _field('address', 'Address', 300, caps: words),
                _field('upiId', 'UPI ID', 100,
                    type: TextInputType.emailAddress, hint: 'name@bank', helper: 'Lets people pay you from your card link. Leave empty to hide it.'),
                _field('gstin', 'GSTIN', 15, caps: TextCapitalization.characters, helper: 'Leave empty to hide it.'),
                Text('Colour', style: AppTextStyles.label),
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in CardColours.values)
                      ChoiceChip(
                        avatar: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: t.from,
                            border: Border.all(color: AppColors.borderLight),
                          ),
                          child: const SizedBox.square(dimension: 18),
                        ),
                        showCheckmark: false,
                        label: Text(t.label),
                        selected: _theme == t,
                        onSelected: (_) => setState(() => _theme = t),
                      ),
                  ],
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, AppSpacing.sm, AppSpacing.screenPadding, AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                      child: Text(_error!, style: AppTextStyles.bodySmall.copyWith(color: AppColors.expenseRed)),
                    ),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving…' : 'Save card'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
