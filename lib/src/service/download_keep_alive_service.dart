import 'dart:async';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/service/archive_download_service.dart';
import 'package:jhentai/src/service/download_activity_hub.dart';
import 'package:jhentai/src/service/download_keep_alive_policy.dart';
import 'package:jhentai/src/service/download_notification_snapshot.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_service.dart';
import 'package:jhentai/src/service/jh_service.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/utils/byte_util.dart';
import 'package:jhentai/src/utils/permission_util.dart';

DownloadKeepAliveService downloadKeepAliveService = DownloadKeepAliveService();

/// Starts an Android dataSync foreground service while gallery or archive
/// downloads are active so the OS does not freeze the Flutter process.
class DownloadKeepAliveService with JHLifeCircleBeanErrorCatch implements JHLifeCircleBean {
  static const MethodChannel _channel = MethodChannel('top.jtmonster.jhentai/download_keep_alive');

  /// The shade is re-evaluated on its own clock, not only when a download
  /// service happens to report. A hung executor reports nothing for minutes,
  /// yet the row still has to switch to "stalled" once
  /// [DownloadNotificationSnapshot.stallVisibleAfter] has passed.
  static const Duration _refreshInterval = Duration(seconds: 5);

  Timer? _debounce;
  Timer? _refreshTimer;
  bool _ready = false;
  bool _running = false;
  bool _requestingNotificationPermission = false;
  DownloadNotificationSnapshot? _lastSnapshot;
  final DownloadProgressTracker _progress = DownloadProgressTracker();

  @override
  List<JHLifeCircleBean> get initDependencies => super.initDependencies
    ..add(galleryDownloadService)
    ..add(archiveDownloadService);

  @override
  Future<void> doInitBean() async {
    Get.put(this, permanent: true);
  }

  @override
  Future<void> doAfterBeanReady() async {
    if (!GetPlatform.isAndroid) {
      return;
    }

    DownloadActivityHub.addListener(scheduleSync);
    _ready = true;
    await sync();
  }

