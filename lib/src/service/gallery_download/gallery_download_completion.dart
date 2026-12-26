import '../../model/gallery_image.dart';
import 'gallery_download_service.dart';

/// Pure rules for gallery completion, recovery, and retry eligibility.
///
/// A gallery is complete only when every page is actually
/// [DownloadStatus.downloaded]. Failed, paused, downloading, or missing
/// images keep the gallery incomplete even if a stale counter or DB flag
/// says otherwise.
class GalleryDownloadCompletion {
  GalleryDownloadCompletion._();

  static bool isImageDownloaded(DownloadStatus? status) {
    return status == DownloadStatus.downloaded;
  }

  static int countDownloadedStatuses(Iterable<DownloadStatus?> statuses) {
    int count = 0;
    for (final DownloadStatus? status in statuses) {
      if (isImageDownloaded(status)) {
        count++;
      }
    }
    return count;
  }

  static int countDownloadedImages(List<GalleryImage?>? images, int pageCount) {
    if (images == null || pageCount <= 0) {
      return 0;
    }
    int count = 0;
    final int limit = images.length < pageCount ? images.length : pageCount;
    for (int serialNo = 0; serialNo < limit; serialNo++) {
      if (isImageDownloaded(images[serialNo]?.downloadStatus)) {
        count++;
      }
    }
    return count;
  }

  static bool allImagesDownloaded(List<GalleryImage?>? images, int pageCount) {
    if (pageCount <= 0 || images == null || images.length < pageCount) {
      return false;
    }
    for (int serialNo = 0; serialNo < pageCount; serialNo++) {
      if (!isImageDownloaded(images[serialNo]?.downloadStatus)) {
        return false;
      }
    }
    return true;
  }

  /// Gallery may be marked [DownloadStatus.downloaded] only when the counted
  /// successes cover every page. [imageStatuses] is checked when provided so a
  /// double-counted [downloadedImageCount] cannot hide a failed/paused/missing
  /// page.
  static bool canMarkGalleryCompleted({
    required int pageCount,
    required int downloadedImageCount,
    Iterable<DownloadStatus?>? imageStatuses,
  }) {
    if (pageCount <= 0 || downloadedImageCount < pageCount) {
      return false;
    }
    if (imageStatuses == null) {
      return true;
    }
    int seen = 0;
    for (final DownloadStatus? status in imageStatuses) {
      if (!isImageDownloaded(status)) {
        return false;
      }
      seen++;
    }
    return seen >= pageCount;
  }

  /// Persisted `downloaded` with missing / failed / paused pages is corrupt.
  /// Demote to [DownloadStatus.paused] so the user can resume or retry.
  static DownloadStatus recoverGalleryStatus({
    required DownloadStatus persistedStatus,
    required int pageCount,
    required int downloadedImageCount,
  }) {
    if (pageCount > 0 && downloadedImageCount >= pageCount) {
      return DownloadStatus.downloaded;
    }
    if (persistedStatus == DownloadStatus.downloaded && downloadedImageCount < pageCount) {
      return DownloadStatus.paused;
    }
    return persistedStatus;
  }

  static bool isIncomplete({
    required int pageCount,
    required int downloadedImageCount,
  }) {
    return downloadedImageCount < pageCount;
  }

  /// Resume / retry is allowed whenever the gallery is not fully downloaded.
  /// Includes paused tasks, failed tasks, and galleries mis-marked completed.
  static bool canResumeGallery({
    required DownloadStatus status,
    required int pageCount,
    required int downloadedImageCount,
  }) {
    if (!isIncomplete(pageCount: pageCount, downloadedImageCount: downloadedImageCount) &&
        status == DownloadStatus.downloaded) {
      return false;
    }
    return status == DownloadStatus.paused ||
        status == DownloadStatus.downloadFailed ||
        status == DownloadStatus.downloaded ||
        status == DownloadStatus.none;
  }

  /// Individual retry is allowed for every image that is not successfully
  /// downloaded, including missing slots (`null` status).
  static bool canRetryImage(DownloadStatus? status) {
    return !isImageDownloaded(status);
  }

  /// Images that already have a parsed URL do not need another href fetch.
  /// Used by the post-href fan-out so resume/restart cannot submit a second
  /// byte download for the same serialNo.
  static bool needsHrefReconsider({
    required bool downloaded,
    required bool hasImageUrl,
    required bool hasHref,
  }) {
    return !downloaded && !hasImageUrl && !hasHref;
  }
}
