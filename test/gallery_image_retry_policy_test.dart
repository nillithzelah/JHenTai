import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/exception/eh_site_exception.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_watchdog.dart';
import 'package:jhentai/src/service/gallery_download/gallery_image_retry_policy.dart';

void main() {
  group('GalleryImageRetryPolicy', () {
    test('back-off grows with every failure and stays capped', () {
      expect(GalleryImageRetryPolicy.delayFor(1), const Duration(seconds: 1));
      expect(GalleryImageRetryPolicy.delayFor(4), const Duration(seconds: 8));
      expect(GalleryImageRetryPolicy.delayFor(6), const Duration(seconds: 32));
      expect(GalleryImageRetryPolicy.delayFor(7), const Duration(seconds: 60));
      expect(GalleryImageRetryPolicy.delayFor(8), const Duration(seconds: 60));
      expect(GalleryImageRetryPolicy.delayFor(50), const Duration(seconds: 60));
      expect(GalleryImageRetryPolicy.delayFor(0), const Duration(seconds: 1));
    });

    test('an image is given up only after the last back-off step', () {
      expect(GalleryImageRetryPolicy.shouldGiveUp(0), isFalse);
      expect(GalleryImageRetryPolicy.shouldGiveUp(GalleryImageRetryPolicy.maxAttemptsPerRound - 1), isFalse);
      expect(GalleryImageRetryPolicy.shouldGiveUp(GalleryImageRetryPolicy.maxAttemptsPerRound), isTrue);
    });

    test('the schedule has one entry per attempt before the cap', () {
      expect(GalleryImageRetryPolicy.backoff.length, GalleryImageRetryPolicy.maxAttemptsPerRound);
    });

    test('a gallery is settled only when nothing but failed images is left', () {
      expect(GalleryImageRetryPolicy.allRemainingFailed(incompleteCount: 0, failedCount: 0), isFalse);
      expect(GalleryImageRetryPolicy.allRemainingFailed(incompleteCount: 3, failedCount: 3), isTrue);
      expect(GalleryImageRetryPolicy.allRemainingFailed(incompleteCount: 3, failedCount: 2), isFalse);
      expect(GalleryImageRetryPolicy.allRemainingFailed(incompleteCount: 3, failedCount: 0), isFalse);
    });

    test('automatic gallery rounds are limited', () {
      expect(GalleryImageRetryPolicy.nextGalleryRetryDelay(0), GalleryImageRetryPolicy.galleryRetryDelays[0]);
      expect(GalleryImageRetryPolicy.nextGalleryRetryDelay(1), GalleryImageRetryPolicy.galleryRetryDelays[1]);
      expect(GalleryImageRetryPolicy.nextGalleryRetryDelay(GalleryImageRetryPolicy.galleryRetryDelays.length), isNull);
      expect(GalleryImageRetryPolicy.nextGalleryRetryDelay(99), isNull);
    });
  });

  group('a gallery that is only backing off is not stalled for the watchdog', () {
    final DateTime now = DateTime.now();
    final DateTime longAgo = now.subtract(const Duration(minutes: 30));

    test('one image waiting out its back-off counts as waiting work', () {
      expect(
        GalleryDownloadWatchdog.evaluate(
          galleryDownloading: true,
          incompleteCount: 1,
          galleryTaskCount: 1,
          waitingTaskCount: 1,
          bytesPerSecond: 0,
          hasZeroByteIncomplete: false,
          now: now,
          lastProgressAt: longAgo,
          lastRecoveryAt: null,
          recoveryCount: 0,
        ),
        GalleryDownloadWatchdogAction.none,
      );
    });

    test('without the back-off entry the same gallery looks idle', () {
      expect(
        GalleryDownloadWatchdog.evaluate(
          galleryDownloading: true,
          incompleteCount: 1,
          galleryTaskCount: 0,
          waitingTaskCount: 0,
          bytesPerSecond: 0,
          hasZeroByteIncomplete: false,
          now: now,
          lastProgressAt: longAgo,
          lastRecoveryAt: null,
          recoveryCount: 0,
        ),
        GalleryDownloadWatchdogAction.recover,
      );
    });

    test('describeState reports the shape the watchdog acted on', () {
      expect(
        GalleryDownloadWatchdog.describeState(
          galleryTaskCount: 2,
          waitingTaskCount: 2,
          hasZeroByteIncomplete: false,
          idle: const Duration(minutes: 5),
        ),
        startsWith('all-waiting idle=300s tasks=2 running=0 waiting=2'),
      );
    });
  });

  group('parseEHBanRemaining', () {
    test('reads every form the ban page uses', () {
      expect(
        parseEHBanRemaining('This IP address has been temporarily banned due to an excessive request rate. '
            'This probably means you are using automated mirroring/harvesting software or share the IP address '
            'with someone who does. The ban expires in 3 hours and 29 minutes'),
        const Duration(hours: 3, minutes: 29),
      );
      expect(parseEHBanRemaining('The ban expires in 1 minutes and 54 seconds'), const Duration(minutes: 1, seconds: 54));
      expect(parseEHBanRemaining('The ban expires in 2 minutes'), const Duration(minutes: 2));
      expect(parseEHBanRemaining('The ban expires in 45 seconds'), const Duration(seconds: 45));
      expect(parseEHBanRemaining('The ban expires in 1 hour, 2 minutes and 3 seconds'), const Duration(hours: 1, minutes: 2, seconds: 3));
      expect(parseEHBanRemaining('THE BAN EXPIRES IN 4 HOURS'), const Duration(hours: 4));
    });

    test('is null when there is nothing to wait for', () {
      expect(parseEHBanRemaining('You have exceeded your image limits'), isNull);
      expect(parseEHBanRemaining(''), isNull);
      expect(parseEHBanRemaining('The ban expires in a few minutes'), isNull);
      expect(parseEHBanRemaining('The ban expires in 0 seconds'), isNull);
    });
  });
}
