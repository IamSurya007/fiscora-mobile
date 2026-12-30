import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sms_inbox/flutter_sms_inbox.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../features/accounts/models/account_model.dart';
import 'payment_notification_parser.dart';
import 'sms_dedup.dart';

/// Prefilled transaction details extracted from SMS.
class ParsedSms {
  final double amount;
  final String merchant;
  final String account;
  final String bankName;
  final String accountSnippet;
  final AccountType accountType;
  final bool isDebit;
  final DateTime date;
  final String body;

  /// Raw sender header, e.g. "VM-HDFCBK".
  final String sender;

  /// Network "sent" timestamp of the SMS in ms (inbox `date_sent` /
  /// PDU `timestampMillis`). Falls back to [date] when unknown.
  final int? sentAtMs;

  /// Where the transaction was read: [originSms] or [originNotification]
  /// (a UPI app's payment notification). Saved as the expense `source`.
  final String origin;

  /// Account balance the bank reported after this transaction ("Avl Bal"),
  /// or null. Never a card's available limit.
  final double? balance;

  /// 12-digit UPI/IMPS reference, or ''. Both sides of one payment share it.
  final String ref;

  /// Id in the native capture queue, when it came from there.
  final String? queueId;

  static const originSms = 'sms';
  static const originNotification = 'notification';

  const ParsedSms({
    required this.amount,
    required this.merchant,
    required this.account,
    this.bankName = 'Bank',
    this.accountSnippet = '',
    this.accountType = AccountType.bank_account,
    required this.isDebit,
    required this.date,
    required this.body,
    this.sender = '',
    this.sentAtMs,
    this.origin = originSms,
    this.balance,
    this.ref = '',
    this.queueId,
  });

  /// Stable, install-independent id for this SMS. Used as the expense id.
  String get dedupKey => SmsDedup.key(
        sender: sender,
        sentAtMs: sentAtMs ?? date.millisecondsSinceEpoch,
        body: body,
      );

  /// Id that builds before the v2 key would have produced.
  String get legacyKey => SmsDedup.legacyKey(
        dateMs: date.millisecondsSinceEpoch,
        amount: amount,
        merchant: merchant,
      );

  ParsedSms withSource({String? sender, int? sentAtMs, String? queueId}) => ParsedSms(
        amount: amount,
        merchant: merchant,
        account: account,
        bankName: bankName,
        accountSnippet: accountSnippet,
        accountType: accountType,
        isDebit: isDebit,
        date: date,
        body: body,
        sender: sender ?? this.sender,
        sentAtMs: sentAtMs ?? this.sentAtMs,
        queueId: queueId ?? this.queueId,
        origin: origin,
        balance: balance,
        ref: ref,
      );

  Map<String, dynamic> toJson() => {
        'amount': amount,
        'merchant': merchant,
        'account': account,
        'bankName': bankName,
        'accountSnippet': accountSnippet,
        'accountType': accountType.name,
        'isDebit': isDebit,
        'date': date.toIso8601String(),
        'body': body,
        'sender': sender,
        'sentAtMs': sentAtMs,
        'origin': origin,
        'balance': balance,
        'ref': ref,
      };
}

class SmsScanException implements Exception {
  final String message;
  SmsScanException(this.message);
  @override
  String toString() => message;
}

/// Service to handle SMS permissions, scanning local SMS inbox, and
/// listening to real-time auto-capture intents from the native BroadcastReceiver.
class SmsParserService {
  static const _channel = MethodChannel('com.surya.fiscora/sms_channel');
  final SmsQuery _query = SmsQuery();

  /// Requests SMS permission (required to scan). Notification permission is
  /// only needed for auto-capture alerts, so it is requested but not required.
  Future<bool> requestPermissions() async {
    final smsStatus = await Permission.sms.request();
    // A denied notification permission must not block scanning.
    Permission.notification.request().ignore();
    return smsStatus.isGranted;
  }

  /// Whether SMS access was refused for good: Android no longer asks, so it can
  /// only be turned on in the system settings.
  Future<bool> isBlocked() => Permission.sms.isPermanentlyDenied;

  /// Messages older than this are only read when they are among the newest
  /// [_alwaysScan]: a busy inbox (OTPs, offers) must not hide last month.
  static const _scanWindow = Duration(days: 180);
  static const _alwaysScan = 500;

