import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/service/download_notification_snapshot.dart';
import 'package:jhentai/src/utils/speed_computer.dart';

void main() {
  String bytes(int value) => '${value}B';

  group('single and multiple galleries', () {
    test('one gallery shows page progress, speed, and a determinate bar', () {
      final DownloadNotificationSnapshot snapshot = DownloadNotificationSnapshot.fromTasks(
        galleries: const <GalleryNotificationProgress>[
          GalleryNotificationProgress(curCount: 12, totalCount: 40, bytesPerSecond: 1280),
        ],
        archives: const <ArchiveNotificationProgress>[],
      );

      expect(snapshot.taskCount, 1);
      expect(snapshot.galleryCurCount, 12);
      expect(snapshot.galleryTotalCount, 40);
      expect(snapshot.bytesPerSecond, 1280);
      expect(snapshot.indeterminate, isFalse);
      expect(snapshot.progress, 300);
      expect(snapshot.formattedSpeed, '1 KB/s');
      expect(snapshot.buildTitle(downloadingLabel: '下载中'), '下载中 · 1 KB/s');
      expect(
        snapshot.buildText(tasksLabel: '正在后台下载 1 个任务', formatBytes: bytes),
        '正在后台下载 1 个任务 · 12/40',
      );
    });

    test('several galleries sum pages and speeds and average the bar', () {
      final DownloadNotificationSnapshot snapshot = DownloadNotificationSnapshot.fromTasks(
        galleries: const <GalleryNotificationProgress>[
          GalleryNotificationProgress(curCount: 5, totalCount: 10, bytesPerSecond: 1024),
          GalleryNotificationProgress(curCount: 15, totalCount: 20, bytesPerSecond: 2048),
        ],
        archives: const <ArchiveNotificationProgress>[],
      );

      expect(snapshot.taskCount, 2);
      expect(snapshot.galleryCurCount, 20);
      expect(snapshot.galleryTotalCount, 30);
      expect(snapshot.bytesPerSecond, 3072);
      expect(snapshot.indeterminate, isFalse);
      expect(snapshot.progress, 625);
      expect(
        snapshot.buildText(tasksLabel: 'Downloading 2 task(s)', formatBytes: bytes),
        'Downloading 2 task(s) · 20/30',
      );
    });
  });

  group('archives and mixed tasks', () {
    test('archive download uses bytes for the bar and the body', () {
      final DownloadNotificationSnapshot snapshot = DownloadNotificationSnapshot.fromTasks(
        galleries: const <GalleryNotificationProgress>[],
        archives: const <ArchiveNotificationProgress>[
          ArchiveNotificationProgress(
            downloadedBytes: 25,
            totalBytes: 100,
            bytesPerSecond: 4096,
            phase: ArchiveNotificationPhase.downloading,
          ),
        ],
      );

      expect(snapshot.taskCount, 1);
      expect(snapshot.progress, 250);
      expect(snapshot.indeterminate, isFalse);
      expect(snapshot.formattedSpeed, '4 KB/s');
      expect(
        snapshot.buildText(tasksLabel: '正在后台下载 1 个任务', formatBytes: bytes),
        '正在后台下载 1 个任务 · 25B/100B',
      );
    });

    test('mixed gallery and archive averages each task and shows both units', () {
      final DownloadNotificationSnapshot snapshot = DownloadNotificationSnapshot.fromTasks(
        galleries: const <GalleryNotificationProgress>[
          GalleryNotificationProgress(curCount: 10, totalCount: 10, bytesPerSecond: 512),
        ],
        archives: const <ArchiveNotificationProgress>[
          ArchiveNotificationProgress(
            downloadedBytes: 0,
            totalBytes: 80,
            bytesPerSecond: 512,
            phase: ArchiveNotificationPhase.downloading,
          ),
        ],
      );

      expect(snapshot.taskCount, 2);
      expect(snapshot.progress, 500);
      expect(snapshot.bytesPerSecond, 1024);
      expect(
        snapshot.buildText(tasksLabel: '正在后台下载 2 个任务', formatBytes: bytes),
        '正在后台下载 2 个任务 · 10/10 · 0B/80B',
      );
    });

    test('unlocking-only archives are indeterminate with no stale progress', () {
      final DownloadNotificationSnapshot snapshot = DownloadNotificationSnapshot.fromTasks(
        galleries: const <GalleryNotificationProgress>[],
        archives: const <ArchiveNotificationProgress>[
          ArchiveNotificationProgress(
            downloadedBytes: 0,
            totalBytes: 0,
            bytesPerSecond: 0,
            phase: ArchiveNotificationPhase.preparing,
          ),
        ],
      );

      expect(snapshot.taskCount, 1);
      expect(snapshot.indeterminate, isTrue);
      expect(snapshot.progress, 0);
      expect(snapshot.formattedSpeed, '0 B/s');
      expect(
        snapshot.buildText(tasksLabel: '正在后台下载 1 个任务', formatBytes: bytes),
        '正在后台下载 1 个任务',
      );
    });

    test('unpacking counts as complete for that archive', () {
      final DownloadNotificationSnapshot snapshot = DownloadNotificationSnapshot.fromTasks(
        galleries: const <GalleryNotificationProgress>[],
        archives: const <ArchiveNotificationProgress>[
          ArchiveNotificationProgress(
            downloadedBytes: 80,
            totalBytes: 80,
            bytesPerSecond: 0,
            phase: ArchiveNotificationPhase.unpacking,
          ),
        ],
      );

      expect(snapshot.indeterminate, isFalse);
      expect(snapshot.progress, 1000);
    });
  });

  group('idle and updates', () {
    test('no tasks means empty progress and no leftover speed', () {
      final DownloadNotificationSnapshot snapshot = DownloadNotificationSnapshot.fromTasks(
        galleries: const <GalleryNotificationProgress>[],
        archives: const <ArchiveNotificationProgress>[],
      );

      expect(snapshot.taskCount, 0);
      expect(snapshot.indeterminate, isTrue);
      expect(snapshot.progress, 0);
      expect(snapshot.bytesPerSecond, 0);
      expect(snapshot.buildTitle(downloadingLabel: '下载中'), '下载中 · 0 B/s');
    });

    test('stalled downloads do not keep the 下载中 · 0 B/s title', () {
      final DownloadNotificationSnapshot snapshot = DownloadNotificationSnapshot.fromTasks(
        galleries: const <GalleryNotificationProgress>[
          GalleryNotificationProgress(curCount: 615, totalCount: 1020, bytesPerSecond: 0),
        ],
        archives: const <ArchiveNotificationProgress>[],
      ).withPhase(DownloadNotificationPhase.stalled);

      expect(
        snapshot.buildTitle(downloadingLabel: '下载中', stalledLabel: '已停滞/正在重试'),
        '已停滞/正在重试 · 0 B/s',
      );
    });

    test('quota pause omits the fake 0 B/s speed', () {
      final DownloadNotificationSnapshot snapshot = DownloadNotificationSnapshot.fromTasks(
        galleries: const <GalleryNotificationProgress>[
          GalleryNotificationProgress(curCount: 615, totalCount: 1020, bytesPerSecond: 0),
        ],
        archives: const <ArchiveNotificationProgress>[],
      ).withPhase(DownloadNotificationPhase.quotaPaused);

      expect(
        snapshot.buildTitle(
          downloadingLabel: '下载中',
          quotaPausedLabel: '配额受限已暂停',
        ),
        '配额受限已暂停',
      );
    });

    test('resolvePhase stays downloading while URL parse is busy at 0 B/s', () {
      expect(
        DownloadNotificationSnapshot.resolvePhase(
          quotaPaused: false,
          taskCount: 1,
          bytesPerSecond: 0,
          parseBusy: 4,
          downloadBusy: 0,
          now: DateTime.utc(2026, 12, 25, 14, 33),
          lastByteAt: DateTime.utc(2026, 12, 25, 14, 32),
        ),
        DownloadNotificationPhase.downloading,
      );
    });

    test('resolvePhase is stalled when hung downloads sit at 0 B/s', () {
      expect(
        DownloadNotificationSnapshot.resolvePhase(
          quotaPaused: false,
          taskCount: 1,
          bytesPerSecond: 0,
          parseBusy: 0,
          downloadBusy: 6,
          now: DateTime.utc(2026, 12, 25, 14, 33),
          lastByteAt: DateTime.utc(2026, 12, 25, 14, 32),
        ),
        DownloadNotificationPhase.stalled,
      );
    });

    test('resolvePhase is quotaPaused even with leftover page counts', () {
      expect(
        DownloadNotificationSnapshot.resolvePhase(
          quotaPaused: true,
          taskCount: 1,
          bytesPerSecond: 0,
          parseBusy: 0,
          downloadBusy: 0,
          now: DateTime.utc(2026, 12, 25, 14, 33),
          lastByteAt: DateTime.utc(2026, 12, 25, 14, 32),
        ),
        DownloadNotificationPhase.quotaPaused,
      );
    });

    test('identical payloads are detected so the native side is not spammed', () {
      DownloadNotificationSnapshot build() => DownloadNotificationSnapshot.fromTasks(
            galleries: const <GalleryNotificationProgress>[
              GalleryNotificationProgress(curCount: 1, totalCount: 2, bytesPerSecond: 100),
            ],
            archives: const <ArchiveNotificationProgress>[],
          );

      expect(build().samePayload(build()), isTrue);
      final DownloadNotificationSnapshot moved = DownloadNotificationSnapshot.fromTasks(
        galleries: const <GalleryNotificationProgress>[
          GalleryNotificationProgress(curCount: 2, totalCount: 2, bytesPerSecond: 100),
        ],
        archives: const <ArchiveNotificationProgress>[],
      );
      expect(build().samePayload(moved), isFalse);
    });
  });

  group('SpeedComputer', () {
    test('formatSpeed matches the in-app footer', () {
      expect(SpeedComputer.formatSpeed(0), '0 B/s');
      expect(SpeedComputer.formatSpeed(-3), '0 B/s');
      expect(SpeedComputer.formatSpeed(500), '500 B/s');
      expect(SpeedComputer.formatSpeed(2048), '2 KB/s');
      expect(SpeedComputer.formatSpeed(1536 * 1024), '1.5 MB/s');
    });

    test('computeAndUpdateSpeed records bytes per second then drops to zero', () {
      final SpeedComputer computer = SpeedComputer();
      computer.downloadedBytes = 4096;
      computer.computeAndUpdateSpeed();
      expect(computer.bytesPerSecond, 4096);
      expect(computer.speed, '4 KB/s');

      computer.computeAndUpdateSpeed();
      expect(computer.bytesPerSecond, 0);
      expect(computer.speed, '0 B/s');
    });

    test('pause clears speed so a finished task cannot linger', () {
      final SpeedComputer computer = SpeedComputer();
      computer.downloadedBytes = 2048;
      computer.computeAndUpdateSpeed();
      computer.pause();
      expect(computer.bytesPerSecond, 0);
      expect(computer.speed, '0 KB/s');
    });
  });
}
