import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_scheduler.dart';
import 'package:jhentai/src/setting/download_setting.dart';

import 'gallery_download_pipeline_sim.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GalleryDownloadScheduler', () {
    test(
        'does not queue a second href task for images on the same thumbnail page',
        () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 200, thumbnailsCountPerPage: 40);

      final List<GalleryImageWork> initial = List<GalleryImageWork>.generate(
        200,
        (int serialNo) => scheduler.nextWork(
          serialNo: serialNo,
          downloaded: false,
          hasImageUrl: false,
          hasHref: false,
        ),
      );

      expect(
          initial
              .where(
                  (GalleryImageWork w) => w == GalleryImageWork.parseImageHref)
              .length,
          5);
      expect(initial[0], GalleryImageWork.parseImageHref);
      expect(initial[1], GalleryImageWork.none);
      expect(initial[39], GalleryImageWork.none);
      expect(initial[40], GalleryImageWork.parseImageHref);
      expect(initial[80], GalleryImageWork.parseImageHref);
      expect(initial[120], GalleryImageWork.parseImageHref);
      expect(initial[160], GalleryImageWork.parseImageHref);
      expect(scheduler.queuedHrefPages, {0, 1, 2, 3, 4});
    });

    test('one thumbnail page fans out URL parsing for every image on that page',
        () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 200, thumbnailsCountPerPage: 40);
      scheduler.nextWork(
          serialNo: 0, downloaded: false, hasImageUrl: false, hasHref: false);
      scheduler.hrefTaskFinished(0);

      final List<int> serialNos = scheduler.serialNosToParseUrl(
        fromInclusive: 0,
        toInclusive: 39,
        downloaded: (_) => false,
        hasImageUrl: (_) => false,
        hasHref: (_) => true,
      );

      expect(serialNos, List<int>.generate(40, (int i) => i));
      expect(
        scheduler.serialNosToParseUrl(
          fromInclusive: 0,
          toInclusive: 39,
          downloaded: (_) => false,
          hasImageUrl: (_) => false,
          hasHref: (_) => true,
        ),
        isEmpty,
        reason:
            'fan-out must be one-shot; leftover href tasks must not queue more URL parses',
      );
    });

    test('resumed galleries with stored URLs go straight to download', () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 20, thumbnailsCountPerPage: 40);

      for (int serialNo = 0; serialNo < 20; serialNo++) {
        expect(
          scheduler.nextWork(
            serialNo: serialNo,
            downloaded: serialNo == 0,
            hasImageUrl: true,
            hasHref: true,
          ),
          serialNo == 0
              ? GalleryImageWork.none
              : GalleryImageWork.downloadBytes,
        );
      }
      expect(scheduler.queuedHrefPages, isEmpty);
      expect(scheduler.queuedUrlParses, isEmpty);
    });

    test('downloadBytes is submitted once until the task finishes', () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 4, thumbnailsCountPerPage: 40);
      expect(
        scheduler.nextWork(
            serialNo: 0, downloaded: false, hasImageUrl: true, hasHref: true),
        GalleryImageWork.downloadBytes,
      );
      expect(
        scheduler.nextWork(
            serialNo: 0, downloaded: false, hasImageUrl: true, hasHref: true),
        GalleryImageWork.none,
      );
      scheduler.downloadTaskFinished(0);
      expect(
        scheduler.nextWork(
            serialNo: 0, downloaded: false, hasImageUrl: true, hasHref: true),
        GalleryImageWork.downloadBytes,
      );
    });

    test('pause reset allows resume to queue href pages again', () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 80, thumbnailsCountPerPage: 40);
      expect(
          scheduler.nextWork(
              serialNo: 0,
              downloaded: false,
              hasImageUrl: false,
              hasHref: false),
          GalleryImageWork.parseImageHref);
      expect(
          scheduler.nextWork(
              serialNo: 1,
              downloaded: false,
              hasImageUrl: false,
              hasHref: false),
          GalleryImageWork.none);

      scheduler.resetQueues();

      expect(
          scheduler.nextWork(
              serialNo: 0,
              downloaded: false,
              hasImageUrl: false,
              hasHref: false),
          GalleryImageWork.parseImageHref);
    });

    test(
        'thumbs-per-page change clears stale page locks so later images can queue',
        () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 80, thumbnailsCountPerPage: 40);
      scheduler.nextWork(
          serialNo: 0, downloaded: false, hasImageUrl: false, hasHref: false);
      scheduler.nextWork(
          serialNo: 40, downloaded: false, hasImageUrl: false, hasHref: false);

      scheduler.onThumbnailsCountPerPageChanged(20);

      expect(
        scheduler.nextWork(
          serialNo: 20,
          downloaded: false,
          hasImageUrl: false,
          hasHref: false,
          thumbnailsCountPerPage: 20,
        ),
        GalleryImageWork.parseImageHref,
      );
    });
  });

  test('default parse rate stays at 2/s so EH is not hammered', () {
    expect(DownloadSetting().maximum.value, 2);
    expect(DownloadSetting().period.value, const Duration(seconds: 1));
  });

  group('pipeline simulation', () {
    test(
        'deduping href submits before start is what actually speeds the 200-image case',
        () {
      const GalleryDownloadPipelineSimConfig config =
          GalleryDownloadPipelineSimConfig();

      final GalleryDownloadPipelineSimResult legacy =
          simulateGalleryDownloadPipeline(
        config: config,
        dedupeHrefBeforeSubmit: false,
        fanOutUrlOnHrefPage: false,
        skipHrefNetworkIfFilled: false,
      );
      final GalleryDownloadPipelineSimResult skipInBody =
          simulateGalleryDownloadPipeline(
        config: config,
        dedupeHrefBeforeSubmit: false,
        fanOutUrlOnHrefPage: false,
        skipHrefNetworkIfFilled: true,
      );
      final GalleryDownloadPipelineSimResult fixed =
          simulateGalleryDownloadPipeline(
        config: config,
        dedupeHrefBeforeSubmit: true,
        fanOutUrlOnHrefPage: true,
        skipHrefNetworkIfFilled: true,
      );

      // ignore: avoid_print
      print(
        'gallery download sim 200 images: '
        'legacy finish=${legacy.finishedAt.toStringAsFixed(1)}s '
        'urlsReady=${legacy.urlsReadyAt.toStringAsFixed(1)}s '
        'slots=${legacy.meanDownloadSlotsBusy.toStringAsFixed(2)} '
        'hrefSubmitted=${legacy.hrefTasksSubmitted}; '
        'skip-in-body finish=${skipInBody.finishedAt.toStringAsFixed(1)}s '
        'hrefStarted=${skipInBody.hrefTasksStarted}; '
        'fixed finish=${fixed.finishedAt.toStringAsFixed(1)}s '
        'urlsReady=${fixed.urlsReadyAt.toStringAsFixed(1)}s '
        'slots=${fixed.meanDownloadSlotsBusy.toStringAsFixed(2)} '
        'hrefSubmitted=${fixed.hrefTasksSubmitted}',
      );

      expect(legacy.hrefTasksSubmitted, 200);
      expect(skipInBody.hrefTasksSubmitted, 200);
      expect(fixed.hrefTasksSubmitted, 5);

      expect(fixed.hrefTasksStarted, 5);
      expect(skipInBody.hrefTasksStarted, 200);

      expect(legacy.finishedAt, closeTo(202, 5));
      expect(skipInBody.finishedAt, greaterThan(190),
          reason:
              'skipping the HTTP request after the task starts still burns the 2/s parse slot');
      expect(fixed.finishedAt, lessThan(120));
      expect(fixed.finishedAt, closeTo(105, 8));
      expect(fixed.finishedAt, lessThan(legacy.finishedAt * 0.6));

      expect(fixed.meanDownloadSlotsBusy,
          greaterThan(legacy.meanDownloadSlotsBusy));
      expect(fixed.meanDownloadSlotsBusy, greaterThan(4));
    });
  });
}
