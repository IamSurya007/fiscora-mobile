import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_motion.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/amount_text.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../models/chat_message_model.dart';
import '../providers/rag_chat_provider.dart';
import '../widgets/chat_history_sheet.dart';

/// Question length the server accepts.
const _minQuestion = 3;
const _maxQuestion = 500;

const _suggestions = [
  'What is my average monthly spend?',
  'How much did I spend in the last 3 days?',
  'Show my top expense categories',
  'Explain the 50/30/20 budgeting rule',
];

class SpendlyAiChatScreen extends ConsumerStatefulWidget {
  const SpendlyAiChatScreen({super.key});

  @override
  ConsumerState<SpendlyAiChatScreen> createState() => _SpendlyAiChatScreenState();
}

class _SpendlyAiChatScreenState extends ConsumerState<SpendlyAiChatScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();

  /// Set when Send was pressed on a question that is too short.
  bool _tooShort = false;

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  RagChatNotifier get _chat => ref.read(ragChatNotifierProvider.notifier);

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      final time = motion(context, AppMotion.page);
      time == Duration.zero ? _scroll.jumpTo(end) : _scroll.animateTo(end, duration: time, curve: AppMotion.curve);
    });
  }

  void _send() {
    final question = _text.text.trim();
    if (question.length < _minQuestion) {
      setState(() => _tooShort = true);
      return;
    }
    if (question.length > _maxQuestion) return;
    _text.clear();
    setState(() => _tooShort = false);
    _chat.sendMessage(question);
  }

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(ragChatNotifierProvider);
    final hidden = ref.watch(hideAmountsProvider);
    ref.listen(ragChatNotifierProvider, (before, now) {
      if (before?.messages.length != now.messages.length || before?.isGenerating != now.isGenerating) _scrollToEnd();
    });

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Fiscora AI', maxLines: 1),
            PrivateText(
              maskAmountsIn(hidden, chat.title ?? 'Answers from your Fiscora data'),
              maxLines: 1,
              style: AppTextStyles.caption,
            ),
          ],
        ),
        actions: [
          if (chat.messages.isNotEmpty || chat.conversationId != null)
            IconButton(
              tooltip: 'New chat',
              icon: const Icon(Icons.add_comment_outlined),
              onPressed: chat.isGenerating ? null : _chat.newChat,
            ),
          IconButton(
            tooltip: 'Chat history',
            icon: const Icon(Icons.history_outlined),
            onPressed: () => showChatHistorySheet(context),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ContentWidth(
          child: Column(
            children: [
              Expanded(child: _content(chat, hidden)),
              _input(chat),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(RagChatState chat, bool hidden) {
    if (chat.isLoadingConversation) return const SkeletonList(hero: false);
    if (chat.messages.isEmpty) {
      final error = chat.loadError;
      if (error == null) return _intro();
      return PageMessage.error(
        title: "Couldn't open this chat.",
        message: error,
        onAction: () => _chat.loadConversation(chat.conversationId!, title: chat.title),
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      itemCount: chat.messages.length,
      itemBuilder: (_, i) {
        final m = chat.messages[i];
        return m.isUser
            ? _Question(message: m, hidden: hidden)
            : _Answer(message: m, hidden: hidden, onRetry: chat.isGenerating ? null : () => _chat.retryMessage(m.id));
      },
    );
  }

  Widget _intro() => ListView(
        padding: const EdgeInsets.only(top: 16, bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Ask about your money', style: AppTextStyles.h1),
                const SizedBox(height: 4),
                Text(
                  'Your spending, budgets, loans and investments, or a money question.',
                  style: AppTextStyles.bodySecondary,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          SectionCard.rows(
            icon: Icons.chat_bubble_outline_outlined,
            title: 'Suggested questions',
            child: CardRows.plain(
              children: [
                for (final q in _suggestions)
                  AppRow(title: q, titleStyle: AppTextStyles.bodyMedium, titleLines: 2, onTap: () => _chat.sendMessage(q)),
              ],
            ),
          ),
        ],
      );

  Widget _input(RagChatState chat) {
    final length = _text.text.trim().length;
    final tooLong = length > _maxQuestion;
    final problem = tooLong
        ? 'Too long: $length of $_maxQuestion characters.'
        : _tooShort && length < _minQuestion
            ? 'Ask a question of at least $_minQuestion characters.'
            : null;
    final canSend = length > 0 && !tooLong && !chat.isGenerating && !chat.isLoadingConversation;

    return Material(
      color: AppColors.cardSurface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    textInputAction: TextInputAction.send,
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) {
                      if (canSend) _send();
                    },
                    minLines: 1,
                    maxLines: 4,
                    style: AppTextStyles.bodyMedium,
                    decoration: const InputDecoration(
                      hintText: 'Ask about your money',
                      fillColor: AppColors.inputFill,
                      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      border: _pill,
                      enabledBorder: _pill,
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(22)),
                        borderSide: BorderSide(color: AppColors.linkText, width: 2),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Send',
                  style: ButtonStyle(
                    shape: const WidgetStatePropertyAll(CircleBorder()),
                    backgroundColor: WidgetStatePropertyAll(canSend ? AppColors.primaryNavy : AppColors.inputFill),
                    foregroundColor: WidgetStatePropertyAll(canSend ? Colors.white : AppColors.textSecondary),
                  ),
                  icon: const Icon(Icons.arrow_upward_outlined, size: 20),
                  onPressed: canSend ? _send : null,
                ),
              ],
            ),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Semantics(
                  liveRegion: true,
                  child: Text(problem, style: AppTextStyles.caption.copyWith(color: AppColors.expenseRed)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static const _pill = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(22)),
    borderSide: BorderSide.none,
  );
}

class _Question extends StatelessWidget {
  final ChatMessageModel message;
  final bool hidden;
  const _Question({required this.message, required this.hidden});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 4, left: 48),
        child: Align(
          alignment: Alignment.centerRight,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(color: AppColors.primaryNavy, borderRadius: BorderRadius.circular(16)),
            child: PrivateText(
              maskAmountsIn(hidden, message.text),
              style: AppTextStyles.bodyMedium.copyWith(color: Colors.white),
            ),
          ),
        ),
      );
}

class _Answer extends StatelessWidget {
  final ChatMessageModel message;
  final bool hidden;
  final VoidCallback? onRetry;
  const _Answer({required this.message, required this.hidden, required this.onRetry});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: message.isLoading
            ? const _Thinking()
            : message.isError
                ? _error()
                : _answer(),
      );

  Widget _answer() {
    final text = maskAmountsIn(hidden, message.text);
    final sources = {for (final s in message.sources ?? const <RagSource>[]) s.title};
    final cell = AppTextStyles.label.copyWith(color: AppColors.primaryNavy);
    final Widget body = MarkdownBody(
      data: text,
      selectable: true,
      // Never auto-load remote images from model output: an
      // injected ![](https://...?data=...) would leak data.
      imageBuilder: (uri, title, alt) => const SizedBox.shrink(),
      styleSheet: MarkdownStyleSheet(
        p: AppTextStyles.bodyMedium.copyWith(height: 1.5),
        h1: AppTextStyles.h2,
        h2: AppTextStyles.h3,
        h3: AppTextStyles.h3,
        strong: const TextStyle(fontWeight: FontWeight.w600),
        listBullet: AppTextStyles.bodyMedium,
        code: AppTextStyles.bodyMedium.copyWith(backgroundColor: AppColors.inputFill, fontFamily: 'monospace'),
        // Intrinsic column widths make flutter_markdown put the table in a
        // horizontal scroll view instead of squeezing every column.
        tableColumnWidth: const IntrinsicColumnWidth(),
        tableScrollbarThumbVisibility: true,
        tableCellsPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        tableBorder: TableBorder.all(color: AppColors.borderLight),
        tableHead: cell.copyWith(fontWeight: FontWeight.w600),
        tableBody: cell,
        tableHeadAlign: TextAlign.left,
        tableCellsDecoration: const BoxDecoration(color: AppColors.cardSurface),
        blockSpacing: 8,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A screen reader must not read out the dots of a hidden amount.
        text == message.text ? body : Semantics(label: spokenAmounts(text), excludeSemantics: true, child: body),
        const SizedBox(height: 8),
        Text(
          [if (sources.isNotEmpty) 'Sources: ${sources.join(', ')}', timeOfDay(message.timestamp)].join('\n'),
          style: AppTextStyles.caption,
        ),
      ],
    );
  }

  Widget _error() => Semantics(
        liveRegion: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.error_outline_outlined, size: 18, color: AppColors.expenseRed),
                const SizedBox(width: 8),
                Expanded(child: Text(message.text, style: AppTextStyles.bodyMedium)),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      );
}

/// Three dots that take turns, or stand still with reduced motion.
class _Thinking extends StatefulWidget {
  const _Thinking();

  @override
  State<_Thinking> createState() => _ThinkingState();
}

class _ThinkingState extends State<_Thinking> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _turn.stop() : _turn.repeat();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        label: 'Thinking',
        child: AnimatedBuilder(
          animation: _turn,
          builder: (_, _) => Row(
            children: [
              for (var i = 0; i < 3; i++)
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: AppColors.textSecondary.withValues(alpha: (_turn.value * 3).floor() == i ? 1 : 0.35),
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      );
}
