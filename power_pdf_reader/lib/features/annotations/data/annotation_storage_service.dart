import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../domain/models/pdf_annotation.dart';
import '../../drawing_engine/domain/models/brush_type.dart';
import '../../drawing_engine/domain/models/ink_point.dart';

/// خدمة الحفظ والتحميل الفوري للتعليقات والرسومات لكل ملف PDF على حدة
/// تضمن بقاء جميع التعديلات (بما فيها BlendMode و Pressure و BrushType) واسترجاعها فوراً عند إعادة فتح الملف.
class AnnotationStorageService {
  static Future<File> _getStorageFile(String pdfPath, {String? sourceUri}) async {
    final supportDir = await getApplicationSupportDirectory();
    final annotsDir = Directory(p.join(supportDir.path, 'pdf_annotations'));
    if (!annotsDir.existsSync()) {
      annotsDir.createSync(recursive: true);
    }

    // استخدام المعرف الثابت: الـ sourceUri (إن وجد) أو المسار الحقيقي للملف (بدون حجم الملف المتغير)
    final String rawKey = (sourceUri != null && sourceUri.isNotEmpty)
        ? sourceUri
        : (pdfPath.contains('/cache/') ? p.basename(pdfPath) : pdfPath);

    // تحويل المفتاح إلى اسم ملف آمن (FNV-1a 64-bit hex + basename)
    int hash = 0xcbf29ce484222325;
    for (final unit in utf8.encode(rawKey)) {
      hash ^= unit;
      hash = (hash * 0x100000001b3) & 0x7FFFFFFFFFFFFFFF;
    }
    final safeName = '${hash.toRadixString(16)}.json';
    return File(p.join(annotsDir.path, safeName));
  }

  /// حفظ كافة الإضافات وضربات القلم للملف المحدد
  static Future<bool> saveForFile({
    required String pdfPath,
    String? sourceUri,
    required List<PdfAnnotation> annotations,
    required List<InkStroke> inkStrokes,
  }) async {
    try {
      final storageFile = await _getStorageFile(pdfPath, sourceUri: sourceUri);
      final targetPath = storageFile.path;
      final payload = {
        'version': 1,
        'pdfPath': pdfPath,
        'updatedAt': DateTime.now().toIso8601String(),
        'annotations': annotations.map(_annotationToJson).toList(),
        'inkStrokes': inkStrokes.map(_inkStrokeToJson).toList(),
      };
      // كتابة ذرية في Isolate خلفي لمنع أي تقطيع أو لاج في الواجهة أثناء الرسم والتظليل
      await Isolate.run(() {
        final encoded = json.encode(payload);
        final tempFile = File('$targetPath.tmp');
        tempFile.writeAsStringSync(encoded, flush: true);
        final destFile = File(targetPath);
        if (destFile.existsSync()) {
          destFile.deleteSync();
        }
        tempFile.renameSync(targetPath);
      });
      return true;
    } catch (e) {
      debugPrint('AnnotationStorageService.saveForFile error: $e');
      return false;
    }
  }

  /// استرجاع الإضافات وضربات القلم المحفوظة للملف عند فتحه
  static Future<({List<PdfAnnotation> annotations, List<InkStroke> inkStrokes})> loadForFile(
    String pdfPath, {
    String? sourceUri,
  }) async {
    try {
      final storageFile = await _getStorageFile(pdfPath, sourceUri: sourceUri);
      if (!storageFile.existsSync()) {
        return (annotations: <PdfAnnotation>[], inkStrokes: <InkStroke>[]);
      }

      final raw = await storageFile.readAsString();
      final Map<String, dynamic> data = json.decode(raw);

      final annotations = (data['annotations'] as List<dynamic>? ?? [])
          .map((e) => _annotationFromJson(e as Map<String, dynamic>))
          .whereType<PdfAnnotation>()
          .toList();

      final inkStrokes = (data['inkStrokes'] as List<dynamic>? ?? [])
          .map((e) => _inkStrokeFromJson(e as Map<String, dynamic>))
          .whereType<InkStroke>()
          .toList();

      return (annotations: annotations, inkStrokes: inkStrokes);
    } catch (e) {
      debugPrint('AnnotationStorageService.loadForFile error: $e');
      return (annotations: <PdfAnnotation>[], inkStrokes: <InkStroke>[]);
    }
  }