  /// Called from download services on every UI update. Start immediately so
  /// the service is up before the user can leave the app; debounce stops and
  /// notification text / progress updates.
  void scheduleSync() {
    if (!_ready || !GetPlatform.isAndroid) {
      return;
    }

    final DownloadNotificationSnapshot snapshot = currentSnapshot();
    final bool shouldRun = _shouldKeepForeground(snapshot);

    if (shouldRun && !_running) {
      _debounce?.cancel();
      unawaited(sync(snapshot: snapshot));
      return;
    }

    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      unawaited(sync());
    });
  }

  Future<void> sync({DownloadNotificationSnapshot? snapshot}) async {
    if (!GetPlatform.isAndroid) {
      return;
    }

    final DownloadNotificationSnapshot current = snapshot ?? currentSnapshot();
    final bool shouldRun = _shouldKeepForeground(current);

    if (!shouldRun) {
      _lastSnapshot = null;
      _progress.reset();
      _stopRefreshTimer();
      if (_running) {
        await _stopNative();
      }
      return;
    }

    /// Unchanged row on a running service: nothing to post, and no need to ask
    /// for the notification permission again either (it is asked per post).
    if (_running && _lastSnapshot?.samePayload(current) == true) {
      return;
    }

    await _ensureNotificationPermission();

    final DownloadNotificationPhase? previousPhase = _lastSnapshot?.phase;
    final String title = current.buildTitle(
      downloadingLabel: 'downloading'.tr,
      stalledLabel: 'downloadNotificationStalled'.tr,
      quotaPausedLabel: 'downloadNotificationQuotaPaused'.tr,
    );
    final String text = current.buildText(
      tasksLabel: 'backgroundDownloadNotification'.trArgs(['${current.taskCount}']),
      formatBytes: (int bytes) => byte2String(bytes.toDouble()),
    );
    await _startNative(
      title: title,
      text: text,
      progress: current.progress,
      max: current.max,
      indeterminate: current.indeterminate,
    );
    _lastSnapshot = current;
    if (previousPhase != current.phase) {
      _logPhase(previousPhase, current);
    }
    _startRefreshTimer();
  }

  bool _shouldKeepForeground(DownloadNotificationSnapshot snapshot) {
    return DownloadKeepAlivePolicy.shouldKeepAlive(
      galleryDownloadingCount: snapshot.galleryCount,
      archiveInProgressCount: snapshot.archiveCount,
      quotaPaused: snapshot.phase == DownloadNotificationPhase.quotaPaused,
    );
  }

  DownloadNotificationSnapshot currentSnapshot() {
    final bool quotaPaused = galleryDownloadService.quotaLimited;
    final List<GalleryNotificationProgress> galleries = galleryDownloadService.galleryDownloadInfos.values
        .where((GalleryDownloadInfo g) {
          final DownloadStatus status = g.downloadProgress.downloadStatus;
          return DownloadKeepAlivePolicy.isGalleryStatusInProgress(status) ||
              (quotaPaused && status == DownloadStatus.paused);
        })
        .map(
          (GalleryDownloadInfo g) => GalleryNotificationProgress(
            curCount: g.downloadProgress.curCount,
            totalCount: g.downloadProgress.totalCount,
            bytesPerSecond: g.speedComputer.bytesPerSecond,
          ),
        )
        .toList();

    final List<ArchiveNotificationProgress> archives = archiveDownloadService.archiveDownloadInfos.values
        .where((ArchiveDownloadInfo info) => DownloadKeepAlivePolicy.isArchiveStatusInProgress(info.archiveStatus))
        .map(
          (ArchiveDownloadInfo info) => ArchiveNotificationProgress(
            downloadedBytes: info.speedComputer.downloadedBytes,
            totalBytes: info.size,
            bytesPerSecond: info.speedComputer.bytesPerSecond,
            phase: DownloadKeepAlivePolicy.archiveNotificationPhase(info.archiveStatus),
          ),
        )
        .toList();

    final DownloadNotificationSnapshot snapshot = DownloadNotificationSnapshot.fromTasks(
      galleries: galleries,
      archives: archives,
    );

    final DateTime now = DateTime.now();
    return snapshot.withPhase(
      DownloadNotificationSnapshot.resolvePhase(
        quotaPaused: quotaPaused,
        taskCount: snapshot.taskCount,
        bytesPerSecond: snapshot.bytesPerSecond,
        now: now,
        lastProgressAt: _progress.observe(snapshot, now),
      ),
    );
  }

  /// The row is only re-posted when its payload changes, so the switch to
  /// "stalled" needs a sync that nobody else triggers: poll while running.
  void _startRefreshTimer() {
    _refreshTimer ??= Timer.periodic(_refreshInterval, (_) => unawaited(sync()));
  }

  void _stopRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  /// Phase changes go to the standard log, not verbose-only download logging
  /// (2026-12-25: a real device sat at "downloading · 0 B/s" and the log held
  /// no line saying what the executors were doing). Only on transitions, so it
  /// cannot spam. No titles, no URLs.
  void _logPhase(DownloadNotificationPhase? from, DownloadNotificationSnapshot snapshot) {
    final String pages = '${snapshot.galleryCurCount}/${snapshot.galleryTotalCount}';
    final String lastProgress = _progress.lastProgressAt == null
        ? 'never moved'
        : 'last moved ${DateTime.now().difference(_progress.lastProgressAt!).inSeconds}s ago';
    final String detail =
        '${snapshot.taskCount} task(s), $pages pages, ${snapshot.formattedSpeed}, $lastProgress | $_executorSummary()';
    final String transition = '${from?.name ?? 'start'} -> ${snapshot.phase.name}';

    if (snapshot.phase == DownloadNotificationPhase.stalled) {
      log.warning('Download notification stalled ($transition): $detail');
      return;
    }
    log.info('Download notification ($transition): $detail');
  }

  String _executorSummary() {
    try {
      return galleryDownloadService.executorSummary();
    } catch (_) {
      return 'executors: not started';
    }
  }

  Future<void> _ensureNotificationPermission() async {
    if (_requestingNotificationPermission) {
      return;
    }
    _requestingNotificationPermission = true;
    try {
      await requestNotificationPermission();
    } finally {
      _requestingNotificationPermission = false;
    }
  }

  Future<void> _startNative({
    required String title,
    required String text,
    required int progress,
    required int max,
    required bool indeterminate,
  }) async {
    try {
      await _channel.invokeMethod('start', <String, dynamic>{
        'title': title,
        'text': text,
        'progress': progress,
        'max': max,
        'indeterminate': indeterminate,
      });
      if (!_running) {
        log.info('Started Android download keep-alive foreground service');
      }
      _running = true;
    } catch (e, stack) {
      log.error('Failed to start download keep-alive service', e, stack);
    }
  }

  Future<void> _stopNative() async {
    try {
      await _channel.invokeMethod('stop');
      _running = false;
      log.info('Stopped Android download keep-alive foreground service');
    } catch (e, stack) {
      log.error('Failed to stop download keep-alive service', e, stack);
    }
  }
}
