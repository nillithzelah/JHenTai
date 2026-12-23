import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/consts/fork_update_consts.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/service/fork_update_service.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/utils/snack_util.dart';
import 'package:jhentai/src/widget/eh_alert_dialog.dart';
import 'package:jhentai/src/widget/fork_update_progress_dialog.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher_string.dart';

class SettingAboutPage extends StatefulWidget {
  const SettingAboutPage({Key? key}) : super(key: key);

  @override
  _SettingAboutPageState createState() => _SettingAboutPageState();
}

class _SettingAboutPageState extends State<SettingAboutPage> {
  String appName = '';
  String packageName = '';
  String version = '';
  String buildNumber = '';
  String author = '酱天小禽兽(JTMonster)';
  String telegram = 'https://t.me/+PindoE9yvIpmOWI9';
  String gitRepo = 'https://github.com/jiangtian616/JHenTai';
  String helpPage = 'https://github.com/jiangtian616/JHenTai/wiki';
  bool _checkingUpdate = false;

  @override
  void initState() {
    PackageInfo.fromPlatform().then((packageInfo) {
      setState(() {
        appName = packageInfo.appName;
        packageName = packageInfo.packageName;
        version = packageInfo.version;
        buildNumber = packageInfo.buildNumber;
      });
    });
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(centerTitle: true, title: const Text('JHenTai')),
      body: ListView(
        padding: const EdgeInsets.only(top: 16),
        children: [
          ListTile(title: Text('version'.tr), subtitle: Text(version.isEmpty ? '1.0.0' : version + (buildNumber.isEmpty ? '' : '+$buildNumber'))),
          ListTile(
            title: Text('versionUpdate'.tr),
            subtitle: Text('versionUpdateHint'.tr),
            trailing: _checkingUpdate
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.system_update_alt),
            onTap: _onTapVersionUpdate,
          ),
          ListTile(title: Text('author'.tr), subtitle: SelectableText(author)),
          ListTile(
            title: const Text('Github'),
            subtitle: SelectableText(gitRepo),
            onTap: () => launchUrlString(gitRepo, mode: LaunchMode.externalApplication),
          ),
          ListTile(
            title: const Text('Telegram(Chinese Mainly)'),
            subtitle: Text('telegramHint'.tr + '\n' + telegram),
            onTap: () => launchUrlString(telegram, mode: LaunchMode.externalApplication),
          ),
          ListTile(
            title: Text('Q&A'.tr),
            subtitle: SelectableText(helpPage),
            onTap: () => launchUrlString(helpPage, mode: LaunchMode.externalApplication),
          ),
        ],
      ).withListTileTheme(context),
    );
  }

  Future<void> _onTapVersionUpdate() async {
    if (_checkingUpdate) {
      return;
    }
    setState(() => _checkingUpdate = true);

    final ValueNotifier<ForkUpdateProgress> progress = ValueNotifier<ForkUpdateProgress>(
      ForkUpdateProgress(message: 'versionUpdateChecking'.tr),
    );
    final CancelToken cancelToken = CancelToken();
    bool dialogOpen = true;

    Get.dialog(
      ForkUpdateProgressDialog(
        progress: progress,
        onCancel: () => cancelToken.cancel('cancelled'),
      ),
      barrierDismissible: false,
    );

    try {
      final ForkUpdatePlan plan = await forkUpdateService.checkForUpdate(cancelToken: cancelToken);
      if (cancelToken.isCancelled) {
        throw const ForkUpdateException('versionUpdateCancelled', cancelled: true);
      }

      switch (plan.status) {
        case ForkUpdateStatus.upToDate:
          await _closeProgressDialog(dialogOpen);
          dialogOpen = false;
          await Get.dialog(
            EHDialog(
              title: 'versionUpdate'.tr,
              content: 'versionUpdateLatest'.tr + '\n${plan.latest.tagName}',
              showCancelButton: false,
            ),
          );
          break;
        case ForkUpdateStatus.openReleasesPage:
          await _closeProgressDialog(dialogOpen);
          dialogOpen = false;
          final bool? open = await Get.dialog<bool>(
            EHDialog(
              title: 'versionUpdate'.tr,
              content: 'versionUpdateOpenReleases'.trArgs([plan.latest.tagName]),
            ),
          );
          if (open == true) {
            await launchUrlString(ForkUpdateConsts.releasesPageUrl, mode: LaunchMode.externalApplication);
          }
          break;
        case ForkUpdateStatus.downloadAndInstall:
          progress.value = ForkUpdateProgress(
            message: 'versionUpdateFound'.trArgs([plan.latest.tagName]),
            value: 0,
          );
          final file = await forkUpdateService.downloadApk(
            apk: plan.apk!,
            cancelToken: cancelToken,
            onReceiveProgress: (int count, int total) {
              if (total <= 0) {
                progress.value = ForkUpdateProgress(message: 'versionUpdateDownloading'.tr);
                return;
              }
              progress.value = ForkUpdateProgress(
                message: 'versionUpdateDownloading'.tr + ' ${(count * 100 / total).clamp(0, 100).toStringAsFixed(0)}%',
                value: (count / total).clamp(0.0, 1.0),
              );
            },
          );
          if (cancelToken.isCancelled) {
            throw const ForkUpdateException('versionUpdateCancelled', cancelled: true);
          }
          progress.value = ForkUpdateProgress(message: 'versionUpdateInstalling'.tr, value: 1);
          await forkUpdateService.installApk(file);
          await _closeProgressDialog(dialogOpen);
          dialogOpen = false;
          break;
      }
    } on ForkUpdateException catch (e, s) {
      log.error('Fork version update failed', e, s);
      await _closeProgressDialog(dialogOpen);
      dialogOpen = false;
      if (e.cancelled) {
        snack('versionUpdate'.tr, 'versionUpdateCancelled'.tr);
      } else {
        await Get.dialog(
          EHDialog(
            title: 'versionUpdateFailed'.tr,
            content: e.userMessage(),
            showCancelButton: false,
          ),
        );
      }
    } catch (e, s) {
      log.error('Fork version update failed', e, s);
      await _closeProgressDialog(dialogOpen);
      dialogOpen = false;
      await Get.dialog(
        EHDialog(
          title: 'versionUpdateFailed'.tr,
          content: e.toString(),
          showCancelButton: false,
        ),
      );
    } finally {
      if (dialogOpen) {
        await _closeProgressDialog(true);
      }
      progress.dispose();
      if (mounted) {
        setState(() => _checkingUpdate = false);
      } else {
        _checkingUpdate = false;
      }
    }
  }

  Future<void> _closeProgressDialog(bool open) async {
    if (!open) {
      return;
    }
    if (Get.isDialogOpen == true) {
      Get.back();
    }
  }
}
