import 'dart:ui' as ui;
import 'stamp_storage_service.dart';

/// ذاكرة تخزين مؤقت (Memory Cache) لصور الأختام المفكوكة `ui.Image`
/// لتفادي إعادة فك ملفات الـ PNG في كل فريم وضمان رسم سلس بسرعة 120Hz
class StampImageCache {
  StampImageCache._();

  static final Map<String, ui.Image> _cache = {};
  static final Map<String, Future<ui.Image?>> _inFlight = {};

  static ui.Image? getCached(String stampId) => _cache[stampId];

  static Future<ui.Image?> loadImage({
    required String stampId,
    required String fileName,
  }) {
    final existing = _cache[stampId];
    if (existing != null) return Future.value(existing);

    final pending = _inFlight[stampId];
    if (pending != null) return pending;

    final future = _decodeAndStore(stampId, fileName);
    _inFlight[stampId] = future;
    future.whenComplete(() => _inFlight.remove(stampId));
    return future;
  }

  static Future<ui.Image?> _decodeAndStore(
    String stampId,
    String fileName,
  ) async {
    try {
      final bytes = await StampStorageService.readStampBytes(fileName);
      if (bytes == null || bytes.isEmpty) return null;
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final img = frame.image;
      codec.dispose();

      final old = _cache[stampId];
      _cache[stampId] = img;
      old?.dispose();
      return img;
    } catch (_) {
      return null;
    }
  }

  static void evict(String stampId) {
    final img = _cache.remove(stampId);
    img?.dispose();
  }

  static void clear() {
    for (final img in _cache.values) {
      img.dispose();
    }
    _cache.clear();
  }
}
