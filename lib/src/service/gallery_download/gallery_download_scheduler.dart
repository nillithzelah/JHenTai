/// Schedules gallery-download parse work so thumbnail-page href fetches are
/// not duplicated per image.
///
/// EH page parsing is rate-limited (default 2 starts / second). The executor
/// counts a start **before** the task body runs, so a duplicate href task that
/// no-ops still burns a slot. Duplicates must never be submitted.
enum GalleryImageWork {
  none,
  downloadBytes,
  parseImageUrl,
  parseImageHref,
}

/// Pure scheduler. [GalleryDownloadService] owns network, DB, and executors.
class GalleryDownloadScheduler {
  GalleryDownloadScheduler({
    required this.pageCount,
    required this.thumbnailsCountPerPage,
  });

  int pageCount;
  int thumbnailsCountPerPage;

  /// Thumbnail-page indexes with a href-parse task already queued or running.
  final Set<int> queuedHrefPages = <int>{};

  /// serialNos with a URL-parse task already queued or running.
  final Set<int> queuedUrlParses = <int>{};

  /// serialNos with a byte-download task already queued or running.
  final Set<int> queuedDownloads = <int>{};

  int hrefPageIndex(int serialNo, [int? thumbsPerPage]) {
    final int size = thumbsPerPage ?? thumbnailsCountPerPage;
    if (size <= 0) {
      return 0;
    }
    return serialNo ~/ size;
  }

  /// Decide the next submitted task for [serialNo]. Mutates queue sets so a
  /// second call for the same page / serialNo returns [GalleryImageWork.none].
  GalleryImageWork nextWork({
    required int serialNo,
    required bool downloaded,
    required bool hasImageUrl,
    required bool hasHref,
    int? thumbnailsCountPerPage,
  }) {
    if (serialNo < 0 || serialNo >= pageCount) {
      return GalleryImageWork.none;
    }
    if (downloaded) {
      return GalleryImageWork.none;
    }
    if (hasImageUrl) {
      if (!queuedDownloads.add(serialNo)) {
        return GalleryImageWork.none;
      }
      return GalleryImageWork.downloadBytes;
    }
    if (hasHref) {
      if (!queuedUrlParses.add(serialNo)) {
        return GalleryImageWork.none;
      }
      return GalleryImageWork.parseImageUrl;
    }
    final int page = hrefPageIndex(serialNo, thumbnailsCountPerPage);
    if (!queuedHrefPages.add(page)) {
      return GalleryImageWork.none;
    }
    return GalleryImageWork.parseImageHref;
  }

  /// After a thumbnail page is filled, serialNos on that page that still need
  /// URL parsing. Marks them queued so a leftover href task cannot submit
  /// another copy.
  List<int> serialNosToParseUrl({
    required int fromInclusive,
    required int toInclusive,
    required bool Function(int serialNo) downloaded,
    required bool Function(int serialNo) hasImageUrl,
    required bool Function(int serialNo) hasHref,
  }) {
    final List<int> out = <int>[];
    final int from = fromInclusive.clamp(0, pageCount - 1);
    final int to = toInclusive.clamp(0, pageCount - 1);
    if (from > to) {
      return out;
    }
    for (int serialNo = from; serialNo <= to; serialNo++) {
      if (downloaded(serialNo) || hasImageUrl(serialNo) || !hasHref(serialNo)) {
        continue;
      }
      if (queuedUrlParses.add(serialNo)) {
        out.add(serialNo);
      }
    }
    return out;
  }

  void hrefTaskFinished(int pageIndex) {
    queuedHrefPages.remove(pageIndex);
  }

  void urlParseFinished(int serialNo) {
    queuedUrlParses.remove(serialNo);
  }

  void downloadTaskFinished(int serialNo) {
    queuedDownloads.remove(serialNo);
  }

  /// nl / retry path submits URL parse without [nextWork].
  void markUrlParseQueued(int serialNo) {
    queuedUrlParses.add(serialNo);
  }

  /// DioException retry of an href page keeps the lock so a leftover
  /// processImage cannot submit a second fetch of the same thumbnail page.
  void markHrefPageQueued(int pageIndex) {
    queuedHrefPages.add(pageIndex);
  }

  /// Direct download submit (URL parse finished, retry) without [nextWork].
  void markDownloadQueued(int serialNo) {
    queuedDownloads.add(serialNo);
  }

  /// Watchdog / unexpected exception: drop in-flight locks for one image so
  /// [nextWork] can submit again. Href page locks stay if other serialNos on
  /// that page still need them.
  void releaseImageWork(int serialNo) {
    queuedUrlParses.remove(serialNo);
    queuedDownloads.remove(serialNo);
  }

  /// After a thumbnail page fills, only images that still lack href, URL, and
  /// bytes should be reconsidered. Images restored from DB already have URLs
  /// while [hasHref] is still false until that page is parsed.
  bool needsHrefReconsider({
    required bool downloaded,
    required bool hasImageUrl,
    required bool hasHref,
  }) {
    return !downloaded && !hasImageUrl && !hasHref;
  }

  /// Call when the site's actual thumbs-per-page differs from the estimate so
  /// later images can queue the correct page indexes.
  void onThumbnailsCountPerPageChanged(int newCount) {
    thumbnailsCountPerPage = newCount;
    queuedHrefPages.clear();
  }

  /// Pause / cancel: waiting tasks are dropped; resume must be allowed to
  /// submit again.
  void resetQueues() {
    queuedHrefPages.clear();
    queuedUrlParses.clear();
    queuedDownloads.clear();
  }
}
