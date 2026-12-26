import '../../exception/eh_image_exception.dart';
import '../../exception/eh_site_exception.dart';

/// Action the download watchdog should take for one gallery.
enum GalleryDownloadWatchdogAction {
  none,
  recover,
  giveUp,
}

/// Pure rules for stall detection, 0-byte residue cleanup, quota-pause
/// classification, and bounded auto-recovery. [GalleryDownloadService] owns
/// timers, executors, and disk I/O.
class GalleryDownloadWatchdog {
  GalleryDownloadWatchdog._();

  static const Duration checkInterval = Duration(seconds: 15);

  /// Executor idle (no tasks for this gallery) but pages remain incomplete.
  /// This is the UNIQUE-constraint / scheduler-slot-leak stall.
  static const Duration idleStallAfter = Duration(seconds: 10);

  /// Tasks are still tracked as in-flight (often a hung Dio download that
  /// created a 0-byte file and never completed) with no byte progress.
  static const Duration hungDownloadAfter = Duration(seconds: 45);

  /// Tasks are running yet nothing moves: no bytes, no finished page, no
  /// parsed URL, and no 0-byte file to prove a hung download. The old rule
  /// only recovered this shape when a 0-byte file happened to be on disk at
  /// tick time, so a hung task without one kept its slot for good (2026-12-25,
  /// real device). Generous on purpose: URL parsing, retry back-off and
  /// upgrade migration all show 0 B/s for a while and must not be interrupted.
  static const Duration hungTaskAfter = Duration(minutes: 3);

  /// Notification switches from "downloading" to "stalled / retrying".
  static const Duration stallVisibleAfter = Duration(seconds: 20);

  static const Duration minRecoveryInterval = Duration(seconds: 30);

  /// Hard cap so a dying H@H node or persistent 509 cannot infinite-loop.
  static const int maxRecoveriesPerGallery = 6;

  /// Ticks in a row that may be missed before the gap counts as evidence that
  /// the process itself was suspended. An OS background freezer stops every
  /// thread of the process, so no in-app watchdog can run through it; all it
  /// can do is say so once it is running again.
  static const int suspendedAfterTicks = 4;

  static Duration get suspendedAfter => checkInterval * suspendedAfterTicks;

  /// Missing file → `null`. A 0-byte leftover must be deleted before retry.
  static bool shouldDeleteZeroByteResidue(int? fileLength) {
    return fileLength != null && fileLength <= 0;
  }

  /// Re-dispatch when the page is not successfully downloaded, or the file
  /// on disk is missing / empty even if the DB row says downloaded.
  static bool needsRedownload({
    required bool downloaded,
    required int? fileLength,
  }) {
    if (shouldDeleteZeroByteResidue(fileLength)) {
      return true;
    }
    if (fileLength == null && downloaded) {
      return true;
    }
    return !downloaded;
  }

  /// Prefer re-parsing the image page (fresh H@H `nl` / keystamp) when the
  /// leftover is empty or this is an odd-numbered recovery. Even recoveries
  /// reuse the in-memory URL so a still-valid keystamp is not thrown away.
  static bool shouldReparseUrl({
    required bool zeroByteOrMissing,
    required int recoveryAttempt,
  }) {
    if (zeroByteOrMissing) {
      return true;
    }
    return recoveryAttempt.isOdd;
  }

  static bool isQuotaLimitedPause({
    EHSiteExceptionType? siteType,
    EHImageExceptionType? imageType,
    bool parseExceedLimit = false,
    String? message,
  }) {
    if (parseExceedLimit) {
      return true;
    }
    if (siteType == EHSiteExceptionType.exceedLimit) {
      return true;
    }
    if (imageType == EHImageExceptionType.exceedLimit) {
      return true;
    }
    final String text = message ?? '';
    if (text.isEmpty) {
      return false;
    }
    final String lower = text.toLowerCase();
    return lower.contains('quota') ||
        lower.contains('image limit') ||
        text.contains('配额') ||
        text.contains('配額') ||
        text.contains('exceedLimit');
  }

