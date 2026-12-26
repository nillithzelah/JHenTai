import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart' hide Response;
import 'package:jhentai/src/consts/fork_update_consts.dart';
import 'package:jhentai/src/extension/dio_exception_extension.dart';
import 'package:jhentai/src/network/eh_request.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/service/path_service.dart';
import 'package:jhentai/src/utils/fork_update_util.dart';
import 'package:jhentai/src/utils/permission_util.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart';
import 'package:retry/retry.dart';

ForkUpdateService forkUpdateService = ForkUpdateService();

enum ForkUpdateStatus {
  upToDate,
  downloadAndInstall,
  openReleasesPage,
}

class ForkUpdatePlan {
  const ForkUpdatePlan({
    required this.status,
    required this.latest,
    this.apk,
  });

  final ForkUpdateStatus status;
  final ForkGithubRelease latest;
  final ForkGithubAsset? apk;
}

class ForkUpdateException implements Exception {
  const ForkUpdateException(this.messageKey, {this.detail, this.cancelled = false});

  final String messageKey;
  final String? detail;
  final bool cancelled;

  String userMessage() {
    final String translated = messageKey.tr;
    if (detail == null || detail!.isEmpty) {
      return translated;
    }
    return '$translated\n$detail';
  }

  @override
  String toString() => userMessage();
}

class ForkUpdateService {
  static const MethodChannel _installChannel = MethodChannel('top.jtmonster.jhentai/apk_installer');

  /// Dedicated client for the domestic APK. SocksProxy replaces the global
  /// HttpOverrides, so [ehRequest] always honors 「系统代理」/HTTP/SOCKS.
  /// This client forces PAC `DIRECT` and has no domain-fronting interceptor.
  Dio? _directApkDio;

