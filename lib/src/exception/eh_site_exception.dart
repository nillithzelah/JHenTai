class EHSiteException implements Exception {
  EHSiteExceptionType type;
  String message;
  String? referLink;
  bool shouldPauseAllDownloadTasks;

  EHSiteException({
    required this.type,
    required this.message,
    this.referLink,
    this.shouldPauseAllDownloadTasks = true,
  });

  @override
  String toString() {
    return message;
  }
}

enum EHSiteExceptionType {
  cloudflare,
  blankBody,
  banned,
  exceedLimit,
  galleryDeleted,
  internalError,
  ehServerError,
}

final RegExp _banExpiryRegExp = RegExp(
  r'ban expires in\s*(?:(\d+)\s*hours?\s*[,\s]*(?:and\s+)?)?'
  r'(?:(\d+)\s*minutes?\s*[,\s]*(?:and\s+)?)?'
  r'(?:(\d+)\s*seconds?)?',
  caseSensitive: false,
);

/// Remaining time of the site's temporary IP ban, parsed from the ban page
/// ("The ban expires in 3 hours and 29 minutes", "... in 1 minutes and 54
/// seconds"). Null when the text carries no duration.
Duration? parseEHBanRemaining(String text) {
  final RegExpMatch? match = _banExpiryRegExp.firstMatch(text);
  if (match == null) {
    return null;
  }
  final int hours = int.tryParse(match.group(1) ?? '') ?? 0;
  final int minutes = int.tryParse(match.group(2) ?? '') ?? 0;
  final int seconds = int.tryParse(match.group(3) ?? '') ?? 0;
  final Duration remaining = Duration(hours: hours, minutes: minutes, seconds: seconds);
  return remaining > Duration.zero ? remaining : null;
}
