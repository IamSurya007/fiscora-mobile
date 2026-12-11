import '../../features/accounts/models/account_model.dart';
import 'sms_parser_service.dart';

/// Reads payment notifications from UPI apps.
///
/// Banks stop SMS alerts for small payments from 2027, but UPI apps still
/// notify every payment. The texts are short and app-specific, for example:
///   "Paid ₹120 to Ramesh Stores"           (debit)
///   "You sent ₹50 to chaiwala@ybl"          (debit)
///   title "Ramesh Kumar", "Paid you ₹200"   (credit)
///   "Received ₹500 from Anita"              (credit)
/// Anything that is not a completed payment (requests, reminders, offers,
/// failures) is ignored.
class PaymentNotificationParser {
  PaymentNotificationParser._();

  /// Package name -> app name. Only these apps' notifications are read.
  static const apps = <String, String>{
    'com.google.android.apps.nbu.paisa.user': 'Google Pay',
    'com.phonepe.app': 'PhonePe',
    'net.one97.paytm': 'Paytm',
    'in.org.npci.upiapp': 'BHIM',
    'com.dreamplug.androidapp': 'CRED',
    'com.naviapp': 'Navi',
    'com.mobikwik_new': 'MobiKwik',
  };

  static String appName(String packageName) => apps[packageName] ?? 'UPI app';

  /// Sender recorded for a notification, e.g. "app:com.phonepe.app".
  static String senderFor(String packageName) => 'app:$packageName';

  // Not a completed payment, or a reward rather than money moved.
  static const _ignore = [
    'request', 'requested', 'reminder', 'pending', 'processing', 'in progress',
    'initiated', 'will be', 'is due', 'due on', 'due date', 'due today', 'overdue',
    'expir', 'autopay set', 'mandate',
    'cashback', 'reward', 'scratch', 'you won', "you've won", 'offer', 'coupon',
    'earn ', 'get ₹', 'get rs', 'recharge now', 'pay now', 'split',
  ];

  // A failed payment moved no money, but "refund for failed payment ...
  // credited" did: that one is kept.
  static final _failed = RegExp(r'\b(?:failed|declined|unsuccessful)\b');
  static final _refund = RegExp(r'\b(?:refund|refunded|reversed|credited)\b');

  static final _paidYou = RegExp(r'\b(?:paid|sent)\s+you\b');
  static final _debitTo = RegExp(
    r'\b(?:to|at)\s+(.+?)(?=\s+(?:on|via|using|from|for|with|ref|upi)\b|[.!,\n|•]|$)',
    caseSensitive: false,
  );
  static final _creditFrom = RegExp(
    r'\bfrom\s+(.+?)(?=\s+(?:on|via|using|to|for|in|into|ref|upi)\b|[.!,\n|•]|$)',
    caseSensitive: false,
  );
  static final _nameBeforePaidYou = RegExp(r'^(.+?)\s+(?:has\s+)?(?:paid|sent)\s+you\b', caseSensitive: false);
  // Titles that describe the event rather than name the other party.
  static final _genericTitle = RegExp(
    r'₹|\d|\b(?:payment|paid|sent|received|money|success|successful|transaction|debited|credited|upi|google pay|phonepe|paytm|bhim|cred|navi|mobikwik)\b',
    caseSensitive: false,
  );

  /// The transaction in a notification from [packageName], or null.
  static ParsedSms? parse({
    required String packageName,
    required String title,
    required String text,
    required DateTime postedAt,
  }) {
    if (!apps.containsKey(packageName)) return null;
    final t = title.trim();
    final x = text.trim();
    if (x.isEmpty && t.isEmpty) return null;
    final combined = [t, x].where((s) => s.isNotEmpty).join('\n');
    final lower = combined.toLowerCase();

    if (_ignore.any(lower.contains)) return null;
    if (_failed.hasMatch(lower) && !_refund.hasMatch(lower)) return null;
    if (!_refund.hasMatch(lower) && SmsParserService.isNonTransaction(lower)) return null;

    final bool isDebit;
    if (_paidYou.hasMatch(lower)) {
      isDebit = false;
    } else {
      final direction = SmsParserService.detectDirection(lower);
      if (direction == null) return null;
      isDebit = direction;
    }

    final amount = SmsParserService.extractTransactionAmount(combined);
    if (amount == null) return null;

    final merchant = _counterparty(t, x, isDebit: isDebit);

    // Some apps name the account ("from HDFC Bank ••1234"); bullets mask digits.
    final masked = combined.replaceAll('•', 'x');
    final bankName = SmsParserService.detectBankName('', masked);
    final snippet = SmsParserService.extractOwnAccountSnippet(masked, isDebit: isDebit);
    final accountType = lower.contains('wallet') ? AccountType.wallet : AccountType.bank_account;

    return ParsedSms(
      amount: amount,
      merchant: merchant,
      account: snippet.isNotEmpty ? '$bankName ($snippet)' : (bankName != 'Bank' ? bankName : 'Bank Account'),
      bankName: bankName,
      accountSnippet: snippet,
      accountType: accountType,
      isDebit: isDebit,
      date: postedAt,
      body: combined,
      sender: senderFor(packageName),
      sentAtMs: postedAt.millisecondsSinceEpoch,
      origin: ParsedSms.originNotification,
    );
  }

  static String _counterparty(String title, String text, {required bool isDebit}) {
    String? found;
    for (final source in [text, title]) {
      if (source.isEmpty) continue;
      final m = isDebit
          ? _debitTo.firstMatch(source)
          : (_creditFrom.firstMatch(source) ?? _nameBeforePaidYou.firstMatch(source));
      final name = m?.group(1)?.trim();
      if (name != null && name.isNotEmpty && !RegExp(r'\byour\b', caseSensitive: false).hasMatch(name)) {
        found = name;
        break;
      }
    }
    // Chat-style notifications put the other party in the title:
    // title "Ramesh Kumar", text "Paid you ₹200".
    if (found == null && title.isNotEmpty && !_genericTitle.hasMatch(title)) found = title;
    return _clean(found);
  }

  static String _clean(String? raw) {
    if (raw == null) return 'Unknown Merchant';
    var s = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.contains('@')) s = s.split('@').first;
    s = s.replaceAll(RegExp(r'[^\p{L}\p{N} .&\-]', unicode: true), '').trim();
    if (s.isEmpty || s.length > 40) return 'Unknown Merchant';
    return s
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
        .join(' ');
  }
}