  Future<List<ForkGithubRelease>> fetchReleases({CancelToken? cancelToken}) async {
    try {
      final Response response = await retry(
        () => ehRequest.get<Response>(
          url: ForkUpdateConsts.releasesApiUrl,
          queryParameters: const {'per_page': 100},
          cancelToken: cancelToken,
          options: Options(
            headers: {
              'Accept': 'application/vnd.github+json',
              'X-GitHub-Api-Version': '2022-11-28',
              'User-Agent': ForkUpdateConsts.userAgent,
            },
          ),
        ),
        maxAttempts: 3,
        retryIf: (Object e) =>
            e is DioException && e.type != DioExceptionType.cancel && !CancelToken.isCancel(e),
      );

      assert(isForkReleasesApiUrl(response.requestOptions.uri.toString()));
      if (response.requestOptions.uri.host.contains('jiangtian616') || response.requestOptions.uri.path.contains('jiangtian616')) {
        throw const ForkUpdateException('versionUpdateFailed', detail: 'Refusing upstream GitHub host');
      }

      dynamic data = response.data;
      if (data is String) {
        data = jsonDecode(data);
      }
      return parseGitHubReleases(data);
    } on ForkUpdateException {
      rethrow;
    } on ForkUpdateParseException catch (e) {
      throw ForkUpdateException('versionUpdateFailed', detail: e.message);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || e.type == DioExceptionType.cancel) {
        throw const ForkUpdateException('versionUpdateCancelled', cancelled: true);
      }
      throw ForkUpdateException('versionUpdateFailed', detail: e.errorMsg);
    } catch (e) {
      throw ForkUpdateException('versionUpdateFailed', detail: e.toString());
    }
  }

  Future<ForkUpdatePlan> checkForUpdate({PackageInfo? packageInfo, CancelToken? cancelToken}) async {
    final PackageInfo info = packageInfo ?? await PackageInfo.fromPlatform();
    final List<ForkGithubRelease> releases = await fetchReleases(cancelToken: cancelToken);
    final ForkGithubRelease? latest = selectLatestRelease(releases);
    if (latest == null) {
      throw const ForkUpdateException('versionUpdateNoApk');
    }

    final ForkGithubAsset? apk = selectAndroidApk(latest.assets);
    final ForkAppIdentity current = ForkAppIdentity(
      versionName: info.version,
      versionCode: int.tryParse(info.buildNumber),
      sourceReleaseTag: ForkUpdateConsts.sourceReleaseTag,
    );
    final ForkGithubRelease? sourceRelease = findReleaseByTag(releases, current.sourceReleaseTag);
    final bool newer = isRemoteNewer(current: current, latest: latest, sourceRelease: sourceRelease);

    log.info(
      'Fork update check: current=${info.version}+${info.buildNumber} tag=${current.sourceReleaseTag}, '
      'latest=${latest.tagName} apk=${apk?.name} newer=$newer',
    );

    if (!newer) {
      return ForkUpdatePlan(status: ForkUpdateStatus.upToDate, latest: latest, apk: apk);
    }
    if (!GetPlatform.isAndroid) {
      return ForkUpdatePlan(status: ForkUpdateStatus.openReleasesPage, latest: latest, apk: apk);
    }
    if (apk == null) {
      throw const ForkUpdateException('versionUpdateNoApk');
    }
    return ForkUpdatePlan(status: ForkUpdateStatus.downloadAndInstall, latest: latest, apk: apk);
  }

  static const int _domesticReceiveTimeoutMs = 2 * 60 * 1000;
  static const int _githubReceiveTimeoutMs = 20 * 60 * 1000;

  Future<File> downloadApk({
    required ForkGithubAsset apk,
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    if (isUpstreamJhentaiUrl(apk.browserDownloadUrl)) {
      throw const ForkUpdateException('versionUpdateFailed', detail: 'Refusing upstream APK URL');
    }

    final String fileName = sanitizeApkFileName(apk.name);
    final List<String> urls = apkDownloadCandidates(
      fileName: fileName,
      githubUrl: apk.browserDownloadUrl,
    );
    if (urls.isEmpty) {
      throw const ForkUpdateException('versionUpdateFailed', detail: 'No APK download URL');
    }

    final String path = join(pathService.tempDir.path, fileName);
    final File file = File(path);
    final String? expectedSha256 = parseGithubAssetSha256(apk.digest);
    String? lastDetail;

    for (int i = 0; i < urls.length; i++) {
      final String url = urls[i];
      if (isUpstreamJhentaiUrl(url)) {
        continue;
      }
      if (cancelToken?.isCancelled == true) {
        throw const ForkUpdateException('versionUpdateCancelled', cancelled: true);
      }

      final bool domestic = isDomesticApkUrl(url);
      final String sourceLabel = domestic ? 'domestic CDN' : 'GitHub';
      try {
        if (await file.exists()) {
          await file.delete();
        }

        Future<void> downloadOnce() {
          if (usesDirectConnectionForUpdateUrl(url)) {
            return _downloadDirect(
              url: url,
              path: path,
              receiveTimeoutMs: _domesticReceiveTimeoutMs,
              cancelToken: cancelToken,
              onReceiveProgress: onReceiveProgress,
            );
          }
          return ehRequest.download(
            url: url,
            path: path,
            receiveTimeout: _githubReceiveTimeoutMs,
            headers: {'User-Agent': ForkUpdateConsts.userAgent},
            deleteOnError: true,
            cancelToken: cancelToken,
            onReceiveProgress: onReceiveProgress,
          );
        }

        if (domestic) {
          await downloadOnce();
        } else {
          await retry(
            downloadOnce,
            maxAttempts: 3,
            retryIf: (Object e) =>
                e is DioException && e.type != DioExceptionType.cancel && !CancelToken.isCancel(e),
          );
        }

        if (!await file.exists()) {
          lastDetail = 'Downloaded APK is missing from $sourceLabel';
          log.warning('Fork update APK missing after $sourceLabel download: $url');
          continue;
        }

        final int length = await file.length();
        String? actualSha256;
        if (expectedSha256 != null) {
          actualSha256 = (await sha256.bind(file.openRead()).first).toString();
        }
        if (!isAcceptableApkPayload(
          length: length,
          expectedSize: apk.size,
          expectedSha256: expectedSha256,
          actualSha256: actualSha256,
        )) {
          lastDetail = 'Downloaded APK from $sourceLabel failed size/hash check';
          log.warning(
            'Fork update APK rejected from $sourceLabel: $url length=$length expectedSize=${apk.size}',
          );
          await _deleteQuietly(file);
          continue;
        }

        log.info('Fork update APK downloaded from $sourceLabel: $url ($length bytes)');
        return file;
      } on DioException catch (e) {
        if (CancelToken.isCancel(e) || e.type == DioExceptionType.cancel) {
          await _deleteQuietly(file);
          throw const ForkUpdateException('versionUpdateCancelled', cancelled: true);
        }
        lastDetail = e.errorMsg;
        log.warning('Fork update download failed from $sourceLabel ($url), trying next source', e);
        await _deleteQuietly(file);
      } catch (e) {
        lastDetail = e.toString();
        log.warning('Fork update download failed from $sourceLabel ($url), trying next source', e);
        await _deleteQuietly(file);
      }
    }

    throw ForkUpdateException(
      'versionUpdateFailed',
      detail: lastDetail ?? 'All APK download sources failed',
    );
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Dio _directDownloadClient() {
    return _directApkDio ??= _createDirectApkDio();
  }

  Dio _createDirectApkDio() {
    final Dio dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(minutes: 2),
        headers: {'User-Agent': ForkUpdateConsts.userAgent},
        followRedirects: true,
        maxRedirects: 5,
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final HttpClient client = HttpClient();
        client.findProxy = (_) => 'DIRECT';
        client.userAgent = ForkUpdateConsts.userAgent;
        return client;
      },
    );
    return dio;
  }

  Future<void> _downloadDirect({
    required String url,
    required String path,
    required int receiveTimeoutMs,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) {
    return _directDownloadClient().download(
      url,
      path,
      cancelToken: cancelToken,
      deleteOnError: true,
      onReceiveProgress: onReceiveProgress,
      options: Options(
        headers: {'User-Agent': ForkUpdateConsts.userAgent},
        receiveTimeout: Duration(milliseconds: receiveTimeoutMs),
      ),
    );
  }

  Future<void> installApk(File apkFile) async {
    if (!GetPlatform.isAndroid) {
      throw const ForkUpdateException('versionUpdateAndroidOnly');
    }

    final bool allowed = await requestInstallPackagesPermission();
    if (!allowed) {
      throw const ForkUpdateException('versionUpdateNeedInstallPermission');
    }

    try {
      await _installChannel.invokeMethod<bool>('installApk', {'path': apkFile.path});
    } on MissingPluginException {
      throw const ForkUpdateException('versionUpdateFailed', detail: 'APK installer is unavailable');
    } on PlatformException catch (e) {
      throw ForkUpdateException('versionUpdateFailed', detail: e.message);
    }
  }
}
