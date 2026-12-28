import '../repositories/i_account_repository.dart';
import '../../features/accounts/models/account_model.dart';
import 'sms_parser_service.dart';

/// Picks the account a parsed SMS belongs to.
///
/// A new account is created only when the SMS names both the bank and the
/// user's own account digits ("HDFC Bank (xx1234)"). Anything vaguer goes to
/// a matching account the user already has, or to one "Unassigned" bucket
/// the user can sort from the review inbox. Creating an account for every
/// SMS that mentioned a bank or a masked number produced accounts the user
/// never had (the payee's account, a masked phone number, a bank merely
/// named in the text).
class SmsAccountResolver {
  final IAccountRepository _accountRepo;

  SmsAccountResolver(this._accountRepo);

  /// Holds SMS transactions whose account could not be identified. Same id as
  /// the server's fallback account, so the two merge on sync.
  static const unassignedId = 'default_bank';
  static const unassignedName = 'Unassigned (from SMS)';

  /// Stable id of the account an SMS with [bank] and [snippet] would create.
  static String idFor(String bank, String snippet) =>
      'sms_acc_${bank.replaceAll(' ', '_').toLowerCase()}_${snippet.replaceAll(RegExp(r'\D'), '')}';

  static final _digitRuns = RegExp(r'\d{3,4}');

  /// The account the user already has for [sms], or null. Creates nothing.
  Future<String?> findAccountId(ParsedSms sms) async {
    final match = await _match(sms);
    return match.removed ? null : match.id;
  }

  Future<({String? id, bool removed})> _match(ParsedSms sms) async {
    final bankKnown = _bankKnown(sms);
    final digits = _digitsOf(sms);
    final accounts = await _accountRepo.getAccounts();

    if (bankKnown && digits.isNotEmpty) {
      final accId = idFor(sms.bankName, sms.accountSnippet);
      // 1. The account this SMS would have created (stable across installs).
      if (accounts.any((a) => a.id == accId)) return (id: accId, removed: false);
    }

    // 2. Same last digits. Some banks mask the same account as xx234 and
    //    xx1234, so a 3-digit snippet matches the end of a 4-digit one.
    if (digits.isNotEmpty) {
      bool sameDigits(Account a) => _digitRuns
          .allMatches('${a.name} ${a.institution}')
          .any((m) => m.group(0) == digits || (digits.length == 3 && m.group(0)!.endsWith(digits)));
      final matches = accounts.where(sameDigits).toList();
      final sameBank = matches.where((a) => _sameBank(a, sms.bankName)).toList();
      if (sameBank.length == 1) return (id: sameBank.first.id, removed: false);
      // The user removed this account and has not added it again: don't bring
      // it back.
      if (bankKnown && await _accountRepo.isRemoved(idFor(sms.bankName, sms.accountSnippet))) {
        return (id: null, removed: true);
      }
      if (matches.length == 1 && !bankKnown) return (id: matches.first.id, removed: false);
    }

    // 3. Same bank, when the SMS did not reveal the account digits and the
    //    user has exactly one account there.
    if (digits.isEmpty && bankKnown) {
      final sameBank = accounts.where((a) => _sameBank(a, sms.bankName) && a.type == sms.accountType).toList();
      if (sameBank.length == 1) return (id: sameBank.first.id, removed: false);
    }
    return (id: null, removed: false);
  }

  static bool _bankKnown(ParsedSms sms) =>
      sms.bankName.isNotEmpty && sms.bankName != 'Bank' && sms.bankName != 'Bank Account';

  static String _digitsOf(ParsedSms sms) => sms.accountSnippet.replaceAll(RegExp(r'\D'), '');

  /// Returns the account id for [sms], or null when the SMS belongs to an
  /// account the user removed (its transactions are then not imported).
  Future<String?> resolveAccountId(ParsedSms sms) async {
    final match = await _match(sms);
    if (match.removed) return null;
    if (match.id != null) return match.id;

    // 4. Bank and own digits both known: a genuinely new account.
    if (_bankKnown(sms) && _digitsOf(sms).isNotEmpty) {
      final account = Account(
        id: idFor(sms.bankName, sms.accountSnippet),
        name: '${sms.bankName} (${sms.accountSnippet})',
        type: sms.accountType,
        institution: sms.bankName,
        currentBalance: 0.0,
        colorValue: sms.accountType.defaultColor.toARGB32(),
        createdAt: DateTime.now(),
      );
      await _accountRepo.addAccount(account);
      return account.id;
    }

    // 5. Not enough to tell: the single Unassigned bucket. If the user removed
    //    it, use their main account instead so the transaction isn't lost.
    final accounts = await _accountRepo.getAccounts();
    if (!accounts.any((a) => a.id == unassignedId)) {
      if (await _accountRepo.isRemoved(unassignedId)) {
        final main = accounts.where((a) => !a.isCreditCard).firstOrNull;
        return main?.id;
      }
      await _accountRepo.addAccount(Account(
        id: unassignedId,
        name: unassignedName,
        type: AccountType.bank_account,
        currentBalance: 0.0,
        colorValue: AccountType.other.defaultColor.toARGB32(),
        createdAt: DateTime.now(),
      ));
    }
    return unassignedId;
  }

  static bool _sameBank(Account a, String bank) {
    if (bank.isEmpty || bank == 'Bank') return false;
    final b = bank.toLowerCase().replaceAll(' bank', '');
    return a.institution.toLowerCase().contains(b) || a.name.toLowerCase().contains(b);
  }
}
