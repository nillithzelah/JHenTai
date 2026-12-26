import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_completion.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_scheduler.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_service.dart';

void main() {
  group('completion check', () {
    test('partial failure does not mark the gallery completed', () {
      expect(
        GalleryDownloadCompletion.canMarkGalleryCompleted(
          pageCount: 4,
          downloadedImageCount: 3,
          imageStatuses: <DownloadStatus?>[
            DownloadStatus.downloaded,
            DownloadStatus.downloaded,
            DownloadStatus.downloadFailed,
            DownloadStatus.downloaded,
          ],
        ),
        isFalse,
      );
    });

    test('paused images do not mark the gallery completed', () {
      expect(
        GalleryDownloadCompletion.canMarkGalleryCompleted(
          pageCount: 3,
          downloadedImageCount: 3,
          imageStatuses: <DownloadStatus?>[
            DownloadStatus.downloaded,
            DownloadStatus.paused,
            DownloadStatus.downloaded,
          ],
        ),
        isFalse,
        reason: 'a stale counter must not hide a paused page',
      );
    });

    test('missing images do not mark the gallery completed', () {
      expect(
        GalleryDownloadCompletion.canMarkGalleryCompleted(
          pageCount: 3,
          downloadedImageCount: 2,
          imageStatuses: <DownloadStatus?>[
            DownloadStatus.downloaded,
            null,
            DownloadStatus.downloaded,
          ],
        ),
        isFalse,
      );
    });

    test('gallery completes only when every page is downloaded', () {
      expect(
        GalleryDownloadCompletion.canMarkGalleryCompleted(
          pageCount: 3,
          downloadedImageCount: 3,
          imageStatuses: <DownloadStatus?>[
            DownloadStatus.downloaded,
            DownloadStatus.downloaded,
            DownloadStatus.downloaded,
          ],
        ),
        isTrue,
      );
    });
  });

  group('recovery of mis-marked completed galleries', () {
    test('downloaded status with failed/paused/missing pages is demoted to paused', () {
      expect(
        GalleryDownloadCompletion.recoverGalleryStatus(
          persistedStatus: DownloadStatus.downloaded,
          pageCount: 5,
          downloadedImageCount: 3,
        ),
        DownloadStatus.paused,
      );
    });

    test('fully downloaded galleries stay completed', () {
      expect(
        GalleryDownloadCompletion.recoverGalleryStatus(
          persistedStatus: DownloadStatus.downloaded,
          pageCount: 5,
          downloadedImageCount: 5,
        ),
        DownloadStatus.downloaded,
      );
    });

    test('paused gallery whose pages are all downloaded is promoted', () {
      expect(
        GalleryDownloadCompletion.recoverGalleryStatus(
          persistedStatus: DownloadStatus.paused,
          pageCount: 2,
          downloadedImageCount: 2,
        ),
        DownloadStatus.downloaded,
      );
    });

    test('recovered incomplete gallery can be resumed', () {
      expect(
        GalleryDownloadCompletion.canResumeGallery(
          status: DownloadStatus.paused,
          pageCount: 5,
          downloadedImageCount: 3,
        ),
        isTrue,
      );
      expect(
        GalleryDownloadCompletion.canResumeGallery(
          status: DownloadStatus.downloaded,
          pageCount: 5,
          downloadedImageCount: 3,
        ),
        isTrue,
      );
      expect(
        GalleryDownloadCompletion.canResumeGallery(
          status: DownloadStatus.downloaded,
          pageCount: 5,
          downloadedImageCount: 5,
        ),
        isFalse,
      );
    });
  });

  group('retry / re-download of failed or paused images', () {
    test('failed, paused, downloading, and missing images can be retried', () {
      expect(GalleryDownloadCompletion.canRetryImage(DownloadStatus.downloadFailed), isTrue);
      expect(GalleryDownloadCompletion.canRetryImage(DownloadStatus.paused), isTrue);
      expect(GalleryDownloadCompletion.canRetryImage(DownloadStatus.downloading), isTrue);
      expect(GalleryDownloadCompletion.canRetryImage(null), isTrue);
      expect(GalleryDownloadCompletion.canRetryImage(DownloadStatus.downloaded), isFalse);
    });

    test('retry re-queues a failed image for byte download after queues reset', () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 4, thumbnailsCountPerPage: 40);

      expect(
        scheduler.nextWork(
          serialNo: 1,
          downloaded: false,
          hasImageUrl: true,
          hasHref: true,
        ),
        GalleryImageWork.downloadBytes,
      );
      expect(
        scheduler.nextWork(
          serialNo: 1,
          downloaded: false,
          hasImageUrl: true,
          hasHref: true,
        ),
        GalleryImageWork.none,
        reason: 'in-flight download must not be submitted twice',
      );

      scheduler.resetQueues();

      expect(
        scheduler.nextWork(
          serialNo: 1,
          downloaded: false,
          hasImageUrl: true,
          hasHref: true,
        ),
        GalleryImageWork.downloadBytes,
        reason: 'retry / resume must be allowed to queue the failed image again',
      );
    });

    test('retry of a missing image re-queues href parse instead of no-oping', () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 4, thumbnailsCountPerPage: 40);
      scheduler.nextWork(serialNo: 2, downloaded: false, hasImageUrl: false, hasHref: false);
      scheduler.resetQueues();

      expect(
        scheduler.nextWork(
          serialNo: 2,
          downloaded: false,
          hasImageUrl: false,
          hasHref: false,
        ),
        GalleryImageWork.parseImageHref,
      );
    });
  });

  group('href reconsider must not re-download restored URLs', () {
    test('images that already have a URL are not reconsidered when href is still null', () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 80, thumbnailsCountPerPage: 40);

      expect(
        scheduler.needsHrefReconsider(downloaded: false, hasImageUrl: true, hasHref: false),
        isFalse,
      );
      expect(
        scheduler.needsHrefReconsider(downloaded: true, hasImageUrl: true, hasHref: false),
        isFalse,
      );
      expect(
        scheduler.needsHrefReconsider(downloaded: false, hasImageUrl: false, hasHref: false),
        isTrue,
      );
    });

    test('restart with partial URLs does not submit a second download for restored images', () {
      final GalleryDownloadScheduler scheduler =
          GalleryDownloadScheduler(pageCount: 80, thumbnailsCountPerPage: 40);
      final List<bool> hasUrl = List<bool>.generate(80, (int i) => i < 50);
      final List<bool> downloaded = List<bool>.filled(80, false);
      final List<bool> hasHref = List<bool>.filled(80, false);

      final List<GalleryImageWork> firstPass = <GalleryImageWork>[
        for (int serialNo = 0; serialNo < 80; serialNo++)
          scheduler.nextWork(
            serialNo: serialNo,
            downloaded: downloaded[serialNo],
            hasImageUrl: hasUrl[serialNo],
            hasHref: hasHref[serialNo],
          ),
      ];

      expect(firstPass.where((GalleryImageWork w) => w == GalleryImageWork.downloadBytes).length, 50);

      // Thumbnail page 1 finishes and fills hrefs 40-79. Reconsider used to
      // call processImage for href-null slots 0-39, which already had URLs.
      for (int serialNo = 40; serialNo < 80; serialNo++) {
        hasHref[serialNo] = true;
      }
      scheduler.hrefTaskFinished(1);

      int secondDownloads = 0;
      for (int serialNo = 0; serialNo < 80; serialNo++) {
        if (!scheduler.needsHrefReconsider(
          downloaded: downloaded[serialNo],
          hasImageUrl: hasUrl[serialNo],
          hasHref: hasHref[serialNo],
        )) {
          continue;
        }
        final GalleryImageWork work = scheduler.nextWork(
          serialNo: serialNo,
          downloaded: downloaded[serialNo],
          hasImageUrl: hasUrl[serialNo],
          hasHref: hasHref[serialNo],
        );
        if (work == GalleryImageWork.downloadBytes) {
          secondDownloads++;
        }
      }

      expect(secondDownloads, 0);
      expect(
        scheduler.queuedDownloads,
        Set<int>.from(List<int>.generate(50, (int i) => i)),
      );
    });
  });
}
