/// Pure rules for bounded per-image retries and the gallery-level outcome.
///
/// Before this policy a failed image was re-parsed immediately and without
/// limit. An image whose H@H nodes are unreachable kept costing one gallery
/// page request every few seconds for as long as the app ran, held its
/// gallery in `downloading` for good, and — because a successful parse counts
/// as progress — the stall watchdog never saw it (2026-12-27, emulator: two
/// galleries each parked for minutes on such images; a real device had
/// hundreds of them, which is what gets an IP banned).
/// [GalleryDownloadService] owns timers, executors and DB writes.
class GalleryImageRetryPolicy {
  GalleryImageRetryPolicy._();

  /// Consecutive failed attempts (parse or download) after which an image is
  /// marked `DownloadStatus.downloadFailed` for the current round.
  static const int maxAttemptsPerRound = 8;

  /// Wait before the retry that follows the n-th consecutive failure. Grows
  /// fast so one bad image stops eating the shared page-parse rate budget,
  /// but keeps trying for a few minutes because H@H nodes come and go.
  static const List<Duration> backoff = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
    Duration(seconds: 16),
    Duration(seconds: 32),
    Duration(seconds: 60),
    Duration(seconds: 60),
  ];

  /// Gallery-level retry rounds, started once every remaining image has
  /// failed. While a round is pending the gallery is `downloadFailed`, so
  /// the queue moves on to the next gallery instead of waiting for it.
  static const List<Duration> galleryRetryDelays = <Duration>[
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  static Duration delayFor(int failures) {
    return backoff[(failures - 1).clamp(0, backoff.length - 1)];
  }

  static bool shouldGiveUp(int failures) => failures >= maxAttemptsPerRound;

  /// A gallery with no tracked work is settled only when nothing but failed
  /// images is left; any other incomplete image is the watchdog's business.
  static bool allRemainingFailed({required int incompleteCount, required int failedCount}) {
    return incompleteCount > 0 && failedCount == incompleteCount;
  }

  static Duration? nextGalleryRetryDelay(int roundsStarted) {
    if (roundsStarted >= galleryRetryDelays.length) {
      return null;
    }
    return galleryRetryDelays[roundsStarted];
  }
}
