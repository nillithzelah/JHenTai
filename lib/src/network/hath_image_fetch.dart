import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Timeouts and cancel reasons for H@H / ehgt image bytes.
///
/// Gallery HTML still uses domain fronting. Image hosts (`hath.network`,
/// `ehgt.org`) are not in that map, so a dead or crawling node must fail
/// quickly and re-parse with `nl` instead of occupying a slot for minutes.
class HathImageFetchConsts {
  HathImageFetchConsts._();

  /// TCP connect / first-byte wait for an image node.
  static const Duration connectTimeout = Duration(seconds: 8);

  /// Abort if headers or the next body chunk do not arrive within this window.
  /// Alive slow nodes keep sending chunks; dead nodes stall and get replaced.
  static const Duration stallTimeout = Duration(seconds: 12);

  /// Passed to Dio [CancelToken.cancel] so a stall is not treated as pause.
  static const String stallCancelReason = 'hath stall';

  /// Online viewing: give up on the same node this many times, then `nl` reload.
  static const int maxOnlineAutoReloads = 3;

  static const int defaultOnlinePreloadDistance = 2;
  static const int defaultOnlinePreloadPageCount = 3;
  static const int previousOnlinePreloadDistance = 1;
  static const int previousOnlinePreloadPageCount = 1;

  static const int parseExecutorMaxConcurrency = 4;
}

bool isHathStallCancel(DioException e) {
  return e.type == DioExceptionType.cancel && e.error == HathImageFetchConsts.stallCancelReason;
}

/// Re-parse with `nl` unless the gallery itself was paused / deleted.
bool shouldReparseImageDownload({required bool galleryCancelled, required DioException exception}) {
  if (galleryCancelled) {
    return false;
  }
  return true;
}

CancelToken createImageCancelToken(CancelToken galleryCancelToken) {
  final CancelToken imageToken = CancelToken();
  if (galleryCancelToken.isCancelled) {
    imageToken.cancel('gallery paused');
    return imageToken;
  }
  galleryCancelToken.whenCancel.then((_) {
    if (!imageToken.isCancelled) {
      imageToken.cancel('gallery paused');
    }
  });
  return imageToken;
}

Timer armHathStallTimer(CancelToken imageToken) {
  return Timer(HathImageFetchConsts.stallTimeout, () {
    if (!imageToken.isCancelled) {
      imageToken.cancel(HathImageFetchConsts.stallCancelReason);
    }
  });
}

/// Fetch image bytes with connect + idle-stall timeouts. Uses [HttpClient] so
/// [HttpOverrides] (app proxy) still apply; does not go through Dio DF.
Future<Uint8List> fetchHathImageBytes(
  String url, {
  void Function(int cumulative, int? total)? onBytes,
  Duration connectTimeout = HathImageFetchConsts.connectTimeout,
  Duration stallTimeout = HathImageFetchConsts.stallTimeout,
}) async {
  final HttpClient client = HttpClient()..connectionTimeout = connectTimeout;
  HttpClientRequest? request;
  Timer? stallTimer;
  try {
    request = await client.getUrl(Uri.parse(url));
    final HttpClientResponse response = await request.close().timeout(stallTimeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw HathImageFetchException('HTTP ${response.statusCode}', statusCode: response.statusCode);
    }

    final BytesBuilder builder = BytesBuilder(copy: false);
    final Completer<Uint8List> completer = Completer<Uint8List>();
    final int contentLength = response.contentLength;

    void armStall() {
      stallTimer?.cancel();
      stallTimer = Timer(stallTimeout, () {
        request?.abort();
        if (!completer.isCompleted) {
          completer.completeError(TimeoutException('H@H stall', stallTimeout));
        }
      });
    }

    armStall();
    response.listen(
      (List<int> chunk) {
        if (completer.isCompleted) {
          return;
        }
        builder.add(chunk);
        onBytes?.call(builder.length, contentLength < 0 ? null : contentLength);
        armStall();
      },
      onDone: () {
        stallTimer?.cancel();
        if (completer.isCompleted) {
          return;
        }
        final Uint8List bytes = builder.takeBytes();
        if (bytes.isEmpty) {
          completer.completeError(StateError('Empty H@H image: $url'));
        } else {
          completer.complete(bytes);
        }
      },
      onError: (Object e, StackTrace st) {
        stallTimer?.cancel();
        if (!completer.isCompleted) {
          completer.completeError(e, st);
        }
      },
      cancelOnError: true,
    );
    return await completer.future;
  } finally {
    stallTimer?.cancel();
    client.close(force: true);
  }
}

class HathImageFetchException implements Exception {
  HathImageFetchException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'HathImageFetchException($message)';
}
