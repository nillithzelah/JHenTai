import 'dart:async';

import 'package:flutter/material.dart';

class SpeedComputer {
  Timer? timer;

  String speed = '0 B/s';

  int downloadedBytesLastTime = 0;
  int downloadedBytes = 0;
  int bytesPerSecond = 0;

  VoidCallback? updateCallback;

  SpeedComputer({this.updateCallback});

  bool isActive() {
    return timer?.isActive ?? false;
  }

  void start() {
    if (isActive()) {
      return;
    }
    timer = Timer.periodic(const Duration(seconds: 1), (_) => computeAndUpdateSpeed());
  }

  void computeAndUpdateSpeed() {
    final int prevDownloadedBytesLastTime = downloadedBytesLastTime;
    downloadedBytesLastTime = downloadedBytes;

    final int delta = downloadedBytes - prevDownloadedBytesLastTime;
    bytesPerSecond = delta < 0 ? 0 : delta;
    speed = formatSpeed(bytesPerSecond);
    updateCallback?.call();
  }

  /// Shared with the Android download notification so in-app and shade text match.
  static String formatSpeed(int bytesPerSecond) {
    if (bytesPerSecond <= 0) {
      return '0 B/s';
    }

    double value = bytesPerSecond.toDouble();
    if (value < 1024) {
      return '${value.toInt()} B/s';
    }

    value /= 1024;
    if (value < 1024) {
      return '${value.toInt()} KB/s';
    }

    value /= 1024;
    if (value < 1024) {
      return '${value.toStringAsFixed(1)} MB/s';
    }

    value /= 1024;
    return '${value.toStringAsFixed(2)} GB/s';
  }

  void resetDownloadedBytes(int bytes) {
    downloadedBytes = bytes;
    downloadedBytesLastTime = bytes;
    bytesPerSecond = 0;
  }

  void pause() {
    timer?.cancel();
    bytesPerSecond = 0;
    speed = '0 KB/s';
  }

  void dispose() {
    timer?.cancel();
    bytesPerSecond = 0;
  }
}
