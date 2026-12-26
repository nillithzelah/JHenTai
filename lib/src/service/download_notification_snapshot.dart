import 'package:jhentai/src/utils/speed_computer.dart';

/// Pure snapshot of what the Android download keep-alive notification should
/// show. Built from gallery/archive progress so it can be unit-tested without
/// GetX, MethodChannel, or a running service.
class GalleryNotificationProgress {
  const GalleryNotificationProgress({
    required this.curCount,
    required this.totalCount,
    required this.bytesPerSecond,
  });

  final int curCount;
  final int totalCount;
  final int bytesPerSecond;

  double get fraction {
    if (totalCount <= 0) {
      return 0;
    }
    return (curCount / totalCount).clamp(0.0, 1.0);
  }

  bool get hasNumericProgress => totalCount > 0;
}

enum ArchiveNotificationPhase {
  /// Unlocking, parsing URLs, waiting for an isolate, etc.
  preparing,

  /// Bytes are flowing (or the file is fully downloaded and queued to unpack).
  downloading,

  unpacking,
}

class ArchiveNotificationProgress {
  const ArchiveNotificationProgress({
    required this.downloadedBytes,
    required this.totalBytes,
    required this.bytesPerSecond,
    required this.phase,
  });

  final int downloadedBytes;
  final int totalBytes;
  final int bytesPerSecond;
  final ArchiveNotificationPhase phase;

  double get fraction {
    switch (phase) {
      case ArchiveNotificationPhase.preparing:
        return 0;
      case ArchiveNotificationPhase.unpacking:
        return 1;
      case ArchiveNotificationPhase.downloading:
        if (totalBytes <= 0) {
          return 0;
        }
        return (downloadedBytes / totalBytes).clamp(0.0, 1.0);
    }
  }

  bool get hasNumericProgress =>
      phase == ArchiveNotificationPhase.unpacking || (totalBytes > 0 && phase == ArchiveNotificationPhase.downloading);
}

enum DownloadNotificationPhase {
  downloading,
  stalled,
  quotaPaused,
}

class DownloadNotificationSnapshot {
  static const int progressMax = 1000;
  static const Duration stallVisibleAfter = Duration(seconds: 20);

  const DownloadNotificationSnapshot({
    required this.galleryCount,
    required this.archiveCount,
    required this.galleryCurCount,
    required this.galleryTotalCount,
    required this.archiveDownloadedBytes,
    required this.archiveTotalBytes,
    required this.bytesPerSecond,
    required this.progress,
    required this.indeterminate,
    this.phase = DownloadNotificationPhase.downloading,
  });

  final int galleryCount;
  final int archiveCount;
  final int galleryCurCount;
  final int galleryTotalCount;
  final int archiveDownloadedBytes;
  final int archiveTotalBytes;
  final int bytesPerSecond;
  final int progress;
  final bool indeterminate;
  final DownloadNotificationPhase phase;

  int get taskCount => galleryCount + archiveCount;

  int get max => progressMax;

  String get formattedSpeed => SpeedComputer.formatSpeed(bytesPerSecond);

  factory DownloadNotificationSnapshot.fromTasks({
    required List<GalleryNotificationProgress> galleries,
    required List<ArchiveNotificationProgress> archives,
  }) {
    int galleryCur = 0;
    int galleryTotal = 0;
    int archiveDownloaded = 0;
    int archiveTotal = 0;
    int bytesPerSecond = 0;
    double fractionSum = 0;
    int fractionCount = 0;
    bool anyNumeric = false;

    for (final GalleryNotificationProgress gallery in galleries) {
      galleryCur += gallery.curCount;
      galleryTotal += gallery.totalCount;
      bytesPerSecond += gallery.bytesPerSecond < 0 ? 0 : gallery.bytesPerSecond;
      fractionSum += gallery.fraction;
      fractionCount++;
      if (gallery.hasNumericProgress) {
        anyNumeric = true;
      }
    }

    for (final ArchiveNotificationProgress archive in archives) {
      archiveDownloaded += archive.downloadedBytes < 0 ? 0 : archive.downloadedBytes;
      archiveTotal += archive.totalBytes < 0 ? 0 : archive.totalBytes;
      bytesPerSecond += archive.bytesPerSecond < 0 ? 0 : archive.bytesPerSecond;
      fractionSum += archive.fraction;
      fractionCount++;
      if (archive.hasNumericProgress) {
        anyNumeric = true;
      }
    }

    final bool indeterminate = fractionCount == 0 || !anyNumeric;
    final int progress = indeterminate || fractionCount == 0
        ? 0
        : ((fractionSum / fractionCount) * progressMax).round().clamp(0, progressMax);

    return DownloadNotificationSnapshot(
      galleryCount: galleries.length,
      archiveCount: archives.length,
      galleryCurCount: galleryCur,
      galleryTotalCount: galleryTotal,
      archiveDownloadedBytes: archiveDownloaded,
      archiveTotalBytes: archiveTotal,
      bytesPerSecond: bytesPerSecond,
      progress: progress,
      indeterminate: indeterminate,
    );
  }

