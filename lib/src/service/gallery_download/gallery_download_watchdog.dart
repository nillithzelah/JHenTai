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

  /// Notification switches from "downloading" to "stalled / retrying".
  static const Duration stallVisibleAfter = Duration(seconds: 20);

  static const Duration minRecoveryInterval = Duration(seconds: 30);

  /// Hard cap so a dying H@H node or persistent 509 cannot infinite-loop.
  static const int maxRecoveriesPerGallery = 6;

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
  }) {
    if (!galleryDownloading || incompleteCount <= 0) {
      return GalleryDownloadWatchdogAction.none;
    }

    if (lastRecoveryAt != null && now.difference(lastRecoveryAt) < minRecoveryInterval) {
      return GalleryDownloadWatchdogAction.none;
    }

    final bool stalled = _isStalled(
      galleryTaskCount: galleryTaskCount,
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

  static bool _isStalled({
    required int galleryTaskCount,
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
    if (hasZeroByteIncomplete && now.difference(lastProgressAt) >= hungDownloadAfter) {
      return true;
    }
    return false;
  }
}
