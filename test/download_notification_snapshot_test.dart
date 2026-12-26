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
  });

  group('stalled phase', () {
    final DateTime lastProgress = DateTime.utc(2026, 12, 25, 14, 32);

    DownloadNotificationPhase phaseAt(
      DateTime now, {
      bool noProgressYet = false,
      int bytesPerSecond = 0,
      int taskCount = 1,
      bool quotaPaused = false,
    }) {
      return DownloadNotificationSnapshot.resolvePhase(
        quotaPaused: quotaPaused,
        taskCount: taskCount,
        bytesPerSecond: bytesPerSecond,
        now: now,
        lastProgressAt: noProgressYet ? null : lastProgress,
      );
    }

    test('stays downloading inside the grace window at 0 B/s', () {
      expect(
        phaseAt(lastProgress.add(const Duration(seconds: 10))),
        DownloadNotificationPhase.downloading,
      );
    });

    test('is stalled once nothing moved for the stall window, however busy the executors are', () {
      // 2026-12-25, real device: three galleries, 621/1020 pages, 0 B/s for
      // 9+ minutes, and the shade kept saying "下载中 · 0 B/s". A busy URL
      // parse executor used to hold the row in "downloading" for ever.
      expect(
        phaseAt(lastProgress.add(DownloadNotificationSnapshot.stallVisibleAfter)),
        DownloadNotificationPhase.stalled,
      );
      expect(
        phaseAt(lastProgress.add(const Duration(minutes: 9))),
        DownloadNotificationPhase.stalled,
      );
    });

    test('flowing bytes are never stalled', () {
      expect(
        phaseAt(lastProgress.add(const Duration(minutes: 9)), bytesPerSecond: 1280),
        DownloadNotificationPhase.downloading,
      );
    });

    test('no recorded progress time yet means downloading', () {
      expect(
        phaseAt(lastProgress, noProgressYet: true),
        DownloadNotificationPhase.downloading,
      );
    });

    test('no tasks and quota pause come first', () {
      expect(
        phaseAt(lastProgress.add(const Duration(minutes: 9)), taskCount: 0),
        DownloadNotificationPhase.downloading,
      );
      expect(
        phaseAt(lastProgress.add(const Duration(minutes: 9)), quotaPaused: true),
        DownloadNotificationPhase.quotaPaused,
      );
    });
  });

  group('DownloadProgressTracker', () {
    final DateTime t0 = DateTime.utc(2026, 12, 25, 16, 12);
    const Duration window = DownloadNotificationSnapshot.stallVisibleAfter;

    DownloadNotificationSnapshot stuck({int bytesPerSecond = 0}) =>
        DownloadNotificationSnapshot.fromTasks(
          galleries: <GalleryNotificationProgress>[
            GalleryNotificationProgress(curCount: 621, totalCount: 1020, bytesPerSecond: bytesPerSecond),
          ],
          archives: const <ArchiveNotificationProgress>[],
        );

    DownloadNotificationSnapshot withPages(int curCount) => DownloadNotificationSnapshot.fromTasks(
          galleries: <GalleryNotificationProgress>[
            GalleryNotificationProgress(curCount: curCount, totalCount: 1020, bytesPerSecond: 0),
          ],
          archives: const <ArchiveNotificationProgress>[],
        );

    DownloadNotificationPhase phaseOf(DownloadProgressTracker tracker, DateTime now) =>
        DownloadNotificationSnapshot.resolvePhase(
          quotaPaused: false,
          taskCount: 1,
          bytesPerSecond: 0,
          now: now,
          lastProgressAt: tracker.lastProgressAt,
        );

    test('a hung executor at 0 B/s goes stalled even though its tasks stay tracked', () {
      final DownloadProgressTracker tracker = DownloadProgressTracker();
      expect(tracker.observe(stuck(), t0), t0, reason: 'a new task opens a grace window');

      for (int second = 5; second <= 600; second += 5) {
        tracker.observe(stuck(), t0.add(Duration(seconds: second)));
      }

      expect(tracker.lastProgressAt, t0, reason: 'nothing moved, so the progress time never advanced');
      expect(phaseOf(tracker, t0.add(const Duration(minutes: 10))), DownloadNotificationPhase.stalled);
    });

    test('flowing bytes keep the progress time fresh', () {
      final DownloadProgressTracker tracker = DownloadProgressTracker();
      tracker.observe(stuck(), t0);
      final DateTime t1 = t0.add(const Duration(seconds: 10));
      expect(tracker.observe(stuck(bytesPerSecond: 2048), t1), t1);

      expect(phaseOf(tracker, t1.add(window - const Duration(seconds: 1))), DownloadNotificationPhase.downloading);
      expect(phaseOf(tracker, t1.add(window)), DownloadNotificationPhase.stalled,
          reason: 'the speed drops back to 0 when the last image finishes');
    });

    test('a page finishing between two image downloads counts as progress', () {
      final DownloadProgressTracker tracker = DownloadProgressTracker();
      tracker.observe(stuck(), t0);
      final DateTime t1 = t0.add(const Duration(seconds: 8));
      expect(tracker.observe(withPages(622), t1), t1);

      expect(phaseOf(tracker, t1.add(const Duration(seconds: 15))), DownloadNotificationPhase.downloading);
      expect(phaseOf(tracker, t1.add(window)), DownloadNotificationPhase.stalled);
    });

    test('archive byte growth counts as progress too', () {
      final DownloadProgressTracker tracker = DownloadProgressTracker();
      DownloadNotificationSnapshot archive(int downloadedBytes) => DownloadNotificationSnapshot.fromTasks(
            galleries: const <GalleryNotificationProgress>[],
            archives: <ArchiveNotificationProgress>[
              ArchiveNotificationProgress(
                downloadedBytes: downloadedBytes,
                totalBytes: 1000,
                bytesPerSecond: 0,
                phase: ArchiveNotificationPhase.downloading,
              ),
            ],
          );
      tracker.observe(archive(100), t0);
      expect(tracker.observe(archive(100), t0.add(const Duration(seconds: 5))), t0);
      expect(tracker.observe(archive(300), t0.add(const Duration(seconds: 9))), t0.add(const Duration(seconds: 9)));
    });

    test('no running tasks resets, so the next task starts a fresh window', () {
      final DownloadProgressTracker tracker = DownloadProgressTracker();
      tracker.observe(stuck(), t0);
      final DownloadNotificationSnapshot idle = DownloadNotificationSnapshot.fromTasks(
        galleries: const <GalleryNotificationProgress>[],
        archives: const <ArchiveNotificationProgress>[],
      );
      expect(tracker.observe(idle, t0.add(const Duration(seconds: 1))), isNull);
      expect(tracker.lastProgressAt, isNull);

      final DateTime later = t0.add(const Duration(minutes: 30));
      expect(tracker.observe(stuck(), later), later);
      expect(phaseOf(tracker, later.add(const Duration(seconds: 3))), DownloadNotificationPhase.downloading,
          reason: 'the old stall must not leak into the new task');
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
