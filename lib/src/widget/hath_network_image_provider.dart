import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

// ignore: implementation_imports
import 'package:extended_image_library/src/network/extended_network_image_provider.dart' as image_provider;
// ignore: implementation_imports
import 'package:extended_image_library/src/network/network_image_io.dart' as network_image_io;
// ignore: implementation_imports
import 'package:extended_image_library/src/platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:jhentai/src/network/hath_image_fetch.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Network image provider that aborts a silent H@H node instead of waiting
/// for the default [HttpClient] / ExtendedImage timeouts.
///
/// Disk cache uses the same `cacheimage` folder as [ExtendedNetworkImageProvider]
/// so [clearDiskCachedImage] still works after an `nl` reload.
class HathNetworkImageProvider extends network_image_io.ExtendedNetworkImageProvider {
  HathNetworkImageProvider(
    super.url, {
    super.scale,
    super.headers,
    super.cache = true,
    super.cacheKey,
    super.printError,
    super.cacheRawData,
    super.imageCacheName,
    super.cacheMaxAge,
  }) : super(retries: 0);

  @override
  ImageStreamCompleter loadImage(
    image_provider.ExtendedNetworkImageProvider key,
    ImageDecoderCallback decode,
  ) {
    final StreamController<ImageChunkEvent> chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadWithStallTimeout(key, chunkEvents, decode),
      scale: key.scale,
      chunkEvents: chunkEvents.stream,
      debugLabel: key.url,
      informationCollector: () {
        return <DiagnosticsNode>[
          DiagnosticsProperty<ImageProvider>('Image provider', this),
          DiagnosticsProperty<image_provider.ExtendedNetworkImageProvider>('Image key', key),
        ];
      },
    );
  }

  Future<ui.Codec> _loadWithStallTimeout(
    image_provider.ExtendedNetworkImageProvider key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    try {
      final String md5Key = cacheKey ?? keyToMd5(key.url);
      Uint8List? data;
      if (cache) {
        data = await _readCache(md5Key);
      }
      data ??= await fetchHathImageBytes(
        key.url,
        onBytes: (int cumulative, int? total) {
          chunkEvents.add(ImageChunkEvent(
            cumulativeBytesLoaded: cumulative,
            expectedTotalBytes: total,
          ));
        },
      );
      if (cache) {
        await _writeCache(md5Key, data);
      }
      return instantiateImageCodec(data, decode);
    } catch (e) {
      if (printError) {
        debugPrint('$e');
      }
      return Future<ui.Codec>.error(StateError('Failed to load ${key.url}.'));
    } finally {
      await chunkEvents.close();
    }
  }

  Future<Uint8List?> _readCache(String md5Key) async {
    try {
      final File file = await _cacheFile(md5Key);
      if (!file.existsSync()) {
        return null;
      }
      if (cacheMaxAge != null) {
        final DateTime now = DateTime.now();
        final FileStat fs = file.statSync();
        if (now.subtract(cacheMaxAge!).isAfter(fs.changed)) {
          file.deleteSync();
          return null;
        }
      }
      final Uint8List data = await file.readAsBytes();
      return data.isEmpty ? null : data;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(String md5Key, Uint8List data) async {
    try {
      final File file = await _cacheFile(md5Key);
      await file.writeAsBytes(data, flush: false);
    } catch (_) {}
  }

  Future<File> _cacheFile(String md5Key) async {
    final Directory dir = Directory(p.join((await getTemporaryDirectory()).path, cacheImageFolderName));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, md5Key));
  }
}
