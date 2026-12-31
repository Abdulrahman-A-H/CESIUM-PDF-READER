import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../domain/models/custom_stamp.dart';

/// خدمة التخزين المحلي للأختام المخصصة + تصدير واستيراد حزمة `.cstamps` الثنائية
///
/// صيغة ملف `.cstamps`:
/// - 8 بايت: Magic Header = `CSTAMP01`
/// - 2 بايت: رقم الإصدار (uint16 big-endian) = `1`
/// - 4 بايت: طول نص الفهرس JSON بترميز UTF-8 (uint32 big-endian)
/// - N بايت: فهرس JSON (`{ version, categories, stamps }`)
/// - لكل ختم بالترتيب الموجود في `stamps`:
///   - 4 بايت: طول بايتات الـ PNG (uint32 big-endian)
///   - M بايت: بايتات PNG الخام
class StampStorageService {
  static const String _dirName = 'stamps';
  static const String _indexFileName = 'stamps_index.json';
  static const String _packMagic = 'CSTAMP01';
  static const int _packVersion = 1;
  static const int maxImportDimension = 1024;

  static Future<Directory> getStampsDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, _dirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<File> getStampFile(String fileName) async {
    final dir = await getStampsDirectory();
    return File(p.join(dir.path, fileName));
  }

  /// قراءة الفهرس المحلي مع ضمان وجود التصنيف الافتراضي دائماً
  static Future<StampLibraryData> loadLibrary() async {
    try {
      final dir = await getStampsDirectory();
      final indexFile = File(p.join(dir.path, _indexFileName));
      if (!await indexFile.exists()) {
        return StampLibraryData.empty();
      }
      final raw = await indexFile.readAsString();
      final decoded = json.decode(raw);
      if (decoded is! Map<String, dynamic>) {
        return StampLibraryData.empty();
      }

      final categories = <StampCategory>[];
      final rawCats = decoded['categories'];
      if (rawCats is List) {
        for (final item in rawCats) {
          if (item is Map<String, dynamic>) {
            final parsed = StampCategory.fromJson(item);
            if (parsed != null) categories.add(parsed);
          }
        }
      }
      if (!categories.any((c) => c.id == StampCategory.defaultId)) {
        categories.insert(
          0,
          const StampCategory(
            id: StampCategory.defaultId,
            name: StampCategory.defaultName,
            sortOrder: 0,
          ),
        );
      }
      categories.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

      final validCatIds = categories.map((c) => c.id).toSet();
      final stamps = <CustomStamp>[];
      final rawStamps = decoded['stamps'];
      if (rawStamps is List) {
        for (final item in rawStamps) {
          if (item is Map<String, dynamic>) {
            final parsed = CustomStamp.fromJson(item);
            if (parsed == null) continue;
            final f = File(p.join(dir.path, parsed.fileName));
            if (!await f.exists()) continue;
            stamps.add(
              validCatIds.contains(parsed.categoryId)
                  ? parsed
                  : parsed.copyWith(categoryId: StampCategory.defaultId),
            );
          }
        }
      }
      stamps.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

      return StampLibraryData(categories: categories, stamps: stamps);
    } catch (_) {
      return StampLibraryData.empty();
    }
  }