  DownloadNotificationSnapshot withPhase(DownloadNotificationPhase phase) {
    return DownloadNotificationSnapshot(
      galleryCount: galleryCount,
      archiveCount: archiveCount,
      galleryCurCount: galleryCurCount,
      galleryTotalCount: galleryTotalCount,
      archiveDownloadedBytes: archiveDownloadedBytes,
      archiveTotalBytes: archiveTotalBytes,
      bytesPerSecond: bytesPerSecond,
      progress: progress,
      indeterminate: indeterminate,
      phase: phase,
    );
  }

  /// Stalled once bytes and page counts have both stood still for [stallAfter].
  ///
  /// There is deliberately no "URL parse executor is busy" exemption (fixed
  /// 2026-12-25): after a full-gallery re-parse that executor stays busy for
  /// minutes at 0 B/s, and once a parse task hangs it stays busy for good —
  /// the shade kept saying "downloading · 0 B/s" in both cases.
  static DownloadNotificationPhase resolvePhase({
    required bool quotaPaused,
    required int taskCount,
    required int bytesPerSecond,
    required DateTime now,
    required DateTime? lastProgressAt,
    Duration stallAfter = stallVisibleAfter,
  }) {
    if (quotaPaused) {
      return DownloadNotificationPhase.quotaPaused;
    }
    if (taskCount <= 0) {
      return DownloadNotificationPhase.downloading;
    }
    if (bytesPerSecond > 0) {
      return DownloadNotificationPhase.downloading;
    }
    if (lastProgressAt != null && now.difference(lastProgressAt) >= stallAfter) {
      return DownloadNotificationPhase.stalled;
    }
    return DownloadNotificationPhase.downloading;
  }

  /// Title shown in the collapsed status-bar / shade row. Speed lives here so
  /// OEM "ongoing download" banners that only show the title still expose it.
  /// Quota pause omits the fake "0 B/s" so the row is not mistaken for an
  /// active download.
  String buildTitle({
    required String downloadingLabel,
    String? stalledLabel,
    String? quotaPausedLabel,
  }) {
    switch (phase) {
      case DownloadNotificationPhase.quotaPaused:
        return quotaPausedLabel ?? downloadingLabel;
      case DownloadNotificationPhase.stalled:
        return '${stalledLabel ?? downloadingLabel} · $formattedSpeed';
      case DownloadNotificationPhase.downloading:
        return '$downloadingLabel · $formattedSpeed';
    }
  }

  /// Body: task count plus page and/or byte totals when they exist.
  String buildText({
    required String tasksLabel,
    required String Function(int bytes) formatBytes,
  }) {
    final List<String> parts = <String>[tasksLabel];
    if (galleryTotalCount > 0) {
      parts.add('$galleryCurCount/$galleryTotalCount');
    }
    if (archiveTotalBytes > 0) {
      parts.add('${formatBytes(archiveDownloadedBytes)}/${formatBytes(archiveTotalBytes)}');
    }
    return parts.join(' · ');
  }

  bool samePayload(DownloadNotificationSnapshot other) {
    return galleryCount == other.galleryCount &&
        archiveCount == other.archiveCount &&
        galleryCurCount == other.galleryCurCount &&
        galleryTotalCount == other.galleryTotalCount &&
        archiveDownloadedBytes == other.archiveDownloadedBytes &&
        archiveTotalBytes == other.archiveTotalBytes &&
        bytesPerSecond == other.bytesPerSecond &&
        progress == other.progress &&
        indeterminate == other.indeterminate &&
        phase == other.phase;
  }
}

/// Tracks when download progress last moved, so the notification can tell a
/// quiet phase from a hung one. Bytes flowing, a gallery page finishing, or an
/// archive's byte count growing all count as progress. "A parse executor has
/// tasks" does not: it says nothing about whether anything is moving.
///
/// Pure (no clocks, no timers): the service feeds every snapshot in and passes
/// the returned time to [DownloadNotificationSnapshot.resolvePhase].
class DownloadProgressTracker {
  int? _lastGalleryCurCount;
  int? _lastArchiveDownloadedBytes;

  /// Time of the last observed progress; null while no task is running.
  DateTime? lastProgressAt;

  /// Forget everything; the next task starts a fresh grace window.
  void reset() {
    lastProgressAt = null;
    _lastGalleryCurCount = null;
    _lastArchiveDownloadedBytes = null;
  }

  /// Feed the latest [snapshot] taken at [now]; returns [lastProgressAt].
  DateTime? observe(DownloadNotificationSnapshot snapshot, DateTime now) {
    if (snapshot.taskCount <= 0) {
      reset();
      return null;
    }

    final int? lastGalleryCurCount = _lastGalleryCurCount;
    final int? lastArchiveDownloadedBytes = _lastArchiveDownloadedBytes;
    _lastGalleryCurCount = snapshot.galleryCurCount;
    _lastArchiveDownloadedBytes = snapshot.archiveDownloadedBytes;

    final bool moved = snapshot.bytesPerSecond > 0 ||
        (lastGalleryCurCount != null && snapshot.galleryCurCount != lastGalleryCurCount) ||
        (lastArchiveDownloadedBytes != null && snapshot.archiveDownloadedBytes != lastArchiveDownloadedBytes);
    if (moved || lastProgressAt == null) {
      lastProgressAt = now;
    }
    return lastProgressAt;
  }
}
