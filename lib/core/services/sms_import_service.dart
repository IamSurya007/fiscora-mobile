import '../../features/accounts/models/account_model.dart';
import '../../features/categories/models/category.dart';
import '../../features/categories/services/category_resolver.dart';
import '../../features/categories/services/merchant_categorizer.dart';
import '../../features/expenses/models/expense_model.dart';
import '../../features/expenses/models/ledger_rules.dart';
import '../repositories/i_account_repository.dart';
import '../repositories/i_expense_repository.dart';
import 'payment_notification_parser.dart';
import 'sms_account_resolver.dart';
import 'sms_dedup.dart';
import 'sms_parser_service.dart';

/// Turns parsed SMS into expenses. Shared by the inbox scan and live
/// auto-capture so both use the same id, duplicate check and categorisation.
class SmsImportService {
  final IExpenseRepository _expenseRepo;
  final IAccountRepository _accountRepo;

  SmsImportService(this._expenseRepo, this._accountRepo);

  /// Drops SMS that are already stored (including ones the user deleted) and
  /// repeats within [txns].
  Future<List<ParsedSms>> filterNew(List<ParsedSms> txns) async {
    final existingIds = await _expenseRepo.getAllExpenseIds();
    final seen = <String>{};
    final result = <ParsedSms>[];
    for (final txn in txns) {
      final key = txn.dedupKey;
      if (!seen.add(key)) continue;
      if (await _isDuplicate(txn, existingIds)) continue;
      result.add(txn);
    }
    return result;
  }

  /// Keys of [txns] that look like something already saved: a manual entry for
  /// the same amount within a day, or any entry for it within minutes. The
  /// second covers messages whose id no longer matches: ones saved by an old
  /// build and edited since, or copied to a new phone without their sent time.
  /// They may still be separate payments, so the scan offers them unticked
  /// instead of dropping them.
  Future<Set<String>> possibleDuplicates(List<ParsedSms> txns) async {
    final result = <String>{};
    for (final txn in txns) {
      final near = await _expenseRepo.findExpensesNear(
        amount: txn.isDebit ? txn.amount : -txn.amount,
        date: txn.date,
        window: const Duration(days: 1),
      );
      final same = near.any((e) => e.source == 'manual' || e.date.difference(txn.date).abs() <= _sameMoment);
      if (same) result.add(txn.dedupKey);
    }
    return result;
  }

  static const _sameMoment = Duration(minutes: 3);

  /// A UPI app notification and a bank SMS for the same payment arrive
  /// within seconds of each other; this is how far apart they may be.
  static const crossSourceWindow = Duration(minutes: 10);

  /// The saved transaction from the other channel (SMS vs app notification)
  /// that is the same payment as [txn], deleted rows included.
  Future<Expense?> _sameFromOtherSource(ParsedSms txn) async {
    final other = txn.origin == ParsedSms.originNotification ? ParsedSms.originSms : ParsedSms.originNotification;
    final signed = txn.isDebit ? txn.amount : -txn.amount;
    final near = await _expenseRepo.findExpensesNear(amount: signed, date: txn.date, window: crossSourceWindow);
    final matches = near.where((e) => e.source == other).toList()
      ..sort((a, b) => a.date.difference(txn.date).abs().compareTo(b.date.difference(txn.date).abs()));
    return matches.firstOrNull;
  }

  Future<bool> _isDuplicate(ParsedSms txn, Set<String> existingIds) async {
    if (existingIds.contains(txn.dedupKey) || existingIds.contains(txn.legacyKey)) {
      return true;
    }
    if (await _hasSameReference(txn)) return true;
    if (await _sameFromOtherSource(txn) != null) return true;
    if (txn.origin == ParsedSms.originNotification) return false;
    // Rows saved by older builds used an id derived from the (receive) time,
    // amount and merchant, which cannot be recomputed from the inbox exactly.
    // Treat a nearby row with the same amount as a duplicate only when its
    // id proves it came from that legacy SMS scheme; genuine repeat payments
    // (two ₹20 chais) have different v2 ids and are kept.
    final signed = txn.isDebit ? txn.amount : -txn.amount;
    final near = await _expenseRepo.findExpensesNear(amount: signed, date: txn.date);
    return near.any(_isLegacySmsRow);
  }

