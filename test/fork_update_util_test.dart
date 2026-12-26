import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/consts/fork_update_consts.dart';
import 'package:jhentai/src/setting/network_setting.dart';
import 'package:jhentai/src/utils/fork_update_util.dart';
import 'package:jhentai/src/utils/version_util.dart';

void main() {
  const ForkAppIdentity currentBackground = ForkAppIdentity(
    versionName: '8.0.18',
    versionCode: 345,
    sourceReleaseTag: 'quota-ui-background-2026-12-23',
  );

  const ForkAppIdentity currentQuotaUi = ForkAppIdentity(
    versionName: '8.0.18',
    versionCode: 345,
    sourceReleaseTag: 'quota-ui-2026-12-23',
  );

  Map<String, dynamic> asset({
    required String name,
    String url = 'https://github.com/nillithzelah/JHenTai/releases/download/x/a.apk',
    int size = 1000,
    String updatedAt = '2026-12-23T05:49:19Z',
    String? digest,
  }) {
    return {
      'name': name,
      'browser_download_url': url,
      'size': size,
      'updated_at': updatedAt,
      'content_type': 'application/vnd.android.package-archive',
      'state': 'uploaded',
      if (digest != null) 'digest': digest,
    };
  }

  Map<String, dynamic> releaseJson({
    required int id,
    required String tag,
    required String publishedAt,
    required List<Map<String, dynamic>> assets,
    bool draft = false,
    bool prerelease = true,
  }) {
    return {
      'id': id,
      'tag_name': tag,
      'published_at': publishedAt,
      'draft': draft,
      'prerelease': prerelease,
      'assets': assets,
    };
  }

  final Map<String, dynamic> quotaUiBackground = releaseJson(
    id: 494078794,
    tag: 'quota-ui-background-2026-12-23',
    publishedAt: '2026-12-23T05:49:22Z',
    assets: [
      asset(
        name: 'JHenTai-8.0.18.345-arm64-v8a-quota-ui-background.apk',
        url: 'https://github.com/nillithzelah/JHenTai/releases/download/quota-ui-background-2026-12-23/JHenTai-8.0.18.345-arm64-v8a-quota-ui-background.apk',
        size: 30400866,
      ),
    ],
  );

  final Map<String, dynamic> quotaUi = releaseJson(
    id: 493959419,
    tag: 'quota-ui-2026-12-23',
    publishedAt: '2026-12-23T03:27:35Z',
    assets: [
      asset(
        name: 'JHenTai-8.0.18.345-arm64-v8a-quota-ui-sidebyside.apk',
        url: 'https://github.com/nillithzelah/JHenTai/releases/download/quota-ui-2026-12-23/JHenTai-8.0.18.345-arm64-v8a-quota-ui-sidebyside.apk',
        size: 30448090,
        updatedAt: '2026-12-23T03:52:54Z',
      ),
      asset(
        name: 'JHenTai-8.0.18.345-arm64-v8a-quota-ui-signed.apk',
        url: 'https://github.com/nillithzelah/JHenTai/releases/download/quota-ui-2026-12-23/JHenTai-8.0.18.345-arm64-v8a-quota-ui-signed.apk',
        size: 30395247,
        updatedAt: '2026-12-23T03:42:39Z',
      ),
      asset(
        name: 'JHenTai-8.0.18.345-arm64-v8a-quota-ui.apk',
        url: 'https://github.com/nillithzelah/JHenTai/releases/download/quota-ui-2026-12-23/JHenTai-8.0.18.345-arm64-v8a-quota-ui.apk',
        size: 30356694,
        updatedAt: '2026-12-23T03:27:40Z',
      ),
    ],
  );

  group('fork GitHub identity', () {
    test('points at nillithzelah/JHenTai and never at upstream', () {
      expect(ForkUpdateConsts.githubOwner, 'nillithzelah');
      expect(ForkUpdateConsts.githubRepo, 'JHenTai');
      expect(ForkUpdateConsts.releasesApiUrl, 'https://api.github.com/repos/nillithzelah/JHenTai/releases');
      expect(ForkUpdateConsts.releasesPageUrl, 'https://github.com/nillithzelah/JHenTai/releases');
      expect(ForkUpdateConsts.releasesApiUrl.contains('jiangtian616'), isFalse);
      expect(ForkUpdateConsts.releasesPageUrl.contains('jiangtian616'), isFalse);
      expect(isForkReleasesApiUrl(ForkUpdateConsts.releasesApiUrl), isTrue);
      expect(isForkReleasesApiUrl('https://api.github.com/repos/jiangtian616/JHenTai/releases'), isFalse);
      expect(ForkUpdateConsts.sourceReleaseTag, 'quota-ui-8.0.28-2026-12-27');
      expect(ForkUpdateConsts.domesticCdnHost, 'www.wubug.cc');
      expect(ForkUpdateConsts.domesticCdnBaseUrl, 'https://www.wubug.cc/dl');
      expect(ForkUpdateConsts.domesticCdnBaseUrl.contains('://wubug.cc'), isFalse);
    });

    test('baked source tag is not treated as a newer remote of itself', () {
      final ForkGithubRelease self = ForkGithubRelease.fromJson(
        releaseJson(
          id: 1001,
          tag: ForkUpdateConsts.sourceReleaseTag,
          publishedAt: '2026-12-27T07:00:00Z',
          assets: [
            asset(name: 'JHenTai-8.0.28.355-arm64-v8a-quotaui.apk'),
          ],
        ),
      );
      expect(
        isRemoteNewer(
          current: ForkAppIdentity(
            versionName: '8.0.28',
            versionCode: 2355,
            sourceReleaseTag: ForkUpdateConsts.sourceReleaseTag,
          ),
          latest: self,
          sourceRelease: self,
        ),
        isFalse,
      );
    });
  });

  group('parse GitHub payload', () {
    test('parses the current fork releases including prereleases', () {
      final List<ForkGithubRelease> releases = parseGitHubReleases([quotaUiBackground, quotaUi]);
      expect(releases, hasLength(2));
      expect(releases.first.tagName, 'quota-ui-background-2026-12-23');
      expect(releases.first.prerelease, isTrue);
      expect(releases.first.assets, hasLength(1));
    });

    test('parses GitHub asset digest when present', () {
      final ForkGithubAsset parsed = ForkGithubAsset.fromJson(
        asset(
          name: 'JHenTai-8.0.21.348-arm64-v8a-quotaui.apk',
          digest: 'sha256:453fa431bb93290f65a958e9310dbb5a18c14c4bc3dd06d69e05c633c34beb6a',
        ),
      );
      expect(parsed.digest, 'sha256:453fa431bb93290f65a958e9310dbb5a18c14c4bc3dd06d69e05c633c34beb6a');
      expect(parseGithubAssetSha256(parsed.digest), '453fa431bb93290f65a958e9310dbb5a18c14c4bc3dd06d69e05c633c34beb6a');
    });

    test('throws on GitHub error objects', () {
      expect(
        () => parseGitHubReleases({'message': 'API rate limit exceeded'}),
        throwsA(isA<ForkUpdateParseException>()),
      );
    });
  });

  group('latest release selection', () {
    test('picks the newest published_at APK release, including prereleases', () {
      final ForkGithubRelease? latest = selectLatestRelease(parseGitHubReleases([quotaUi, quotaUiBackground]));
      expect(latest?.tagName, 'quota-ui-background-2026-12-23');
    });

    test('skips drafts and releases without APKs', () {
      final List<ForkGithubRelease> releases = parseGitHubReleases([
        releaseJson(
          id: 3,
          tag: 'draft-newer',
          publishedAt: '2026-12-24T00:00:00Z',
          draft: true,
          assets: [asset(name: 'JHenTai-9.0.0.1-arm64-v8a.apk')],
        ),
        releaseJson(
          id: 2,
          tag: 'source-only',
          publishedAt: '2026-12-23T23:00:00Z',
          assets: [
            asset(name: 'source.zip', url: 'https://example.com/source.zip'),
          ],
        ),
        quotaUiBackground,
      ]);
      expect(selectLatestRelease(releases)?.tagName, 'quota-ui-background-2026-12-23');
    });
  });

  group('APK asset selection', () {
    test('prefers arm64-v8a when several APKs exist', () {
      final ForkGithubAsset? apk = selectAndroidApk([
        ForkGithubAsset.fromJson(asset(name: 'JHenTai-8.0.18.345-armeabi-v7a.apk', size: 20000000)),
        ForkGithubAsset.fromJson(asset(name: 'JHenTai-8.0.18.345-arm64-v8a.apk', size: 10000000)),
        ForkGithubAsset.fromJson(asset(name: 'JHenTai-8.0.18.345-x86_64.apk', size: 30000000)),
      ]);
      expect(apk?.name, 'JHenTai-8.0.18.345-arm64-v8a.apk');
    });

    test('among arm64 APKs prefers the fork side-by-side / quotaui build', () {
      final ForkGithubRelease release = ForkGithubRelease.fromJson(quotaUi);
      expect(selectAndroidApk(release.assets)?.name, 'JHenTai-8.0.18.345-arm64-v8a-quota-ui-sidebyside.apk');
    });

    test('still returns a plain .apk when the name has no ABI', () {
      final ForkGithubAsset? apk = selectAndroidApk([
        ForkGithubAsset.fromJson(asset(name: 'app-release.apk')),
      ]);
      expect(apk?.name, 'app-release.apk');
    });
  });

  group('filename and tag parsing', () {
    test('parses JHenTai-8.0.18.345-arm64-v8a-quota-ui-background.apk', () {
      final ApkFilenameVersion parsed = parseApkFilenameVersion(
        'JHenTai-8.0.18.345-arm64-v8a-quota-ui-background.apk',
      );
      expect(parsed.versionName, '8.0.18');
      expect(parsed.versionCode, 345);
    });

    test('parses plus-style JHenTai-8.0.18+345 filenames', () {
      final ApkFilenameVersion parsed = parseApkFilenameVersion('JHenTai-8.0.18+345-arm64-v8a.apk');
      expect(parsed.versionName, '8.0.18');
      expect(parsed.versionCode, 345);
    });

    test('parses YYYY-MM-DD from fork tags', () {
      expect(parseTagDate('quota-ui-2026-12-23'), DateTime.utc(2026, 12, 23));
      expect(parseTagDate('quota-ui-background-2026-12-23'), DateTime.utc(2026, 12, 23));
      expect(parseTagDate('v8.0.18'), isNull);
    });

    test('upstream compareVersion cannot rank these tags against 8.0.18', () {
      expect(compareVersion('v8.0.18', 'quota-ui-2026-12-23'), 0);
      expect(compareVersion('8.0.18', 'quota-ui-background-2026-12-23'), 0);
    });
  });

  group('isRemoteNewer', () {
    test('same source tag is already up to date even with identical 8.0.18+345', () {
      final List<ForkGithubRelease> releases = parseGitHubReleases([quotaUiBackground, quotaUi]);
      final ForkGithubRelease latest = selectLatestRelease(releases)!;
      final ForkGithubRelease? source = findReleaseByTag(releases, currentBackground.sourceReleaseTag);
      expect(
        isRemoteNewer(current: currentBackground, latest: latest, sourceRelease: source),
        isFalse,
      );
    });

    test('older quota-ui tag sees quota-ui-background as newer despite the same versionName', () {
      final List<ForkGithubRelease> releases = parseGitHubReleases([quotaUiBackground, quotaUi]);
      final ForkGithubRelease latest = selectLatestRelease(releases)!;
      final ForkGithubRelease? source = findReleaseByTag(releases, currentQuotaUi.sourceReleaseTag);
      expect(
        isRemoteNewer(current: currentQuotaUi, latest: latest, sourceRelease: source),
        isTrue,
      );
    });

    test('a later published tag is newer even when the APK still says 8.0.18.345', () {
      final ForkGithubRelease latest = ForkGithubRelease.fromJson(
        releaseJson(
          id: 99,
          tag: 'quota-ui-update-2026-12-24',
          publishedAt: '2026-12-24T01:00:00Z',
          assets: [
            asset(name: 'JHenTai-8.0.18.345-arm64-v8a.apk'),
          ],
        ),
      );
      final ForkGithubRelease source = ForkGithubRelease.fromJson(quotaUiBackground);
      expect(
        isRemoteNewer(current: currentBackground, latest: latest, sourceRelease: source),
        isTrue,
      );
    });

    test('a higher APK versionCode is newer when the source tag is not in the list', () {
      final ForkGithubRelease latest = ForkGithubRelease.fromJson(
        releaseJson(
          id: 100,
          tag: 'v8.0.19',
          publishedAt: '2026-01-01T00:00:00Z',
          prerelease: false,
          assets: [
            asset(name: 'JHenTai-8.0.19.400-arm64-v8a.apk'),
          ],
        ),
      );
      expect(
        isRemoteNewer(
          current: const ForkAppIdentity(versionName: '8.0.18', versionCode: 345, sourceReleaseTag: 'unknown-local'),
          latest: latest,
        ),
        isTrue,
      );
    });

    test('does not treat an older published release as newer', () {
      final ForkGithubRelease older = ForkGithubRelease.fromJson(quotaUi);
      final ForkGithubRelease source = ForkGithubRelease.fromJson(quotaUiBackground);
      expect(
        isRemoteNewer(current: currentBackground, latest: older, sourceRelease: source),
        isFalse,
      );
    });

    test('phone on 8.0.21 sees a later published 8.0.22 release as newer', () {
      final ForkGithubRelease latest = ForkGithubRelease.fromJson(
        releaseJson(
          id: 494300001,
          tag: 'quota-ui-8.0.22-2026-12-23',
          publishedAt: '2026-12-23T09:00:00Z',
          assets: [
            asset(name: 'JHenTai-8.0.22.349-arm64-v8a-quotaui.apk'),
          ],
        ),
      );
      final ForkGithubRelease source = ForkGithubRelease.fromJson(
        releaseJson(
          id: 494211577,
          tag: 'quota-ui-8.0.21-2026-12-23',
          publishedAt: '2026-12-23T07:57:05Z',
          assets: [
            asset(name: 'JHenTai-8.0.21.348-arm64-v8a-quotaui.apk'),
          ],
        ),
      );
      expect(
        isRemoteNewer(
          current: const ForkAppIdentity(
            versionName: '8.0.21',
            versionCode: 2348,
            sourceReleaseTag: 'quota-ui-8.0.21-2026-12-23',
          ),
          latest: latest,
          sourceRelease: source,
        ),
        isTrue,
      );
    });

    test('phone on 8.0.27 (2026-12-25) sees the 8.0.28 retry fix as newer', () {
      final ForkGithubRelease latest = ForkGithubRelease.fromJson(
        releaseJson(
          id: 495000001,
          tag: ForkUpdateConsts.sourceReleaseTag,
          publishedAt: '2026-12-27T12:00:00Z',
          assets: [
            asset(name: 'JHenTai-8.0.28.355-arm64-v8a-quotaui.apk'),
          ],
        ),
      );
      final ForkGithubRelease source = ForkGithubRelease.fromJson(
        releaseJson(
          id: 494400001,
          tag: 'quota-ui-8.0.27-2026-12-25',
          publishedAt: '2026-12-26T12:47:06Z',
          assets: [
            asset(name: 'JHenTai-8.0.27.354-arm64-v8a-quotaui.apk'),
          ],
        ),
      );
      expect(
        isRemoteNewer(
          current: const ForkAppIdentity(
            versionName: '8.0.27',
            versionCode: 2354,
            sourceReleaseTag: 'quota-ui-8.0.27-2026-12-25',
          ),
          latest: latest,
          sourceRelease: source,
        ),
        isTrue,
      );
      expect(
        domesticApkUrl('JHenTai-8.0.28.355-arm64-v8a-quotaui.apk'),
        'https://www.wubug.cc/dl/JHenTai-8.0.28.355-arm64-v8a-quotaui.apk',
      );
    });
  });

  group('sanitizeApkFileName', () {
    test('keeps a normal APK name and rejects path traversal', () {
      expect(
        sanitizeApkFileName('JHenTai-8.0.18.345-arm64-v8a-quota-ui-background.apk'),
        'JHenTai-8.0.18.345-arm64-v8a-quota-ui-background.apk',
      );
      expect(sanitizeApkFileName('../../evil.apk'), 'evil.apk');
      expect(sanitizeApkFileName('not-an-apk.txt'), 'update.apk');
    });
  });

  group('domestic CDN download candidates', () {
    test('builds www.wubug.cc/dl URL from the GitHub APK filename', () {
      expect(
        domesticApkUrl('JHenTai-8.0.22.349-arm64-v8a-quotaui.apk'),
        'https://www.wubug.cc/dl/JHenTai-8.0.22.349-arm64-v8a-quotaui.apk',
      );
      expect(domesticApkUrl('../../evil.apk'), 'https://www.wubug.cc/dl/evil.apk');
      expect(domesticApkUrl('not-an-apk.txt'), isEmpty);
      expect(isDomesticApkUrl('https://www.wubug.cc/dl/JHenTai-8.0.22.349-arm64-v8a-quotaui.apk'), isTrue);
      expect(isDomesticApkUrl('https://wubug.cc/dl/JHenTai-8.0.22.349-arm64-v8a-quotaui.apk'), isFalse);
      expect(isDomesticApkUrl('http://www.wubug.cc/dl/JHenTai-8.0.22.349-arm64-v8a-quotaui.apk'), isFalse);
      expect(
        usesDirectConnectionForUpdateUrl('https://www.wubug.cc/dl/JHenTai-8.0.22.349-arm64-v8a-quotaui.apk'),
        isTrue,
      );
      expect(
        usesDirectConnectionForUpdateUrl(
          'https://github.com/nillithzelah/JHenTai/releases/download/quota-ui-8.0.22-2026-12-23/JHenTai-8.0.22.349-arm64-v8a-quotaui.apk',
        ),
        isFalse,
      );
    });

    test('domain fronting and default proxy cannot speed up the update APK', () {
      expect(networkSetting.enableDomainFronting.value, isFalse);
      expect(networkSetting.proxyType.value, JProxyType.system);
      for (final String host in <String>[
        'github.com',
        'api.github.com',
        'www.wubug.cc',
        'wubug.cc',
      ]) {
        expect(NetworkSetting.host2IPs.containsKey(host), isFalse);
      }
      expect(NetworkSetting.host2IPs.containsKey('e-hentai.org'), isTrue);
      expect(NetworkSetting.host2IPs.containsKey('exhentai.org'), isTrue);
    });

    test('prefers domestic copy then GitHub, and never upstream', () {
      expect(
        apkDownloadCandidates(
          fileName: 'JHenTai-8.0.22.349-arm64-v8a-quotaui.apk',
          githubUrl:
              'https://github.com/nillithzelah/JHenTai/releases/download/quota-ui-8.0.22-2026-12-23/JHenTai-8.0.22.349-arm64-v8a-quotaui.apk',
        ),
        [
          'https://www.wubug.cc/dl/JHenTai-8.0.22.349-arm64-v8a-quotaui.apk',
          'https://github.com/nillithzelah/JHenTai/releases/download/quota-ui-8.0.22-2026-12-23/JHenTai-8.0.22.349-arm64-v8a-quotaui.apk',
        ],
      );
      expect(
        apkDownloadCandidates(
          fileName: 'JHenTai-8.0.22.349-arm64-v8a-quotaui.apk',
          githubUrl: 'https://github.com/jiangtian616/JHenTai/releases/download/v8.0.22/app.apk',
        ),
        ['https://www.wubug.cc/dl/JHenTai-8.0.22.349-arm64-v8a-quotaui.apk'],
      );
    });

    test('parses GitHub asset digest and rejects mismatched APK payloads', () {
      expect(
        parseGithubAssetSha256('sha256:453fa431bb93290f65a958e9310dbb5a18c14c4bc3dd06d69e05c633c34beb6a'),
        '453fa431bb93290f65a958e9310dbb5a18c14c4bc3dd06d69e05c633c34beb6a',
      );
      expect(parseGithubAssetSha256('md5:abc'), isNull);
      expect(isAcceptableApkPayload(length: 500), isFalse);
      expect(isAcceptableApkPayload(length: 30521818, expectedSize: 30521818), isTrue);
      expect(isAcceptableApkPayload(length: 30521818, expectedSize: 100), isFalse);
      expect(
        isAcceptableApkPayload(
          length: 30521818,
          expectedSize: 30521818,
          expectedSha256: '453fa431bb93290f65a958e9310dbb5a18c14c4bc3dd06d69e05c633c34beb6a',
          actualSha256: '453fa431bb93290f65a958e9310dbb5a18c14c4bc3dd06d69e05c633c34beb6a',
        ),
        isTrue,
      );
      expect(
        isAcceptableApkPayload(
          length: 30521818,
          expectedSha256: '453fa431bb93290f65a958e9310dbb5a18c14c4bc3dd06d69e05c633c34beb6a',
          actualSha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        ),
        isFalse,
      );
    });
  });
}
