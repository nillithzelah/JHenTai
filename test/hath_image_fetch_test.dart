import 'package:dio/dio.dart';
import 'package:executor/executor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/network/hath_image_fetch.dart';
import 'package:jhentai/src/setting/download_setting.dart';
import 'package:jhentai/src/setting/read_setting.dart';
import 'package:jhentai/src/utils/eh_executor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('H@H stall window is much shorter than the old 3-minute receiveTimeout', () {
    expect(HathImageFetchConsts.stallTimeout, const Duration(seconds: 12));
    expect(HathImageFetchConsts.connectTimeout, const Duration(seconds: 8));
    expect(HathImageFetchConsts.maxOnlineAutoReloads, 3);
    expect(HathImageFetchConsts.stallTimeout.inMilliseconds, lessThan(3 * 60 * 1000));
  });

  test('online preload defaults start more images than 1+1', () {
    expect(HathImageFetchConsts.defaultOnlinePreloadDistance, 2);
    expect(HathImageFetchConsts.defaultOnlinePreloadPageCount, 3);
    expect(ReadSetting().preloadDistance.value, HathImageFetchConsts.defaultOnlinePreloadDistance);
    expect(ReadSetting().preloadPageCount.value, HathImageFetchConsts.defaultOnlinePreloadPageCount);
  });

  test('does not turn on original-image-by-default', () {
    expect(DownloadSetting().downloadOriginalImageByDefault.value, isFalse);
  });

  test('gallery pause does not re-parse; stall and other Dio errors do', () {
    final DioException stall = DioException(
      requestOptions: RequestOptions(path: '/i/1'),
      type: DioExceptionType.cancel,
      error: HathImageFetchConsts.stallCancelReason,
    );
    expect(isHathStallCancel(stall), isTrue);
    expect(shouldReparseImageDownload(galleryCancelled: false, exception: stall), isTrue);
    expect(shouldReparseImageDownload(galleryCancelled: true, exception: stall), isFalse);

    final DioException timeout = DioException(
      requestOptions: RequestOptions(path: '/i/1'),
      type: DioExceptionType.receiveTimeout,
    );
    expect(shouldReparseImageDownload(galleryCancelled: false, exception: timeout), isTrue);
  });

  test('createImageCancelToken follows gallery pause', () async {
    final CancelToken gallery = CancelToken();
    final CancelToken image = createImageCancelToken(gallery);
    expect(image.isCancelled, isFalse);
    gallery.cancel('pause');
    await gallery.whenCancel;
    await Future<void>.delayed(const Duration());
    expect(image.isCancelled, isTrue);
  });

  test('EHExecutor without Rate starts every task up to concurrency immediately', () async {
    final List<int> started = <int>[];
    final EHExecutor limited = EHExecutor(concurrency: 3, rate: Rate(1, const Duration(seconds: 1)));
    final EHExecutor unlimited = EHExecutor(concurrency: 3);

    Future<void> enqueue(EHExecutor executor) async {
      started.clear();
      for (int i = 0; i < 3; i++) {
        executor.scheduleTask(0, () async {
          started.add(i);
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    await enqueue(limited);
    expect(started, hasLength(1), reason: 'rate 1/s should start only one task immediately');
    await limited.close();

    await enqueue(unlimited);
    expect(started, hasLength(3), reason: 'no Rate should start all concurrent image downloads');
    await unlimited.close();
  });
}
