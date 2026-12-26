import 'package:jhentai/src/service/gallery_download/gallery_download_scheduler.dart';

/// Discrete-event simulation of the gallery download parse/download pipeline.
///
/// Used to measure how duplicate thumbnail-page href tasks starve the
/// rate-limited parse executor (default 2 starts/s).
class GalleryDownloadPipelineSimConfig {
  const GalleryDownloadPipelineSimConfig({
    this.pageCount = 200,
    this.thumbsPerPage = 40,
    this.parseRatePerSec = 2,
    this.parseConcurrency = 4,
    this.downloadConcurrency = 6,
    this.hrefSeconds = 0.01,
    this.urlSeconds = 0.01,
    this.downloadSeconds = 3.0,
  });

  final int pageCount;
  final int thumbsPerPage;
  final int parseRatePerSec;
  final int parseConcurrency;
  final int downloadConcurrency;
  final double hrefSeconds;
  final double urlSeconds;
  final double downloadSeconds;
}

class GalleryDownloadPipelineSimResult {
  const GalleryDownloadPipelineSimResult({
    required this.urlsReadyAt,
    required this.finishedAt,
    required this.meanDownloadSlotsBusy,
    required this.hrefTasksSubmitted,
    required this.hrefTasksStarted,
    required this.hrefNetworkFetches,
    required this.urlTasksSubmitted,
  });

  final double urlsReadyAt;
  final double finishedAt;
  final double meanDownloadSlotsBusy;
  final int hrefTasksSubmitted;
  final int hrefTasksStarted;
  final int hrefNetworkFetches;
  final int urlTasksSubmitted;
}

GalleryDownloadPipelineSimResult simulateGalleryDownloadPipeline({
  required GalleryDownloadPipelineSimConfig config,
  required bool dedupeHrefBeforeSubmit,
  required bool fanOutUrlOnHrefPage,
  required bool skipHrefNetworkIfFilled,
}) {
  return _PipelineSim(
    config: config,
    dedupeHrefBeforeSubmit: dedupeHrefBeforeSubmit,
    fanOutUrlOnHrefPage: fanOutUrlOnHrefPage,
    skipHrefNetworkIfFilled: skipHrefNetworkIfFilled,
  ).run();
}

enum _Kind { href, url, download }

class _Task {
  _Task(this.kind, this.serialNo, this.priority);

  final _Kind kind;
  final int serialNo;
  final int priority;
}

class _Event implements Comparable<_Event> {
  _Event(this.time, this.seq, this.action);

  final double time;
  final int seq;
  final void Function() action;

  @override
  int compareTo(_Event other) {
    final int byTime = time.compareTo(other.time);
    if (byTime != 0) {
      return byTime;
    }
    return seq.compareTo(other.seq);
  }
}

class _PipelineSim {
  _PipelineSim({
    required this.config,
    required this.dedupeHrefBeforeSubmit,
    required this.fanOutUrlOnHrefPage,
    required this.skipHrefNetworkIfFilled,
  })  : hasHref = List<bool>.filled(config.pageCount, false),
        hasUrl = List<bool>.filled(config.pageCount, false),
        downloaded = List<bool>.filled(config.pageCount, false),
        scheduler = GalleryDownloadScheduler(
          pageCount: config.pageCount,
          thumbnailsCountPerPage: config.thumbsPerPage,
        );

  final GalleryDownloadPipelineSimConfig config;
  final bool dedupeHrefBeforeSubmit;
  final bool fanOutUrlOnHrefPage;
  final bool skipHrefNetworkIfFilled;
  final GalleryDownloadScheduler scheduler;
  final List<bool> hasHref;
  final List<bool> hasUrl;
  final List<bool> downloaded;

  final List<_Event> events = <_Event>[];
  final List<_Task> parseWaiting = <_Task>[];
  final List<_Task> downloadWaiting = <_Task>[];

  double time = 0;
  int seq = 0;
  int parseRunning = 0;
  int downloadRunning = 0;
  double lastParseStart = double.negativeInfinity;
  bool parseWakeScheduled = false;

  int hrefTasksSubmitted = 0;
  int hrefTasksStarted = 0;
  int hrefNetworkFetches = 0;
  int urlTasksSubmitted = 0;

  double urlsReadyAt = -1;
  double finishedAt = -1;
  double downloadBusyIntegral = 0;
  double lastBusySample = 0;

  GalleryDownloadPipelineSimResult run() {
    for (int serialNo = 0; serialNo < config.pageCount; serialNo++) {
      _processImage(serialNo);
    }
    _tryStartParse();
    _tryStartDownload();

    while (events.isNotEmpty) {
      events.sort();
      final _Event event = events.removeAt(0);
      _advanceBusy(event.time);
      time = event.time;
      event.action();
    }

    return GalleryDownloadPipelineSimResult(
      urlsReadyAt: urlsReadyAt,
      finishedAt: finishedAt,
      meanDownloadSlotsBusy:
          finishedAt <= 0 ? 0 : downloadBusyIntegral / finishedAt,
      hrefTasksSubmitted: hrefTasksSubmitted,
      hrefTasksStarted: hrefTasksStarted,
      hrefNetworkFetches: hrefNetworkFetches,
      urlTasksSubmitted: urlTasksSubmitted,
    );
  }