  static Map<String, dynamic> _annotationToJson(PdfAnnotation a) {
    return {
      'id': a.id,
      'pageNumber': a.pageNumber,
      'type': a.type.name,
      'left': a.pdfRect.left,
      'top': a.pdfRect.top,
      'right': a.pdfRect.right,
      'bottom': a.pdfRect.bottom,
      'color': a.color.value,
      'opacity': a.opacity,
      'blendMode': a.blendMode.name,
      'isFilled': a.isFilled,
      'strokeWidth': a.strokeWidth,
      'createdAt': a.createdAt.millisecondsSinceEpoch,
    };
  }

  static PdfAnnotation? _annotationFromJson(Map<String, dynamic> m) {
    try {
      final type = AnnotationType.values.firstWhere(
        (e) => e.name == m['type'],
        orElse: () => AnnotationType.highlightRect,
      );
      final blendMode = AnnotationBlendMode.values.firstWhere(
        (e) => e.name == m['blendMode'],
        orElse: () => AnnotationBlendMode.multiply,
      );
      return PdfAnnotation(
        id: m['id'] as String,
        pageNumber: m['pageNumber'] as int,
        type: type,
        pdfRect: Rect.fromLTRB(
          (m['left'] as num).toDouble(),
          (m['top'] as num).toDouble(),
          (m['right'] as num).toDouble(),
          (m['bottom'] as num).toDouble(),
        ),
        color: Color(m['color'] as int),
        opacity: (m['opacity'] as num?)?.toDouble() ?? 0.5,
        blendMode: blendMode,
        isFilled: m['isFilled'] as bool? ?? true,
        strokeWidth: (m['strokeWidth'] as num?)?.toDouble() ?? 2.0,
        createdAt: DateTime.fromMillisecondsSinceEpoch(m['createdAt'] as int? ?? 0),
      );
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _inkStrokeToJson(InkStroke s) {
    return {
      'id': s.id,
      'pageNumber': s.pageNumber,
      'brushType': s.brushType.name,
      'color': s.color.value,
      'strokeWidth': s.strokeWidth,
      'opacity': s.opacity,
      'blendMode': s.blendMode.index,
      'bbox': [
        s.boundingBox.left,
        s.boundingBox.top,
        s.boundingBox.right,
        s.boundingBox.bottom,
      ],
      'points': s.points
          .map((pt) => [pt.x, pt.y, pt.pressure, pt.tilt, pt.timestamp])
          .toList(),
    };
  }

  static InkStroke? _inkStrokeFromJson(Map<String, dynamic> m) {
    try {
      final brush = BrushType.values.firstWhere(
        (e) => e.name == m['brushType'],
        orElse: () => BrushType.fountainPen,
      );
      final bboxList = (m['bbox'] as List<dynamic>).map((n) => (n as num).toDouble()).toList();
      final points = (m['points'] as List<dynamic>).map((raw) {
        final arr = raw as List<dynamic>;
        return InkPoint(
          x: (arr[0] as num).toDouble(),
          y: (arr[1] as num).toDouble(),
          pressure: (arr[2] as num).toDouble(),
          tilt: (arr[3] as num).toDouble(),
          timestamp: (arr[4] as num).toInt(),
        );
      }).toList();

      final blendIdx = m['blendMode'] as int?;
      final blendMode = (blendIdx != null && blendIdx >= 0 && blendIdx < BlendMode.values.length)
          ? BlendMode.values[blendIdx]
          : brush.blendMode;

      return InkStroke(
        id: m['id'] as String,
        pageNumber: m['pageNumber'] as int,
        brushType: brush,
        points: points,
        color: Color(m['color'] as int),
        strokeWidth: (m['strokeWidth'] as num).toDouble(),
        opacity: (m['opacity'] as num).toDouble(),
        blendMode: blendMode,
        boundingBox: Rect.fromLTRB(bboxList[0], bboxList[1], bboxList[2], bboxList[3]),
      );
    } catch (_) {
      return null;
    }
  }
}
