import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/exception/eh_image_exception.dart';
import 'package:jhentai/src/exception/eh_site_exception.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_scheduler.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_watchdog.dart';
import 'package:jhentai/src/utils/sqlite_exception_util.dart';

void main() {
  group('0-byte residue and redownload', () {
    test('0-byte leftover must be deleted and redownloaded', () {
      expect(GalleryDownloadWatchdog.shouldDeleteZeroByteResidue(0), isTrue);
      expect(GalleryDownloadWatchdog.shouldDeleteZeroByteResidue(1), isFalse);
      expect(GalleryDownloadWatchdog.shouldDeleteZeroByteResidue(null), isFalse);

      expect(
        GalleryDownloadWatchdog.needsRedownload(downloaded: false, fileLength: 0),
        isTrue,
      );
      expect(
        GalleryDownloadWatchdog.needsRedownload(downloaded: true, fileLength: 0),
        isTrue,
        reason: 'a downloaded flag with an empty file is corrupt',
      );
      expect(
        GalleryDownloadWatchdog.needsRedownload(downloaded: true, fileLength: 128),
        isFalse,
      );
      expect(
        GalleryDownloadWatchdog.needsRedownload(downloaded: true, fileLength: null),
        isTrue,
        reason: 'downloaded but missing on disk',
      );
      expect(
        GalleryDownloadWatchdog.needsRedownload(downloaded: false, fileLength: null),
        isTrue,
      );
    });

    test('reparse on empty files and on odd recovery attempts', () {
      expect(
        GalleryDownloadWatchdog.shouldReparseUrl(zeroByteOrMissing: true, recoveryAttempt: 2),
        isTrue,
      );
      expect(
        GalleryDownloadWatchdog.shouldReparseUrl(zeroByteOrMissing: false, recoveryAttempt: 1),
        isTrue,
      );
      expect(
        GalleryDownloadWatchdog.shouldReparseUrl(zeroByteOrMissing: false, recoveryAttempt: 2),
        isFalse,
        reason: 'even recoveries reuse a still-valid keystamp',
      );
    });
  });

  group('UNIQUE constraint / scheduler slot leak', () {
    test('detects the Drift SqliteException(1555) message without logging secrets', () {
      expect(
        isSqliteUniqueConstraint(
          Exception('SqliteException(1555): UNIQUE constraint failed: image.gid, image.serialNo'),
        ),
        isTrue,
      );
      expect(isSqliteUniqueConstraint(Exception('connection reset')), isFalse);
      expect(
        isSqliteUniqueConstraint(_FakeSqliteException(sqliteConstraintPrimaryKey)),
        isTrue,
      );
      expect(isSqliteUniqueConstraint(_FakeSqliteException(19)), isTrue);
    });

    test('a leaked url-parse slot blocks nextWork until it is released', () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 4, thumbnailsCountPerPage: 40);

      expect(
        scheduler.nextWork(serialNo: 2, downloaded: false, hasImageUrl: false, hasHref: true),
        GalleryImageWork.parseImageUrl,
      );
      expect(
        scheduler.nextWork(serialNo: 2, downloaded: false, hasImageUrl: false, hasHref: true),
        GalleryImageWork.none,
        reason: 'UNIQUE crash used to leave this lock held forever',
      );

      scheduler.urlParseFinished(2);
      expect(
        scheduler.nextWork(serialNo: 2, downloaded: false, hasImageUrl: false, hasHref: true),
        GalleryImageWork.parseImageUrl,
      );
    });

    test('releaseImageWork unblocks both parse and download after an executor crash', () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 4, thumbnailsCountPerPage: 40);
      scheduler.nextWork(serialNo: 1, downloaded: false, hasImageUrl: true, hasHref: true);
      expect(scheduler.queuedDownloads, {1});

      scheduler.releaseImageWork(1);
      expect(scheduler.queuedDownloads, isEmpty);
      expect(
        scheduler.nextWork(serialNo: 1, downloaded: false, hasImageUrl: true, hasHref: true),
        GalleryImageWork.downloadBytes,
      );
    });
  });

  group('watchdog stall detection', () {
    final DateTime t0 = DateTime.utc(2026, 12, 25, 14, 32);

    /// A gallery with [incompleteCount] pages left, idle for [idle] since its
    /// last progress, tracking [galleryTaskCount] tasks of which
    /// [waitingTaskCount] have not started yet.
    GalleryDownloadWatchdogAction evaluateAt(
      Duration idle, {
      int incompleteCount = 399,
      int galleryTaskCount = 0,
      int waitingTaskCount = 0,
      int bytesPerSecond = 0,
      bool hasZeroByteIncomplete = false,
      DateTime? lastRecoveryAt,
      int recoveryCount = 0,
      bool galleryDownloading = true,
    }) {
      return GalleryDownloadWatchdog.evaluate(
        galleryDownloading: galleryDownloading,
        incompleteCount: incompleteCount,
        galleryTaskCount: galleryTaskCount,
        waitingTaskCount: waitingTaskCount,
        bytesPerSecond: bytesPerSecond,
        hasZeroByteIncomplete: hasZeroByteIncomplete,
        now: t0.add(idle),
        lastProgressAt: t0,
        lastRecoveryAt: lastRecoveryAt,
        recoveryCount: recoveryCount,
      );
    }

    test('idle executor with incomplete pages recovers after idleStallAfter', () {
      expect(evaluateAt(const Duration(seconds: 11)), GalleryDownloadWatchdogAction.recover);
    });

    test('a 0-byte leftover proves a hung download: in-flight tasks recover after hungDownloadAfter', () {
      expect(
        evaluateAt(GalleryDownloadWatchdog.hungDownloadAfter - const Duration(seconds: 1),
            galleryTaskCount: 6, hasZeroByteIncomplete: true),
        GalleryDownloadWatchdogAction.none,
      );
      expect(
        evaluateAt(GalleryDownloadWatchdog.hungDownloadAfter, galleryTaskCount: 6, hasZeroByteIncomplete: true),
        GalleryDownloadWatchdogAction.recover,
      );
    });

    test('in-flight tasks with no progress and no 0-byte file recover after hungTaskAfter', () {
      // 2026-12-25, real device: the old rule paired "tasks tracked" with
      // "0-byte file on disk right now"; a hung task that left no file kept
      // its executor slot for good.
      expect(
        evaluateAt(GalleryDownloadWatchdog.hungTaskAfter - const Duration(seconds: 1), galleryTaskCount: 10),
        GalleryDownloadWatchdogAction.none,
        reason: 'generous on purpose: URL parsing and retry back-off show 0 B/s for a while',
      );
      expect(
        evaluateAt(GalleryDownloadWatchdog.hungTaskAfter, galleryTaskCount: 10),
        GalleryDownloadWatchdogAction.recover,
      );
    });

    test('one running task is enough; the rest may be queued', () {
      expect(
        evaluateAt(GalleryDownloadWatchdog.hungTaskAfter, galleryTaskCount: 10, waitingTaskCount: 9),
        GalleryDownloadWatchdogAction.recover,
      );
    });

    test('a gallery whose tasks are all still queued is starved, not stalled', () {
      // 2026-12-25, real device: 3376859 (25 pages) and 4084672 (85 pages) sat
      // at 0 B/s for 9+ minutes because 4241137 held every download slot.
      // Re-dispatching only puts the same tasks back into the same queue, and
      // six such "recoveries" would pause a healthy gallery.
      expect(
        evaluateAt(const Duration(minutes: 9), incompleteCount: 25, galleryTaskCount: 25, waitingTaskCount: 25),
        GalleryDownloadWatchdogAction.none,
      );
      expect(
        evaluateAt(const Duration(minutes: 9),
            incompleteCount: 85, galleryTaskCount: 85, waitingTaskCount: 85, hasZeroByteIncomplete: true),
        GalleryDownloadWatchdogAction.none,
      );
    });

    test('a freshly parsed page or URL counts as progress', () {
      expect(
        evaluateAt(const Duration(seconds: 1), galleryTaskCount: 40, hasZeroByteIncomplete: true),
        GalleryDownloadWatchdogAction.none,
      );
    });

    test('byte progress prevents a false stall', () {
      expect(
        evaluateAt(const Duration(minutes: 4), galleryTaskCount: 6, bytesPerSecond: 1280, hasZeroByteIncomplete: true),
        GalleryDownloadWatchdogAction.none,
      );
    });

    test('backs off between recoveries and gives up after the cap', () {
      expect(
        evaluateAt(const Duration(seconds: 20), hasZeroByteIncomplete: true,
            lastRecoveryAt: t0.add(const Duration(seconds: 11)), recoveryCount: 1),
        GalleryDownloadWatchdogAction.none,
      );

      expect(
        evaluateAt(const Duration(minutes: 5), hasZeroByteIncomplete: true,
            lastRecoveryAt: t0.add(const Duration(minutes: 4)),
            recoveryCount: GalleryDownloadWatchdog.maxRecoveriesPerGallery),
        GalleryDownloadWatchdogAction.giveUp,
      );
    });

    test('the cap applies to the no-progress stall as well', () {
      expect(
        evaluateAt(GalleryDownloadWatchdog.hungTaskAfter,
            galleryTaskCount: 10, recoveryCount: GalleryDownloadWatchdog.maxRecoveriesPerGallery),
        GalleryDownloadWatchdogAction.giveUp,
      );
    });

    test('complete galleries and paused galleries are left alone', () {
      expect(
        evaluateAt(const Duration(minutes: 4), incompleteCount: 0, hasZeroByteIncomplete: true),
        GalleryDownloadWatchdogAction.none,
      );
      expect(
        evaluateAt(const Duration(minutes: 4), hasZeroByteIncomplete: true, galleryDownloading: false),
        GalleryDownloadWatchdogAction.none,
      );
    });
  });

  group('process suspension', () {
    final DateTime t0 = DateTime.utc(2026, 12, 25, 16, 12);

    test('a normal tick gap is not a suspension', () {
      expect(GalleryDownloadWatchdog.wasSuspended(lastTickAt: null, now: t0), isFalse,
          reason: 'the first tick after start has nothing to compare with');
      expect(
        GalleryDownloadWatchdog.wasSuspended(lastTickAt: t0, now: t0.add(GalleryDownloadWatchdog.checkInterval)),
        isFalse,
      );
      expect(
        GalleryDownloadWatchdog.wasSuspended(
            lastTickAt: t0, now: t0.add(GalleryDownloadWatchdog.suspendedAfter - const Duration(seconds: 1))),
        isFalse,
      );
    });

    test('a frozen process shows up as a long gap once it runs again', () {
      // 2026-12-25, real device: ColorOS froze the process seconds after the
      // app went to the background (15:27 and 16:12); nothing ran until the
      // user came back. The watchdog can only name it, not prevent it.
      expect(
        GalleryDownloadWatchdog.wasSuspended(lastTickAt: t0, now: t0.add(GalleryDownloadWatchdog.suspendedAfter)),
        isTrue,
      );
      expect(
        GalleryDownloadWatchdog.wasSuspended(lastTickAt: t0, now: t0.add(const Duration(minutes: 73))),
        isTrue,
      );
      expect(GalleryDownloadWatchdog.suspendedAfter, const Duration(minutes: 1));
    });
  });

  group('stall state line', () {
    test('says which shape the gallery was in, without titles or URLs', () {
      String state(int tasks, int waiting, bool zeroByte) => GalleryDownloadWatchdog.describeState(
            galleryTaskCount: tasks,
            waitingTaskCount: waiting,
            hasZeroByteIncomplete: zeroByte,
            idle: const Duration(seconds: 274),
          );

      expect(state(0, 0, false), 'executor-idle idle=274s tasks=0 running=0 waiting=0 zeroByte=false');
      expect(state(25, 25, false), startsWith('all-waiting '));
      expect(state(10, 0, true), startsWith('hung-downloads '));
      expect(state(10, 3, false), 'no-progress idle=274s tasks=10 running=7 waiting=3 zeroByte=false');
    });
  });

  group('quota classification', () {
    test('509 / image-limit site errors are quota pauses', () {
      expect(
        GalleryDownloadWatchdog.isQuotaLimitedPause(siteType: EHSiteExceptionType.exceedLimit),
        isTrue,
      );
      expect(
        GalleryDownloadWatchdog.isQuotaLimitedPause(imageType: EHImageExceptionType.exceedLimit),
        isTrue,
      );
      expect(GalleryDownloadWatchdog.isQuotaLimitedPause(parseExceedLimit: true), isTrue);
      expect(
        GalleryDownloadWatchdog.isQuotaLimitedPause(message: 'You have reached the image limit'),
        isTrue,
      );
      expect(
        GalleryDownloadWatchdog.isQuotaLimitedPause(message: '图片配额已耗尽'),
        isTrue,
      );
      expect(
        GalleryDownloadWatchdog.isQuotaLimitedPause(siteType: EHSiteExceptionType.cloudflare),
        isFalse,
      );
    });
  });
}

class _FakeSqliteException implements Exception {
  _FakeSqliteException(this.extendedResultCode);

  final int extendedResultCode;

  @override
  String toString() => 'SqliteException($extendedResultCode)';
}