  static const _refWindow = Duration(days: 2);

  /// The bank reference is kept at the end of the note, where the user can see
  /// and search it.
  static String _refTag(String ref) => 'Ref $ref';

  static String _withRef(String note, String ref) => ref.isEmpty ? note : '$note · ${_refTag(ref)}';

  Future<List<Expense>> _sameReference(ParsedSms txn, {required double amount}) async {
    if (txn.ref.isEmpty) return const [];
    final near = await _expenseRepo.findExpensesNear(amount: amount, date: txn.date, window: _refWindow);
    return near.where((e) => e.note.contains(_refTag(txn.ref))).toList();
  }

  /// Banks sometimes send two messages for one payment, and a transfer between
  /// two own accounts is one row for both.
  Future<bool> _hasSameReference(ParsedSms txn) async {
    final signed = txn.isDebit ? txn.amount : -txn.amount;
    if ((await _sameReference(txn, amount: signed)).isNotEmpty) return true;
    return !txn.isDebit && (await _sameReference(txn, amount: txn.amount)).any((e) => e.transferAccountId.isNotEmpty);
  }

  static bool _isLegacySmsRow(Expense e) {
    final ms = e.date.millisecondsSinceEpoch;
    final amount = e.amount.abs();
    return e.id == SmsDedup.legacyKey(dateMs: ms, amount: amount, merchant: e.merchant) ||
        e.id == SmsDedup.legacyKeyWithPrefix('spendly', dateMs: ms, amount: amount, merchant: e.merchant);
  }

  /// Category for [txn]: the user's merchant rule, then the keyword table,
  /// then the default for debits/credits.
  Future<({CategorySelection selection, bool fromRule})> categorize(ParsedSms txn) async {
    final rule = await _expenseRepo.getMerchantRule(txn.merchant);
    if (rule != null) return (selection: rule, fromRule: true);
    final guessed = MerchantCategorizer.categorize(txn.merchant);
    return (
      selection: guessed ?? CategoryResolver.defaultFor(isCredit: !txn.isDebit),
      fromRule: false,
    );
  }

  // One at a time across the app: the bank SMS and the UPI app's notification
  // for a payment arrive together, and both would pass the duplicate check.
  static Future<void> _last = Future.value();

