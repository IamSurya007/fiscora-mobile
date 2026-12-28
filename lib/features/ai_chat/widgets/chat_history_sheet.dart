import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/page_parts.dart';
import '../models/chat_conversation_model.dart';
import '../providers/rag_chat_provider.dart';

Future<void> showChatHistorySheet(BuildContext context) =>
    showAppSheet<void>(context, (_) => const ChatHistorySheet());

/// Saved AI conversations: open, rename or delete.
class ChatHistorySheet extends ConsumerStatefulWidget {
  const ChatHistorySheet({super.key});

  @override
  ConsumerState<ChatHistorySheet> createState() => _ChatHistorySheetState();
}

class _ChatHistorySheetState extends ConsumerState<ChatHistorySheet> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) ref.read(chatHistoryProvider.notifier).refresh();
    });
  }

  String _groupFor(DateTime t) {
    final diff = -daysUntil(t);
    if (diff <= 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    if (diff < 7) return 'Previous 7 days';
    if (diff < 30) return 'Previous 30 days';
    return DateFormat('MMMM yyyy').format(ist(t));
  }

  Future<void> _rename(ChatConversationSummary c) async {
    final history = ref.read(chatHistoryProvider.notifier);
    final title = await showDialog<String>(context: context, builder: (_) => _RenameDialog(title: c.title));
    if (title != null && title.trim().isNotEmpty) await history.rename(c.id, title);
  }

  Future<void> _delete(ChatConversationSummary c, String title) async {
    final history = ref.read(chatHistoryProvider.notifier);
    final ok = await confirmDialog(
      context,
      title: 'Delete chat?',
      message: '"$title" will be removed from your chat history.',
      confirmLabel: 'Delete',
    );
    if (ok) await history.delete(c.id);
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(chatHistoryProvider);
    final chat = ref.watch(ragChatNotifierProvider);

    // Flatten into group headers + rows.
    final rows = <Object>[];
    String? currentGroup;
    for (final c in history.items) {
      final group = _groupFor(c.lastMessageAt);
      if (group != currentGroup) {
        rows.add(group);
        currentGroup = group;
      }
      rows.add(c);
    }

    return AppSheet(
      title: 'Chat history',
      scrolls: false,
      titleAction: TextButton(
        onPressed: chat.isGenerating
            ? null
            : () {
                ref.read(ragChatNotifierProvider.notifier).newChat();
                Navigator.pop(context);
              },
        child: const Text('New chat'),
      ),
      child: Column(
        children: [
          if (history.error != null && history.items.isNotEmpty)
            Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: FormError(history.error!)),
          Expanded(
            child: history.isLoading && history.items.isEmpty
                ? const SkeletonList(hero: false)
                : history.items.isEmpty
                    ? history.error != null
                        ? PageMessage.error(
                            title: "Couldn't load your chats.",
                            message: history.error,
                            onAction: () => ref.read(chatHistoryProvider.notifier).refresh(),
                          )
                        : const PageMessage(
                            icon: Icons.chat_bubble_outline_outlined,
                            title: 'No saved chats yet',
                            message: 'Your conversations with Fiscora AI will appear here.',
                          )
                    : RefreshIndicator(
                        onRefresh: () => ref.read(chatHistoryProvider.notifier).refresh(),
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (n) {
                            if (n.metrics.pixels > n.metrics.maxScrollExtent - 200) {
                              ref.read(chatHistoryProvider.notifier).loadMore();
                            }
                            return false;
                          },
                          child: ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.only(bottom: 16),
                            itemCount: rows.length + (history.isLoadingMore ? 1 : 0),
                            itemBuilder: (_, i) {
                              if (i >= rows.length) {
                                return const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Center(
                                    child: SizedBox(
                                        width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                                  ),
                                );
                              }
                              final row = rows[i];
                              if (row is String) {
                                return Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                                  child: Semantics(header: true, child: Text(row, style: AppTextStyles.labelMedium)),
                                );
                              }
                              return _chatRow(row as ChatConversationSummary, chat);
                            },
                          ),
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _chatRow(ChatConversationSummary c, RagChatState chat) {
    final hidden = ref.watch(hideAmountsProvider);
    final title = maskAmountsIn(hidden, c.title);
    final open = c.id == chat.conversationId;
    return ColoredBox(
      color: open ? AppColors.activeNavBg : AppColors.cardSurface,
      child: Material(
        type: MaterialType.transparency,
        child: AppRow(
          title: title,
          caption: maskAmountsIn(hidden, c.preview.replaceAll('\n', ' ')),
          captionLines: 2,
          selected: open,
          onTap: chat.isGenerating
              ? null
              : () {
                  ref.read(ragChatNotifierProvider.notifier).loadConversation(c.id, title: c.title);
                  Navigator.pop(context);
                },
          trailing: RowMenu(
            tooltip: 'Options for $title',
            actions: [
              (label: 'Rename', onTap: () => _rename(c), danger: false),
              (label: 'Delete', onTap: () => _delete(c, title), danger: true),
            ],
          ),
        ),
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  final String title;
  const _RenameDialog({required this.title});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _name = TextEditingController(text: widget.title);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppDialog(
        title: 'Rename chat',
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, _name.text), child: const Text('Save')),
        ],
        child: AppTextField(
          label: 'Name',
          controller: _name,
          autofocus: true,
          maxLength: 60,
          capitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
      );
}
