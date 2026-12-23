import 'package:jhentai/src/consts/fork_update_consts.dart';

/// Pure helpers for this fork's GitHub APK updates.
///
/// Version rule (see [isRemoteNewer] and [rankForRelease]):
/// 1. Latest = newest **published** (non-draft) release on nillithzelah/JHenTai
///    that has at least one `.apk` asset. Prereleases count, because current
///    fork tags are prereleases.
/// 2. Prefer an `arm64-v8a` APK when several exist.
/// 3. "Already up to date" if the latest tag equals [ForkAppIdentity.sourceReleaseTag].
/// 4. Otherwise compare, in order: GitHub `published_at`, APK `versionCode`
///    parsed from the filename (`JHenTai-8.0.18.345-...`), dotted `versionName`,
///    then a `YYYY-MM-DD` suffix on the tag.
///
/// This is intentional: tags like `quota-ui-version-update-2026-12-23` are not
/// semver, and `compareVersion('8.0.18', 'quota-ui-2026-12-23')` is meaningless.

class ForkGithubAsset {
  const ForkGithubAsset({
    required this.name,
    required this.browserDownloadUrl,
    this.size = 0,
    this.digest,
    this.updatedAt,
    this.contentType,
    this.state,
  });

  final String name;
  final String browserDownloadUrl;
  final int size;
  final String? digest;
  final DateTime? updatedAt;
  final String? contentType;
  final String? state;

  bool get isUploaded => state == null || state == 'uploaded';

  bool get isApk {
    final String lower = name.toLowerCase();
    if (!lower.endsWith('.apk')) {
      return false;
    }
    if (lower.contains('.apk.')) {
      return false;
    }
    return true;
  }

  factory ForkGithubAsset.fromJson(Map<String, dynamic> json) {
    return ForkGithubAsset(
      name: json['name'] as String? ?? '',
      browserDownloadUrl: json['browser_download_url'] as String? ?? '',
      size: json['size'] as int? ?? 0,
      digest: json['digest'] as String?,
      updatedAt: DateTime.tryParse(json['updated_at'] as String? ?? ''),
      contentType: json['content_type'] as String?,
      state: json['state'] as String?,
    );
  }
}

class ForkGithubRelease {
  const ForkGithubRelease({
    required this.id,
    required this.tagName,
    this.publishedAt,
    this.draft = false,
    this.prerelease = false,
    this.assets = const [],
  });

  final int id;
  final String tagName;
  final DateTime? publishedAt;
  final bool draft;
  final bool prerelease;
  final List<ForkGithubAsset> assets;

  DateTime? get tagDate => parseTagDate(tagName);

  factory ForkGithubRelease.fromJson(Map<String, dynamic> json) {
    final List<dynamic> rawAssets = json['assets'] as List<dynamic>? ?? const [];
    return ForkGithubRelease(
      id: json['id'] as int? ?? 0,
      tagName: json['tag_name'] as String? ?? '',
      publishedAt: DateTime.tryParse(json['published_at'] as String? ?? json['created_at'] as String? ?? ''),
      draft: json['draft'] as bool? ?? false,
      prerelease: json['prerelease'] as bool? ?? false,
      assets: rawAssets.whereType<Map>().map((e) => ForkGithubAsset.fromJson(Map<String, dynamic>.from(e))).toList(),
    );
  }
}

class ForkAppIdentity {
  const ForkAppIdentity({
    required this.versionName,
    required this.sourceReleaseTag,
    this.versionCode,
  });

  final String versionName;
  final int? versionCode;
  final String sourceReleaseTag;
}

class ApkFilenameVersion {
  const ApkFilenameVersion({this.versionName, this.versionCode});

  final String? versionName;
  final int? versionCode;
}

class ForkReleaseRank implements Comparable<ForkReleaseRank> {
  ForkReleaseRank({
    required this.publishedAt,
    required this.versionCode,
    required this.versionNameParts,
    required this.tagDate,
    required this.tagName,
    required this.releaseId,
  });

  final DateTime publishedAt;
  final int versionCode;
  final List<int> versionNameParts;
  final DateTime tagDate;
  final String tagName;
  final int releaseId;

  @override
  int compareTo(ForkReleaseRank other) {
    int c = publishedAt.compareTo(other.publishedAt);
    if (c != 0) {
      return c;
    }
    c = versionCode.compareTo(other.versionCode);
    if (c != 0) {
      return c;
    }
    c = compareDottedVersionParts(versionNameParts, other.versionNameParts);
    if (c != 0) {
      return c;
    }
    c = tagDate.compareTo(other.tagDate);
    if (c != 0) {
      return c;
    }
    c = tagName.compareTo(other.tagName);
    if (c != 0) {
      return c;
    }
    return releaseId.compareTo(other.releaseId);
  }
}

final DateTime _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

final RegExp _apkVersionPattern = RegExp(
  r'(?:JHenTai|jhentai)[-_](\d+\.\d+\.\d+)(?:[.+](\d+))?',
  caseSensitive: false,
);

final RegExp _tagDatePattern = RegExp(r'(\d{4}-\d{2}-\d{2})$');