  /// Saves [txn] unless it is a duplicate. Returns the saved expense, or null.
  Future<Expense?> import(ParsedSms txn, {required String note}) {
    final result = _last.then((_) => _import(txn, note: _withRef(note, txn.ref)));
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// Sets each account to the balance in the newest of [txns] that states one,
  /// unless the user or a later message has set it since. Repairs balances
  /// that drifted because some transactions never came by SMS.
  Future<void> reconcileBalances(List<ParsedSms> txns) async {
    final resolver = SmsAccountResolver(_accountRepo);
    final newest = <String, ParsedSms>{};
    for (final txn in txns) {
      if (txn.balance == null) continue;
      final id = await resolver.findAccountId(txn);
      if (id == null) continue;
      final best = newest[id];
      if (best == null || txn.date.isAfter(best.date)) newest[id] = txn;
    }
    for (final MapEntry(key: id, value: txn) in newest.entries) {
      final account = await _accountRepo.getAccount(id);
      if (account == null || account.isCreditCard) continue;
      await _accountRepo.settleImported(id, at: txn.date, amount: 0, reportedBalance: txn.balance);
    }
  }

  Future<Expense?> _import(ParsedSms txn, {required String note}) async {
    final existingIds = await _expenseRepo.getAllExpenseIds();
    if (await _isDuplicate(txn, existingIds)) {
      await _fillAccountFromSms(txn);
      return null;
    }

    final accountId = await SmsAccountResolver(_accountRepo).resolveAccountId(txn);
    // The SMS belongs to an account the user removed.
    if (accountId == null) return null;
    final (:selection, :fromRule) = await categorize(txn);

    // A credit card bill payment shows up twice: a debit SMS from the bank and
    // a "payment received" SMS from the card. It is one transfer, not spend
    // plus income, so link the two instead of recording both.
    final cardPayment = await _matchCardPayment(txn, accountId);
    if (cardPayment.skip) return null;
    if (cardPayment.upgraded != null) {
      await _settle(accountId, txn);
      return cardPayment.upgraded;
    }
    final merged = await _mergeOwnTransfer(txn, accountId);
    if (merged != null) return merged;
    final reversal = await _isReversalOnSameAccount(txn, accountId);
    final isCardPayment = cardPayment.toCardId != null || cardPayment.cardSide;
    final account = await _accountRepo.getAccount(accountId);

    final expense = Expense(
      id: txn.dedupKey,
      amount: txn.isDebit ? txn.amount : -txn.amount,
      category: '',
      categoryId: isCardPayment ? 'transfers' : selection.categoryId,
      subcategoryId: isCardPayment ? 'transfers.self' : selection.subcategoryId,
      transferAccountId: cardPayment.toCardId ?? '',
      isCountedAsSpend: !isCardPayment && !reversal,
      // Captured automatically: the user confirms it in the review inbox.
      needsReview: true,
      note: note,
      date: txn.date,
      method: txn.accountType == AccountType.credit_card
          ? 'card'
          : (txn.accountType == AccountType.cash ? 'cash' : 'upi'),
      source: txn.origin,
      merchant: txn.merchant,
      accountId: accountId,
      createdAt: DateTime.now(),
      scope: defaultScopeFor(account?.ownership),
    );

    await _expenseRepo.addExpense(expense);
    await _settle(accountId, txn);
    if (cardPayment.toCardId != null) {
      await _accountRepo.settleImported(cardPayment.toCardId!, at: txn.date, amount: -txn.amount);
    }
    return expense;
  }

  Future<void> _settle(String accountId, ParsedSms txn) => _accountRepo.settleImported(
        accountId,
        at: txn.date,
        amount: txn.isDebit ? txn.amount : -txn.amount,
        reportedBalance: txn.balance,
      );

  /// Money moved between two of the user's accounts gives a debit SMS from one
  /// bank and a credit SMS from the other with the same reference. Recorded
  /// separately they inflated both spend and income; here the second one turns
  /// the first into a transfer.
  Future<Expense?> _mergeOwnTransfer(ParsedSms txn, String accountId) async {
    if (accountId == SmsAccountResolver.unassignedId) return null;
    final signed = txn.isDebit ? txn.amount : -txn.amount;
    for (final row in await _sameReference(txn, amount: -signed)) {
      if (row.accountId == accountId || row.accountId == SmsAccountResolver.unassignedId) continue;
      final other = await _expenseRepo.getActiveExpense(row.id);
      if (other == null || other.transferAccountId.isNotEmpty) continue;
      final transfer = other.copyWith(
        amount: txn.amount,
        accountId: txn.isDebit ? accountId : other.accountId,
        transferAccountId: txn.isDebit ? other.accountId : accountId,
        category: '',
        categoryId: 'transfers',
        subcategoryId: 'transfers.self',
        isCountedAsSpend: false,
      );
      await _expenseRepo.updateExpense(transfer);
      await _settle(accountId, txn);
      return transfer;
    }
    return null;
  }

  /// A payment that bounced: the credit carries the debit's reference on the
  /// same account. Neither side is spend or income.
  Future<bool> _isReversalOnSameAccount(ParsedSms txn, String accountId) async {
    if (txn.isDebit) return false;
    for (final row in await _sameReference(txn, amount: txn.amount)) {
      if (row.accountId != accountId) continue;
      final paid = await _expenseRepo.getActiveExpense(row.id);
      if (paid == null) continue;
      if (paid.isCountedAsSpend) await _expenseRepo.updateExpense(paid.copyWith(isCountedAsSpend: false));
      return true;
    }
    return false;
  }

  /// App notifications don't say which bank paid, so their transactions land
  /// in the Unassigned bucket. When the bank SMS for the same payment follows,
  /// move the transaction to the account the SMS names.
  Future<void> _fillAccountFromSms(ParsedSms txn) async {
    if (txn.origin != ParsedSms.originSms) return;
    final match = await _sameFromOtherSource(txn);
    if (match == null || match.accountId != SmsAccountResolver.unassignedId) return;
    final live = await _expenseRepo.getActiveExpense(match.id);
    if (live == null) return; // the user deleted it
    final accountId = await SmsAccountResolver(_accountRepo).resolveAccountId(txn);
    if (accountId == null || accountId == SmsAccountResolver.unassignedId) return;
    final account = await _accountRepo.getAccount(accountId);
    await _expenseRepo.updateExpense(live.copyWith(
      accountId: accountId,
      merchant: live.merchant == SmsParserService.unknownMerchant ? txn.merchant : live.merchant,
      note: live.note.contains('Ref ') ? live.note : _withRef(live.note, txn.ref),
      method: txn.accountType == AccountType.credit_card ? 'card' : live.method,
      scope: live.needsReview ? defaultScopeFor(account?.ownership) : live.scope,
    ));
    await _accountRepo.settleImported(SmsAccountResolver.unassignedId, at: live.date, amount: -live.amount);
    await _settle(accountId, txn);
  }

  /// Note saved on an auto-captured expense.
  static String captureNote(ParsedSms txn) => txn.origin == ParsedSms.originNotification
      ? 'Auto-captured from ${PaymentNotificationParser.appName(txn.sender.replaceFirst('app:', ''))}'
      : 'Auto-captured from SMS';

  static final _cardPaymentWords = RegExp(
    r'\b(?:credit card|card bill|cc bill|cc payment|card payment|payment towards (?:your )?card)\b',
    caseSensitive: false,
  );
  static const _pairWindow = Duration(days: 5);

  /// Recognises both halves of a card bill payment (see [import]).
  Future<({bool skip, Expense? upgraded, String? toCardId, bool cardSide})> _matchCardPayment(
    ParsedSms txn,
    String accountId,
  ) async {
    const none = (skip: false, upgraded: null, toCardId: null, cardSide: false);
    final accounts = await _accountRepo.getAccounts();
    final cards = accounts.where((a) => a.isCreditCard).toList();
    if (cards.isEmpty) return none;

    final from = accounts.where((a) => a.id == accountId).firstOrNull;
    final isCardAccount = from?.isCreditCard ?? txn.accountType == AccountType.credit_card;

    // Card side: money received on the card account.
    if (!txn.isDebit && isCardAccount) {
      final near = await _expenseRepo.findExpensesNear(amount: txn.amount, date: txn.date, window: _pairWindow);
      final alreadyPaid = near.any((e) => e.transferAccountId == accountId);
      if (alreadyPaid) return (skip: true, upgraded: null, toCardId: null, cardSide: false);
      return (skip: false, upgraded: null, toCardId: null, cardSide: true);
    }

    // Bank side: a debit that mentions paying a card.
    if (!txn.isDebit || isCardAccount || !_cardPaymentWords.hasMatch(txn.body)) return none;
    final mentioned = cards.where((c) {
      final last4 = RegExp(r'(\d{4})').allMatches(c.name).map((m) => m.group(1)).toSet();
      return last4.any((d) => d != null && txn.body.contains(d));
    }).toList();
    final card = mentioned.length == 1 ? mentioned.first : (cards.length == 1 ? cards.first : null);
    if (card == null) return none;

    // The card's "payment received" SMS came first: turn it into the full transfer.
    final near = await _expenseRepo.findExpensesNear(amount: -txn.amount, date: txn.date, window: _pairWindow);
    final cardHalf = near
        .where((e) => e.accountId == card.id && e.transferAccountId.isEmpty && e.categoryId == 'transfers')
        .firstOrNull;
    if (cardHalf != null) {
      final upgraded = cardHalf.copyWith(
        amount: txn.amount,
        accountId: accountId,
        transferAccountId: card.id,
        isCountedAsSpend: false,
      );
      await _expenseRepo.updateExpense(upgraded);
      return (skip: false, upgraded: upgraded, toCardId: card.id, cardSide: false);
    }
    return (skip: false, upgraded: null, toCardId: card.id, cardSide: false);
  }
}
