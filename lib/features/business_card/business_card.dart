import 'package:flutter/material.dart';

/// Card colours, matching the web app (fiscora-web/lib/card.ts).
enum CardColours {
  navy('Navy', Color(0xFF0D1B3E), Color(0xFF1E3A7A), Colors.white, Color(0xFFC3CCE0)),
  blue('Blue', Color(0xFF1D4FAE), Color(0xFF2F6BD0), Colors.white, Color(0xFFDCE7FB)),
  green('Green', Color(0xFF0D5C37), Color(0xFF1A7A4A), Colors.white, Color(0xFFD3EADD)),
  maroon('Maroon', Color(0xFF6B1524), Color(0xFF9A2236), Colors.white, Color(0xFFF3D6DB)),
  light('Light', Colors.white, Color(0xFFEEF1F8), Color(0xFF0D1B3E), Color(0xFF5B6480));

  const CardColours(this.label, this.from, this.to, this.text, this.muted);
  final String label;
  final Color from, to, text, muted;

  static CardColours parse(Object? v) => values.firstWhere((t) => t.name == v, orElse: () => navy);
}

/// The user's digital visiting card (GET/PUT /business-card).
class BusinessCard {
  final String? name, title, businessName, tagline, phone, email, website, address, upiId, gstin;
  final CardColours theme;
  final bool isPublic;

  /// Public link, or null when it is off (or the server has no web address set).
  final String? url;

  /// False for a draft the server filled in from the business profile.
  final bool saved;

  const BusinessCard({
    this.name,
    this.title,
    this.businessName,
    this.tagline,
    this.phone,
    this.email,
    this.website,
    this.address,
    this.upiId,
    this.gstin,
    this.theme = CardColours.navy,
    this.isPublic = false,
    this.url,
    this.saved = true,
  });

  factory BusinessCard.fromJson(Map<String, dynamic> j) {
    String? s(String key) {
      final v = j[key];
      return v is String && v.trim().isNotEmpty ? v.trim() : null;
    }

    return BusinessCard(
      name: s('name'),
      title: s('title'),
      businessName: s('businessName'),
      tagline: s('tagline'),
      phone: s('phone'),
      email: s('email'),
      website: s('website'),
      address: s('address'),
      upiId: s('upiId'),
      gstin: s('gstin'),
      theme: CardColours.parse(j['theme']),
      isPublic: j['isPublic'] == true,
      url: s('url'),
      saved: j['saved'] == true,
    );
  }

  String get heading => name ?? businessName ?? 'Your name';

  /// vCard 3.0 contact, the same as the web app's buildVCard.
  String toVCard() {
    String e(String v) => v
        .replaceAll('\\', '\\\\')
        .replaceAll(RegExp(r'\r\n?|\n'), '\\n')
        .replaceAllMapped(RegExp('[,;]'), (m) => '\\${m[0]}');
    final words = (name ?? '').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final last = words.length > 1 ? words.removeLast() : '';
    final note = [tagline, url].nonNulls.join('\n');
    return [
      'BEGIN:VCARD',
      'VERSION:3.0',
      'N:${e(last)};${e(words.join(' '))};;;',
      'FN:${e(heading)}',
      if (businessName != null) 'ORG:${e(businessName!)}',
      if (title != null) 'TITLE:${e(title!)}',
      if (phone != null) 'TEL;TYPE=CELL:+91$phone',
      if (email != null) 'EMAIL;TYPE=INTERNET:${e(email!)}',
      if (website != null) 'URL:${e(website!)}',
      if (address != null) 'ADR;TYPE=WORK:;;${e(address!)};;;;',
      if (note.isNotEmpty) 'NOTE:${e(note)}',
      'END:VCARD',
      '',
    ].join('\r\n');
  }

  /// Plain text for WhatsApp and the like.
  String toShareText() => [
        heading,
        if (title != null) title,
        if (name != null && businessName != null) businessName,
        if (tagline != null) tagline,
        if (phone != null) '+91 $phone',
        if (email != null) email,
        if (website != null) website,
        if (address != null) address,
        if (url != null) '\n$url',
      ].join('\n');
}
