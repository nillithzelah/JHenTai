import 'archive_download_service.dart';
import 'gallery_download/gallery_download_service.dart';

/// Pure rules for when Android should keep a foreground service running.
///
/// Downloads execute in the Flutter UI isolate. Without a foreground service,
/// Android (and OEM battery managers) treat the process as background and
/// freeze or kill it as soon as the user leaves the app.
class DownloadKeepAlivePolicy {
  static bool shouldKeepAlive({
    required int galleryDownloadingCount,
    required int archiveInProgressCount,
  }) {
    return galleryDownloadingCount > 0 || archiveInProgressCount > 0;
  }

  static bool isGalleryStatusInProgress(DownloadStatus status) {
    return status == DownloadStatus.downloading;
  }

  /// Unlocking through unpacking still needs the process. Paused / need-reunlock
  /// / completed do not.
  static bool isArchiveStatusInProgress(ArchiveStatus status) {
    return status.code > ArchiveStatus.paused.code && status.code < ArchiveStatus.completed.code;
  }
}
