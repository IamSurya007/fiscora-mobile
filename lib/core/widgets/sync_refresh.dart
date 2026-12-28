import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/expenses/services/expense_providers.dart';
import '../../features/networth/services/networth_providers.dart';
import '../constants/app_colors.dart';
import '../sync/sync_engine.dart';
import 'app_dialogs.dart';

/// Syncs with the server now, then reloads what is not read live from the
/// local database. Returns false if the server could not be reached.
Future<bool> syncAndReload(WidgetRef ref) async {
  final ok = await SyncEngine.instance
      .syncNow()
      .timeout(const Duration(seconds: 45), onTimeout: () => false);
  if (ref.context.mounted) {
    ref.invalidate(budgetProvider);
    ref.invalidate(netWorthRemoteProvider);
  }
  return ok;
}

/// Pull down to sync with the server. [child] must be a vertical scroll view
/// with [AlwaysScrollableScrollPhysics], so short pages can be pulled too.
class SyncRefresh extends ConsumerWidget {
  final Widget child;
  const SyncRefresh({super.key, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RefreshIndicator(
      color: AppColors.primaryNavy,
      backgroundColor: AppColors.cardSurface,
      onRefresh: () async {
        final ok = await syncAndReload(ref);
        if (ok || !context.mounted) return;
        showAppToast(context, "Couldn't sync. Showing what is saved on this phone.");
      },
      child: child,
    );
  }
}
