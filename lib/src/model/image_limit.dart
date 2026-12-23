enum ImageLimitKind {
  /// Account-based quota with current usage and a numeric cap (donators / hathperk).
  account,

  /// IP-based quota; the site does not show the numeric cap.
  ip,

  /// IP-based quota and the home page says high-resolution images are restricted.
  ipRestricted,

  /// Logged-in home page without a recognized quota block.
  unknown,
}

/// Parsed E-Hentai Image Limits block from https://e-hentai.org/home.php
class ImageLimit {
  static const String formFieldName = 'reset_imagelimit';
  static const String resetQuotaValue = 'Reset Quota';
  static const String unlockQuotaValue = 'Unlock Quota';
  static const String ipRestrictedSnippet = 'currently restricted to lower-resolution images';

  final ImageLimitKind kind;
  final int? currentConsumption;
  final int? totalLimit;
  final int? resetCost;
  final String? actionValue;
  final String? restrictionMessage;

  const ImageLimit({
    required this.kind,
    this.currentConsumption,
    this.totalLimit,
    this.resetCost,
    this.actionValue,
    this.restrictionMessage,
  });

  bool get canSubmitAction => actionValue != null && actionValue!.isNotEmpty;

  bool get isUnlockAction => actionValue == unlockQuotaValue;

  bool get isResetAction => actionValue == resetQuotaValue;

  static Map<String, String> formBody(String actionValue) => {formFieldName: actionValue};

  @override
  String toString() {
    return 'ImageLimit{kind: $kind, currentConsumption: $currentConsumption, totalLimit: $totalLimit, resetCost: $resetCost, actionValue: $actionValue, restrictionMessage: $restrictionMessage}';
  }
}
