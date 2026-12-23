import 'dart:async';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/service/archive_download_service.dart';
import 'package:jhentai/src/service/download_activity_hub.dart';
import 'package:jhentai/src/service/download_keep_alive_policy.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_service.dart';
import 'package:jhentai/src/service/jh_service.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/utils/permission_util.dart';

DownloadKeepAliveService downloadKeepAliveService = DownloadKeepAliveService();

/// Starts an Android dataSync foreground service while gallery or archive
/// downloads are active so the OS does not freeze the Flutter process.
class DownloadKeepAliveService with JHLifeCircleBeanErrorCatch implements JHLifeCircleBean {
  static const MethodChannel _channel = MethodChannel('top.jtmonster.jhentai/download_keep_alive');

  Timer? _debounce;
  bool _ready = false;
  bool _running = false;
  bool _requestingNotificationPermission = false;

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
  /// notification text updates.
  void scheduleSync() {
    if (!_ready || !GetPlatform.isAndroid) {
      return;
    }

    final bool shouldRun = DownloadKeepAlivePolicy.shouldKeepAlive(
      galleryDownloadingCount: galleryDownloadService.activeDownloadCount,
      archiveInProgressCount: archiveDownloadService.activeDownloadCount,
    );

    if (shouldRun && !_running) {
      _debounce?.cancel();
      unawaited(sync());
      return;
    }

    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      unawaited(sync());
    });
  }

  Future<void> sync() async {
    if (!GetPlatform.isAndroid) {
      return;
    }

    final int galleryCount = galleryDownloadService.activeDownloadCount;
    final int archiveCount = archiveDownloadService.activeDownloadCount;
    final bool shouldRun = DownloadKeepAlivePolicy.shouldKeepAlive(
      galleryDownloadingCount: galleryCount,
      archiveInProgressCount: archiveCount,
    );

    if (!shouldRun) {
      if (_running) {
        await _stopNative();
      }
      return;
    }

    await _ensureNotificationPermission();

    final String title = 'downloading'.tr;
    final String text = 'backgroundDownloadNotification'.trArgs(['${galleryCount + archiveCount}']);
    await _startNative(title, text);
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

  Future<void> _startNative(String title, String text) async {
    try {
      await _channel.invokeMethod('start', <String, String>{'title': title, 'text': text});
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