  /// Reads up to [limit] of the newest inbox messages and returns the
  /// transactions in them.
  Future<List<ParsedSms>> scanInbox({int limit = 3000}) async {
    final status = await Permission.sms.status;
    if (!status.isGranted) return [];

    try {
      final messages = await _query.querySms(
        kinds: [SmsQueryKind.inbox],
        count: limit,
      );
      final List<ParsedSms> transactions = [];
      final oldest = DateTime.now().subtract(_scanWindow);
      for (final (i, msg) in messages.indexed) {
        final body = msg.body;
        final date = msg.date;
        if (i >= _alwaysScan && date != null && date.isBefore(oldest)) continue;
        final sender = msg.address ?? '';
        if (body != null && _isLikelyTransactionalSender(sender)) {
          final parsed = parseSmsBody(body, date ?? DateTime.now(), sender: sender);
          if (parsed != null) {
            final sent = msg.dateSent?.millisecondsSinceEpoch;
            transactions.add(parsed.withSource(
              sender: sender,
              sentAtMs: (sent != null && sent > 0) ? sent : date?.millisecondsSinceEpoch,
            ));
          }
        }
      }
      return transactions;
    } catch (e) {
      if (kDebugMode) debugPrint('Reading the SMS inbox failed: $e');
      throw SmsScanException("Couldn't read the messages on this phone. Try again.");
    }
  }

  Future<ParsedSms?> getPendingTransaction() async {
    try {
      final Map<dynamic, dynamic>? pending =
      await _channel.invokeMethod('getPendingTransaction');
      if (pending != null) {
        return _parsePlatformMap(pending);
      }
    } catch (_) {}
    return null;
  }

  Future<List<ParsedSms>> getPendingTransactions() async {
    try {
      final List<dynamic>? pendingList =
          await _channel.invokeListMethod('getPendingTransactions');
      if (pendingList != null && pendingList.isNotEmpty) {
        final List<ParsedSms> results = [];
        for (final item in pendingList) {
          if (item is Map) {
            final id = item['id'];
            if (id is String) _fetchedPendingIds.add(id);
            final parsed = _parsePlatformMap(item);
            if (parsed != null) {
              results.add(parsed.withSource(queueId: id is String ? id : null));
            }
          }
        }
        return results;
      }
    } catch (_) {}

    final single = await getPendingTransaction();
    if (single != null) {
      return [single];
    }
    return [];
  }

  /// Ids of queued items returned by [getPendingTransactions] and not yet acknowledged.
  final Set<String> _fetchedPendingIds = {};

  /// Removes only the queued items this service has already fetched, so an SMS
  /// captured while the batch was being saved stays queued for the next run.
  /// Those in [keep] (could not be saved) stay queued too.
  Future<void> clearPendingTransactions({Set<String> keep = const {}}) async {
    final ids = _fetchedPendingIds.difference(keep).toList();
    if (ids.isEmpty) return;
    try {
      await _channel.invokeMethod('removePendingTransactions', {'ids': ids});
      _fetchedPendingIds.removeAll(ids);
    } catch (_) {}
  }

