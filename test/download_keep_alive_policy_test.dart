import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/service/archive_download_service.dart';
import 'package:jhentai/src/service/download_keep_alive_policy.dart';
import 'package:jhentai/src/service/gallery_download/gallery_download_service.dart';

void main() {
  test('keep-alive runs when a gallery is downloading', () {
    expect(
      DownloadKeepAlivePolicy.shouldKeepAlive(galleryDownloadingCount: 1, archiveInProgressCount: 0),
      isTrue,
    );
  });

  test('keep-alive runs when an archive is in progress', () {
    expect(
      DownloadKeepAlivePolicy.shouldKeepAlive(galleryDownloadingCount: 0, archiveInProgressCount: 2),
      isTrue,
    );
  });

  test('keep-alive stops when nothing is downloading', () {
    expect(
      DownloadKeepAlivePolicy.shouldKeepAlive(galleryDownloadingCount: 0, archiveInProgressCount: 0),
      isFalse,
    );
  });

  test('gallery downloading is in progress; paused and completed are not', () {
    expect(DownloadKeepAlivePolicy.isGalleryStatusInProgress(DownloadStatus.downloading), isTrue);
    expect(DownloadKeepAlivePolicy.isGalleryStatusInProgress(DownloadStatus.paused), isFalse);
    expect(DownloadKeepAlivePolicy.isGalleryStatusInProgress(DownloadStatus.downloaded), isFalse);
  });

  test('archive unlocking through unpacking is in progress', () {
    expect(DownloadKeepAlivePolicy.isArchiveStatusInProgress(ArchiveStatus.unlocking), isTrue);
    expect(DownloadKeepAlivePolicy.isArchiveStatusInProgress(ArchiveStatus.downloading), isTrue);
    expect(DownloadKeepAlivePolicy.isArchiveStatusInProgress(ArchiveStatus.unpacking), isTrue);
    expect(DownloadKeepAlivePolicy.isArchiveStatusInProgress(ArchiveStatus.paused), isFalse);
    expect(DownloadKeepAlivePolicy.isArchiveStatusInProgress(ArchiveStatus.needReUnlock), isFalse);
    expect(DownloadKeepAlivePolicy.isArchiveStatusInProgress(ArchiveStatus.completed), isFalse);
  });
}
