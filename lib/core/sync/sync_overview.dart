/// What the status card on Profile says. The first that applies wins.
enum SyncCardState { needsYou, offline, syncing, failed, waiting, neverSynced, fine }

/// Where syncing stands right now.
class SyncOverview {
  /// Records that were refused or have two versions.
  final int needsYou;

  /// Records saved on this phone that the server does not have yet, without
  /// the refused ones.
  final int waiting;
  final bool offline;
  final bool syncing;

  /// The last attempt did not finish.
  final bool failed;

  /// When everything was last compared with the server; null if some of it
  /// never was.
  final DateTime? lastCheckedAt;

  const SyncOverview({
    this.needsYou = 0,
    this.waiting = 0,
    this.offline = false,
    this.syncing = false,
    this.failed = false,
    this.lastCheckedAt,
  });

  SyncCardState get state => needsYou > 0
      ? SyncCardState.needsYou
      : offline
          ? SyncCardState.offline
          : syncing
              ? SyncCardState.syncing
              : failed
                  ? SyncCardState.failed
                  : waiting > 0
                      ? SyncCardState.waiting
                      : lastCheckedAt == null
                          ? SyncCardState.neverSynced
                          : SyncCardState.fine;
}
