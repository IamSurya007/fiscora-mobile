import 'package:fiscora/features/business_card/business_card.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('writes the same contact file as the web app', () {
    const card = BusinessCard(
      name: 'Asha Devi Rao', title: 'Owner', businessName: 'Rao, Sons; Co', tagline: 'Fresh daily', phone: '9876543210',
      email: 'a@rao.in', website: 'https://rao.in/', address: '1 Main Rd\nHubli', url: 'https://x.test/c/1',
    );
    expect(card.toVCard().split('\r\n'), [
      'BEGIN:VCARD', 'VERSION:3.0', 'N:Rao;Asha Devi;;;', 'FN:Asha Devi Rao', r'ORG:Rao\, Sons\; Co', 'TITLE:Owner',
      'TEL;TYPE=CELL:+919876543210', 'EMAIL;TYPE=INTERNET:a@rao.in', 'URL:https://rao.in/',
      r'ADR;TYPE=WORK:;;1 Main Rd\nHubli;;;;', r'NOTE:Fresh daily\nhttps://x.test/c/1', 'END:VCARD', '',
    ]);
  });

  test('a line break cannot add fields', () {
    final lines = const BusinessCard(name: 'A\r\nTEL:000').toVCard().split(RegExp(r'[\r\n]+'));
    expect(lines.where((l) => l.startsWith('TEL')), isEmpty);
  });

  test('reads a draft and survives unknown values', () {
    final c = BusinessCard.fromJson({'name': ' ', 'businessName': 'Rao Traders', 'theme': 'neon', 'saved': false});
    expect((c.name, c.heading, c.theme, c.isPublic, c.saved, c.url), (null, 'Rao Traders', CardColours.navy, false, false, null));
  });
}