final RegExp _semverPattern = RegExp(r'^v?(\d+\.\d+\.\d+)$');

/// GitHub JSON is either a list of releases or an error object `{message: ...}`.
List<ForkGithubRelease> parseGitHubReleases(dynamic data) {
  if (data is Map) {
    final String? message = data['message'] as String?;
    throw ForkUpdateParseException(message ?? 'Unexpected GitHub response');
  }
  if (data is! List) {
    throw ForkUpdateParseException('Unexpected GitHub response type: ${data.runtimeType}');
  }
  return data.whereType<Map>().map((e) => ForkGithubRelease.fromJson(Map<String, dynamic>.from(e))).toList();
}

class ForkUpdateParseException implements Exception {
  ForkUpdateParseException(this.message);

  final String message;

  @override
  String toString() => message;
}

ForkGithubRelease? selectLatestRelease(List<ForkGithubRelease> releases) {
  final List<ForkGithubRelease> candidates = releases.where((ForkGithubRelease release) {
    if (release.draft) {
      return false;
    }
    return selectAndroidApk(release.assets) != null;
  }).toList();

  if (candidates.isEmpty) {
    return null;
  }

  candidates.sort((ForkGithubRelease a, ForkGithubRelease b) {
    final DateTime aTime = a.publishedAt ?? _epoch;
    final DateTime bTime = b.publishedAt ?? _epoch;
    final int byTime = bTime.compareTo(aTime);
    if (byTime != 0) {
      return byTime;
    }
    return b.id.compareTo(a.id);
  });
  return candidates.first;
}

ForkGithubRelease? findReleaseByTag(List<ForkGithubRelease> releases, String tag) {
  for (final ForkGithubRelease release in releases) {
    if (release.tagName == tag) {
      return release;
    }
  }
  return null;
}

ForkGithubAsset? selectAndroidApk(List<ForkGithubAsset> assets) {
  final List<ForkGithubAsset> apks = assets.where((ForkGithubAsset asset) => asset.isUploaded && asset.isApk && asset.browserDownloadUrl.isNotEmpty).toList();
  if (apks.isEmpty) {
    return null;
  }

  apks.sort((ForkGithubAsset a, ForkGithubAsset b) {
    final int byScore = apkAssetScore(b.name).compareTo(apkAssetScore(a.name));
    if (byScore != 0) {
      return byScore;
    }
    final DateTime aTime = a.updatedAt ?? _epoch;
    final DateTime bTime = b.updatedAt ?? _epoch;
    final int byTime = bTime.compareTo(aTime);
    if (byTime != 0) {
      return byTime;
    }
    return b.size.compareTo(a.size);
  });
  return apks.first;
}

/// Higher is better. arm64-v8a wins over other ABIs / fat APKs.
int apkAssetScore(String fileName) {
  final String name = fileName.toLowerCase();
  int score = 0;
  if (name.contains('windows') || name.contains('linux') || name.contains('macos') || name.contains('ios')) {
    score -= 1000;
  }
  if (name.contains('arm64-v8a') || name.contains('arm64_v8a') || name.contains('aarch64')) {
    score += 100;
  } else if (name.contains('armeabi-v7a') || name.contains('armeabi_v7a')) {
    score += 40;
  } else if (name.contains('x86_64')) {
    score += 20;
  } else if (name.contains('universal') || name.contains('fat')) {
    score += 50;
  }
  if (name.contains('sidebyside') || name.contains('quotaui')) {
    score += 10;
  }
  return score;
}

ApkFilenameVersion parseApkFilenameVersion(String fileName) {
  final Match? match = _apkVersionPattern.firstMatch(fileName);
  if (match == null) {
    return const ApkFilenameVersion();
  }
  return ApkFilenameVersion(
    versionName: match.group(1),
    versionCode: int.tryParse(match.group(2) ?? ''),
  );
}

DateTime? parseTagDate(String tagName) {
  final Match? match = _tagDatePattern.firstMatch(tagName.trim());
  if (match == null) {
    return null;
  }
  return DateTime.tryParse('${match.group(1)}T00:00:00Z');
}

List<int> parseDottedVersionParts(String? version) {
  if (version == null || version.trim().isEmpty) {
    return const <int>[];
  }
  String cleaned = version.trim();
  if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
    cleaned = cleaned.substring(1);
  }
  final int plus = cleaned.indexOf('+');
  if (plus >= 0) {
    cleaned = cleaned.substring(0, plus);
  }
  return cleaned.split('.').map((String part) => int.tryParse(part) ?? 0).toList();
}

int compareDottedVersionParts(List<int> a, List<int> b) {
  final int length = a.length > b.length ? a.length : b.length;
  for (int i = 0; i < length; i++) {
    final int av = i < a.length ? a[i] : 0;
    final int bv = i < b.length ? b[i] : 0;
    if (av != bv) {
      return av.compareTo(bv);
    }
  }
  return 0;
}

