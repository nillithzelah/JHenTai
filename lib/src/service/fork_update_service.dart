import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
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

  Future<File> downloadApk({
    required ForkGithubAsset apk,
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    if (apk.browserDownloadUrl.contains('jiangtian616/JHenTai')) {
      throw const ForkUpdateException('versionUpdateFailed', detail: 'Refusing upstream APK URL');
    }

    final String fileName = sanitizeApkFileName(apk.name);
    final String path = join(pathService.tempDir.path, fileName);
    final File file = File(path);
    if (await file.exists()) {
      await file.delete();
    }

    try {
      await ehRequest.download(
        url: apk.browserDownloadUrl,
        path: path,
        receiveTimeout: 20 * 60 * 1000,
        deleteOnError: true,
        cancelToken: cancelToken,
        onReceiveProgress: onReceiveProgress,
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        throw const ForkUpdateException('versionUpdateCancelled', cancelled: true);
      }
      throw ForkUpdateException('versionUpdateFailed', detail: e.errorMsg);
    }

    if (!await file.exists() || await file.length() < 1024) {
      throw const ForkUpdateException('versionUpdateFailed', detail: 'Downloaded APK is missing or too small');
    }
    return file;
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
