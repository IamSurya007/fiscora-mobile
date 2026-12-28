import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/sync/sync_engine.dart';
import '../../../core/sync/sync_overview.dart';
import '../../../core/utils/dates.dart';
import '../../auth/presentation/screens/conflict_resolution_screen.dart';

/// Where syncing stands, for the card on Profile.
final syncOverviewProvider = StreamProvider.autoDispose<SyncOverview>((ref) => SyncEngine.instance.watchOverview());

/// "Last checked today, 9:41 am".
String lastChecked(DateTime d) {
  final day = switch (daysUntil(d)) { 0 => 'today', -1 => 'yesterday', _ => shortDate(d) };
  return 'Last checked $day, ${timeOfDay(d)}';
}

/// Whether everything is saved, in one line, and what to do if it is not.
/// Tapping it opens Sync and conflicts.
class SyncStatusCard extends ConsumerWidget {
  const SyncStatusCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Until known, it must not claim that everything is saved.
    final s = ref.watch(syncOverviewProvider).valueOrNull ?? const SyncOverview();
    final n = s.waiting;
    final changes = '$n change${n == 1 ? '' : 's'}';
    void open() =>
        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ConflictResolutionScreen()));
    void sync() => SyncEngine.instance.syncNow().ignore();
    final checked = s.lastCheckedAt == null ? 'Not checked yet' : lastChecked(s.lastCheckedAt!);

    final (IconData icon, Color color, String title, String caption, String? action, VoidCallback run) = switch (s.state) {
      SyncCardState.needsYou => (
          Icons.error_outline_outlined,
          AppColors.warningText,
          '${s.needsYou} item${s.needsYou == 1 ? '' : 's'} need${s.needsYou == 1 ? 's' : ''} you',
          'Changes that did not sync, or have two versions',
          'Review',
          open,
        ),
      SyncCardState.offline => (
          Icons.cloud_off_outlined,
          AppColors.textSecondary,
          'Offline',
          n == 0 ? checked : '$changes saved on this phone',
          null,
          open,
        ),
      SyncCardState.syncing => (
          Icons.sync_outlined,
          AppColors.textSecondary,
          'Syncing',
          n == 0 ? 'Checking for changes' : '$changes left',
          null,
          open,
        ),
      SyncCardState.failed => (
          Icons.sync_problem_outlined,
          AppColors.warningText,
          "Couldn't sync",
          n == 0 ? checked : '$changes waiting. $checked',
          'Try again',
          sync,
        ),
      SyncCardState.waiting => (
          Icons.cloud_upload_outlined,
          AppColors.textSecondary,
          '$changes waiting',
          '${n == 1 ? 'It' : 'They'} will upload shortly',
          'Sync now',
          sync,
        ),
      SyncCardState.neverSynced => (
          Icons.cloud_outlined,
          AppColors.textSecondary,
          'Not synced yet',
          'Sync to save your data to your account',
          'Sync now',
          sync,
        ),
      SyncCardState.fine => (
          Icons.cloud_done_outlined,
          AppColors.incomeGreen,
          'Everything is saved',
          checked,
          'Sync now',
          sync,
        ),
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
      child: Material(
        color: AppColors.cardSurface,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                container: true,
                button: true,
                liveRegion: true,
                label: '$title. $caption',
                hint: 'Opens Sync and conflicts',
                excludeSemantics: true,
                onTap: open,
                child: InkWell(
                  onTap: open,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(16, 8, action == null ? 16 : 4, 8),
                      child: Row(
                        children: [
                          Icon(icon, size: 18, color: color),
                          const SizedBox(width: AppSpacing.gap),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(title, style: AppTextStyles.h3),
                                Text(caption, style: AppTextStyles.caption),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (action != null)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: TextButton(onPressed: run, child: Text(action)),
              ),
          ],
        ),
      ),
    );
  }
}
