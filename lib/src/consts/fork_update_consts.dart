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

  /// Tag of the last GitHub release this source tree is based on.
  ///
  /// Fork APKs share versionName `8.0.18` (and often the same versionCode),
  /// while tags look like `quota-ui-2026-12-23`. This constant is the running
  /// app's identity when comparing against GitHub `published_at`.
  static const String sourceReleaseTag = 'quota-ui-version-update-2026-12-23';

  static const String userAgent = 'JHenTai-QuotaUI-Update (nillithzelah/JHenTai)';
}
