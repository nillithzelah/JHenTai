/// Lightweight pub/sub so download services can signal activity changes
/// without importing [DownloadKeepAliveService] (avoids circular imports).
class DownloadActivityHub {
  static final List<void Function()> _listeners = <void Function()>[];

  static void addListener(void Function() listener) {
    _listeners.add(listener);
  }

  static void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  static void notify() {
    for (final void Function() listener in List<void Function()>.from(_listeners)) {
      listener();
    }
  }
}