  /// Whether the user granted Fiscora Notification access (UPI app capture).
  Future<bool> isNotificationAccessGranted() async {
    try {
      return await _channel.invokeMethod<bool>('isNotificationAccessGranted') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the system page where the user grants or revokes Notification access.
  Future<bool> openNotificationAccessSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openNotificationAccessSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Listens to real-time platform channel transactions captured while app is open.
  void setIncomingTransactionListener(void Function(ParsedSms) onCaptured) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onTransactionCaptured') {
        final args = call.arguments;
        if (args is Map) {
          final parsed = _parsePlatformMap(args);
          if (parsed != null) {
            onCaptured(parsed);
          }
        }
      }
    });
  }

  ParsedSms? _parsePlatformMap(Map<dynamic, dynamic> map) {
    int? asInt(dynamic v) =>
        v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
    final sentAtMs = asInt(map['sentAtMs']);
    final receivedAtMs = asInt(map['receivedAtMs']);

    final dateStr = map['date'] as String? ?? '';
    final date = receivedAtMs != null
        ? DateTime.fromMillisecondsSinceEpoch(receivedAtMs)
        : (DateTime.tryParse(dateStr) ?? DateTime.now());
    final body = map['body'] as String? ?? '';
    final sender = map['sender'] as String? ?? '';

    if (map['source'] == ParsedSms.originNotification) {
      return PaymentNotificationParser.parse(
        packageName: map['packageName'] as String? ?? '',
        title: map['title'] as String? ?? '',
        text: map['text'] as String? ?? body,
        postedAt: sentAtMs != null ? DateTime.fromMillisecondsSinceEpoch(sentAtMs) : date,
      );
    }

    // The Dart parser is the source of truth: if it rejects the body (OTP, declined,
    // promo), the native receiver's looser guess is not saved either.
    final parsed = parseSmsBody(body, date, sender: sender);
    return parsed?.withSource(sender: sender, sentAtMs: sentAtMs);
  }

  /// (bank, sender header codes, whole words that name it in a message body).
  static const _banks = <(String, List<String>, List<String>)>[
    ('HDFC Bank', ['HDFC'], ['hdfc']),
    ('ICICI Bank', ['ICICI'], ['icici']),
    ('SBI', ['SBI', 'CBSSBI', 'ATMSBI'], ['sbi', 'state bank of india']),
    ('Axis Bank', ['AXISBK', 'AXISCC', 'AXIS'], ['axis bank']),
    ('Kotak Bank', ['KOTAKB', 'KOTAK'], ['kotak']),
    ('Paytm', ['PAYTMB', 'PYTM', 'PAYTM'], ['paytm']),
    ('Amazon Pay', ['AMZNPY', 'AMAZONP', 'APAY'], ['amazon pay']),
    ('Yes Bank', ['YESBNK', 'YESBK'], ['yes bank']),
    ('IDFC First Bank', ['IDFCFB', 'IDFC'], ['idfc']),
    ('PNB', ['PNBSMS', 'PNB'], ['pnb', 'punjab national bank']),
    ('Bank of India', ['BOIIND', 'BOI'], ['bank of india']),
    ('Union Bank', ['UBOI', 'UNIONB'], ['union bank']),
    ('Canara Bank', ['CANBNK'], ['canara bank']),
    ('Central Bank', ['CENTBK'], ['central bank of india']),
    ('IndusInd Bank', ['INDUSB', 'INDUS'], ['indusind']),
    ('RBL Bank', ['RBLBNK', 'RBL'], ['rbl bank']),
    ('Bank of Baroda', ['BOBTXN', 'BOBSMS', 'BOB'], ['bank of baroda']),
    ('HSBC Bank', ['HSBCIN', 'HSBC'], ['hsbc']),
    ('Federal Bank', ['FEDBNK', 'FEDFIB'], ['federal bank']),
    ('AU Small Finance Bank', ['AUBANK', 'AUBNK'], ['au bank', 'au small finance']),
    ('IDBI Bank', ['IDBIBK', 'IDBI'], ['idbi']),
    ('OneCard', ['ONECRD', 'ONECARD'], ['onecard']),
    ('Indian Bank', ['INDBNK', 'INDBMK'], ['indian bank']),
    ('Indian Overseas Bank', ['IOBCHN', 'IOBBNK', 'IOB'], ['indian overseas bank', 'iob']),
    ('UCO Bank', ['UCOBNK', 'UCO'], ['uco bank']),
    ('Karur Vysya Bank', ['KVBANK', 'KVB'], ['karur vysya', 'kvb']),
    ('Karnataka Bank', ['KARBNK', 'KBLBNK'], ['karnataka bank']),
    ('Bank of Maharashtra', ['MAHABK', 'BOMBNK'], ['bank of maharashtra']),
    ('Bandhan Bank', ['BANDHN', 'BDNSMS'], ['bandhan bank']),
    ('City Union Bank', ['CUBANK', 'CUBLTD'], ['city union bank']),
    ('South Indian Bank', ['SIBSMS', 'SIBANK', 'SIBLTD'], ['south indian bank']),
    ('J&K Bank', ['JKBANK'], ['j&k bank', 'jk bank']),
    ('Standard Chartered', ['SCBANK', 'SCBNK', 'STANCH'], ['standard chartered']),
    ('DBS Bank', ['DBSBNK', 'DBSBK', 'DIGIBK'], ['dbs bank', 'digibank']),
    ('Citi Bank', ['CITIBK', 'CITI'], ['citibank']),
    ('American Express', ['AMEX'], ['american express', 'amex']),
    ('Jupiter', ['JUPITR', 'JTEDGE'], ['jupiter']),
    ('Fi', ['FIBANK', 'FIMONY'], ['fi money']),
    ('Slice', ['SLICEI', 'SLCEIT'], ['slice bank']),
    ('MobiKwik', ['MOBIKW'], ['mobikwik']),
    ('Google Pay', ['GPAY'], ['google pay']),
    ('PhonePe', ['PHONPE'], ['phonepe']),
  ];

  // Same brand, not the bank: insurers, mutual funds and brokers. Their
  // "premium received" SMS repeat a debit the bank already reported.
  static const _notTheBank = [
    'HDFCLI', 'HDFCER', 'HDFCMF', 'HDFCSE', 'ICICIP', 'ICICIL', 'ICICIS', 'ICICID',
    'SBILIF', 'SBIGEN', 'SBIMF', 'KOTAKL', 'KOTAKS', 'KOTAKM', 'AXISMF', 'AXISDI', 'PNBMET',
  ];

  /// The 6-letter entity code of a DLT header ("JM-HDFCBK-S" -> "HDFCBK"),
  /// or the raw sender when it has no prefix.
  static String senderCode(String sender) {
    final parts = sender.toUpperCase().trim().split('-');
    if (parts.length >= 2 && parts[0].length == 2) return parts[1];
    return parts.first;
  }

  /// Bank that sent the SMS, from its header alone, or null.
  static String? bankFromSender(String sender) {
    final code = senderCode(sender);
    if (code.isEmpty || _notTheBank.any(code.startsWith)) return null;
    for (final (name, codes, _) in _banks) {
      if (codes.any(code.startsWith)) return name;
    }
    return null;
  }

  /// The sender header decides. Only when it names no bank is the body read,
  /// and then for whole words: "possibility" is not SBI, and a message from
  /// one bank that mentions another ("transferred to HDFC a/c") is still the
  /// sender's.
  static String detectBankName(String sender, String body) {
    final fromSender = bankFromSender(sender);
    if (fromSender != null) return fromSender;
    // "anita@sbi" says where the payee banks, not who sent the SMS.
    final lower = body.toLowerCase().replaceAll(RegExp(r'\S+@\S+'), ' ');
    for (final (name, _, words) in _banks) {
      if (words.any((w) => RegExp(r'\b' + RegExp.escape(w) + r'\b').hasMatch(lower))) return name;
    }
    return 'Bank';
  }

  /// TRAI's "-P" suffix marks promotional headers; they never carry a real
  /// transaction.
  static bool isPromotionalSender(String sender) =>
      RegExp(r'^[A-Z]{2}-[A-Z0-9]{3,8}-P$').hasMatch(sender.toUpperCase().trim());

  static final _maskedDigits = RegExp(
    r'(?:\b(?:a/c|acct|account|card|ac)\s*(?:no\.?|num\.?|number)?\s*(?:ending(?:\s+(?:in|with))?)?[\s:.\-]*[x*.]*|\bending(?:\s+(?:in|with))?\s*[x*]*|[x*]{2,})(?:(?<=[x*]{2})[0-9]{0,8}?|)([0-9]{3,4})\b',
    caseSensitive: false,
  );

  // Words just before a masked number that tie it to something other than
  // the user's own account. Shared by both directions: phone numbers and
  // references.
  static const _notAnAccount =
      r'mob(?:ile)?(?:\s*no)?|ph(?:one)?(?:\s*no)?|ref(?:erence)?(?:\s*no)?|rrn|upi\s*ref(?:\s*no)?|txn\s*id|utr';
  // The other party: the payee of a debit, the payer of a credit. Up to three
  // plain words may sit in between ("to HDFC Bank A/c XX9876").
  static final _payeeBefore = RegExp(
    '\\b(?:to|beneficiary|benef|payee|in favou?r of|$_notAnAccount)\\W*(?:(?!from\\b|by\\b|via\\b)[a-z]+ +){0,3}(?:a/c|acct|account|ac|card)?\\W*(?:no\\.?)?\\W*\$',
    caseSensitive: false,
  );
  static final _payerBefore = RegExp(
    '\\b(?:from|by|sender|remitter|$_notAnAccount)\\W*(?:(?!to\\b|in\\b|into\\b|your\\b)[a-z]+ +){0,3}(?:a/c|acct|account|ac|card)?\\W*(?:no\\.?)?\\W*\$',
    caseSensitive: false,
  );
  static final _yourBefore = RegExp(r'\byour\W*$', caseSensitive: false);
  static final _digit = RegExp(r'\d');
  static final _debitCardBefore = RegExp(r'\b(?:debit|atm)(?:\s*/\s*atm)?\s*(?:card\W*)?$', caseSensitive: false);
  static final _cardBefore = RegExp(r'\b(?:card|cc)\W*(?:no\.?\W*)?$', caseSensitive: false);
  static final _accountBefore = RegExp(r'\b(?:a/c|acct|account|ac)\W*(?:no\.?\W*)?$', caseSensitive: false);

  /// The user's own account or card in [body]: its last digits as "xx1234"
  /// (or '') and, when the word before them says so, what kind it is.
  ///
  /// Masked numbers also appear for the other side of a transfer ("to A/c
  /// XX9876" on a debit, "by A/c XX9876" on a credit), for phone numbers
  /// ("Mob XXXXXX7890") and references. Taking those created accounts the
  /// user never had. "your A/c" wins; otherwise the first masked number not
  /// tied to another party. A debit card's number is not its bank account's,
  /// so it gives no digits, only the kind.
  static ({String snippet, AccountType? type}) _ownAccount(String body, {required bool isDebit}) {
    final otherParty = isDebit ? _payeeBefore : _payerBefore;
    ({String snippet, AccountType? type})? first;
    var debitCard = false;
    for (final m in _maskedDigits.allMatches(body)) {
      // A longer unmasked run ("a/c 123456789") is not a last-4 mask.
      if (m.start > 0 && _digit.hasMatch(body[m.start - 1])) continue;
      final before = body.substring(m.start < 40 ? 0 : m.start - 40, m.start);
      final yours = _yourBefore.hasMatch(before);
      if (!yours && otherParty.hasMatch(before)) continue;

      final label = before + m.group(0)!.replaceFirst(RegExp(r'(?:ending.*|[x*.]*\d+)$', caseSensitive: false), '');
      if (_debitCardBefore.hasMatch(label)) {
        debitCard = true;
        continue;
      }
      final type = _cardBefore.hasMatch(label)
          ? AccountType.credit_card
          : (_accountBefore.hasMatch(label) ? AccountType.bank_account : null);
      final own = (snippet: 'xx${m.group(1)}', type: type);
      if (yours) return own;
      first ??= own;
    }
    return first ?? (snippet: '', type: debitCard ? AccountType.bank_account : null);
  }

  /// Last 3-4 digits of the user's own account or card, as "xx1234", or ''.
  static String extractOwnAccountSnippet(String body, {required bool isDebit}) =>
      _ownAccount(body, isDebit: isDebit).snippet;

  /// Kind of account when the SMS shows no digits to judge by.
  static AccountType _guessAccountType(String lower) {
    if (lower.contains('debit card')) return AccountType.bank_account;
    if (lower.contains('credit card') || lower.contains('cc ending') || lower.contains('charged to card')) {
      return AccountType.credit_card;
    }
    if (lower.contains('wallet') || lower.contains('amazon balance')) return AccountType.wallet;
    return AccountType.bank_account;
  }

  static const _promoPhrases = [
    'pre-approved', 'preapproved', 'pre approved',
    'instant loan', 'apply now', 'apply for card', 'loan offer',
    'credit limit enhance', 'win up to', 'congratulations! you have won',
    'you have won', 'claim your reward', 'click to apply',
    'download the app to claim', 'buy now pay later', 'flat % off',
  ];
  static final _loanAd = RegExp(r'\beligible for\b.{0,40}\b(?:loan|card|offer|limit|emi)\b');

  static const _failedPhrases = [
    'declined', 'has failed', 'transaction failed', 'unsuccessful', 'could not be processed',
  ];
  static const _reminderPhrases = [
    'is due on', 'payment due', 'minimum amount due', 'total amount due', 'has requested',
    'collect request', 'is scheduled',
  ];
  static final _otp = RegExp(r'\b(?:otp|one[ -]time password|verification code)\b');
  static final _moneyRequest =
      RegExp(r'\brequest(?:ed|ing|s)?\b.{0,30}(?:\bmoney\b|\brs\b|\binr\b|₹)|\bon approv(?:ing|al)\b');
  // Only when nothing was debited or credited.
  static final _notice = RegExp(
    r'\b(?:mandate|auto-?pay|standing instruction)\b.{0,120}\b(?:created|registered|set ?up|cancelled|canceled|revoked|approved|activated|modified|paused)\b'
    r'|\bstatement\b.{0,40}\b(?:generated|ready|available|sent)\b'
    r'|\b(?:total|min(?:imum)?) due\b',
    dotAll: true,
  );

  // Money that has not moved: "will be debited", "to be auto-debited",
  // "if any amount is debited", "has not been debited".
  static final _hypothetical = RegExp(
    r'\b(?:will|shall|would|may|can|to)\s+(?:be|get)\s+(?:auto[ -]?)?(?:debited|deducted|charged|credited|reversed|refunded|paid|transferred|sent|received)(?:\s+back)?\b'
    r'|\bif\b[^.\n]{0,60}\b(?:debited|deducted|credited)\b'
    r'|\bnot\s+(?:been\s+)?(?:debited|deducted|credited)\b',
  );

  /// OTPs, declined/failed payments, requests and reminders about future debits.
  static bool isNonTransaction(String lower) {
    if (_otp.hasMatch(lower)) return true;
    final settled = lower.replaceAll(_hypothetical, ' ');
    // "Your failed payment has been refunded" did move money.
    if (!_reversed.hasMatch(settled) && _failedPhrases.any(lower.contains)) return true;
    if (_reminderPhrases.any(lower.contains) || _moneyRequest.hasMatch(lower)) return true;
    return _notice.hasMatch(lower) && !_accountVerb.hasMatch(settled);
  }

  static RegExp _words(List<String> w) => RegExp('\\b(?:${w.map(RegExp.escape).join('|')})\\b');
  static final _strongDebit = _words(['debited', 'debit of', 'debit by', 'deducted', 'dr from', 'dr. from']);
  static final _strongCredit = _words(['credited', 'credit of', 'credit by', 'cr to', 'cr. to']);
  static final _accountVerb = _words(['debited', 'credited', 'debit by', 'credit by', 'dr from', 'dr. from', 'deducted', 'withdrawn', 'spent']);
  static final _reversed = _words(['reversed', 'refunded', 'credited back']);
  static final _creditReversed = RegExp(r'\bcredited\b[^.\n]*\b(?:has been|is|was) reversed\b');
  static final _creditHints =
      RegExp(r'\b(?:refund|refunded|reversed|reversal|received(?!\s+by\b)|deposited)\b');
  static final _cashback = RegExp(r'\b(?:got|earned|added|won)\b[^.\n]*\bcashback\b|\bcashback\b[^.\n]*\b(?:added|earned|processed)\b');
  // HDFC cards paid by UPI say only "Txn Rs.54.00 On HDFC Bank Card 1234".
  static final _debitHints = RegExp(
    r'\b(?:sent|paid|spent|charged|withdrawn|withdrawal|transferred|txnd|txn of|purchase of|payment of|transfer to|money transfer|used at)\b'
    r'|\b(?:txn|transaction)\s+(?:of\s+)?(?:rs|inr|₹)',
  );

  /// true = debit, false = credit, null = no money moved.
  ///
  /// Phrases about money that has not moved ("will be debited") are dropped
  /// first. A reversal is then a credit; otherwise "debited"/"credited" decide
  /// (earliest wins when both appear, e.g. "debited from A/c X and credited to
  /// Y"). Without those, refunds and receipts win over weaker debit words, so
  /// "refund for your payment of" and a card bill's "payment of Rs X received"
  /// are credits. Words match whole, so "prepaid" ≠ "paid".
  static bool? detectDirection(String lower) {
    final text = lower.replaceAll(_hypothetical, ' ');
    if (_reversed.hasMatch(text)) {
      return _creditReversed.hasMatch(text) && !_strongDebit.hasMatch(text);
    }
    final d = _strongDebit.firstMatch(text);
    final c = _strongCredit.firstMatch(text);
    if (d != null && c != null) return d.start < c.start;
    if (d != null) return true;
    if (c != null) return false;
    // "Payment of Rs 499 will be debited" has no other verb of its own.
    if (text != lower && !_accountVerb.hasMatch(text)) return null;
    if (_creditHints.hasMatch(text)) return false;
    final debit = _debitHints.firstMatch(text);
    final cashback = _cashback.firstMatch(text);
    if (debit != null) return cashback == null || debit.start < cashback.start;
    return cashback != null ? false : null;
  }

  static const _num = r'[0-9][0-9,]*(?:\.[0-9]+)?';
  static final _amount = RegExp('(?:(?<![a-z])(?:rs|inr|rupees?)|₹)\\.?\\s*:?\\s*($_num)', caseSensitive: false);
  // "500 INR", "500/-". Not the tail of a masked number or a date.
  static final _amountSuffix = RegExp(
    '(?<![a-z0-9.,*/-])($_num)\\s*(?:(?:rs|inr|rupees?)\\b|₹|/-)',
    caseSensitive: false,
  );
  // SBI writes "debited by 500.0" with no currency at all.
  static final _amountBare = RegExp(
    '\\b(?:debited|credited|withdrawn)\\s+(?:by|for|with|of)\\s+($_num)(?![0-9/-])',
    caseSensitive: false,
  );
  // Labels just before a figure that is not the amount moved.
  static final _balanceLabel = RegExp(
    r'(?:bal(?:ance)?|limit|lmt|outstanding|o/s|\bdue|\bup ?to)[^0-9]{0,12}$',
    caseSensitive: false,
  );

  static double? _toDouble(String? s) => double.tryParse((s ?? '').replaceAll(',', ''));

  /// First amount not labelled as a balance or limit ("Avl Bal Rs 10,000").
  static double? extractTransactionAmount(String body) {
    for (final pattern in [_amount, _amountSuffix, _amountBare]) {
      for (final m in pattern.allMatches(body)) {
        final before = body.substring(m.start < 20 ? 0 : m.start - 20, m.start);
        if (_balanceLabel.hasMatch(before)) continue;
        final value = _toDouble(m.group(1));
        if (value != null && value > 0) return value;
      }
    }
    return null;
  }

  static final _reportedBalance = RegExp(
    '(?:\\b|avl|aval|avail)bal(?:ance)?\\b\\.?(?:(?:(?!limit|lmt)[^.;\\n0-9]|\\d{1,2}[-/][a-z0-9]{2,3}[-/]\\d{2,4}|[x*]+\\d+){0,40}?(?:\\brs|\\binr|₹)\\.?\\s*:?\\s*|\\s*[:\\-]?\\s*)(-?$_num)',
    caseSensitive: false,
  );
  static final _otherBalance = RegExp(r'\b(?:min(?:imum)?|low|maintain|sufficient|cashback|reward)\W+(?:\w+\W+)?$', caseSensitive: false);

  /// Balance the bank says is left in the account, or null.
  static double? extractBalance(String body) {
    for (final m in _reportedBalance.allMatches(body)) {
      final before = body.substring(m.start < 25 ? 0 : m.start - 25, m.start);
      if (_otherBalance.hasMatch(before)) continue;
      return _toDouble(m.group(1));
    }
    return null;
  }

  static final _ref = RegExp(
    r'\b(?:upi|imps|ref(?:erence)?|refno|rrn|utr)\b[^\n]{0,20}?(?<!\d)(\d{12})(?!\d)',
    caseSensitive: false,
  );

  static String extractRef(String body) => _ref.firstMatch(body)?.group(1) ?? '';

  static ParsedSms? parseSmsBody(String body, DateTime smsTime, {String sender = ''}) {
    final lower = body.toLowerCase();
    if (_promoPhrases.any(lower.contains) || _loanAd.hasMatch(lower)) return null;
    if (isNonTransaction(lower)) return null;

    final isDebit = detectDirection(lower);
    if (isDebit == null) return null;

    final amount = extractTransactionAmount(body);
    if (amount == null) return null;

    final bankName = detectBankName(sender, body);
    final own = _ownAccount(body, isDebit: isDebit);

    // Shops, billers and insurers also text "payment of Rs 799 received".
    // The bank reports the same money, so a sender that is not a bank counts
    // only when it speaks about an account like a bank does.
    if (sender.trim().isNotEmpty && bankFromSender(sender) == null) {
      final speaksLikeABank =
          _accountVerb.hasMatch(lower.replaceAll(_hypothetical, ' ')) && (own.snippet.isNotEmpty || bankName != 'Bank');
      if (!speaksLikeABank) return null;
    }

    final type = own.type ?? _guessAccountType(lower);
    return ParsedSms(
      amount: amount,
      merchant: extractMerchant(body, isDebit: isDebit),
      account: own.snippet.isNotEmpty
          ? '$bankName (${own.snippet})'
          : (bankName != 'Bank' ? bankName : 'Bank Account'),
      bankName: bankName,
      accountSnippet: own.snippet,
      accountType: type,
      isDebit: isDebit,
      date: smsTime,
      body: body,
      balance: type == AccountType.credit_card ? null : extractBalance(body),
      ref: extractRef(body),
    );
  }

  static const unknownMerchant = 'Unknown Merchant';

  static final _atm = RegExp(r'\batm\b', caseSensitive: false);
  static final _cashOut = RegExp(r'\b(?:withdrawn|withdrawal|cash wdl)\b', caseSensitive: false);
  static final _vpaWithName = RegExp(r'\S+@\S+\s*\(([^)\n]{2,40})\)');
  // ICICI: "debited for Rs 240 on 14-Nov; BIG BAZAAR credited."
  static final _payeeCredited = RegExp(r';\s*([^;\n]{2,40}?)\s+(?:is\s+)?credited\b', caseSensitive: false);
  // "UPI/P2M/612345678901/SWIGGY", "NEFT Cr-CITI0000001-ACME CORP-SALARY", "Info: ACH*NETFLIX"
  static final _segments = RegExp(
    r'\b(?:(?:upi|neft|imps|rtgs|ach|nach|pos)(?:[ -]*(?:cr|dr))?(?=[-/*])|info\s*:?\s)([^\n.]+)',
    caseSensitive: false,
  );
  static final _segmentCode = RegExp(
    r'^(?:upi|neft|imps|rtgs|ach|nach|pos|p2[amp]|ach d|cr|dr|d|c|mmt|bil|onl|vin|nfs|inf|inft|ecom|debit|credit|mob|mb|\d+|(?=\S*\d)\S{8,})$',
    caseSensitive: false,
  );
  static final _codeWords = RegExp(r'^(?:(?:ach|nach|tp|d|c|dr|cr|si)\s+)+', caseSensitive: false);
  // Axis cards put the shop on its own line under the date.
  static final _lineAfterDate = RegExp(r'^\d{1,2}[-/]\w{2,3}[-/]\d{2,4}\b[^\n]*\n([^\n]+)$', multiLine: true);
  static final _title = RegExp(r'\b(?:mr|mrs|ms|m/s)\b\.?\s*', caseSensitive: false);
  static const _tail =
      r'([^\n;,(]+?)(?=\s+(?:on|dt|dated|ref|refno|via|from|using|upi|avl|avbl|bal|info|if|is|has|was|for|with|through|not|and\s+(?:credited|debited))\b|\.(?:\s|$)|\.(?=[A-Z][A-Za-z])|\s*-\s*[A-Z]{3,}\s*$|[\n;,(]|$)';
  static final _payeeAfter = RegExp(r'\b(?:to|at|towards)\s*:?\s+' + _tail, caseSensitive: false, multiLine: true);
  static final _payerAfter = RegExp(r'\b(?:from|by)\s*:?\s+' + _tail, caseSensitive: false, multiLine: true);
  // Weaker clues: "spent on 14-Nov on MYNTRA", "for NETFLIX". Names only.
  static final _namedAfter = RegExp(r'\b(?:on|for)\s+(?=[A-Z])' + _tail, multiLine: true);
  static final _partyPrefix =
      RegExp(r'^(?:(?:vpa|upi id|merchant|beneficiary|benef|payee)\s+)+', caseSensitive: false);
  static final _notAName = RegExp(
    r"^(?:rs|inr|rupees?|₹|the|this|that|your|you|my|our|any|be|avoid|know|block|call|sms|dispute|report|raise|stop|view|check|download|visit|click|get|pay|approve|clearing|https?|www|upi|neft|imps|rtgs|nach|autopay|mandate|date|bank|cash deposit|insufficient|transaction|transfer|txn|payment|not|mobile|mob|phone|(?:mon|tues|wednes|thurs|fri|satur|sun)day)\b"
    r'|\b(?:a/c|acct|account|ac)\b|\bcard\s*(?:no|ending|[x*]|\d)|https?:|www\.',
    caseSensitive: false,
  );

  /// Name of the other side of the payment, or [unknownMerchant].
  static String extractMerchant(String sms, {required bool isDebit}) {
    final body = sms.replaceAll('\r', '').replaceAll(_title, '');
    if (isDebit && _atm.hasMatch(body) && _cashOut.hasMatch(body)) return 'ATM Withdrawal';

    Iterable<String?> all(RegExp r) => r.allMatches(body).map((m) => m.group(1));
    final candidates = <String?>[
      ...all(_vpaWithName),
      if (isDebit) ...all(_payeeCredited),
      for (final s in all(_segments)) _nameInSegments(s!),
      ...all(isDebit ? _payeeAfter : _payerAfter),
      if (isDebit) ...all(_lineAfterDate),
      // A refund names the shop the way the purchase did.
      if (isDebit || _creditHints.hasMatch(body.toLowerCase())) ...[
        if (!isDebit) ...all(_payeeAfter),
        ...all(_namedAfter),
      ],
    ];
    for (final raw in candidates) {
      final name = _merchantName(raw);
      if (name != null) return name;
    }
    return unknownMerchant;
  }

  static String? _nameInSegments(String s) => s
      .split(RegExp(r'[-/*]'))
      .map((p) => p.trim().replaceFirst(_codeWords, ''))
      .where((p) => p.isNotEmpty && !_segmentCode.hasMatch(p))
      .firstOrNull;

  /// [raw] tidied for display, or null when it is not a name.
  static String? _merchantName(String? raw) {
    var name = (raw ?? '').replaceAll(RegExp(r'\s+'), ' ').trim().replaceFirst(_partyPrefix, '');
    final isVpa = name.contains('@');
    if (isVpa) name = name.split('@').first;
    name = name.replaceAll(RegExp(r"^[^\p{L}\p{N}]+|[^\p{L}\p{N})'!]+$", unicode: true), '');
    if (name.length < 2 || name.length > 40 || _notAName.hasMatch(name)) return null;
    // "to 9215676766" is a helpline; "9876543210@ybl" is a person.
    if (!isVpa && (!RegExp(r'\p{L}{2}', unicode: true).hasMatch(name) || _digit.hasMatch(name[0]) && !name.contains(' '))) {
      return null;
    }
    return name
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
        .join(' ');
  }

  static bool _isLikelyTransactionalSender(String sender) {
    final upper = sender.toUpperCase().trim();
    if (upper.isEmpty) return true;
    if (isPromotionalSender(upper)) return false;

    // Long plain phone numbers are usually not bank DLT headers
    if (RegExp(r'^\+?\d{10,}$').hasMatch(upper)) return false;

    return true;
  }
}