  void _processImage(int serialNo) {
    if (dedupeHrefBeforeSubmit) {
      final GalleryImageWork work = scheduler.nextWork(
        serialNo: serialNo,
        downloaded: downloaded[serialNo],
        hasImageUrl: hasUrl[serialNo],
        hasHref: hasHref[serialNo],
      );
      switch (work) {
        case GalleryImageWork.none:
          return;
        case GalleryImageWork.downloadBytes:
          _submitDownload(serialNo);
          return;
        case GalleryImageWork.parseImageUrl:
          _submitUrl(serialNo, alreadyMarked: true);
          return;
        case GalleryImageWork.parseImageHref:
          _submitHref(serialNo);
          return;
      }
    }

    if (downloaded[serialNo]) {
      return;
    }
    if (hasUrl[serialNo]) {
      _submitDownload(serialNo);
      return;
    }
    if (hasHref[serialNo]) {
      _submitUrl(serialNo, alreadyMarked: false);
      return;
    }
    _submitHref(serialNo);
  }

  void _submitHref(int serialNo) {
    hrefTasksSubmitted++;
    parseWaiting.add(_Task(_Kind.href, serialNo, serialNo));
    _tryStartParse();
  }

  void _submitUrl(int serialNo, {required bool alreadyMarked}) {
    if (!alreadyMarked && !scheduler.queuedUrlParses.add(serialNo)) {
      return;
    }
    urlTasksSubmitted++;
    parseWaiting.add(_Task(_Kind.url, serialNo, serialNo));
    _tryStartParse();
  }

  void _submitDownload(int serialNo) {
    downloadWaiting.add(_Task(_Kind.download, serialNo, serialNo));
    _tryStartDownload();
  }

  void _tryStartParse() {
    final double gap = 1.0 / config.parseRatePerSec;
    while (parseRunning < config.parseConcurrency && parseWaiting.isNotEmpty) {
      if (time - lastParseStart < gap) {
        if (!parseWakeScheduled) {
          parseWakeScheduled = true;
          _at(lastParseStart + gap, () {
            parseWakeScheduled = false;
            _tryStartParse();
          });
        }
        return;
      }
      parseWaiting.sort((_Task a, _Task b) => a.priority.compareTo(b.priority));
      final _Task task = parseWaiting.removeAt(0);
      parseRunning++;
      lastParseStart = time;
      if (task.kind == _Kind.href) {
        hrefTasksStarted++;
        final bool skipNetwork =
            skipHrefNetworkIfFilled && hasHref[task.serialNo];
        if (!skipNetwork) {
          hrefNetworkFetches++;
        }
        final double duration = skipNetwork ? 0 : config.hrefSeconds;
        _at(time + duration, () {
          parseRunning--;
          _onHrefDone(task.serialNo, fetched: !skipNetwork);
          _tryStartParse();
        });
      } else {
        _at(time + config.urlSeconds, () {
          parseRunning--;
          _onUrlDone(task.serialNo);
          _tryStartParse();
        });
      }
    }
  }

  void _tryStartDownload() {
    while (downloadRunning < config.downloadConcurrency &&
        downloadWaiting.isNotEmpty) {
      downloadWaiting
          .sort((_Task a, _Task b) => a.priority.compareTo(b.priority));
      final _Task task = downloadWaiting.removeAt(0);
      downloadRunning++;
      _at(time + config.downloadSeconds, () {
        downloadRunning--;
        downloaded[task.serialNo] = true;
        if (downloaded.every((bool v) => v)) {
          finishedAt = time;
        }
        _tryStartDownload();
      });
    }
  }

  void _onHrefDone(int serialNo, {required bool fetched}) {
    final int page = serialNo ~/ config.thumbsPerPage;
    final int from = page * config.thumbsPerPage;
    final int to =
        (from + config.thumbsPerPage - 1).clamp(0, config.pageCount - 1);
    if (fetched) {
      for (int i = from; i <= to; i++) {
        hasHref[i] = true;
      }
    }
    scheduler.hrefTaskFinished(page);

    if (fanOutUrlOnHrefPage) {
      final List<int> serialNos = scheduler.serialNosToParseUrl(
        fromInclusive: from,
        toInclusive: to,
        downloaded: (int i) => downloaded[i],
        hasImageUrl: (int i) => hasUrl[i],
        hasHref: (int i) => hasHref[i],
      );
      for (final int i in serialNos) {
        _submitUrl(i, alreadyMarked: true);
      }
    } else if (hasHref[serialNo] &&
        !hasUrl[serialNo] &&
        !downloaded[serialNo]) {
      _submitUrl(serialNo, alreadyMarked: false);
    }
  }

  void _onUrlDone(int serialNo) {
    hasUrl[serialNo] = true;
    scheduler.urlParseFinished(serialNo);
    if (hasUrl.every((bool v) => v) && urlsReadyAt < 0) {
      urlsReadyAt = time;
    }
    _submitDownload(serialNo);
  }

  void _at(double when, void Function() action) {
    events.add(_Event(when, seq++, action));
  }

  void _advanceBusy(double nextTime) {
    if (nextTime < lastBusySample) {
      return;
    }
    downloadBusyIntegral += downloadRunning * (nextTime - lastBusySample);
    lastBusySample = nextTime;
  }
}
