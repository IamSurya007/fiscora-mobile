import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../models/expense_model.dart';
import '../services/pending_deletes.dart';

/// Deletes [expense] with a few seconds to undo, see [PendingDeletes].
Future<void> deleteWithUndo(BuildContext context, WidgetRef ref, Expense expense) =>
    ref.read(pendingDeletesProvider.notifier).delete(ScaffoldMessenger.of(context), expense.id);

/// Red "Delete" background for a swipe-to-delete row.
Widget deleteSwipeBackground() => Container(
      color: AppColors.expenseRed,
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.delete_outlined, color: Colors.white, size: 18),
          const SizedBox(width: 6),
          Text('Delete', style: AppTextStyles.buttonText.copyWith(color: Colors.white)),
        ],
      ),
    );
