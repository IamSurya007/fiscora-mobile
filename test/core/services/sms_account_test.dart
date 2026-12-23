import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/repositories/i_account_repository.dart';
import 'package:fiscora/core/services/sms_account_resolver.dart';
import 'package:fiscora/core/services/sms_parser_service.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';

ParsedSms parse(String body, {String sender = 'VM-HDFCBK'}) =>
    SmsParserService.parseSmsBody(body, DateTime(2026, 12, 5), sender: sender)!;

class FakeAccounts implements IAccountRepository {
  final Map<String, Account> live = {};
  final Set<String> removed = {};

  @override
  Future<List<Account>> getAccounts() async => live.values.toList();
  @override
  Future<Account?> getAccount(String id) async => live[id];
  @override
  Future<void> addAccount(Account a) async {
    if (removed.contains(a.id)) return;
    live.putIfAbsent(a.id, () => a);
  }
  @override
  Future<bool> isRemoved(String id) async => removed.contains(id);
  @override
  Future<void> deleteAccount(String id) async {
    live.remove(id);
    removed.add(id);
  }

  final settled = <({String id, double amount, double? reported})>[];
  @override
  Future<void> settleImported(String id, {required DateTime at, required double amount, double? reportedBalance}) async =>
      settled.add((id: id, amount: amount, reported: reportedBalance));

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Account acc(String id, String name, {String institution = '', AccountType type = AccountType.bank_account}) =>
    Account(id: id, name: name, type: type, institution: institution, currentBalance: 0, colorValue: 0, createdAt: DateTime(2026));

void main() {
  group('bank comes from the sender, not words in the body', () {
    test('DLT header with TRAI suffix', () {
      expect(SmsParserService.detectBankName('JM-ICICIT-S', 'Rs 500 debited'), 'ICICI Bank');
    });
    test('another bank named in the body does not win over the sender', () {
      expect(parse('Rs 500 debited from A/c XX1234 to HDFC Bank a/c of Ravi', sender: 'AX-SBIINB').bankName, 'SBI');
    });
    test('"possibility" is not SBI', () {
      expect(SmsParserService.detectBankName('', 'There is a possibility your payment of Rs 20 was sent'), 'Bank');
    });
    test('promotional (-P) senders are not read', () {
      expect(SmsParserService.isPromotionalSender('VK-HDFCBK-P'), isTrue);
      expect(SmsParserService.isPromotionalSender('VK-HDFCBK-T'), isFalse);
    });
  });

  group('only the user\'s own account digits are taken', () {
    test('debit to someone else\'s account keeps the source account', () {
      expect(parse('Rs 2,000 debited from A/c XX1234 and credited to A/c XX9876 via IMPS').accountSnippet, 'xx1234');
    });
    test('debit naming only the payee account yields no digits', () {
      expect(parse('Rs 2,000 transferred to A/c XX9876 Ref 123456').accountSnippet, '');
    });
    test('credit from someone else keeps the receiving account', () {
      expect(parse('Rs 5,000 credited to A/c XX1234 by A/c XX5555 Ref 98765').accountSnippet, 'xx1234');
    });
    test('masked mobile number is not an account', () {
      expect(parse('Rs 300 sent to mobile XXXXXX7890 via UPI').accountSnippet, '');
    });
    test('"your" account wins', () {
      expect(parse('Rs 999 spent on your Card XX4321 at AMAZON').accountSnippet, 'xx4321');
    });
    test('a full account number is not a last-4 mask', () {
      expect(parse('Rs 100 debited from account 123456789012').accountSnippet, '');
    });
  });

  group('resolver', () {
    test('bank and digits known: creates one account and reuses it', () async {
      final repo = FakeAccounts();
      final r = SmsAccountResolver(repo);
      final id1 = await r.resolveAccountId(parse('Rs 100 debited from A/c XX1234 at SWIGGY'));
      final id2 = await r.resolveAccountId(parse('Rs 200 debited from A/c XX1234 at ZOMATO'));
      expect(id1, id2);
      expect(repo.live.keys, [id1]);
      expect(repo.live[id1]!.name, 'HDFC Bank (xx1234)');
    });

    test('nothing identifiable goes to one Unassigned account, never a new bank', () async {
      final repo = FakeAccounts();
      final r = SmsAccountResolver(repo);
      final id1 = await r.resolveAccountId(parse('Rs 300 sent to mobile XXXXXX7890 via UPI', sender: ''));
      final id2 = await r.resolveAccountId(parse('Rs 50 paid to chai stall', sender: ''));
      expect(id1, SmsAccountResolver.unassignedId);
      expect(id2, SmsAccountResolver.unassignedId);
      expect(repo.live.length, 1);
    });

    test('matches an account the user created by its last digits', () async {
      final repo = FakeAccounts()..live['mine'] = acc('mine', 'Salary 1234', institution: 'HDFC Bank');
      final id = await SmsAccountResolver(repo).resolveAccountId(parse('Rs 100 debited from A/c XX1234'));
      expect(id, 'mine');
      expect(repo.live.length, 1);
    });

    test('3-digit mask matches the same 4-digit account', () async {
      final repo = FakeAccounts()..live['mine'] = acc('mine', 'HDFC Bank (xx1234)', institution: 'HDFC Bank');
      final id = await SmsAccountResolver(repo).resolveAccountId(parse('Rs 100 debited from A/c XX234'));
      expect(id, 'mine');
    });

    test('a removed account is not recreated and its SMS are skipped', () async {
      final repo = FakeAccounts();
      final r = SmsAccountResolver(repo);
      final id = await r.resolveAccountId(parse('Rs 100 debited from A/c XX1234'));
      await repo.deleteAccount(id!);
      expect(await r.resolveAccountId(parse('Rs 200 debited from A/c XX1234')), isNull);
      expect(repo.live, isEmpty);
    });
  });
}
