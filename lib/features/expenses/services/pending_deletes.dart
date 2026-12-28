import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/app_dialogs.dart';
import '../../accounts/models/account_model.dart';
import '../models/expense_model.dart';
import 'expense_providers.dart';

/// Transactions taken off the lists whose delete can still be undone.
final pendingDeletesProvider = NotifierProvider<PendingDeletes, Set<String>>(PendingDeletes.new);

class PendingDeletes extends Notifier<Set<String>> {
  /// Which message has the Undo; a later delete takes over the earlier ones.
  int _turn = 0;

  @override
  Set<String> build() {
    ref.onDispose(() => _turn++);
    return const {};
  }

  /// Lists and totals leave [id] out at once. The real delete waits for the
  /// Undo to run out, because once a delete reaches the server it is final (a
  /// later edit can't bring the row back). If the app is closed before that,
  /// nothing was deleted.
  Future<void> delete(ScaffoldMessengerState messenger, String id) async {
    state = {...state, id};
    _messenger = messenger;
    final turn = ++_turn;
    final undone = await toastOn(
      messenger,
      state.length == 1 ? 'Transaction deleted' : '${state.length} transactions deleted',
      actionLabel: 'Undo',
      undo: 'delete',
    );
    if (turn != _turn) return;
    if (undone) {
      state = const {};
    } else if (!await commit() && messenger.mounted) {
      toastOn(messenger, "Couldn't delete that. It's back in your list.");
    }
  }

  ScaffoldMessengerState? _messenger;

  /// Carries out what waits, now. Whatever fails comes back on the lists.
  Future<bool> commit() async {
    if (state.isEmpty) return true;
    final turn = ++_turn;
    if (_messenger case final m? when m.mounted) closeUndo(m, 'delete');
    final ids = state;
    var ok = true;
    for (final id in ids) {
      try {
        await ref.read(expenseNotifierProvider.notifier).deleteExpense(id);
      } catch (e) {
        debugPrint('Could not delete a transaction: $e');
        ok = false;
      }
    }
    // The lists hear of it a moment later; until then the rows stay hidden, or
    // they would flash up again.
    bool listed() => (ref.read(expensesStreamProvider).valueOrNull ?? const <Expense>[]).any((e) => ids.contains(e.id));
    for (var i = 0; ok && i < 20 && listed(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    // Rows deleted meanwhile have a message of their own.
    if (turn == _turn) {
      state = const {};
    } else {
      state = state.difference(ids);
    }
    return ok;
  }
}

/// What the [pending] transactions add to the balance of [a], which counts
/// them until they are gone. As AccountBalances.effectOn: money out lowers a
/// balance, and raises what a card owes.
double pendingEffect(Account a, Set<String> pending, List<Expense> all) {
  final sign = a.isCreditCard ? 1.0 : -1.0;
  var sum = 0.0;
  for (final e in all) {
    if (!pending.contains(e.id)) continue;
    if (e.accountId == a.id) sum += sign * e.amount;
    if (e.transferAccountId == a.id) sum -= sign * e.amount;
  }
  return sum;
}
