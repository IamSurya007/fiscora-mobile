import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_text_styles.dart';
import '../constants/app_theme.dart';
import '../utils/dates.dart';
import 'app_row.dart';

/// Asks before something that cannot be taken back. [message] names the item
/// and what will happen; focus starts on Cancel.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool danger = true,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AppDialog(
        title: title,
        message: message,
        actions: [
          OutlinedButton(autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: Text(cancelLabel)),
          FilledButton(
            style: danger ? dangerButton : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    ) ??
    false;

/// A question, what is lost, and the answers: the safe one first and focused.
/// Answers that do not fit side by side stack, the safe one on top.
class AppDialog extends StatelessWidget {
  final String title;
  final String? message;

  /// Under the message, e.g. a field.
  final Widget? child;
  final List<Widget> actions;
  const AppDialog({super.key, required this.title, this.message, this.child, required this.actions});

  @override
  Widget build(BuildContext context) => Dialog(
        insetPadding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(header: true, namesRoute: true, child: Text(title, style: AppTextStyles.h2)),
                if (message != null) ...[const SizedBox(height: 8), Text(message!, style: AppTextStyles.bodySecondary)],
                if (child != null) ...[const SizedBox(height: 12), child!],
                const SizedBox(height: 16),
                if (isLargeText(context) || actions.length > 2)
                  Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: actions)
                else
                  Wrap(alignment: WrapAlignment.end, spacing: 8, children: actions),
              ],
            ),
          ),
        ),
      );
}

/// A message inside a sheet, where one at the foot of the page would be hidden
/// behind it. Looks the same.
class SheetMessage extends StatelessWidget {
  final String text;
  final String actionLabel;
  final VoidCallback onAction;
  const SheetMessage(this.text, {super.key, required this.actionLabel, required this.onAction});

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        liveRegion: true,
        child: DecoratedBox(
          decoration: BoxDecoration(color: AppColors.primaryNavy, borderRadius: BorderRadius.circular(12)),
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                  child: Text(text, style: AppTextStyles.bodyMedium.copyWith(color: Colors.white)),
                ),
              ),
              TextButton(
                style: const ButtonStyle(foregroundColor: WidgetStatePropertyAll(Colors.white)),
                onPressed: onAction,
                child: Text(actionLabel),
              ),
            ],
          ),
        ),
      );
}

/// Shows one short message above the bottom bar, replacing any other.
/// Completes when it has gone: true if the action was used.
///
/// [undo] names what the action undoes. Such a message stays for 8 seconds,
/// and one it did not replace itself comes back after a message in between.
Future<bool> showAppToast(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  String? undo,
}) =>
    toastOn(ScaffoldMessenger.of(context), message, actionLabel: actionLabel, onAction: onAction, undo: undo);

/// [showAppToast] for code that outlives the screen it started on.
Future<bool> toastOn(
  ScaffoldMessengerState messenger,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  String? undo,
}) {
  final toast = _Toast(message, actionLabel, onAction, undo);
  final open = _openUndos[messenger] ??= [];
  for (final t in open.where((t) => undo != null && t.undo == undo)) {
    t.finish(false);
  }
  open.removeWhere((t) => t.done.isCompleted);

  messenger.clearSnackBars();
  toast.show(messenger, open.isEmpty || undo != null ? null : const Duration(seconds: 3));
  var wait = toast.time;
  for (final t in open.reversed) {
    t.show(messenger, null, after: wait);
    wait += t.time;
  }
  if (undo != null) open.add(toast);
  return toast.done.future;
}

/// Takes away an Undo that no longer has anything to undo.
void closeUndo(ScaffoldMessengerState messenger, String undo) {
  for (final t in _openUndos[messenger] ?? const <_Toast>[]) {
    if (t.undo != undo || t.done.isCompleted) continue;
    t.finish(false);
    if (_showing(messenger).value == t) messenger.hideCurrentSnackBar();
  }
}

/// Undos that can still be used, oldest first.
final _openUndos = Expando<List<_Toast>>();

/// The message on screen, or null, for what has to make room for it.
ValueListenable<Object?> toastShowing(ScaffoldMessengerState messenger) => _showing(messenger);
ValueNotifier<Object?> _showing(ScaffoldMessengerState m) => _showings[m] ??= ValueNotifier(null);
final _showings = Expando<ValueNotifier<Object?>>();

class _Toast {
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? undo;
  final done = Completer<bool>();
  Timer? _fallback;
  Object? _bar;

  _Toast(this.message, this.actionLabel, this.onAction, this.undo);

  Duration get time => Duration(seconds: undo != null ? 8 : 5);

  void finish(bool used) {
    _fallback?.cancel();
    if (!done.isCompleted) done.complete(used);
  }

  void show(ScaffoldMessengerState messenger, Duration? shorter, {Duration after = Duration.zero}) {
    final duration = shorter ?? time;
    final label = actionLabel;
    final showing = _showing(messenger);
    if (after == Duration.zero) showing.value = this;
    final bar = messenger.showSnackBar(SnackBar(
      content: Text(message),
      duration: duration,
      // With an action a snack bar otherwise stays until it is swiped away, and
      // an undoable delete would never happen.
      persist: false,
      onVisible: () => showing.value = this,
      action: label == null
          ? null
          : SnackBarAction(
              label: label,
              onPressed: () {
                finish(true);
                onAction?.call();
              },
            ),
    ));
    _bar = bar;
    // A bar cleared while it is still waiting its turn never reports that it
    // closed, so time runs out here as well.
    _fallback?.cancel();
    _fallback = Timer(after + duration + const Duration(seconds: 2), () => finish(false));
    bar.closed.then((_) {
      if (showing.value == this) showing.value = null;
      // Shown again since, after another message.
      if (identical(_bar, bar)) finish(false);
    });
  }
}

/// Asks for a day. Takes and returns instants; the day itself is Indian time.
Future<DateTime?> pickDay(
  BuildContext context, {
  required DateTime initial,
  DateTime? first,
  required DateTime last,
}) async {
  DateTime plain(DateTime d) {
    final i = ist(d);
    return DateTime(i.year, i.month, i.day);
  }

  var from = first == null ? DateTime(2000) : plain(first);
  var to = plain(last);
  final start = plain(initial);
  // An older record may lie outside the usual range; the picker must still open.
  if (start.isBefore(from)) from = start;
  if (start.isAfter(to)) to = start;
  final picked = await showDatePicker(context: context, initialDate: start, firstDate: from, lastDate: to);
  if (picked == null) return null;
  return picked == start ? initial : fromIst(picked.year, picked.month, picked.day);
}
