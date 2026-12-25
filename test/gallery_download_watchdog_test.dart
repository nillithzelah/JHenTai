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

    test('idle executor with incomplete pages recovers after idleStallAfter', () {
      expect(
        GalleryDownloadWatchdog.evaluate(
          galleryDownloading: true,
          incompleteCount: 405,
          galleryTaskCount: 0,
          bytesPerSecond: 0,
          hasZeroByteIncomplete: true,
          now: t0.add(const Duration(seconds: 11)),
          lastProgressAt: t0,
          lastRecoveryAt: null,
          recoveryCount: 0,
        ),
        GalleryDownloadWatchdogAction.recover,
      );
    });

    test('does not recover while tasks are in flight without 0-byte hung files', () {
      expect(
        GalleryDownloadWatchdog.evaluate(
          galleryDownloading: true,
          incompleteCount: 405,
          galleryTaskCount: 6,
          bytesPerSecond: 0,
          hasZeroByteIncomplete: false,
          now: t0.add(const Duration(minutes: 4)),
          lastProgressAt: t0,
          lastRecoveryAt: null,
          recoveryCount: 0,
        ),
        GalleryDownloadWatchdogAction.none,
        reason: 'URL parse / healthy waiting must not look like a stall',
      );
    });

    test('hung 0-byte downloads with in-flight tasks recover after hungDownloadAfter', () {
      expect(
        GalleryDownloadWatchdog.evaluate(
          galleryDownloading: true,
          incompleteCount: 405,
          galleryTaskCount: 6,
          bytesPerSecond: 0,
          hasZeroByteIncomplete: true,
          now: t0.add(const Duration(seconds: 45)),
          lastProgressAt: t0,
          lastRecoveryAt: null,
          recoveryCount: 0,
        ),
        GalleryDownloadWatchdogAction.recover,
      );
    });

    test('byte progress prevents a false stall', () {
      expect(
        GalleryDownloadWatchdog.evaluate(
          galleryDownloading: true,
          incompleteCount: 400,
          galleryTaskCount: 6,
          bytesPerSecond: 1280,
          hasZeroByteIncomplete: true,
          now: t0.add(const Duration(minutes: 4)),
          lastProgressAt: t0,
          lastRecoveryAt: null,
          recoveryCount: 0,
        ),
        GalleryDownloadWatchdogAction.none,
      );
    });

    test('backs off between recoveries and gives up after the cap', () {
      expect(
        GalleryDownloadWatchdog.evaluate(
          galleryDownloading: true,
          incompleteCount: 10,
          galleryTaskCount: 0,
          bytesPerSecond: 0,
          hasZeroByteIncomplete: true,
          now: t0.add(const Duration(seconds: 20)),
          lastProgressAt: t0,
          lastRecoveryAt: t0.add(const Duration(seconds: 11)),
          recoveryCount: 1,
        ),
        GalleryDownloadWatchdogAction.none,
      );

      expect(
        GalleryDownloadWatchdog.evaluate(
          galleryDownloading: true,
          incompleteCount: 10,
          galleryTaskCount: 0,
          bytesPerSecond: 0,
          hasZeroByteIncomplete: true,
          now: t0.add(const Duration(minutes: 5)),
          lastProgressAt: t0,
          lastRecoveryAt: t0.add(const Duration(minutes: 4)),
          recoveryCount: GalleryDownloadWatchdog.maxRecoveriesPerGallery,
        ),
        GalleryDownloadWatchdogAction.giveUp,
      );
    });

    test('complete galleries and paused galleries are left alone', () {
      expect(
        GalleryDownloadWatchdog.evaluate(
          galleryDownloading: true,
          incompleteCount: 0,
          galleryTaskCount: 0,
          bytesPerSecond: 0,
          hasZeroByteIncomplete: false,
          now: t0.add(const Duration(minutes: 4)),
          lastProgressAt: t0,
          lastRecoveryAt: null,
          recoveryCount: 0,
        ),
        GalleryDownloadWatchdogAction.none,
      );
      expect(
        GalleryDownloadWatchdog.evaluate(
          galleryDownloading: false,
          incompleteCount: 10,
          galleryTaskCount: 0,
          bytesPerSecond: 0,
          hasZeroByteIncomplete: true,
          now: t0.add(const Duration(minutes: 4)),
          lastProgressAt: t0,
          lastRecoveryAt: null,
          recoveryCount: 0,
        ),
        GalleryDownloadWatchdogAction.none,
      );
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
