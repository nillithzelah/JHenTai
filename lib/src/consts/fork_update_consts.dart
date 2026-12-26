/// This fork's GitHub identity for in-app updates.
///
/// Must stay on nillithzelah/JHenTai. The startup check in
/// [ScheduleService] still talks to upstream jiangtian616/JHenTai; the About
/// page "版本更新" entry must never send the user there.
class ForkUpdateConsts {
  static const String githubOwner = 'nillithzelah';
  static const String githubRepo = 'JHenTai';

  static const String releasesApiUrl = 'https://api.github.com/repos/nillithzelah/JHenTai/releases';
  static const String releasesPageUrl = 'https://github.com/nillithzelah/JHenTai/releases';

  /// Domestic APK host used by About-page "版本更新".
  ///
  /// Use the `www` host only: the TLS certificate is issued for
  /// `www.wubug.cc`, not the apex `wubug.cc`. Files are named exactly like
  /// the GitHub release asset, under `/dl/`.
  static const String domesticCdnHost = 'www.wubug.cc';
  static const String domesticCdnBaseUrl = 'https://www.wubug.cc/dl';

  /// Tag of the last GitHub release this source tree is based on.
  ///
  /// Fork APKs may share versionName (or use a build-time override such as
  /// 8.0.27), while tags look like `quota-ui-2026-12-23`. This constant is the
  /// running app's identity when comparing against GitHub `published_at`.
  /// It has to equal the tag the matching APK is published under.
  static const String sourceReleaseTag = 'quota-ui-8.0.27-2026-12-25';

  static const String userAgent = 'JHenTai-QuotaUI-Update (nillithzelah/JHenTai)';
}