  /// حفظ الفهرس المحلي فقط (بدون تعديل صور الـ PNG)
  static Future<void> saveLibraryIndex(StampLibraryData data) async {
    final dir = await getStampsDirectory();
    final indexFile = File(p.join(dir.path, _indexFileName));
    final payload = {
      'version': _packVersion,
      'categories': data.categories.map((c) => c.toJson()).toList(),
      'stamps': data.stamps.map((s) => s.toJson()).toList(),
    };
    await indexFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
      flush: true,
    );
  }

  /// فك الصورة وتحجيمها تلقائياً إذا تجاوز أطول ضلع [maxImportDimension] ثم ترميزها كـ PNG
  static Future<({Uint8List pngBytes, int width, int height})?>
      normalizeImageToPng(Uint8List rawBytes) async {
    try {
      final probeCodec = await ui.instantiateImageCodec(rawBytes);
      final probeFrame = await probeCodec.getNextFrame();
      final origW = probeFrame.image.width;
      final origH = probeFrame.image.height;
      probeFrame.image.dispose();
      probeCodec.dispose();

      if (origW <= 0 || origH <= 0) return null;

      final longest = math.max(origW, origH);
      int? targetW;
      int? targetH;
      if (longest > maxImportDimension) {
        final scale = maxImportDimension / longest;
        targetW = math.max(1, (origW * scale).round());
        targetH = math.max(1, (origH * scale).round());
      }

      final codec = await ui.instantiateImageCodec(
        rawBytes,
        targetWidth: targetW,
        targetHeight: targetH,
      );
      final frame = await codec.getNextFrame();
      final img = frame.image;
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      final outW = img.width;
      final outH = img.height;
      img.dispose();
      codec.dispose();

      if (byteData == null) return null;
      return (
        pngBytes: byteData.buffer.asUint8List(),
        width: outW,
        height: outH,
      );
    } catch (_) {
      return null;
    }
  }

  /// حفظ بايتات PNG في مجلد الأختام وإرجاع اسم الملف
  static Future<String> writeStampPng({
    required String stampId,
    required Uint8List pngBytes,
  }) async {
    final dir = await getStampsDirectory();
    final fileName = 'stamp_$stampId.png';
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(pngBytes, flush: true);
    return fileName;
  }

  static Future<void> deleteStampFile(String fileName) async {
    try {
      final file = await getStampFile(fileName);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  static Future<Uint8List?> readStampBytes(String fileName) async {
    try {
      final file = await getStampFile(fileName);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// بناء حزمة `.cstamps` الثنائية الكاملة في الذاكرة
  static Future<Uint8List> buildPackBytes(StampLibraryData data) async {
    final exportStamps = <CustomStamp>[];
    final imageBlobs = <Uint8List>[];

    for (final s in data.stamps) {
      final bytes = await readStampBytes(s.fileName);
      if (bytes == null || bytes.isEmpty) continue;
      exportStamps.add(s);
      imageBlobs.add(bytes);
    }

    final indexJson = json.encode({
      'version': _packVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'categories': data.categories.map((c) => c.toJson()).toList(),
      'stamps': exportStamps.map((s) => s.toJson()).toList(),
    });
    final indexBytes = utf8.encode(indexJson);

    final builder = BytesBuilder(copy: false);
    builder.add(ascii.encode(_packMagic));

    final header = ByteData(6);
    header.setUint16(0, _packVersion, Endian.big);
    header.setUint32(2, indexBytes.length, Endian.big);
    builder.add(header.buffer.asUint8List());
    builder.add(indexBytes);

    for (final blob in imageBlobs) {
      final lenBuf = ByteData(4);
      lenBuf.setUint32(0, blob.length, Endian.big);
      builder.add(lenBuf.buffer.asUint8List());
      builder.add(blob);
    }

    return builder.takeBytes();
  }

  /// تصدير حزمة الأختام إلى ملف `.cstamps` يختار المستخدم مكانه
  static Future<({bool success, bool cancelled, String? path, int count, String? error})>
      exportPackToFile(StampLibraryData data) async {
    try {
      if (data.stamps.isEmpty) {
        return (
          success: false,
          cancelled: false,
          path: null,
          count: 0,
          error: 'لا توجد أختام لتصديرها.',
        );
      }

      final bytes = await buildPackBytes(data);
      final timestamp = DateFormat('yyyy-MM-dd_HH-mm').format(DateTime.now());
      final fileName = 'caesium_stamps_$timestamp.cstamps';

      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'تصدير حزمة الأختام (.cstamps)',
        fileName: fileName,
        type: FileType.any,
        bytes: bytes,
      );

      if (savedPath == null || savedPath.isEmpty) {
        return (success: false, cancelled: true, path: null, count: 0, error: null);
      }

      if (!Platform.isAndroid && !Platform.isIOS) {
        final finalPath = savedPath.toLowerCase().endsWith('.cstamps')
            ? savedPath
            : '$savedPath.cstamps';
        await File(finalPath).writeAsBytes(bytes, flush: true);
        return (
          success: true,
          cancelled: false,
          path: finalPath,
          count: data.stamps.length,
          error: null,
        );
      }

      return (
        success: true,
        cancelled: false,
        path: savedPath,
        count: data.stamps.length,
        error: null,
      );
    } catch (e) {
      return (
        success: false,
        cancelled: false,
        path: null,
        count: 0,
        error: e.toString(),
      );
    }
  }

  /// قراءة حزمة `.cstamps` من بايتات خام مع التحقق من السلامة
  static ({
    bool success,
    List<StampCategory> categories,
    List<({CustomStamp stamp, Uint8List pngBytes})> entries,
    String? error,
  }) parsePackBytes(Uint8List bytes) {
    try {
      if (bytes.length < 14) {
        return (
          success: false,
          categories: const [],
          entries: const [],
          error: 'ملف الحزمة تالف أو غير مكتمل.',
        );
      }

      final magic = ascii.decode(bytes.sublist(0, 8), allowInvalid: true);
      if (magic != _packMagic) {
        return (
          success: false,
          categories: const [],
          entries: const [],
          error: 'صيغة الملف غير مدعومة (المتوقع ملف .cstamps).',
        );
      }

      final bd = ByteData.sublistView(bytes);
      final version = bd.getUint16(8, Endian.big);
      if (version > _packVersion) {
        return (
          success: false,
          categories: const [],
          entries: const [],
          error: 'إصدار ملف الحزمة أحدث من إصدار التطبيق الحالي.',
        );
      }

      final indexLen = bd.getUint32(10, Endian.big);
      int offset = 14;
      if (offset + indexLen > bytes.length) {
        return (
          success: false,
          categories: const [],
          entries: const [],
          error: 'فهرس الحزمة غير مكتمل.',
        );
      }

      final indexJson = utf8.decode(bytes.sublist(offset, offset + indexLen));
      offset += indexLen;

      final decoded = json.decode(indexJson);
      if (decoded is! Map<String, dynamic>) {
        return (
          success: false,
          categories: const [],
          entries: const [],
          error: 'فهرس الحزمة غير صالح.',
        );
      }

      final categories = <StampCategory>[];
      final rawCats = decoded['categories'];
      if (rawCats is List) {
        for (final item in rawCats) {
          if (item is Map<String, dynamic>) {
            final parsed = StampCategory.fromJson(item);
            if (parsed != null) categories.add(parsed);
          }
        }
      }

      final entries = <({CustomStamp stamp, Uint8List pngBytes})>[];
      final rawStamps = decoded['stamps'];
      if (rawStamps is List) {
        final payloadStart = offset;
        final validStamps = <CustomStamp>[];
        bool normalReadValid = true;

        for (final item in rawStamps) {
          final parsed = item is Map<String, dynamic>
              ? CustomStamp.fromJson(item)
              : null;
          if (parsed != null) validStamps.add(parsed);

          if (!normalReadValid) continue;
          if (offset + 4 > bytes.length) {
            normalReadValid = false;
            continue;
          }
          final blobLen = bd.getUint32(offset, Endian.big);
          offset += 4;
          if (blobLen == 0 || offset + blobLen > bytes.length) {
            normalReadValid = false;
            continue;
          }
          final blob = Uint8List.sublistView(bytes, offset, offset + blobLen);
          offset += blobLen;

          if (!_isValidPngSlice(blob)) {
            normalReadValid = false;
            continue;
          }
          if (parsed != null) {
            entries.add((stamp: parsed, pngBytes: Uint8List.fromList(blob)));
          }
        }

        // Fallback لاستعادة ملفات .cstamps القديمة المصدّرة قبل إصلاح lenBuf
        if (!normalReadValid || entries.length != validStamps.length) {
          final recoveredBlobs = _extractEmbeddedPngBlobs(bytes, payloadStart);
          if (recoveredBlobs.isNotEmpty) {
            entries.clear();
            final count = math.min(validStamps.length, recoveredBlobs.length);
            for (int i = 0; i < count; i++) {
              entries.add((
                stamp: validStamps[i],
                pngBytes: recoveredBlobs[i],
              ));
            }
          }
        }
      }

      return (
        success: true,
        categories: categories,
        entries: entries,
        error: null,
      );
    } catch (e) {
      return (
        success: false,
        categories: const [],
        entries: const [],
        error: e.toString(),
      );
    }
  }

  static const List<int> _pngHeader = [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  ];
  static const List<int> _pngIend = [
    0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ];

  static bool _matchesBytesAt(Uint8List data, int offset, List<int> pattern) {
    if (offset < 0 || offset + pattern.length > data.length) return false;
    for (int i = 0; i < pattern.length; i++) {
      if (data[offset + i] != pattern[i]) return false;
    }
    return true;
  }

  static bool _isValidPngSlice(Uint8List blob) {
    return blob.length >= _pngHeader.length + _pngIend.length &&
        _matchesBytesAt(blob, 0, _pngHeader) &&
        _matchesBytesAt(blob, blob.length - _pngIend.length, _pngIend);
  }

  static int _indexOfBytes(Uint8List data, List<int> pattern, int start) {
    final limit = data.length - pattern.length;
    for (int i = start; i <= limit; i++) {
      if (_matchesBytesAt(data, i, pattern)) return i;
    }
    return -1;
  }

  static List<Uint8List> _extractEmbeddedPngBlobs(Uint8List bytes, int start) {
    final blobs = <Uint8List>[];
    int pos = start;
    while (pos < bytes.length) {
      final pngStart = _indexOfBytes(bytes, _pngHeader, pos);
      if (pngStart == -1) break;
      final iendPos =
          _indexOfBytes(bytes, _pngIend, pngStart + _pngHeader.length);
      if (iendPos == -1) break;
      final pngEnd = iendPos + _pngIend.length;
      blobs.add(Uint8List.fromList(Uint8List.sublistView(bytes, pngStart, pngEnd)));
      pos = pngEnd;
    }
    return blobs;
  }
}