ForkReleaseRank rankForRelease(ForkGithubRelease release, {ForkGithubAsset? apk}) {
  final ForkGithubAsset? chosen = apk ?? selectAndroidApk(release.assets);
  final ApkFilenameVersion fileVersion = parseApkFilenameVersion(chosen?.name ?? '');
  final String? semverFromTag = _semverPattern.firstMatch(release.tagName)?.group(1);
  return ForkReleaseRank(
    publishedAt: release.publishedAt ?? release.tagDate ?? _epoch,
    versionCode: fileVersion.versionCode ?? 0,
    versionNameParts: parseDottedVersionParts(fileVersion.versionName ?? semverFromTag),
    tagDate: release.tagDate ?? _epoch,
    tagName: release.tagName,
    releaseId: release.id,
  );
}

ForkReleaseRank rankForApp({
  required ForkAppIdentity current,
  ForkGithubRelease? sourceRelease,
}) {
  if (sourceRelease != null) {
    return rankForRelease(sourceRelease);
  }
  return ForkReleaseRank(
    publishedAt: parseTagDate(current.sourceReleaseTag) ?? _epoch,
    versionCode: current.versionCode ?? 0,
    versionNameParts: parseDottedVersionParts(current.versionName),
    tagDate: parseTagDate(current.sourceReleaseTag) ?? _epoch,
    tagName: current.sourceReleaseTag,
    releaseId: 0,
  );
}

/// True when [latest] should be downloaded over the running app.
bool isRemoteNewer({
  required ForkAppIdentity current,
  required ForkGithubRelease latest,
  ForkGithubRelease? sourceRelease,
}) {
  if (latest.tagName == current.sourceReleaseTag) {
    return false;
  }
  final ForkReleaseRank latestRank = rankForRelease(latest);
  final ForkReleaseRank currentRank = rankForApp(current: current, sourceRelease: sourceRelease);
  return latestRank.compareTo(currentRank) > 0;
}

String sanitizeApkFileName(String name) {
  String base = name.replaceAll('\\', '/').split('/').last;
  if (base.isEmpty) {
    return 'update.apk';
  }
  base = base.replaceAll(RegExp(r'[^A-Za-z0-9._+-]'), '_');
  if (!base.toLowerCase().endsWith('.apk')) {
    return 'update.apk';
  }
  return base;
}

bool isForkReleasesApiUrl(String url) {
  return url.contains('api.github.com/repos/nillithzelah/JHenTai/releases') && !url.contains('jiangtian616');
}

bool isUpstreamJhentaiUrl(String url) {
  return url.contains('jiangtian616/JHenTai');
}

/// `https://www.wubug.cc/dl/<same GitHub APK filename>`. Empty when the name
/// is unusable so we never fetch a generic `update.apk` from the CDN.
String domesticApkUrl(String fileName) {
  final String name = sanitizeApkFileName(fileName);
  if (name.isEmpty || name.toLowerCase() == 'update.apk') {
    return '';
  }
  return '${ForkUpdateConsts.domesticCdnBaseUrl}/$name';
}

bool isDomesticApkUrl(String url) {
  final Uri? uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https') {
    return false;
  }
  if (uri.host != ForkUpdateConsts.domesticCdnHost) {
    return false;
  }
  return uri.path.startsWith('/dl/');
}

/// Domestic copies are fetched with a dedicated DIRECT HttpClient so the
/// download does not depend on 「系统代理」 or 「开启域名前置」.
/// GitHub fallback still goes through the app HTTP client and its proxy.
bool usesDirectConnectionForUpdateUrl(String url) => isDomesticApkUrl(url);

/// Domestic copy first, GitHub release asset second. Upstream jiangtian616
/// URLs are dropped.
List<String> apkDownloadCandidates({
  required String fileName,
  required String githubUrl,
}) {
  final List<String> urls = <String>[];
  final String domestic = domesticApkUrl(fileName);
  if (domestic.isNotEmpty && !isUpstreamJhentaiUrl(domestic)) {
    urls.add(domestic);
  }
  if (githubUrl.isNotEmpty && !isUpstreamJhentaiUrl(githubUrl)) {
    urls.add(githubUrl);
  }
  return urls;
}

/// GitHub now returns `digest: "sha256:<hex>"` on release assets.
String? parseGithubAssetSha256(String? digest) {
  if (digest == null) {
    return null;
  }
  final String trimmed = digest.trim().toLowerCase();
  const String prefix = 'sha256:';
  if (!trimmed.startsWith(prefix)) {
    return null;
  }
  final String hex = trimmed.substring(prefix.length);
  if (hex.length != 64 || !RegExp(r'^[0-9a-f]+$').hasMatch(hex)) {
    return null;
  }
  return hex;
}

/// Size and optional SHA-256 checks for a finished APK download.
bool isAcceptableApkPayload({
  required int length,
  int expectedSize = 0,
  String? expectedSha256,
  String? actualSha256,
}) {
  if (length < 1024) {
    return false;
  }
  if (expectedSize > 0 && length != expectedSize) {
    return false;
  }
  if (expectedSha256 != null && expectedSha256.isNotEmpty) {
    if (actualSha256 == null || actualSha256.toLowerCase() != expectedSha256.toLowerCase()) {
      return false;
    }
  }
  return true;
}