  /// True when the gap since the previous watchdog tick is far longer than
  /// [checkInterval], i.e. the process did not get to run (frozen in the
  /// background, debugger pause, device sleep) rather than a download hung.
  static bool wasSuspended({
    required DateTime? lastTickAt,
    required DateTime now,
  }) {
    if (lastTickAt == null) {
      return false;
    }
    return now.difference(lastTickAt) >= suspendedAfter;
  }

  /// [galleryTaskCount] is every task still tracked for the gallery;
  /// [waitingTaskCount] is the share of them that has not started yet (queued
  /// behind other galleries' work or behind the executor's rate limit).
  ///
  /// A gallery whose tasks are all waiting is not stalled: nothing of its own
  /// is running, so cancelling and re-dispatching would only put the same
  /// tasks back in the same queue — and, repeated six times, pause a healthy
  /// gallery (2026-12-25, real device: two galleries queued behind a third).
  static GalleryDownloadWatchdogAction evaluate({
    required bool galleryDownloading,
    required int incompleteCount,
    required int galleryTaskCount,
    required int bytesPerSecond,
    required bool hasZeroByteIncomplete,
    required DateTime now,
    required DateTime lastProgressAt,
    required DateTime? lastRecoveryAt,
    required int recoveryCount,
    int waitingTaskCount = 0,
  }) {
    if (!galleryDownloading || incompleteCount <= 0) {
      return GalleryDownloadWatchdogAction.none;
    }

    if (lastRecoveryAt != null && now.difference(lastRecoveryAt) < minRecoveryInterval) {
      return GalleryDownloadWatchdogAction.none;
    }

    final bool stalled = _isStalled(
      galleryTaskCount: galleryTaskCount,
      waitingTaskCount: waitingTaskCount,
      bytesPerSecond: bytesPerSecond,
      hasZeroByteIncomplete: hasZeroByteIncomplete,
      now: now,
      lastProgressAt: lastProgressAt,
    );
    if (!stalled) {
      return GalleryDownloadWatchdogAction.none;
    }

    if (recoveryCount >= maxRecoveriesPerGallery) {
      return GalleryDownloadWatchdogAction.giveUp;
    }
    return GalleryDownloadWatchdogAction.recover;
  }

  /// One line for the standard log: what the gallery looked like when the
  /// watchdog judged it stalled. No titles, no URLs.
  static String describeState({
    required int galleryTaskCount,
    required int waitingTaskCount,
    required bool hasZeroByteIncomplete,
    required Duration idle,
  }) {
    final int runningTaskCount = galleryTaskCount - waitingTaskCount;
    final String state;
    if (galleryTaskCount <= 0) {
      state = 'executor-idle';
    } else if (runningTaskCount <= 0) {
      state = 'all-waiting';
    } else if (hasZeroByteIncomplete) {
      state = 'hung-downloads';
    } else {
      state = 'no-progress';
    }
    return '$state idle=${idle.inSeconds}s tasks=$galleryTaskCount running=$runningTaskCount waiting=$waitingTaskCount zeroByte=$hasZeroByteIncomplete';
  }

  static bool _isStalled({
    required int galleryTaskCount,
    required int waitingTaskCount,
    required int bytesPerSecond,
    required bool hasZeroByteIncomplete,
    required DateTime now,
    required DateTime lastProgressAt,
  }) {
    if (galleryTaskCount <= 0) {
      return now.difference(lastProgressAt) >= idleStallAfter;
    }
    if (bytesPerSecond > 0) {
      return false;
    }
    if (galleryTaskCount - waitingTaskCount <= 0) {
      return false;
    }
    final Duration idle = now.difference(lastProgressAt);
    if (hasZeroByteIncomplete) {
      return idle >= hungDownloadAfter;
    }
    return idle >= hungTaskAfter;
  }
}
