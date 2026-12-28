import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/services/sms_parser_service.dart';
import 'package:fiscora/features/ai_chat/models/chat_conversation_model.dart';
import 'package:fiscora/features/ai_chat/services/rag_api_service.dart';
import 'package:fiscora/features/auth/domain/repositories/auth_repository.dart';

class FakeSmsParser extends Fake implements SmsParserService {
  bool allowed;
  bool blocked;
  Object? error;
  List<ParsedSms> found;
  FakeSmsParser({this.allowed = true, this.blocked = true, this.error, this.found = const []});

  @override
  Future<bool> requestPermissions() async => allowed;
  @override
  Future<bool> isBlocked() async => blocked;
  @override
  Future<List<ParsedSms>> scanInbox({int limit = 3000}) async => error != null ? throw error! : found;
}

class FakeAuth extends Fake implements AuthRepository {
  @override
  Future<UserCredential> signInWithGoogle() async => throw StateError('no network');
}

class FakeRag extends Fake implements RagApiService {
  static const table = '''
You spent **₹12,34,567.50** this month.

| Category | October | November | December | Change | Share | Budget | Left |
|---|---|---|---|---|---|---|---|
| Groceries and household | ₹12,000 | ₹13,500 | ₹12,34,567.50 | 9% | 24% | ₹15,000 | ₹1,500 |

![x](https://example.com/a.png) Averyveryverylongwordwithoutanyspacesthatdoesnotfitonasmallphone0123456789
''';
  final asked = <String>[];
  Object? error;

  @override
  Future<RagResponse> askQuestion(String question, {String? conversationId}) async {
    asked.add(question);
    if (error != null) throw error!;
    return RagResponse(answer: table, sources: const [], grounded: true, conversationId: 'c');
  }

  @override
  Future<ConversationPage> listConversations({String? cursor}) async => ConversationPage(
        [
          ChatConversationSummary(
            id: '1',
            title: 'How much did I spend on groceries and eating out in December compared with last year?',
            preview: 'You spent ₹12,34,567.50 on groceries.',
            lastMessageAt: DateTime.utc(2026, 12, 28, 3),
          ),
          ChatConversationSummary(id: '2', title: 'Rent', lastMessageAt: DateTime.utc(2026, 11, 2)),
        ],
        null,
      );
}
