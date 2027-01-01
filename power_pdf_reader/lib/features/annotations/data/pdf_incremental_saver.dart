import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../domain/models/pdf_annotation.dart';
import '../../drawing_engine/domain/models/brush_type.dart';
import '../../drawing_engine/domain/models/ink_point.dart';
import '../../drawing_engine/domain/stroke_generator.dart';

/// بيانات صورة ختم PNG جاهزة للتضمين داخل الـ PDF (قابلة للتمرير إلى Isolate خلفي)
class PdfStampImageData {
  final int width;
  final int height;
  final Uint8List rgbCompressed;
  final Uint8List? alphaCompressed;

  const PdfStampImageData({
    required this.width,
    required this.height,
    required this.rgbCompressed,
    this.alphaCompressed,
  });
}

enum PdfSaveErrorCode {
  none,
  fileNotFound,
  encrypted,
  unsupportedStructure,
  readOnlyOrPermissionDenied,
  writeFailed,
}

class PdfSaveResult {
  final bool success;
  final bool modifiedFile;
  final PdfSaveErrorCode errorCode;
  final String? errorMessage;

  const PdfSaveResult({
    required this.success,
    this.modifiedFile = false,
    this.errorCode = PdfSaveErrorCode.none,
    this.errorMessage,
  });

  factory PdfSaveResult.ok({bool modifiedFile = true}) => PdfSaveResult(
        success: true,
        modifiedFile: modifiedFile,
      );

  factory PdfSaveResult.failure(PdfSaveErrorCode code, String message) => PdfSaveResult(
        success: false,
        modifiedFile: false,
        errorCode: code,
        errorMessage: message,
      );
}

class _XRefEntry {
  /// 0 = free, 1 = uncompressed at [value1] (gen [value2]), 2 = compressed in ObjStm [value1] at index [value2]
  final int type;
  final int value1;
  final int value2;

  const _XRefEntry(this.type, this.value1, this.value2);
}

class _PdfPageGeometry {
  final double llx;
  final double lly;
  final double urx;
  final double ury;
  final int rotate; // 0, 90, 180, or 270 clockwise degrees

  const _PdfPageGeometry({
    required this.llx,
    required this.lly,
    required this.urx,
    required this.ury,
    required this.rotate,
  });

  const _PdfPageGeometry.identity()
      : llx = 0.0,
        lly = 0.0,
        urx = 0.0,
        ury = 0.0,
        rotate = 0;

  double get width => urx - llx;
  double get height => ury - lly;
  bool get isIdentity => llx == 0.0 && lly == 0.0 && rotate == 0;

  /// تحويل نقطة من فضاء التطبيق (0,0 أسفل يسار الصفحة المعروضة) إلى فضاء الـ PDF الحقيقي
  Offset appToPdf(Offset p) {
    if (isIdentity) return p;
    final ax = p.dx;
    final ay = p.dy;
    switch (rotate) {
      case 90:
        return Offset(llx + (width - ay), lly + ax);
      case 180:
        return Offset(llx + (width - ax), lly + (height - ay));
      case 270:
        return Offset(llx + ay, lly + (height - ax));
      default:
        return Offset(llx + ax, lly + ay);
    }
  }

  /// تحويل نقطة من فضاء الـ PDF الحقيقي إلى فضاء التطبيق (0,0 أسفل يسار الصفحة المعروضة)
  Offset pdfToApp(Offset p) {
    if (isIdentity) return p;
    final rx = p.dx - llx;
    final ry = p.dy - lly;
    switch (rotate) {
      case 90:
        return Offset(ry, width - rx);
      case 180:
        return Offset(width - rx, height - ry);
      case 270:
        return Offset(height - ry, rx);
      default:
        return Offset(rx, ry);
    }
  }

  Rect appRectToPdfRect(Rect r) {
    if (isIdentity) return r;
    final p1 = appToPdf(Offset(r.left, r.top));
    final p2 = appToPdf(Offset(r.right, r.bottom));
    return Rect.fromLTRB(
      math.min(p1.dx, p2.dx),
      math.min(p1.dy, p2.dy),
      math.max(p1.dx, p2.dx),
      math.max(p1.dy, p2.dy),
    );
  }

  Rect pdfRectToAppRect(Rect r) {
    if (isIdentity) return r;
    final p1 = pdfToApp(Offset(r.left, r.top));
    final p2 = pdfToApp(Offset(r.right, r.bottom));
    return Rect.fromLTRB(
      math.min(p1.dx, p2.dx),
      math.min(p1.dy, p2.dy),
      math.max(p1.dx, p2.dx),
      math.max(p1.dy, p2.dy),
    );
  }
}

class _ParsedPdfDocument {
  final Uint8List bytes;
  final String text;
  final int lastStartXref;
  final bool lastSectionIsXRefStream;
  final int size;
  final int rootObjNum;
  final int? infoObjNum;
  final String? idArrayRaw;
  final bool isEncrypted;
  final Map<int, _XRefEntry> xref;
  final Map<int, Map<int, String>> objStmCache = {};

  _ParsedPdfDocument({
    required this.bytes,
    required this.text,
    required this.lastStartXref,
    required this.lastSectionIsXRefStream,
    required this.size,
    required this.rootObjNum,
    this.infoObjNum,
    this.idArrayRaw,
    required this.isEncrypted,
    required this.xref,
  });
}

/// محرك الحفظ التراكمي المباشر في ملف الـ PDF الأصلي (ISO 32000 Incremental Updates)
/// يدعم كلاً من:
/// 1. ملفات PDF التقليدية (Classic xref + trailer)
/// 2. ملفات PDF الحديثة 1.5+ (Cross-Reference Streams `/Type /XRef` و Object Streams `/Type /ObjStm` مع PNG/TIFF Predictors)
/// 3. مصفوفات `/Annots` المباشرة وغير المباشرة (`/Annots 45 0 R`)
/// 4. إنشاء Appearance Streams (`/AP /N`) قياسية تدعم أوضاع المزج (`/BM /Multiply` وغيرها) لتظهر في كافة القارئات
/// 5. مزامنة الحذف والممحاة بإزالة المراجع المحذوفة من `/Annots`
class PdfIncrementalSaver {
  static final RegExp _cesiumNmRegex = RegExp(r'/NM\s*\(cesium_([^)]+)\)');
  static final RegExp _cesiumMetaRegex = RegExp(r'/CesiumMeta\s*\(([A-Za-z0-9_-]+)\)');
  static final RegExp _pdfNumRegex = RegExp(r'-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?');

  /// استخراج كافة تعليقات وضربات قلم CAESIUM المضمنة فعلياً داخل `/Annots` النشطة في ملف الـ PDF (في Isolate خلفي)
  static Future<({
    List<PdfAnnotation> annotations,
    List<InkStroke> inkStrokes,
    Set<String> allIds,
  })> readEmbeddedCesiumAnnotations(String filePath) {
    return Isolate.run(() => _readEmbeddedCesiumAnnotationsSync(filePath));
  }

  /// استخراج معرفات تعليقات CAESIUM المضمنة فعلياً داخل `/Annots` النشطة في ملف الـ PDF (في Isolate خلفي)
  static Future<Set<String>> findEmbeddedCesiumIds(String filePath) {
    return readEmbeddedCesiumAnnotations(filePath).then((r) => r.allIds);
  }

  static ({
    List<PdfAnnotation> annotations,
    List<InkStroke> inkStrokes,
    Set<String> allIds,
  }) _readEmbeddedCesiumAnnotationsSync(String filePath) {
    final annotations = <PdfAnnotation>[];
    final inkStrokes = <InkStroke>[];
    final allIds = <String>{};

    final file = File(filePath);
    if (!file.existsSync()) {
      return (annotations: annotations, inkStrokes: inkStrokes, allIds: allIds);
    }

    try {
      final bytes = file.readAsBytesSync();
      final doc = _parsePdf(bytes);
      if (doc == null || doc.isEncrypted) {
        return (annotations: annotations, inkStrokes: inkStrokes, allIds: allIds);
      }

      final pageObjNums = _resolvePageObjectNumbers(doc, doc.rootObjNum);
      for (int pageIndex = 0; pageIndex < pageObjNums.length; pageIndex++) {
        final pageNumber = pageIndex + 1;
        final pageObjNum = pageObjNums[pageIndex];
        final pageBody = _readObjectBody(doc, pageObjNum);
        if (pageBody == null) continue;
        final pageGeom = _readPageGeometry(doc, pageObjNum);

        final refs = _readPageAnnotRefs(doc, pageBody);
        for (final ref in refs) {
          final annotBody = _readObjectBody(doc, ref.objNum);
          if (annotBody == null) continue;

          final nmMatch = _cesiumNmRegex.firstMatch(annotBody);
          // وضع نظارة الشمس: تجاهل كامل لأي تعليقات أنشأتها برامج PDF أخرى عند فتح الملف
          if (nmMatch == null) continue;

          final id = nmMatch.group(1)!;

          try {
            bool parsedFromMeta = false;
            final metaMatch = _cesiumMetaRegex.firstMatch(annotBody);
            if (metaMatch != null) {
              var encoded = metaMatch.group(1)!;
              final padLen = (4 - (encoded.length % 4)) % 4;
              if (padLen > 0) {
                encoded = '$encoded${'=' * padLen}';
              }
              final decoded = jsonDecode(utf8.decode(base64Url.decode(encoded)));
              if (decoded is Map<String, dynamic>) {
                final kind = decoded['k'] as String?;
                final usesTruePdfCoords = decoded['cs'] == 1;
                if (kind == 'ink_grp') {
                  final rawGroups = _readInkListGroups(doc, annotBody);
                  final items = decoded['items'];
                  final gid = decoded['gid'] as String?;
                  if (items is List && items.isNotEmpty) {
                    int parsedCount = 0;
                    for (int idx = 0; idx < items.length; idx++) {
                      final item = items[idx];
                      if (item is! Map<String, dynamic>) continue;
                      final itemId = item['id'] as String?;
                      if (itemId == null || itemId.isEmpty) continue;
                      allIds.add(itemId);
                      if (idx >= rawGroups.length || rawGroups[idx].isEmpty) continue;

                      final rawPoints = rawGroups[idx];
                      final brName = item['br'] as String?;
                      final brushType = BrushType.values.firstWhere(
                        (e) => e.name == brName,
                        orElse: () => BrushType.fountainPen,
                      );
                      final colorVal = (item['c'] as num?)?.toInt() ?? 0xFF000000;
                      final opacity = ((item['o'] as num?)?.toDouble() ??
                              brushType.defaultOpacity)
                          .clamp(0.0, 1.0)
                          .toDouble();
                      final strokeWidth =
                          (item['sw'] as num?)?.toDouble() ?? brushType.baseSize;
                      final bmIdx = (item['bm'] as num?)?.toInt();
                      final blendMode = (bmIdx != null &&
                              bmIdx >= 0 &&
                              bmIdx < BlendMode.values.length)
                          ? BlendMode.values[bmIdx]
                          : brushType.blendMode;
                      final prRaw = item['pr'];
                      final List<dynamic>? prList =
                          (prRaw is List && prRaw.length == rawPoints.length)
                              ? prRaw
                              : null;

                      final points = <InkPoint>[];
                      for (int pIdx = 0; pIdx < rawPoints.length; pIdx++) {
                        final pVal = prList != null
                            ? ((prList[pIdx] as num).toDouble() / 100.0)
                                .clamp(0.0, 1.0)
                                .toDouble()
                            : 0.5;
                        final appPt = usesTruePdfCoords
                            ? pageGeom.pdfToApp(Offset(rawPoints[pIdx].x, rawPoints[pIdx].y))
                            : Offset(rawPoints[pIdx].x, rawPoints[pIdx].y);
                        points.add(
                          InkPoint(
                            x: appPt.dx,
                            y: appPt.dy,
                            pressure: pVal,
                            tilt: 0.0,
                            timestamp: 0,
                          ),
                        );
                      }

                      inkStrokes.add(
                        InkStroke(
                          id: itemId,
                          pageNumber: pageNumber,
                          brushType: brushType,
                          points: points,
                          color: Color(colorVal),
                          strokeWidth: strokeWidth,
                          opacity: opacity,
                          blendMode: blendMode,
                          boundingBox: _computeInkBoundingBox(points, strokeWidth),
                          groupId: gid,
                          lineStyle: StrokeLineStyle.values.firstWhere(
                            (e) => e.name == item['ls'],
                            orElse: () => StrokeLineStyle.solid,
                          ),
                          dashLength: (item['dl'] as num?)?.toDouble() ?? 8.0,
                          dashGap: (item['dg'] as num?)?.toDouble() ?? 6.0,
                          arrowStart: item['as'] == true,
                          arrowEnd: item['ae'] == true,
                        ),
                      );
                      parsedCount++;
                    }
                    if (parsedCount == 0) {
                      allIds.add(id);
                    }
                    parsedFromMeta = true;
                  }
                } else if (kind == 'st') {
                  allIds.add(id);
                  final rawRect = _readPdfRect(doc, annotBody);
                  Rect? rect;
                  if (decoded['rl'] is num &&
                      decoded['rb'] is num &&
                      decoded['rr'] is num &&
                      decoded['rt'] is num) {
                    rect = Rect.fromLTRB(
                      (decoded['rl'] as num).toDouble(),
                      (decoded['rb'] as num).toDouble(),
                      (decoded['rr'] as num).toDouble(),
                      (decoded['rt'] as num).toDouble(),
                    );
                  } else if (rawRect != null) {
                    rect = usesTruePdfCoords ? pageGeom.pdfRectToAppRect(rawRect) : rawRect;
                  }
                  if (rect != null) {
                    final bmName = decoded['bm'] as String?;
                    final blendMode = AnnotationBlendMode.values.firstWhere(
                      (e) => e.name == bmName,
                      orElse: () => AnnotationBlendMode.normal,
                    );
                    final opacity =
                        ((decoded['o'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0).toDouble();
                    final rotation = (decoded['rot'] as num?)?.toDouble() ?? 0.0;
                    final stampId = decoded['sid'] as String?;
                    final createdAtMs = (decoded['t'] as num?)?.toInt() ?? 0;
                    annotations.add(
                      PdfAnnotation(
                        id: id,
                        pageNumber: pageNumber,
                        type: AnnotationType.stamp,
                        pdfRect: rect,
                        color: Colors.white,
                        opacity: opacity,
                        blendMode: blendMode,
                        isFilled: true,
                        stampId: stampId,
                        rotation: rotation,
                        createdAt: DateTime.fromMillisecondsSinceEpoch(createdAtMs),
                      ),
                    );
                  }
                  parsedFromMeta = true;
                } else if (kind == 'sq') {
                  allIds.add(id);
                  final rawRect = _readPdfRect(doc, annotBody);
                  final rect = rawRect != null
                      ? (usesTruePdfCoords ? pageGeom.pdfRectToAppRect(rawRect) : rawRect)
                      : null;
                  if (rect != null) {
                    final typeName = decoded['type'] as String?;
                    final type = AnnotationType.values.firstWhere(
                      (e) => e.name == typeName,
                      orElse: () => AnnotationType.highlightRect,
                    );
                    final bmName = decoded['bm'] as String?;
                    final blendMode = AnnotationBlendMode.values.firstWhere(
                      (e) => e.name == bmName,
                      orElse: () => AnnotationBlendMode.multiply,
                    );
                    final isFilled = decoded['f'] is bool ? decoded['f'] as bool : true;
                    final strokeWidth = (decoded['sw'] as num?)?.toDouble() ?? 2.0;
                    final colorVal = (decoded['c'] as num?)?.toInt() ?? 0xFFFFFF00;
                    final opacity =
                        ((decoded['o'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0).toDouble();
                    final overlayBoost = decoded['ob'] == true;
                    final createdAtMs = (decoded['t'] as num?)?.toInt() ?? 0;

                    annotations.add(
                      PdfAnnotation(
                        id: id,
                        pageNumber: pageNumber,
                        type: type,
                        pdfRect: rect,
                        color: Color(colorVal),
                        opacity: opacity,
                        blendMode: blendMode,
                        isFilled: isFilled,
                        strokeWidth: strokeWidth,
                        overlayBoost: overlayBoost,
                        createdAt: DateTime.fromMillisecondsSinceEpoch(createdAtMs),
                      ),
                    );
                  }
                  parsedFromMeta = true;
                } else if (kind == 'ink') {
                  allIds.add(id);
                  final rawPoints = _readInkListPoints(doc, annotBody);
                  if (rawPoints.isNotEmpty) {
                    final brName = decoded['br'] as String?;
                    final brushType = BrushType.values.firstWhere(
                      (e) => e.name == brName,
                      orElse: () => BrushType.fountainPen,
                    );
                    final colorVal = (decoded['c'] as num?)?.toInt() ?? 0xFF000000;
                    final opacity = ((decoded['o'] as num?)?.toDouble() ?? brushType.defaultOpacity)
                        .clamp(0.0, 1.0)
                        .toDouble();
                    final strokeWidth = (decoded['sw'] as num?)?.toDouble() ?? brushType.baseSize;
                    final bmIdx = (decoded['bm'] as num?)?.toInt();
                    final blendMode = (bmIdx != null && bmIdx >= 0 && bmIdx < BlendMode.values.length)
                        ? BlendMode.values[bmIdx]
                        : brushType.blendMode;

                    final prRaw = decoded['pr'];
                    final List<dynamic>? prList =
                        (prRaw is List && prRaw.length == rawPoints.length) ? prRaw : null;
                    final points = <InkPoint>[];
                    for (int i = 0; i < rawPoints.length; i++) {
                      final pVal = prList != null
                          ? ((prList[i] as num).toDouble() / 100.0).clamp(0.0, 1.0).toDouble()
                          : 0.5;
                      final appPt = usesTruePdfCoords
                          ? pageGeom.pdfToApp(Offset(rawPoints[i].x, rawPoints[i].y))
                          : Offset(rawPoints[i].x, rawPoints[i].y);
                      points.add(
                        InkPoint(
                          x: appPt.dx,
                          y: appPt.dy,
                          pressure: pVal,
                          tilt: 0.0,
                          timestamp: 0,
                        ),
                      );
                    }

                    inkStrokes.add(
                      InkStroke(
                        id: id,
                        pageNumber: pageNumber,
                        brushType: brushType,
                        points: points,
                        color: Color(colorVal),
                        strokeWidth: strokeWidth,
                        opacity: opacity,
                        blendMode: blendMode,
                        boundingBox: _computeInkBoundingBox(points, strokeWidth),
                        lineStyle: StrokeLineStyle.values.firstWhere(
                          (e) => e.name == decoded['ls'],
                          orElse: () => StrokeLineStyle.solid,
                        ),
                        dashLength: (decoded['dl'] as num?)?.toDouble() ?? 8.0,
                        dashGap: (decoded['dg'] as num?)?.toDouble() ?? 6.0,
                        arrowStart: decoded['as'] == true,
                        arrowEnd: decoded['ae'] == true,
                      ),
                    );
                  }
                  parsedFromMeta = true;
                }
              }
            }

            if (parsedFromMeta) continue;
            allIds.add(id);

            // قراءة احتياطية للملفات المحفوظة بإصدارات قديمة بدون /CesiumMeta
            if (RegExp(r'/Subtype\s*/Square\b').hasMatch(annotBody)) {
              final rect = _readPdfRect(doc, annotBody);
              if (rect == null) continue;
              final isFilled = _extractTopLevelKeySpan(annotBody, 'IC') != null;
              final color =
                  _readPdfColor(annotBody, 'C') ?? const Color(0xFFFFFF00);
              final apExtGState = _readAppearanceExtGState(doc, annotBody);
              final bmName = apExtGState.blendMode;
              final rawCa = _readPdfDouble(annotBody, 'CA') ??
                  (isFilled ? apExtGState.fillOpacity : apExtGState.strokeOpacity) ??
                  0.5;
              final opacity = rawCa.clamp(0.0, 1.0).toDouble();
              final strokeWidth = _readBorderWidth(annotBody) ?? 2.0;
              final blendMode = _annotationBlendModeFromPdfName(bmName);

              annotations.add(
                PdfAnnotation(
                  id: id,
                  pageNumber: pageNumber,
                  type: isFilled ? AnnotationType.highlightRect : AnnotationType.boxShape,
                  pdfRect: rect,
                  color: color,
                  opacity: opacity,
                  blendMode: blendMode,
                  isFilled: isFilled,
                  strokeWidth: strokeWidth,
                  createdAt: DateTime.fromMillisecondsSinceEpoch(0),
                ),
              );
            } else if (RegExp(r'/Subtype\s*/Ink\b').hasMatch(annotBody)) {
              final rawGroups = _readInkListGroups(doc, annotBody);
              final nonEmptyGroups = rawGroups.where((g) => g.isNotEmpty).toList();
              if (nonEmptyGroups.isEmpty) continue;
              final color = _readPdfColor(annotBody, 'C') ?? const Color(0xFF000000);
              final apExtGState = _readAppearanceExtGState(doc, annotBody);
              final bmName = apExtGState.blendMode;
              final opacity = (_readPdfDouble(annotBody, 'CA') ??
                      apExtGState.strokeOpacity ??
                      1.0)
                  .clamp(0.0, 1.0)
                  .toDouble();
              final strokeWidth = _readBorderWidth(annotBody) ?? 2.0;
              final isMultiply = bmName == 'Multiply';
              final brushType = isMultiply ? BrushType.chiselHighlighter : BrushType.ballpoint;
              final blendMode = isMultiply ? BlendMode.multiply : BlendMode.srcOver;

              for (final rawPoints in nonEmptyGroups) {
                final points = rawPoints
                    .map(
                      (pt) => InkPoint(
                        x: pt.x,
                        y: pt.y,
                        pressure: 0.5,
                        tilt: 0.0,
                        timestamp: 0,
                      ),
                    )
                    .toList();

                inkStrokes.add(
                  InkStroke(
                    id: id,
                    pageNumber: pageNumber,
                    brushType: brushType,
                    points: points,
                    color: color,
                    strokeWidth: strokeWidth,
                    opacity: opacity,
                    blendMode: blendMode,
                    boundingBox: _computeInkBoundingBox(points, strokeWidth),
                  ),
                );
              }
            }
          } catch (e) {
            allIds.add(id);
            debugPrint('PdfIncrementalSaver parse annot ($id) error: $e');
          }
        }
      }
      return (annotations: annotations, inkStrokes: inkStrokes, allIds: allIds);
    } catch (e) {
      debugPrint('PdfIncrementalSaver.readEmbeddedCesiumAnnotations error: $e');
      return (annotations: annotations, inkStrokes: inkStrokes, allIds: allIds);
    }
  }

  /// قراءة عند الطلب (On-Demand) لتعليقات البرامج الأخرى داخل نطاق حلقة الـ Lasso في صفحة واحدة فقط
  static Future<({
    List<PdfAnnotation> annotations,
    List<InkStroke> inkStrokes,
  })> readForeignAnnotationsInBounds({
    required String filePath,
    required int pageNumber,
    required Rect polyAppBounds,
    Set<String> skipIds = const {},
  }) {
    final skipCopy = Set<String>.from(skipIds);
    return Isolate.run(
      () => _readForeignAnnotationsInBoundsSync(
        filePath: filePath,
        pageNumber: pageNumber,
        polyAppBounds: polyAppBounds,
        skipIds: skipCopy,
      ),
    );
  }

  static ({
    List<PdfAnnotation> annotations,
    List<InkStroke> inkStrokes,
  }) _readForeignAnnotationsInBoundsSync({
    required String filePath,
    required int pageNumber,
    required Rect polyAppBounds,
    required Set<String> skipIds,
  }) {
    final annotations = <PdfAnnotation>[];
    final inkStrokes = <InkStroke>[];

    final file = File(filePath);
    if (!file.existsSync() || pageNumber < 1) {
      return (annotations: annotations, inkStrokes: inkStrokes);
    }

    try {
      final bytes = file.readAsBytesSync();
      final doc = _parsePdf(bytes);
      if (doc == null || doc.isEncrypted) {
        return (annotations: annotations, inkStrokes: inkStrokes);
      }

      final pageObjNums = _resolvePageObjectNumbers(doc, doc.rootObjNum);
      if (pageNumber > pageObjNums.length) {
        return (annotations: annotations, inkStrokes: inkStrokes);
      }

      final pageObjNum = pageObjNums[pageNumber - 1];
      final pageBody = _readObjectBody(doc, pageObjNum);
      if (pageBody == null) {
        return (annotations: annotations, inkStrokes: inkStrokes);
      }
      final pageGeom = _readPageGeometry(doc, pageObjNum);
      final refs = _readPageAnnotRefs(doc, pageBody);

      for (final ref in refs) {
        final annotBody = _readObjectBody(doc, ref.objNum);
        if (annotBody == null) continue;
        if (_cesiumNmRegex.hasMatch(annotBody)) continue;

        final id = 'ext_p${pageNumber}_obj${ref.objNum}';
        if (skipIds.contains(id) ||
            skipIds.any((s) => s.startsWith('${id}_'))) {
          continue;
        }

        final isSquare = RegExp(r'/Subtype\s*/Square\b').hasMatch(annotBody);
        final isInk = !isSquare && RegExp(r'/Subtype\s*/Ink\b').hasMatch(annotBody);
        if (!isSquare && !isInk) continue;

        try {
          if (isSquare) {
            final rawRect = _readPdfRect(doc, annotBody);
            if (rawRect == null) continue;
            final rect = pageGeom.pdfRectToAppRect(rawRect);
            final norm = Rect.fromLTRB(
              math.min(rect.left, rect.right),
              math.min(rect.top, rect.bottom),
              math.max(rect.left, rect.right),
              math.max(rect.top, rect.bottom),
            );
            if (!polyAppBounds.overlaps(norm)) continue;

            final icColor = _readPdfColor(annotBody, 'IC');
            final isFilled = icColor != null;
            final color = icColor ??
                _readPdfColor(annotBody, 'C') ??
                const Color(0xFFFFFF00);
            final apExtGState = _readAppearanceExtGState(doc, annotBody);
            final rawCa = _readPdfDouble(annotBody, 'CA') ??
                (isFilled ? apExtGState.fillOpacity : apExtGState.strokeOpacity) ??
                1.0;
            final opacity = rawCa.clamp(0.0, 1.0).toDouble();
            final strokeWidth = _readBorderWidth(annotBody) ?? 2.0;
            final blendMode =
                _annotationBlendModeFromPdfName(apExtGState.blendMode);

            annotations.add(
              PdfAnnotation(
                id: id,
                pageNumber: pageNumber,
                type: isFilled
                    ? AnnotationType.highlightRect
                    : AnnotationType.boxShape,
                pdfRect: rect,
                color: color,
                opacity: opacity,
                blendMode: blendMode,
                isFilled: isFilled,
                strokeWidth: strokeWidth,
                createdAt: DateTime.fromMillisecondsSinceEpoch(0),
              ),
            );
          } else {
            final rawGroups = _readInkListGroups(doc, annotBody);
            final nonEmptyGroups =
                rawGroups.where((g) => g.isNotEmpty).toList();
            if (nonEmptyGroups.isEmpty) continue;

            final color =
                _readPdfColor(annotBody, 'C') ?? const Color(0xFF000000);
            final apExtGState = _readAppearanceExtGState(doc, annotBody);
            final opacity = (_readPdfDouble(annotBody, 'CA') ??
                    apExtGState.strokeOpacity ??
                    1.0)
                .clamp(0.0, 1.0)
                .toDouble();
            final strokeWidth = _readBorderWidth(annotBody) ?? 2.0;
            final isMultiply = apExtGState.blendMode == 'Multiply';
            final brushType = isMultiply
                ? BrushType.chiselHighlighter
                : BrushType.ballpoint;
            final blendMode =
                isMultiply ? BlendMode.multiply : BlendMode.srcOver;

            for (int gIdx = 0; gIdx < nonEmptyGroups.length; gIdx++) {
              final rawPoints = nonEmptyGroups[gIdx];
              final strokeId =
                  nonEmptyGroups.length == 1 ? id : '${id}_$gIdx';
              final points = rawPoints.map((pt) {
                final appPt = pageGeom.pdfToApp(Offset(pt.x, pt.y));
                return InkPoint(
                  x: appPt.dx,
                  y: appPt.dy,
                  pressure: 0.5,
                  tilt: 0.0,
                  timestamp: 0,
                );
              }).toList();
              final bbox = _computeInkBoundingBox(points, strokeWidth);
              if (!polyAppBounds.overlaps(bbox)) continue;

              inkStrokes.add(
                InkStroke(
                  id: strokeId,
                  pageNumber: pageNumber,
                  brushType: brushType,
                  points: points,
                  color: color,
                  strokeWidth: strokeWidth,
                  opacity: opacity,
                  blendMode: blendMode,
                  boundingBox: bbox,
                  groupId: nonEmptyGroups.length > 1 ? id : null,
                ),
              );
            }
          }
        } catch (e) {
          debugPrint('PdfIncrementalSaver readForeign ($id) error: $e');
        }
      }

      return (annotations: annotations, inkStrokes: inkStrokes);
    } catch (e) {
      debugPrint('PdfIncrementalSaver.readForeignAnnotationsInBounds error: $e');
      return (annotations: annotations, inkStrokes: inkStrokes);
    }
  }

  /// إنشاء نسخة عرض مؤقتة للجلسة بدون تعليقات CAESIUM القابلة للتعديل،
  /// حتى تُرسم كلها في طبقة Flutter Canvas بزمن استجابة صفري وبدون تكرار وهمي أثناء التعديل
  static Future<String?> createViewerCopyWithoutCesiumIds({
    required String sourcePath,
    required Set<String> excludeIds,
  }) {
    final excludeCopy = Set<String>.from(excludeIds);
    return Isolate.run(
      () => _createViewerCopyWithoutCesiumIdsSync(
        sourcePath: sourcePath,
        excludeIds: excludeCopy,
      ),
    );
  }

  static String? _createViewerCopyWithoutCesiumIdsSync({
    required String sourcePath,
    required Set<String> excludeIds,
  }) {
    try {
      final file = File(sourcePath);
      if (!file.existsSync()) return null;

      final originalBytes = file.readAsBytesSync();
      final doc = _parsePdf(originalBytes);
      if (doc == null || doc.isEncrypted) return null;

      final pageObjNums = _resolvePageObjectNumbers(doc, doc.rootObjNum);
      if (pageObjNums.isEmpty) return null;

      final updateBytes = _buildIncrementalUpdate(
        doc: doc,
        pageObjNums: pageObjNums,
        annotations: const [],
        inkStrokes: const [],
        deletedIds: excludeIds,
        repairForeignSquares: true,
        deleteForeignIds: false,
      );
      if (updateBytes == null || updateBytes.isEmpty) return null;

      final outFile = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'cesium_view_${sourcePath.hashCode.abs()}_${DateTime.now().microsecondsSinceEpoch}.pdf',
      );
      final raf = outFile.openSync(mode: FileMode.writeOnly);
      try {
        raf.writeFromSync(originalBytes);
        raf.writeFromSync(updateBytes);
        raf.flushSync();
      } finally {
        raf.closeSync();
      }
      return outFile.path;
    } catch (e) {
      debugPrint('PdfIncrementalSaver.createViewerCopyWithoutCesiumIds error: $e');
      return null;
    }
  }

  /// فك صورة PNG على الـ main isolate وتحويلها إلى RGB + SMask مضغوطين بـ FlateDecode
  static Future<PdfStampImageData?> decodePngForPdf(Uint8List pngBytes) async {
    try {
      final codec = await ui.instantiateImageCodec(pngBytes);
      final frame = await codec.getNextFrame();
      final img = frame.image;
      final byteData = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      final w = img.width;
      final h = img.height;
      img.dispose();
      codec.dispose();
      if (byteData == null || w <= 0 || h <= 0) return null;

      final rgba = byteData.buffer.asUint8List();
      final pixelCount = w * h;
      final rgb = Uint8List(pixelCount * 3);
      final alpha = Uint8List(pixelCount);
      bool hasTransparency = false;

      for (int i = 0; i < pixelCount; i++) {
        final ri = i * 4;
        final wi = i * 3;
        rgb[wi] = rgba[ri];
        rgb[wi + 1] = rgba[ri + 1];
        rgb[wi + 2] = rgba[ri + 2];
        final a = rgba[ri + 3];
        alpha[i] = a;
        if (a < 255) hasTransparency = true;
      }

      return PdfStampImageData(
        width: w,
        height: h,
        rgbCompressed: Uint8List.fromList(zlib.encode(rgb)),
        alphaCompressed: hasTransparency ? Uint8List.fromList(zlib.encode(alpha)) : null,
      );
    } catch (_) {
      return null;
    }
  }

  /// حفظ الإضافات وضربات القلم داخل ملف الـ PDF الأصلي في Isolate خلفي حتى لا تتجمد الواجهة
  static Future<PdfSaveResult> saveIncrementalAnnotations({
    required String filePath,
    required List<PdfAnnotation> newAnnotations,
    List<InkStroke> newInkStrokes = const [],
    Set<String> deletedIds = const {},
    Map<String, PdfStampImageData> stampImages = const {},
    String author = '',
  }) {
    final annotsCopy = List<PdfAnnotation>.from(newAnnotations, growable: false);
    final strokesCopy = List<InkStroke>.from(newInkStrokes, growable: false);
    final deletedCopy = Set<String>.from(deletedIds);
    final stampsCopy = Map<String, PdfStampImageData>.from(stampImages);
    final trimmedAuthor = author.trim();
    return Isolate.run(
      () => _saveIncrementalAnnotationsSync(
        filePath: filePath,
        newAnnotations: annotsCopy,
        newInkStrokes: strokesCopy,
        deletedIds: deletedCopy,
        stampImages: stampsCopy,
        author: trimmedAuthor,
      ),
    );
  }

  static PdfSaveResult _saveIncrementalAnnotationsSync({
    required String filePath,
    required List<PdfAnnotation> newAnnotations,
    required List<InkStroke> newInkStrokes,
    required Set<String> deletedIds,
    required Map<String, PdfStampImageData> stampImages,
    required String author,
  }) {
    final file = File(filePath);
    if (!file.existsSync()) {
      return PdfSaveResult.failure(
        PdfSaveErrorCode.fileNotFound,
        'ملف الـ PDF غير موجود في المسار المحدد.',
      );
    }

    final Uint8List originalBytes;
    try {
      originalBytes = file.readAsBytesSync();
    } catch (e) {
      return PdfSaveResult.failure(
        PdfSaveErrorCode.readOnlyOrPermissionDenied,
        'تعذر قراءة ملف الـ PDF. تأكد من منح صلاحية الوصول للملفات.',
      );
    }

    final doc = _parsePdf(originalBytes);
    if (doc == null) {
      return PdfSaveResult.failure(
        PdfSaveErrorCode.unsupportedStructure,
        'تعذر تحليل بنية ملف الـ PDF (قد يكون تالفاً أو بصيغة غير قياسية).',
      );
    }

    if (doc.isEncrypted) {
      return PdfSaveResult.failure(
        PdfSaveErrorCode.encrypted,
        'الملف محمي بتشفير أو كلمة مرور ولا يدعم التعديل المباشر.',
      );
    }

    final pageObjNums = _resolvePageObjectNumbers(doc, doc.rootObjNum);
    if (pageObjNums.isEmpty) {
      return PdfSaveResult.failure(
        PdfSaveErrorCode.unsupportedStructure,
        'تعذر العثور على شجرة صفحات المستند داخل ملف الـ PDF.',
      );
    }

    final updateBytes = _buildIncrementalUpdate(
      doc: doc,
      pageObjNums: pageObjNums,
      annotations: newAnnotations,
      inkStrokes: newInkStrokes,
      deletedIds: deletedIds,
      stampImages: stampImages,
      author: author,
    );

    if (updateBytes == null) {
      // لم يتغير أي شيء في الملف مقارنة بما هو محفوظ بداخله بالفعل
      return PdfSaveResult.ok(modifiedFile: false);
    }

    try {
      final raf = file.openSync(mode: FileMode.append);
      try {
        raf.writeFromSync(updateBytes);
        raf.flushSync();
      } finally {
        raf.closeSync();
      }
      return PdfSaveResult.ok(modifiedFile: true);
    } on FileSystemException catch (e) {
      debugPrint('PdfIncrementalSaver FileSystemException: $e');
      return PdfSaveResult.failure(
        PdfSaveErrorCode.readOnlyOrPermissionDenied,
        'الملف في مسار للقراءة فقط أو تنقص التطبيق صلاحية الكتابة على الذاكرة.',
      );
    } catch (e) {
      debugPrint('PdfIncrementalSaver write error: $e');
      return PdfSaveResult.failure(
        PdfSaveErrorCode.writeFailed,
        'فشل حفظ التعديلات في الملف: $e',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // تحليل بنية الـ PDF (Classic XRef + PDF 1.5+ XRef Streams + ObjStm)
  // ---------------------------------------------------------------------------

  static _ParsedPdfDocument? _parsePdf(Uint8List bytes) {
    final text = latin1.decode(bytes, allowInvalid: true);
    final lastStartXref = _findLastStartXref(text);
    if (lastStartXref <= 0 || lastStartXref >= bytes.length) {
      return null;
    }

    final Map<int, _XRefEntry> xref = {};
    final Set<int> visitedOffsets = {};
    int? size;
    int? rootObjNum;
    int? infoObjNum;
    String? idArrayRaw;
    bool isEncrypted = false;
    bool? lastSectionIsXRefStream;

    int? currentOffset = lastStartXref;
    while (currentOffset != null && currentOffset > 0 && currentOffset < bytes.length) {
      if (!visitedOffsets.add(currentOffset)) break;
      final pos = _skipWhitespace(text, currentOffset);
      if (pos >= text.length) break;

      if (text.startsWith('xref', pos)) {
        lastSectionIsXRefStream ??= false;
        final parsed = _parseClassicXrefSection(text, pos);
        if (parsed == null) break;

        for (final e in parsed.entries.entries) {
          xref.putIfAbsent(e.key, () => e.value);
        }
        size ??= parsed.size;
        rootObjNum ??= parsed.rootObjNum;
        infoObjNum ??= parsed.infoObjNum;
        idArrayRaw ??= parsed.idArrayRaw;
        if (parsed.isEncrypted) isEncrypted = true;

        // دعم ملفات Hybrid-Reference التي تحتوي /XRefStm داخل الـ trailer
        if (parsed.xrefStmOffset != null &&
            parsed.xrefStmOffset! > 0 &&
            parsed.xrefStmOffset! < bytes.length &&
            visitedOffsets.add(parsed.xrefStmOffset!)) {
          final hybridPos = _skipWhitespace(text, parsed.xrefStmOffset!);
          final hybrid = _parseXRefStreamSection(bytes, text, hybridPos);
          if (hybrid != null) {
            for (final e in hybrid.entries.entries) {
              xref.putIfAbsent(e.key, () => e.value);
            }
          }
        }

        currentOffset = parsed.prevOffset;
      } else {
        lastSectionIsXRefStream ??= true;
        final parsed = _parseXRefStreamSection(bytes, text, pos);
        if (parsed == null) break;

        for (final e in parsed.entries.entries) {
          xref.putIfAbsent(e.key, () => e.value);
        }
        size ??= parsed.size;
        rootObjNum ??= parsed.rootObjNum;
        infoObjNum ??= parsed.infoObjNum;
        idArrayRaw ??= parsed.idArrayRaw;
        if (parsed.isEncrypted) isEncrypted = true;

        currentOffset = parsed.prevOffset;
      }
    }

    if (size == null || rootObjNum == null || lastSectionIsXRefStream == null) {
      return null;
    }

    return _ParsedPdfDocument(
      bytes: bytes,
      text: text,
      lastStartXref: lastStartXref,
      lastSectionIsXRefStream: lastSectionIsXRefStream,
      size: size,
      rootObjNum: rootObjNum,
      infoObjNum: infoObjNum,
      idArrayRaw: idArrayRaw,
      isEncrypted: isEncrypted,
      xref: xref,
    );
  }

  static int _findLastStartXref(String text) {
    // البحث في آخر 65536 بايت أولاً لتفادي مسح ملفات ضخمة بالكامل عند الإمكان
    final searchStart = math.max(0, text.length - 65536);
    final tail = searchStart > 0 ? text.substring(searchStart) : text;
    final tailIdx = tail.lastIndexOf('startxref');
    final int idx;
    if (tailIdx != -1) {
      idx = searchStart + tailIdx;
    } else if (searchStart > 0) {
      idx = text.lastIndexOf('startxref');
    } else {
      idx = -1;
    }
    if (idx == -1) return 0;
    final sub = text.substring(idx + 9, math.min(text.length, idx + 128)).trimLeft();
    final match = RegExp(r'^\d+').firstMatch(sub);
    return match != null ? (int.tryParse(match.group(0)!) ?? 0) : 0;
  }

  static ({
    Map<int, _XRefEntry> entries,
    int? size,
    int? rootObjNum,
    int? infoObjNum,
    String? idArrayRaw,
    int? prevOffset,
    int? xrefStmOffset,
    bool isEncrypted,
  })? _parseClassicXrefSection(String text, int xrefPos) {
    final trailerIdx = text.indexOf('trailer', xrefPos);
    if (trailerIdx == -1) return null;

    final xrefChunk = text.substring(xrefPos + 4, trailerIdx);
    final entries = <int, _XRefEntry>{};

    final tokens = xrefChunk.split(RegExp(r'\r\n|\r|\n'));
    int? currentObjId;
    int remainingInSub = 0;

    for (final rawLine in tokens) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (remainingInSub == 0) {
        final headerMatch = RegExp(r'^(\d+)\s+(\d+)$').firstMatch(line);
        if (headerMatch != null) {
          currentObjId = int.parse(headerMatch.group(1)!);
          remainingInSub = int.parse(headerMatch.group(2)!);
        }
      } else {
        final entryMatch = RegExp(r'^(\d+)\s+(\d+)\s+([nf])').firstMatch(line);
        if (entryMatch != null && currentObjId != null) {
          final offset = int.parse(entryMatch.group(1)!);
          final gen = int.parse(entryMatch.group(2)!);
          final flag = entryMatch.group(3)!;
          entries[currentObjId] = _XRefEntry(flag == 'n' ? 1 : 0, offset, gen);
          currentObjId++;
          remainingInSub--;
        }
      }
    }

    final dictStart = text.indexOf('<<', trailerIdx);
    if (dictStart == -1) return null;
    final dictSpan = _extractBalancedDict(text, dictStart);
    if (dictSpan == null) return null;

    final dict = dictSpan.content;
    final sizeMatch = RegExp(r'/Size\s+(\d+)').firstMatch(dict);
    final rootMatch = RegExp(r'/Root\s+(\d+)\s+\d+\s+R').firstMatch(dict);
    final infoMatch = RegExp(r'/Info\s+(\d+)\s+\d+\s+R').firstMatch(dict);
    final idSpan = _extractTopLevelKeySpan(dict, 'ID');
    final idArrayRaw = (idSpan != null && idSpan.value.trimLeft().startsWith('['))
        ? idSpan.value.trim()
        : null;
    final prevMatch = RegExp(r'/Prev\s+(\d+)').firstMatch(dict);
    final xrefStmMatch = RegExp(r'/XRefStm\s+(\d+)').firstMatch(dict);
    final isEncrypted = RegExp(r'/Encrypt\b').hasMatch(dict);

    return (
      entries: entries,
      size: sizeMatch != null ? int.parse(sizeMatch.group(1)!) : null,
      rootObjNum: rootMatch != null ? int.parse(rootMatch.group(1)!) : null,
      infoObjNum: infoMatch != null ? int.parse(infoMatch.group(1)!) : null,
      idArrayRaw: idArrayRaw,
      prevOffset: prevMatch != null ? int.parse(prevMatch.group(1)!) : null,
      xrefStmOffset: xrefStmMatch != null ? int.parse(xrefStmMatch.group(1)!) : null,
      isEncrypted: isEncrypted,
    );
  }

  static ({
    Map<int, _XRefEntry> entries,
    int? size,
    int? rootObjNum,
    int? infoObjNum,
    String? idArrayRaw,
    int? prevOffset,
    bool isEncrypted,
  })? _parseXRefStreamSection(Uint8List bytes, String text, int objStart) {
    final objHeader = RegExp(r'^\d+\s+\d+\s+obj\b').firstMatch(
      text.substring(objStart, math.min(text.length, objStart + 64)),
    );
    if (objHeader == null) return null;

    final dictStart = text.indexOf('<<', objStart + objHeader.end);
    if (dictStart == -1) return null;
    final dictSpan = _extractBalancedDict(text, dictStart);
    if (dictSpan == null) return null;

    final dict = dictSpan.content;
    if (!RegExp(r'/Type\s*/XRef\b').hasMatch(dict)) return null;

    final sizeMatch = RegExp(r'/Size\s+(\d+)').firstMatch(dict);
    final rootMatch = RegExp(r'/Root\s+(\d+)\s+\d+\s+R').firstMatch(dict);
    final infoMatch = RegExp(r'/Info\s+(\d+)\s+\d+\s+R').firstMatch(dict);
    final idSpan = _extractTopLevelKeySpan(dict, 'ID');
    final idArrayRaw = (idSpan != null && idSpan.value.trimLeft().startsWith('['))
        ? idSpan.value.trim()
        : null;
    final prevMatch = RegExp(r'/Prev\s+(\d+)').firstMatch(dict);
    final wMatch = RegExp(r'/W\s*\[\s*([^\]]+)\]').firstMatch(dict);
    if (sizeMatch == null || wMatch == null) return null;

    final size = int.parse(sizeMatch.group(1)!);
    final w = _parseIntList(wMatch.group(1)!);
    if (w.length < 3) return null;

    final indexMatch = RegExp(r'/Index\s*\[\s*([^\]]+)\]').firstMatch(dict);
    final indexList = indexMatch != null ? _parseIntList(indexMatch.group(1)!) : <int>[0, size];

    final streamData = _extractAndDecodeStream(bytes, text, dict, dictSpan.end);
    if (streamData == null) return null;

    final rowSize = w[0] + w[1] + w[2];
    if (rowSize <= 0) return null;

    final entries = <int, _XRefEntry>{};
    int cursor = 0;

    for (int i = 0; i + 1 < indexList.length; i += 2) {
      final startId = indexList[i];
      final count = indexList[i + 1];
      for (int k = 0; k < count; k++) {
        if (cursor + rowSize > streamData.length) break;
        final f0 = w[0] == 0 ? 1 : _readBigEndianInt(streamData, cursor, w[0]);
        final f1 = _readBigEndianInt(streamData, cursor + w[0], w[1]);
        final f2 = _readBigEndianInt(streamData, cursor + w[0] + w[1], w[2]);
        cursor += rowSize;

        entries[startId + k] = _XRefEntry(f0, f1, f2);
      }
    }

    return (
      entries: entries,
      size: size,
      rootObjNum: rootMatch != null ? int.parse(rootMatch.group(1)!) : null,
      infoObjNum: infoMatch != null ? int.parse(infoMatch.group(1)!) : null,
      idArrayRaw: idArrayRaw,
      prevOffset: prevMatch != null ? int.parse(prevMatch.group(1)!) : null,
      isEncrypted: RegExp(r'/Encrypt\b').hasMatch(dict),
    );
  }

  static Uint8List? _extractAndDecodeStream(
    Uint8List bytes,
    String text,
    String dict,
    int dictEnd,
  ) {
    final streamPos = text.indexOf('stream', dictEnd);
    if (streamPos == -1) return null;

    int dataStart = streamPos + 6;
    if (dataStart < bytes.length && bytes[dataStart] == 0x0D) {
      dataStart++;
      if (dataStart < bytes.length && bytes[dataStart] == 0x0A) {
        dataStart++;
      }
    } else if (dataStart < bytes.length && bytes[dataStart] == 0x0A) {
      dataStart++;
    }

    int? length;
    final lenMatch = RegExp(r'/Length\s+(\d+)(?!\s+\d+\s+R)').firstMatch(dict);
    if (lenMatch != null) {
      length = int.parse(lenMatch.group(1)!);
    }

    final Uint8List rawStream;
    if (length != null && dataStart + length <= bytes.length) {
      rawStream = Uint8List.sublistView(bytes, dataStart, dataStart + length);
    } else {
      final endStreamPos = text.indexOf('endstream', dataStart);
      if (endStreamPos == -1) return null;
      int dataEnd = endStreamPos;
      if (dataEnd > dataStart && bytes[dataEnd - 1] == 0x0A) dataEnd--;
      if (dataEnd > dataStart && bytes[dataEnd - 1] == 0x0D) dataEnd--;
      rawStream = Uint8List.sublistView(bytes, dataStart, dataEnd);
    }

    Uint8List decoded = rawStream;
    if (RegExp(r'/FlateDecode\b').hasMatch(dict)) {
      try {
        decoded = Uint8List.fromList(zlib.decode(rawStream));
      } catch (e) {
        debugPrint('FlateDecode error: $e');
        return null;
      }
    }

    final decodeParmsMatch = RegExp(r'/DecodeParms\s*<<([^>]*)>>').firstMatch(dict);
    if (decodeParmsMatch != null) {
      final parms = decodeParmsMatch.group(1)!;
      final predictor = int.tryParse(RegExp(r'/Predictor\s+(\d+)').firstMatch(parms)?.group(1) ?? '') ?? 1;
      final columns = int.tryParse(RegExp(r'/Columns\s+(\d+)').firstMatch(parms)?.group(1) ?? '') ?? 1;
      final colors = int.tryParse(RegExp(r'/Colors\s+(\d+)').firstMatch(parms)?.group(1) ?? '') ?? 1;
      final bpc = int.tryParse(RegExp(r'/BitsPerComponent\s+(\d+)').firstMatch(parms)?.group(1) ?? '') ?? 8;

      if (predictor >= 10) {
        decoded = _applyPngPredictor(decoded, columns: columns, colors: colors, bpc: bpc);
      } else if (predictor == 2) {
        decoded = _applyTiffPredictor(decoded, columns: columns, colors: colors);
      }
    }

    return decoded;
  }

  static Uint8List _applyPngPredictor(
    Uint8List input, {
    required int columns,
    required int colors,
    required int bpc,
  }) {
    final bytesPerPixel = math.max(1, (colors * bpc + 7) ~/ 8);
    final rowBytes = math.max(1, (columns * colors * bpc + 7) ~/ 8);
    final stride = rowBytes + 1;

    final out = BytesBuilder(copy: false);
    var prevRow = Uint8List(rowBytes);
    int pos = 0;

    while (pos + stride <= input.length) {
      final filterType = input[pos];
      final currRow = Uint8List(rowBytes);

      for (int x = 0; x < rowBytes; x++) {
        final raw = input[pos + 1 + x];
        final left = x >= bytesPerPixel ? currRow[x - bytesPerPixel] : 0;
        final up = prevRow[x];
        final upLeft = x >= bytesPerPixel ? prevRow[x - bytesPerPixel] : 0;

        switch (filterType) {
          case 0:
            currRow[x] = raw;
          case 1:
            currRow[x] = (raw + left) & 0xFF;
          case 2:
            currRow[x] = (raw + up) & 0xFF;
          case 3:
            currRow[x] = (raw + ((left + up) >> 1)) & 0xFF;
          case 4:
            currRow[x] = (raw + _paethPredictor(left, up, upLeft)) & 0xFF;
          default:
            currRow[x] = raw;
        }
      }

      out.add(currRow);
      prevRow = currRow;
      pos += stride;
    }

    return out.toBytes();
  }

  static int _paethPredictor(int a, int b, int c) {
    final p = a + b - c;
    final pa = (p - a).abs();
    final pb = (p - b).abs();
    final pc = (p - c).abs();
    if (pa <= pb && pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
  }

  static Uint8List _applyTiffPredictor(
    Uint8List input, {
    required int columns,
    required int colors,
  }) {
    final rowBytes = columns * colors;
    if (rowBytes <= 0) return input;
    final out = Uint8List.fromList(input);
    for (int rowStart = 0; rowStart + rowBytes <= out.length; rowStart += rowBytes) {
      for (int x = colors; x < rowBytes; x++) {
        out[rowStart + x] = (out[rowStart + x] + out[rowStart + x - colors]) & 0xFF;
      }
    }
    return out;
  }

  static String? _readObjectBody(_ParsedPdfDocument doc, int objNum) {
    final entry = doc.xref[objNum];
    if (entry != null) {
      if (entry.type == 0) return null;
      if (entry.type == 2) {
        return _readCompressedObjectBody(doc, entry.value1, objNum);
      }
      if (entry.type == 1 && entry.value1 > 0 && entry.value1 < doc.text.length) {
        final sliceEnd = math.min(doc.text.length, entry.value1 + 256);
        final headerMatch = RegExp('^\\s*$objNum\\s+\\d+\\s+obj\\b')
            .firstMatch(doc.text.substring(entry.value1, sliceEnd));
        if (headerMatch != null) {
          final start = entry.value1 + headerMatch.end;
          final endObj = doc.text.indexOf('endobj', start);
          if (endObj != -1) {
            return doc.text.substring(start, endObj).trim();
          }
        }
      }
    }

    // Fallback: بحث مباشر في النص
    final pattern = RegExp('(?:^|\\r|\\n)$objNum\\s+\\d+\\s+obj\\b');
    final matches = pattern.allMatches(doc.text).toList();
    if (matches.isEmpty) return null;
    final start = matches.last.end;
    final endObj = doc.text.indexOf('endobj', start);
    if (endObj == -1) return null;
    return doc.text.substring(start, endObj).trim();
  }

  static String? _readCompressedObjectBody(
    _ParsedPdfDocument doc,
    int stmObjNum,
    int targetObjNum,
  ) {
    final cached = doc.objStmCache[stmObjNum];
    if (cached != null) {
      return cached[targetObjNum];
    }

    final stmEntry = doc.xref[stmObjNum];
    if (stmEntry == null || stmEntry.type != 1) return null;

    final offset = stmEntry.value1;
    final headerSlice = doc.text.substring(offset, math.min(doc.text.length, offset + 128));
    final headerMatch = RegExp('^\\s*$stmObjNum\\s+\\d+\\s+obj\\b').firstMatch(headerSlice);
    if (headerMatch == null) return null;

    final dictStart = doc.text.indexOf('<<', offset + headerMatch.end);
    if (dictStart == -1) return null;
    final dictSpan = _extractBalancedDict(doc.text, dictStart);
    if (dictSpan == null) return null;

    final dict = dictSpan.content;
    final nMatch = RegExp(r'/N\s+(\d+)').firstMatch(dict);
    final firstMatch = RegExp(r'/First\s+(\d+)').firstMatch(dict);
    if (nMatch == null || firstMatch == null) return null;

    final n = int.parse(nMatch.group(1)!);
    final first = int.parse(firstMatch.group(1)!);
    final decoded = _extractAndDecodeStream(doc.bytes, doc.text, dict, dictSpan.end);
    if (decoded == null || first > decoded.length) return null;

    final headerText = latin1.decode(Uint8List.sublistView(decoded, 0, first));
    final ints = _parseIntList(headerText);
    final Map<int, String> objMap = {};

    for (int i = 0; i < n && (i * 2 + 1) < ints.length; i++) {
      final objId = ints[i * 2];
      final relOffset = ints[i * 2 + 1];
      final start = first + relOffset;
      final end = (i + 1 < n && ((i + 1) * 2 + 1) < ints.length)
          ? first + ints[(i + 1) * 2 + 1]
          : decoded.length;
      if (start >= 0 && start <= end && end <= decoded.length) {
        objMap[objId] = latin1.decode(Uint8List.sublistView(decoded, start, end)).trim();
      }
    }

    doc.objStmCache[stmObjNum] = objMap;
    return objMap[targetObjNum];
  }

  static List<int> _resolvePageObjectNumbers(_ParsedPdfDocument doc, int rootObjNum) {
    final catalogBody = _readObjectBody(doc, rootObjNum);
    if (catalogBody == null) return [];
    final pagesMatch = RegExp(r'/Pages\s+(\d+)\s+\d+\s+R').firstMatch(catalogBody);
    if (pagesMatch == null) return [];
    final pagesObjNum = int.parse(pagesMatch.group(1)!);

    final result = <int>[];
    final visited = <int>{};

    void walk(int nodeObjNum) {
      if (!visited.add(nodeObjNum)) return;
      final body = _readObjectBody(doc, nodeObjNum);
      if (body == null) return;

      final kidsSpan = _extractTopLevelKeySpan(body, 'Kids');
      if (kidsSpan != null && kidsSpan.value.startsWith('[')) {
        final refs = RegExp(r'(\d+)\s+\d+\s+R').allMatches(kidsSpan.value);
        for (final r in refs) {
          walk(int.parse(r.group(1)!));
        }
        return;
      }

      if (RegExp(r'/Type\s*/Page\b').hasMatch(body) ||
          !RegExp(r'/Type\s*/Pages\b').hasMatch(body)) {
        result.add(nodeObjNum);
      }
    }

    walk(pagesObjNum);
    return result;
  }

  /// فحص وجود Appearance Stream صالح (/AP /N) حتى يتخطى PDFium المستطيلات الناقصة فقط
  static bool _hasValidNormalAppearance(
    _ParsedPdfDocument doc,
    String annotBody,
  ) {
    final apSpan = _extractTopLevelKeySpan(annotBody, 'AP');
    if (apSpan == null) return false;

    String? resolveRaw(String raw) {
      final trimmed = raw.trim();
      final refMatch = RegExp(r'^(\d+)\s+\d+\s+R$').firstMatch(trimmed);
      if (refMatch != null) {
        return _readObjectBody(doc, int.parse(refMatch.group(1)!));
      }
      return trimmed;
    }

    final apDict = resolveRaw(apSpan.value);
    if (apDict == null || !apDict.contains('<<')) return false;

    final nSpan = _extractTopLevelKeySpan(apDict, 'N');
    if (nSpan == null) return false;

    final nBody = resolveRaw(nSpan.value);
    if (nBody == null || nBody.isEmpty) return false;

    if (RegExp(r'\bstream\b').hasMatch(nBody)) {
      if (RegExp(r'/Length\s+0\b(?!\s+\d+\s+R)').hasMatch(nBody)) {
        return false;
      }
      final dictStart = nBody.indexOf('<<');
      if (dictStart != -1) {
        final dict = _extractBalancedDict(nBody, dictStart)?.content;
        if (dict != null) {
          final bboxSpan = _extractTopLevelKeySpan(dict, 'BBox');
          if (bboxSpan != null) {
            final nums = _pdfNumRegex
                .allMatches(bboxSpan.value)
                .map((m) => double.tryParse(m.group(0)!))
                .whereType<double>()
                .toList();
            if (nums.length >= 4 &&
                ((nums[2] - nums[0]).abs() < 0.01 ||
                    (nums[3] - nums[1]).abs() < 0.01)) {
              return false;
            }
          }
        }
      }
      return true;
    }

    // قاموس حالات فرعي مثل /N << /On 12 0 R /Off 13 0 R >>
    if (nBody.contains('<<')) {
      return RegExp(r'\d+\s+\d+\s+R').hasMatch(nBody);
    }
    return false;
  }

  /// توليد /AP /N مطابق لخصائص /Square الأصلية (الإطار، التعبئة، التقطيع، الشفافية، والمزج)
  /// داخل نسخة العرض المؤقتة فقط بدون تعديل ملف الـ PDF الأصلي على القرص
  static bool _writeRepairedSquareAppearance({
    required _ParsedPdfDocument doc,
    required int annotObjNum,
    required String annotBody,
    required BytesBuilder builder,
    required Map<int, int> updatedEntries,
    required int Function() allocObjNum,
  }) {
    final rect = _readPdfRect(doc, annotBody);
    if (rect == null) return false;

    final llx = math.min(rect.left, rect.right);
    final lly = math.min(rect.top, rect.bottom);
    final urx = math.max(rect.left, rect.right);
    final ury = math.max(rect.top, rect.bottom);
    final w = urx - llx;
    final h = ury - lly;
    if (w < 0.5 || h < 0.5) return false;

    double rdL = 0, rdB = 0, rdR = 0, rdT = 0;
    final rdSpan = _extractTopLevelKeySpan(annotBody, 'RD');
    if (rdSpan != null) {
      final rdNums = _pdfNumRegex
          .allMatches(rdSpan.value)
          .map((m) => double.tryParse(m.group(0)!))
          .whereType<double>()
          .toList();
      if (rdNums.length >= 4) {
        rdL = math.max(0.0, rdNums[0]);
        rdB = math.max(0.0, rdNums[1]);
        rdR = math.max(0.0, rdNums[2]);
        rdT = math.max(0.0, rdNums[3]);
      }
    }

    // قراءة السُمك ونمط التقطيع من /BS أو من /Border الاحتياطي
    double borderW = 1.0;
    List<double> dashArray = const [];
    final bsSpan = _extractTopLevelKeySpan(annotBody, 'BS');
    if (bsSpan != null) {
      borderW = _readPdfDouble(bsSpan.value, 'W') ?? 1.0;
      final dSpan = _extractTopLevelKeySpan(bsSpan.value, 'D');
      if (dSpan != null) {
        dashArray = _pdfNumRegex
            .allMatches(dSpan.value)
            .map((m) => double.tryParse(m.group(0)!))
            .whereType<double>()
            .where((v) => v >= 0)
            .toList();
      } else if (RegExp(r'/S\s*/D\b').hasMatch(bsSpan.value)) {
        dashArray = const [3.0];
      }
    } else {
      final borderSpan = _extractTopLevelKeySpan(annotBody, 'Border');
      if (borderSpan != null) {
        final bNums = _pdfNumRegex
            .allMatches(borderSpan.value)
            .map((m) => double.tryParse(m.group(0)!))
            .whereType<double>()
            .toList();
        if (bNums.length >= 3) {
          borderW = math.max(0.0, bNums[2]);
        }
        final innerDash = RegExp(r'\[([^\[\]]+)\]').firstMatch(
          borderSpan.value.length > 1 ? borderSpan.value.substring(1) : '',
        );
        if (innerDash != null) {
          dashArray = _pdfNumRegex
              .allMatches(innerDash.group(1)!)
              .map((m) => double.tryParse(m.group(0)!))
              .whereType<double>()
              .where((v) => v >= 0)
              .toList();
        }
      }
    }

    List<double> readColorComps(String key) {
      final span = _extractTopLevelKeySpan(annotBody, key);
      if (span == null) return const [];
      final nums = _pdfNumRegex
          .allMatches(span.value)
          .map((m) => double.tryParse(m.group(0)!))
          .whereType<double>()
          .toList();
      if (nums.length == 1 || nums.length == 3 || nums.length == 4) {
        return nums;
      }
      return const [];
    }

    String formatColorOp(List<double> comps, {required bool isStroke}) {
      String fmt(double v) => v.clamp(0.0, 1.0).toStringAsFixed(3);
      if (comps.length == 1) {
        return '${fmt(comps[0])} ${isStroke ? 'G' : 'g'}';
      }
      if (comps.length == 3) {
        return '${fmt(comps[0])} ${fmt(comps[1])} ${fmt(comps[2])} ${isStroke ? 'RG' : 'rg'}';
      }
      return '${fmt(comps[0])} ${fmt(comps[1])} ${fmt(comps[2])} ${fmt(comps[3])} ${isStroke ? 'K' : 'k'}';
    }

    final strokeComps = readColorComps('C');
    final fillComps = readColorComps('IC');
    if (strokeComps.isEmpty && fillComps.isEmpty) return false;

    final hasStroke = strokeComps.isNotEmpty && borderW > 0.0;
    final hasFill = fillComps.isNotEmpty;
    if (!hasStroke && !hasFill) return false;

    final gsInfo = _readAppearanceExtGState(doc, annotBody);
    final rawStrokeCa = _readPdfDouble(annotBody, 'CA') ??
        gsInfo.strokeOpacity ??
        1.0;
    final rawFillCa = _readPdfDouble(annotBody, 'ca') ??
        gsInfo.fillOpacity ??
        rawStrokeCa;
    final caStroke = rawStrokeCa.clamp(0.0, 1.0).toStringAsFixed(3);
    final caFill = rawFillCa.clamp(0.0, 1.0).toStringAsFixed(3);
    final bm = (gsInfo.blendMode != null && gsInfo.blendMode!.isNotEmpty)
        ? '/${gsInfo.blendMode}'
        : '/Normal';

    final halfW = hasStroke ? borderW * 0.5 : 0.0;
    final rx = rdL + halfW;
    final ry = rdB + halfW;
    final rw = math.max(0.1, w - rdL - rdR - (hasStroke ? borderW : 0.0));
    final rh = math.max(0.1, h - rdB - rdT - (hasStroke ? borderW : 0.0));

    final sb = StringBuffer('q\n/GS1 gs\n');
    if (hasFill) {
      sb.writeln(formatColorOp(fillComps, isStroke: false));
    }
    if (hasStroke) {
      sb.writeln(formatColorOp(strokeComps, isStroke: true));
      sb.writeln('${borderW.toStringAsFixed(2)} w');
      if (dashArray.isNotEmpty) {
        final dStr = dashArray.map((v) => v.toStringAsFixed(2)).join(' ');
        sb.writeln('[$dStr] 0 d');
      }
    }
    sb.writeln(
      '${rx.toStringAsFixed(2)} ${ry.toStringAsFixed(2)} ${rw.toStringAsFixed(2)} ${rh.toStringAsFixed(2)} re',
    );
    if (hasFill && hasStroke) {
      sb.writeln('B');
    } else if (hasFill) {
      sb.writeln('f');
    } else {
      sb.writeln('S');
    }
    sb.write('Q\n');
    final apContent = sb.toString();

    final apObjNum = allocObjNum();
    void writeAscii(String s) => builder.add(latin1.encode(s));

    updatedEntries[apObjNum] = doc.bytes.length + builder.length;
    writeAscii('''$apObjNum 0 obj
<<
  /Type /XObject
  /Subtype /Form
  /FormType 1
  /BBox [0 0 ${w.toStringAsFixed(2)} ${h.toStringAsFixed(2)}]
  /Matrix [1 0 0 1 0 0]
  /Resources <<
    /ExtGState <<
      /GS1 <<
        /Type /ExtGState
        /BM $bm
        /CA $caStroke
        /ca $caFill
      >>
    >>
  >>
  /Length ${apContent.length}
>>
stream
${apContent}endstream
endobj
''');

    final apEntry = '/AP << /N $apObjNum 0 R >>';
    final apSpan = _extractTopLevelKeySpan(annotBody, 'AP');
    final String updatedAnnotBody;
    if (apSpan != null) {
      updatedAnnotBody =
          '${annotBody.substring(0, apSpan.keyStart)}$apEntry${annotBody.substring(apSpan.valueEnd)}';
    } else {
      final insertPos = annotBody.lastIndexOf('>>');
      if (insertPos == -1) return false;
      updatedAnnotBody =
          '${annotBody.substring(0, insertPos)}  $apEntry\n${annotBody.substring(insertPos)}';
    }

    updatedEntries[annotObjNum] = doc.bytes.length + builder.length;
    writeAscii('$annotObjNum 0 obj\n$updatedAnnotBody\nendobj\n');
    return true;
  }

  static List<({int objNum, int gen})> _readPageAnnotRefs(
    _ParsedPdfDocument doc,
    String pageBody,
  ) {
    final annotsSpan = _extractTopLevelKeySpan(pageBody, 'Annots');
    if (annotsSpan == null) return [];

    String? arrayText;
    if (annotsSpan.value.startsWith('[')) {
      arrayText = annotsSpan.value;
    } else {
      final refMatch = RegExp(r'^(\d+)\s+\d+\s+R$').firstMatch(annotsSpan.value.trim());
      if (refMatch != null) {
        final arrObjNum = int.parse(refMatch.group(1)!);
        arrayText = _readObjectBody(doc, arrObjNum);
      }
    }

    if (arrayText == null) return [];
    return RegExp(r'(\d+)\s+(\d+)\s+R')
        .allMatches(arrayText)
        .map((m) => (objNum: int.parse(m.group(1)!), gen: int.parse(m.group(2)!)))
        .toList();
  }

  // ---------------------------------------------------------------------------
  // بناء التحديث التراكمي (Objects + Appearance Streams + XRef/XRefStm)
  // ---------------------------------------------------------------------------

  /// تنسيق التاريخ وفق معيار ISO 32000-1 باستخدام التوقيت المحلي للجهاز وفرق التوقيت الفعلي
  static String _formatPdfDate(DateTime dateTime) {
    final local = dateTime.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    final y = local.year.toString().padLeft(4, '0');
    final mo = two(local.month);
    final d = two(local.day);
    final h = two(local.hour);
    final mi = two(local.minute);
    final s = two(local.second);

    final offset = local.timeZoneOffset;
    if (offset.inMinutes == 0) {
      return 'D:$y$mo$d$h$mi${s}Z';
    }
    final sign = offset.isNegative ? '-' : '+';
    final totalMinutes = offset.inMinutes.abs();
    final offH = two(totalMinutes ~/ 60);
    final offM = two(totalMinutes % 60);
    return "D:$y$mo$d$h$mi$s$sign$offH'$offM'";
  }

  /// ترميز نص PDF (يدعم الأسماء الإنجليزية بـ ASCII والعربية بـ UTF-16BE مع BOM)
  static String _encodePdfTextString(String value) {
    final isAscii = value.codeUnits.every((u) => u >= 0x20 && u <= 0x7E);
    if (isAscii) {
      final escaped = value
          .replaceAll(r'\', r'\\')
          .replaceAll('(', r'\(')
          .replaceAll(')', r'\)');
      return '($escaped)';
    }
    final buf = StringBuffer('<FEFF');
    for (final unit in value.codeUnits) {
      buf.write(unit.toRadixString(16).toUpperCase().padLeft(4, '0'));
    }
    buf.write('>');
    return buf.toString();
  }

  static Uint8List? _buildIncrementalUpdate({
    required _ParsedPdfDocument doc,
    required List<int> pageObjNums,
    required List<PdfAnnotation> annotations,
    required List<InkStroke> inkStrokes,
    required Set<String> deletedIds,
    Map<String, PdfStampImageData> stampImages = const {},
    String author = '',
    bool repairForeignSquares = false,
    bool deleteForeignIds = true,
  }) {
    final nowPdfDate = _formatPdfDate(DateTime.now());
    final authorLine = author.trim().isNotEmpty
        ? '  /T ${_encodePdfTextString(author.trim())}\n'
        : '';
    final Map<int, List<PdfAnnotation>> annotsByPage = {};
    for (final a in annotations) {
      if (a.pageNumber >= 1 && a.pageNumber <= pageObjNums.length) {
        annotsByPage.putIfAbsent(a.pageNumber, () => []).add(a);
      }
    }

    final Map<int, List<InkStroke>> strokesByPage = {};
    for (final s in inkStrokes) {
      if (s.pageNumber >= 1 && s.pageNumber <= pageObjNums.length) {
        strokesByPage.putIfAbsent(s.pageNumber, () => []).add(s);
      }
    }

    final builder = BytesBuilder(copy: false);
    void writeAscii(String s) {
      builder.add(latin1.encode(s));
    }

    writeAscii('\n');
    int nextObjNum = math.max(doc.size, (doc.xref.keys.isEmpty ? 0 : doc.xref.keys.reduce(math.max)) + 1);
    final Map<int, int> updatedEntries = {};
    bool anyPageModified = false;

    for (int pageIndex = 0; pageIndex < pageObjNums.length; pageIndex++) {
      final pageNumber = pageIndex + 1;
      final pageObjNum = pageObjNums[pageIndex];
      final pageBody = _readObjectBody(doc, pageObjNum);
      if (pageBody == null) continue;
      final pageGeom = _readPageGeometry(doc, pageObjNum);

      final existingRefs = _readPageAnnotRefs(doc, pageBody);
      final List<String> finalRefs = [];
      final Set<String> alreadyEmbeddedIds = {};
      bool pageModified = false;

      for (final ref in existingRefs) {
        final annotBody = _readObjectBody(doc, ref.objNum);
        final nmMatch = annotBody != null ? _cesiumNmRegex.firstMatch(annotBody) : null;
        if (nmMatch != null) {
          final cesiumId = nmMatch.group(1)!;
          final groupMemberIds =
              annotBody != null ? _readCesiumGroupMemberIds(annotBody) : null;
          if (groupMemberIds != null && groupMemberIds.isNotEmpty) {
            if (groupMemberIds.any(deletedIds.contains)) {
              // تم حذف أو تعديل ضربة داخل المجموعة: نُزيل الكائن القديم وتُعاد كتابة الباقي كمجموعة محدثة
              pageModified = true;
            } else {
              finalRefs.add('${ref.objNum} ${ref.gen} R');
              alreadyEmbeddedIds.addAll(groupMemberIds);
            }
          } else if (deletedIds.contains(cesiumId)) {
            // عنصر محذوف صراحةً بالممحاة أو التراجع: تتم إزالته من مصفوفة /Annots
            pageModified = true;
          } else {
            // نحتفظ دائماً بالتعليقات المضمنة مسبقاً ولا نحذفها لمجرد غيابها عن قائمة الإضافات الجديدة
            finalRefs.add('${ref.objNum} ${ref.gen} R');
            alreadyEmbeddedIds.add(cesiumId);
          }
        } else {
          final extId = 'ext_p${pageNumber}_obj${ref.objNum}';
          final isExtDeleted = deleteForeignIds &&
              (deletedIds.contains(extId) ||
                  deletedIds.any((d) => d.startsWith('${extId}_')));
          if (isExtDeleted) {
            // تعليق من برنامج PDF آخر تم حذفه أو تعديله داخل CAESIUM: يُزال القديم وتُكتب النسخة المحدثة إن وجدت
            pageModified = true;
          } else {
            if (repairForeignSquares &&
                ref.gen == 0 &&
                annotBody != null &&
                RegExp(r'/Subtype\s*/Square\b').hasMatch(annotBody) &&
                !_hasValidNormalAppearance(doc, annotBody)) {
              final repaired = _writeRepairedSquareAppearance(
                doc: doc,
                annotObjNum: ref.objNum,
                annotBody: annotBody,
                builder: builder,
                updatedEntries: updatedEntries,
                allocObjNum: () => nextObjNum++,
              );
              if (repaired) {
                anyPageModified = true;
              }
            }
            finalRefs.add('${ref.objNum} ${ref.gen} R');
          }
        }
      }

      // إضافة الأشكال والمستطيلات الجديدة مع Appearance Stream قياسي
      for (final annot in annotsByPage[pageNumber] ?? const <PdfAnnotation>[]) {
        if (alreadyEmbeddedIds.contains(annot.id) || deletedIds.contains(annot.id)) continue;
        pageModified = true;

        final apObjNum = nextObjNum++;
        final annotObjNum = nextObjNum++;

        final pdfRect = pageGeom.appRectToPdfRect(annot.pdfRect);
        final llx = math.min(pdfRect.left, pdfRect.right);
        final lly = math.min(pdfRect.top, pdfRect.bottom);
        final urx = math.max(pdfRect.left, pdfRect.right);
        final ury = math.max(pdfRect.top, pdfRect.bottom);
        final w = math.max(1.0, urx - llx);
        final h = math.max(1.0, ury - lly);

        if (annot.type == AnnotationType.stamp) {
          final imgData = annot.stampId != null ? stampImages[annot.stampId!] : null;
          if (imgData == null) continue;

          int? smaskObjNum;
          if (imgData.alphaCompressed != null) {
            smaskObjNum = nextObjNum++;
            updatedEntries[smaskObjNum] = doc.bytes.length + builder.length;
            writeAscii('''$smaskObjNum 0 obj
<<
  /Type /XObject
  /Subtype /Image
  /Width ${imgData.width}
  /Height ${imgData.height}
  /ColorSpace /DeviceGray
  /BitsPerComponent 8
  /Filter /FlateDecode
  /Length ${imgData.alphaCompressed!.length}
>>
stream
''');
            builder.add(imgData.alphaCompressed!);
            writeAscii('\nendstream\nendobj\n');
          }

          final imgObjNum = nextObjNum++;
          final smaskLine = smaskObjNum != null ? '  /SMask $smaskObjNum 0 R\n' : '';
          updatedEntries[imgObjNum] = doc.bytes.length + builder.length;
          writeAscii('''$imgObjNum 0 obj
<<
  /Type /XObject
  /Subtype /Image
  /Width ${imgData.width}
  /Height ${imgData.height}
  /ColorSpace /DeviceRGB
  /BitsPerComponent 8
  /Filter /FlateDecode
$smaskLine  /Length ${imgData.rgbCompressed.length}
>>
stream
''');
          builder.add(imgData.rgbCompressed);
          writeAscii('\nendstream\nendobj\n');

          // إحداثيات المستطيل المحيط بعد التدوير حتى لا يُقص الختم في Acrobat/PDFium
          final pdfAngle = -annot.rotation;
          final cosA = math.cos(pdfAngle);
          final sinA = math.sin(pdfAngle);
          final bbW = (w * cosA.abs()) + (h * sinA.abs());
          final bbH = (w * sinA.abs()) + (h * cosA.abs());
          final cx = (llx + urx) * 0.5;
          final cy = (lly + ury) * 0.5;
          final rotLlx = cx - bbW * 0.5;
          final rotLly = cy - bbH * 0.5;
          final rotUrx = cx + bbW * 0.5;
          final rotUry = cy + bbH * 0.5;

          final ca = annot.opacity.toStringAsFixed(2);
          final bmName = annot.blendMode.pdfExtGStateName;
          final tx = bbW * 0.5;
          final ty = bbH * 0.5;
          final hw = w * 0.5;
          final hh = h * 0.5;
          final apContent =
              'q\n/GS1 gs\n1 0 0 1 ${tx.toStringAsFixed(3)} ${ty.toStringAsFixed(3)} cm\n${cosA.toStringAsFixed(5)} ${sinA.toStringAsFixed(5)} ${(-sinA).toStringAsFixed(5)} ${cosA.toStringAsFixed(5)} 0 0 cm\n${w.toStringAsFixed(3)} 0 0 ${h.toStringAsFixed(3)} ${(-hw).toStringAsFixed(3)} ${(-hh).toStringAsFixed(3)} cm\n/Im1 Do\nQ\n';

          updatedEntries[apObjNum] = doc.bytes.length + builder.length;
          writeAscii('''$apObjNum 0 obj
<<
  /Type /XObject
  /Subtype /Form
  /FormType 1
  /BBox [0 0 ${bbW.toStringAsFixed(2)} ${bbH.toStringAsFixed(2)}]
  /Matrix [1 0 0 1 0 0]
  /Resources <<
    /ExtGState <<
      /GS1 <<
        /Type /ExtGState
        /BM $bmName
        /CA $ca
        /ca $ca
      >>
    >>
    /XObject <<
      /Im1 $imgObjNum 0 R
    >>
  >>
  /Length ${apContent.length}
>>
stream
${apContent}endstream
endobj
''');

          final rectStr =
              '${rotLlx.toStringAsFixed(2)} ${rotLly.toStringAsFixed(2)} ${rotUrx.toStringAsFixed(2)} ${rotUry.toStringAsFixed(2)}';
          final metaEncoded = _encodeCesiumMeta({
            'k': 'st',
            'cs': 1,
            'sid': annot.stampId,
            'bm': annot.blendMode.name,
            'o': annot.opacity,
            'rot': annot.rotation,
            'rl': annot.pdfRect.left,
            'rb': annot.pdfRect.bottom,
            'rr': annot.pdfRect.right,
            'rt': annot.pdfRect.top,
            't': annot.createdAt.millisecondsSinceEpoch,
          });
          final createdDate = annot.createdAt.millisecondsSinceEpoch > 0
              ? _formatPdfDate(annot.createdAt)
              : nowPdfDate;

          updatedEntries[annotObjNum] = doc.bytes.length + builder.length;
          writeAscii('''$annotObjNum 0 obj
<<
  /Type /Annot
  /Subtype /Stamp
  /NM (cesium_${annot.id})
  /CesiumMeta ($metaEncoded)
$authorLine  /CreationDate ($createdDate)
  /M ($nowPdfDate)
  /P $pageObjNum 0 R
  /Rect [$rectStr]
  /F 4
  /CA $ca
  /AP << /N $apObjNum 0 R >>
>>
endobj
''');
          finalRefs.add('$annotObjNum 0 R');
          continue;
        }

        final r = (annot.color.red / 255.0).toStringAsFixed(3);
        final g = (annot.color.green / 255.0).toStringAsFixed(3);
        final b = (annot.color.blue / 255.0).toStringAsFixed(3);
        final ca = annot.opacity.toStringAsFixed(2);
        final bmName = annot.blendMode.pdfExtGStateName;
        final useOverlayBoost =
            annot.overlayBoost && annot.blendMode == AnnotationBlendMode.lighten;

        final String apContent;
        final String gsEntries;
        if (annot.isFilled) {
          final rectCmd =
              '$r $g $b rg\n0 0 ${w.toStringAsFixed(2)} ${h.toStringAsFixed(2)} re\nf\n';
          apContent = useOverlayBoost
              ? 'q\n/GS1 gs\n${rectCmd}Q\nq\n/GS2 gs\n${rectCmd}Q\n'
              : 'q\n/GS1 gs\n${rectCmd}Q\n';
        } else {
          final sw = annot.strokeWidth
              .clamp(0.5, math.max(0.5, math.min(w, h) / 2))
              .toDouble();
          final inset = sw / 2.0;
          final rectCmd =
              '$r $g $b RG\n${sw.toStringAsFixed(2)} w\n${inset.toStringAsFixed(2)} ${inset.toStringAsFixed(2)} ${(w - sw).toStringAsFixed(2)} ${(h - sw).toStringAsFixed(2)} re\nS\n';
          apContent = useOverlayBoost
              ? 'q\n/GS1 gs\n${rectCmd}Q\nq\n/GS2 gs\n${rectCmd}Q\n'
              : 'q\n/GS1 gs\n${rectCmd}Q\n';
        }

        gsEntries = useOverlayBoost
            ? '''      /GS1 <<
        /Type /ExtGState
        /BM $bmName
        /CA $ca
        /ca $ca
      >>
      /GS2 <<
        /Type /ExtGState
        /BM /Overlay
        /CA $ca
        /ca $ca
      >>'''
            : '''      /GS1 <<
        /Type /ExtGState
        /BM $bmName
        /CA $ca
        /ca $ca
      >>''';

        updatedEntries[apObjNum] = doc.bytes.length + builder.length;
        writeAscii('''$apObjNum 0 obj
<<
  /Type /XObject
  /Subtype /Form
  /FormType 1
  /BBox [0 0 ${w.toStringAsFixed(2)} ${h.toStringAsFixed(2)}]
  /Matrix [1 0 0 1 0 0]
  /Resources <<
    /ExtGState <<
$gsEntries
    >>
  >>
  /Length ${apContent.length}
>>
stream
${apContent}endstream
endobj
''');

        final rectStr =
            '${llx.toStringAsFixed(2)} ${lly.toStringAsFixed(2)} ${urx.toStringAsFixed(2)} ${ury.toStringAsFixed(2)}';
        final borderW = annot.isFilled ? '0' : annot.strokeWidth.toStringAsFixed(1);
        final metaEncoded = _encodeCesiumMeta({
          'k': 'sq',
          'cs': 1,
          'type': annot.type.name,
          'bm': annot.blendMode.name,
          if (annot.overlayBoost) 'ob': true,
          'f': annot.isFilled,
          'sw': annot.strokeWidth,
          'c': annot.color.value,
          'o': annot.opacity,
          't': annot.createdAt.millisecondsSinceEpoch,
        });

        final createdDate = annot.createdAt.millisecondsSinceEpoch > 0
            ? _formatPdfDate(annot.createdAt)
            : nowPdfDate;

        updatedEntries[annotObjNum] = doc.bytes.length + builder.length;
        writeAscii('''$annotObjNum 0 obj
<<
  /Type /Annot
  /Subtype /Square
  /NM (cesium_${annot.id})
  /CesiumMeta ($metaEncoded)
$authorLine  /CreationDate ($createdDate)
  /M ($nowPdfDate)
  /P $pageObjNum 0 R
  /Rect [$rectStr]
  /C [$r $g $b]
  ${annot.isFilled ? '/IC [$r $g $b]' : ''}
  /CA $ca
  /F 4
  /BS << /W $borderW /S /S >>
  /AP << /N $apObjNum 0 R >>
>>
endobj
''');

        finalRefs.add('$annotObjNum 0 R');
      }

      // إضافة ضربات القلم الحر الجديدة مجمّعة بذكاء في كائنات /Ink متماسكة
      final pendingStrokes = (strokesByPage[pageNumber] ?? const <InkStroke>[])
          .where((s) =>
              !alreadyEmbeddedIds.contains(s.id) &&
              !deletedIds.contains(s.id) &&
              s.points.isNotEmpty)
          .toList();

      final groupedStrokes = _groupInkStrokesForExport(pendingStrokes);

      for (final group in groupedStrokes) {
        if (group.isEmpty) continue;
        pageModified = true;

        final pdfGroup = pageGeom.isIdentity
            ? group
            : group
                .map(
                  (s) => InkStroke(
                    id: s.id,
                    pageNumber: s.pageNumber,
                    brushType: s.brushType,
                    points: s.points
                        .map((pt) {
                          final pp = pageGeom.appToPdf(Offset(pt.x, pt.y));
                          return pt.copyWith(x: pp.dx, y: pp.dy);
                        })
                        .toList(growable: false),
                    color: s.color,
                    strokeWidth: s.strokeWidth,
                    opacity: s.opacity,
                    blendMode: s.blendMode,
                    boundingBox: s.boundingBox,
                    groupId: s.groupId,
                    lineStyle: s.lineStyle,
                    dashLength: s.dashLength,
                    dashGap: s.dashGap,
                    arrowStart: s.arrowStart,
                    arrowEnd: s.arrowEnd,
                  ),
                )
                .toList(growable: false);

        final apObjNum = nextObjNum++;
        final annotObjNum = nextObjNum++;

        double minX = double.infinity;
        double maxX = double.negativeInfinity;
        double minY = double.infinity;
        double maxY = double.negativeInfinity;
        double maxStrokeW = 1.0;

        for (final stroke in pdfGroup) {
          maxStrokeW = math.max(maxStrokeW, stroke.strokeWidth);
          for (final pt in stroke.points) {
            minX = math.min(minX, pt.x);
            maxX = math.max(maxX, pt.x);
            minY = math.min(minY, pt.y);
            maxY = math.max(maxY, pt.y);
          }
        }

        final primary = pdfGroup.first;
        final hasArrow = pdfGroup.any((s) => s.arrowStart || s.arrowEnd);
        final arrowPad =
            hasArrow ? math.max(10.0, maxStrokeW * 4.5) * 0.6 : 0.0;
        final pad = math.max(2.0, math.max(maxStrokeW, arrowPad));
        final llx = minX - pad;
        final lly = minY - pad;
        final urx = maxX + pad;
        final ury = maxY + pad;
        final w = math.max(2.0, urx - llx);
        final h = math.max(2.0, ury - lly);

        final r = (primary.color.red / 255.0).toStringAsFixed(3);
        final g = (primary.color.green / 255.0).toStringAsFixed(3);
        final b = (primary.color.blue / 255.0).toStringAsFixed(3);
        final ca = primary.opacity.toStringAsFixed(2);
        final bmName = pdfGroup.every((s) => s.blendMode == BlendMode.multiply)
            ? '/Multiply'
            : '/Normal';

        final apContent = pdfGroup
            .map(
              (stroke) => _buildInkAppearanceContent(
                stroke: stroke,
                originX: llx,
                originY: lly,
                r: (stroke.color.red / 255.0).toStringAsFixed(3),
                g: (stroke.color.green / 255.0).toStringAsFixed(3),
                b: (stroke.color.blue / 255.0).toStringAsFixed(3),
              ),
            )
            .join('\n');

        updatedEntries[apObjNum] = doc.bytes.length + builder.length;
        writeAscii('''$apObjNum 0 obj
<<
  /Type /XObject
  /Subtype /Form
  /FormType 1
  /BBox [0 0 ${w.toStringAsFixed(2)} ${h.toStringAsFixed(2)}]
  /Matrix [1 0 0 1 0 0]
  /Resources <<
    /ExtGState <<
      /GS1 <<
        /Type /ExtGState
        /BM $bmName
        /CA $ca
        /ca $ca
      >>
    >>
  >>
  /Length ${apContent.length}
>>
stream
${apContent}endstream
endobj
''');

        final rectStr =
            '${llx.toStringAsFixed(2)} ${lly.toStringAsFixed(2)} ${urx.toStringAsFixed(2)} ${ury.toStringAsFixed(2)}';
        final inkListStr = pdfGroup
            .map(
              (stroke) =>
                  '[ ${stroke.points.map((p) => '${p.x.toStringAsFixed(2)} ${p.y.toStringAsFixed(2)}').join(' ')} ]',
            )
            .join(' ');

        final String nmValue;
        final String metaEncoded;

        if (pdfGroup.length == 1) {
          final stroke = primary;
          nmValue = 'cesium_${stroke.id}';
          final hasCustomPressure =
              stroke.points.any((p) => (p.pressure - 0.5).abs() > 0.01);
          final inkMeta = <String, dynamic>{
            'k': 'ink',
            'cs': 1,
            'br': stroke.brushType.name,
            'c': stroke.color.value,
            'o': stroke.opacity,
            'sw': stroke.strokeWidth,
            'bm': stroke.blendMode.index,
          };
          if (hasCustomPressure) {
            inkMeta['pr'] = stroke.points
                .map((p) => (p.pressure * 100.0).round().clamp(0, 100).toInt())
                .toList();
          }
          if (stroke.lineStyle != StrokeLineStyle.solid) {
            inkMeta['ls'] = stroke.lineStyle.name;
            inkMeta['dl'] = stroke.dashLength;
            inkMeta['dg'] = stroke.dashGap;
          }
          if (stroke.arrowStart) inkMeta['as'] = true;
          if (stroke.arrowEnd) inkMeta['ae'] = true;
          metaEncoded = _encodeCesiumMeta(inkMeta);
        } else {
          final gid = primary.groupId ?? primary.id;
          nmValue = 'cesium_grp_$gid';
          final items = pdfGroup.map((stroke) {
            final hasCustomPressure =
                stroke.points.any((p) => (p.pressure - 0.5).abs() > 0.01);
            final item = <String, dynamic>{
              'id': stroke.id,
              'br': stroke.brushType.name,
              'c': stroke.color.value,
              'o': stroke.opacity,
              'sw': stroke.strokeWidth,
              'bm': stroke.blendMode.index,
            };
            if (hasCustomPressure) {
              item['pr'] = stroke.points
                  .map((p) => (p.pressure * 100.0).round().clamp(0, 100).toInt())
                  .toList();
            }
            if (stroke.lineStyle != StrokeLineStyle.solid) {
              item['ls'] = stroke.lineStyle.name;
              item['dl'] = stroke.dashLength;
              item['dg'] = stroke.dashGap;
            }
            if (stroke.arrowStart) item['as'] = true;
            if (stroke.arrowEnd) item['ae'] = true;
            return item;
          }).toList();
          metaEncoded = _encodeCesiumMeta({
            'k': 'ink_grp',
            'cs': 1,
            'gid': gid,
            'items': items,
          });
        }

        updatedEntries[annotObjNum] = doc.bytes.length + builder.length;
        writeAscii('''$annotObjNum 0 obj
<<
  /Type /Annot
  /Subtype /Ink
  /NM ($nmValue)
  /CesiumMeta ($metaEncoded)
$authorLine  /CreationDate ($nowPdfDate)
  /M ($nowPdfDate)
  /P $pageObjNum 0 R
  /Rect [$rectStr]
  /InkList [ $inkListStr ]
  /C [$r $g $b]
  /CA $ca
  /F 4
  /BS << /W ${primary.strokeWidth.toStringAsFixed(1)} /S /S >>
  /AP << /N $apObjNum 0 R >>
>>
endobj
''');

        finalRefs.add('$annotObjNum 0 R');
      }

      if (pageModified) {
        final updatedPageBody = _replacePageAnnots(pageBody, finalRefs);
        if (updatedPageBody == null) continue;
        anyPageModified = true;

        updatedEntries[pageObjNum] = doc.bytes.length + builder.length;
        writeAscii('$pageObjNum 0 obj\n$updatedPageBody\nendobj\n');
      }
    }

    if (!anyPageModified || updatedEntries.isEmpty) {
      return null;
    }

    final xrefStart = doc.bytes.length + builder.length;
    final infoLine = doc.infoObjNum != null ? '  /Info ${doc.infoObjNum} 0 R\n' : '';
    final idLine = doc.idArrayRaw != null ? '  /ID ${doc.idArrayRaw}\n' : '';

    if (doc.lastSectionIsXRefStream) {
      // كتابة /Type /XRef Stream متوافق مع PDF 1.5+
      final xrefObjNum = nextObjNum++;
      updatedEntries[xrefObjNum] = xrefStart;

      final sortedIds = updatedEntries.keys.toList()..sort();
      final List<int> indexPairs = [];
      final rawXrefData = BytesBuilder(copy: false);

      int i = 0;
      while (i < sortedIds.length) {
        final startId = sortedIds[i];
        int count = 1;
        while (i + count < sortedIds.length && sortedIds[i + count] == startId + count) {
          count++;
        }
        indexPairs.add(startId);
        indexPairs.add(count);

        for (int k = 0; k < count; k++) {
          final offset = updatedEntries[startId + k]!;
          // W = [1 8 2] -> type=1 (1 byte), offset (8 bytes big-endian), gen=0 (2 bytes)
          rawXrefData.addByte(1);
          final bd = ByteData(8)..setUint64(0, offset, Endian.big);
          rawXrefData.add(bd.buffer.asUint8List());
          rawXrefData.addByte(0);
          rawXrefData.addByte(0);
        }
        i += count;
      }

      final compressedXref = Uint8List.fromList(zlib.encode(rawXrefData.toBytes()));
      final indexStr = indexPairs.join(' ');

      writeAscii('''$xrefObjNum 0 obj
<<
  /Type /XRef
  /Size $nextObjNum
  /Root ${doc.rootObjNum} 0 R
$infoLine$idLine  /Prev ${doc.lastStartXref}
  /W [1 8 2]
  /Index [$indexStr]
  /Filter /FlateDecode
  /Length ${compressedXref.length}
>>
stream
''');
      builder.add(compressedXref);
      writeAscii('''
endstream
endobj
startxref
$xrefStart
%%EOF
''');
    } else {
      // كتابة Classic xref table + trailer
      writeAscii('xref\n');
      final sortedIds = updatedEntries.keys.toList()..sort();
      int i = 0;
      while (i < sortedIds.length) {
        final startId = sortedIds[i];
        int count = 1;
        while (i + count < sortedIds.length && sortedIds[i + count] == startId + count) {
          count++;
        }
        writeAscii('$startId $count\n');
        for (int k = 0; k < count; k++) {
          final paddedOffset = updatedEntries[startId + k]!.toString().padLeft(10, '0');
          writeAscii('$paddedOffset 00000 n \n');
        }
        i += count;
      }

      writeAscii('''trailer
<<
  /Size $nextObjNum
  /Root ${doc.rootObjNum} 0 R
$infoLine$idLine  /Prev ${doc.lastStartXref}
>>
startxref
$xrefStart
%%EOF
''');
    }

    return builder.toBytes();
  }

  /// رسم رأس سهم مصمت بشكل رأس الحربة داخل محتوى PDF
  static void _writePdfSpearhead(
    StringBuffer sb,
    Offset tip,
    Offset from,
    double strokeWidth,
  ) {
    final dx = tip.dx - from.dx;
    final dy = tip.dy - from.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist < 1e-3) return;
    final ux = dx / dist;
    final uy = dy / dist;
    final px = -uy;
    final py = ux;

    final len = math.max(10.0, strokeWidth * 4.5);
    final hw = len * 0.44;
    final notch = len * 0.72;

    final left = Offset(tip.dx - ux * len + px * hw, tip.dy - uy * len + py * hw);
    final back = Offset(tip.dx - ux * notch, tip.dy - uy * notch);
    final right = Offset(tip.dx - ux * len - px * hw, tip.dy - uy * len - py * hw);

    sb.writeln('${tip.dx.toStringAsFixed(2)} ${tip.dy.toStringAsFixed(2)} m');
    sb.writeln('${left.dx.toStringAsFixed(2)} ${left.dy.toStringAsFixed(2)} l');
    sb.writeln('${back.dx.toStringAsFixed(2)} ${back.dy.toStringAsFixed(2)} l');
    sb.writeln('${right.dx.toStringAsFixed(2)} ${right.dy.toStringAsFixed(2)} l');
    sb.writeln('h\nf');
  }

  /// تقصير قائمة نقاط خط الـ PDF عند الطرف الذي يحمل رأس حربة حتى لا يبرز الخط خارج الطرف المدبب
  static List<Offset> _trimPdfPolyline(
    List<Offset> pts, {
    required double trimStart,
    required double trimEnd,
  }) {
    if (pts.length < 2 || (trimStart <= 0 && trimEnd <= 0)) return pts;
    double totalLen = 0.0;
    for (int i = 0; i < pts.length - 1; i++) {
      totalLen += (pts[i + 1] - pts[i]).distance;
    }
    if (trimStart + trimEnd >= totalLen) return const [];

    final startTarget = trimStart;
    final endTarget = totalLen - trimEnd;
    final out = <Offset>[];
    double acc = 0.0;
    for (int i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      final segLen = (b - a).distance;
      final segStart = acc;
      final segEnd = acc + segLen;
      acc = segEnd;
      if (segLen < 1e-6 || segEnd < startTarget || segStart > endTarget) {
        continue;
      }
      final t0 = ((startTarget - segStart) / segLen).clamp(0.0, 1.0);
      final t1 = ((endTarget - segStart) / segLen).clamp(0.0, 1.0);
      final p0 = Offset(a.dx + (b.dx - a.dx) * t0, a.dy + (b.dy - a.dy) * t0);
      final p1 = Offset(a.dx + (b.dx - a.dx) * t1, a.dy + (b.dy - a.dy) * t1);
      if (out.isEmpty || (out.last - p0).distance > 1e-4) {
        out.add(p0);
      }
      if ((out.last - p1).distance > 1e-4) {
        out.add(p1);
      }
    }
    return out.length >= 2 ? out : const [];
  }

  /// توليد مسار الحبر المتغير السماكة داخل الـ Form XObject ليظهر مطابقاً للوحة الرسم في جميع القارئات
  static String _buildInkAppearanceContent({
    required InkStroke stroke,
    required double originX,
    required double originY,
    required String r,
    required String g,
    required String b,
  }) {
    final pts = stroke.points;

    // للقلم العادي (BrushType.ballpoint): مسار خط مركزي متجانس السُمك مطابق 100% لشاشة الرسم
    if (stroke.brushType == BrushType.ballpoint && pts.length >= 2) {
      final dashCmd = stroke.lineStyle == StrokeLineStyle.solid
          ? ''
          : '[${(stroke.lineStyle == StrokeLineStyle.dotted ? 0.01 : stroke.dashLength).toStringAsFixed(2)} ${(stroke.dashGap + stroke.strokeWidth).toStringAsFixed(2)}] 0 d\n';
      final sb = StringBuffer(
        'q\n/GS1 gs\n$r $g $b RG\n${stroke.strokeWidth.toStringAsFixed(2)} w\n1 J\n1 j\n$dashCmd',
      );
      final rawPts = pts
          .map((p) => Offset(p.x - originX, p.y - originY))
          .toList(growable: false);
      final notch = math.max(10.0, stroke.strokeWidth * 4.5) * 0.72;
      final drawPts = (stroke.arrowStart || stroke.arrowEnd)
          ? _trimPdfPolyline(
              rawPts,
              trimStart: stroke.arrowStart ? notch : 0.0,
              trimEnd: stroke.arrowEnd ? notch : 0.0,
            )
          : rawPts;

      if (drawPts.length >= 2) {
        Offset prevStart = drawPts.first;
        sb.writeln('${prevStart.dx.toStringAsFixed(2)} ${prevStart.dy.toStringAsFixed(2)} m');

        for (int i = 0; i < drawPts.length - 1; i++) {
          final p0 = drawPts[i];
          final p1 = drawPts[i + 1];
          final mid = Offset((p0.dx + p1.dx) * 0.5, (p0.dy + p1.dy) * 0.5);
          final cp1 = prevStart + (p0 - prevStart) * (2.0 / 3.0);
          final cp2 = mid + (p0 - mid) * (2.0 / 3.0);
          sb.writeln(
            '${cp1.dx.toStringAsFixed(2)} ${cp1.dy.toStringAsFixed(2)} ${cp2.dx.toStringAsFixed(2)} ${cp2.dy.toStringAsFixed(2)} ${mid.dx.toStringAsFixed(2)} ${mid.dy.toStringAsFixed(2)} c',
          );
          prevStart = mid;
        }

        final last = drawPts.last;
        sb.writeln('${last.dx.toStringAsFixed(2)} ${last.dy.toStringAsFixed(2)} l\nS');
      }
      if (stroke.arrowStart || stroke.arrowEnd) {
        sb.writeln('$r $g $b rg');
        if (stroke.arrowStart) {
          final tip = rawPts.first;
          final from = rawPts[1];
          _writePdfSpearhead(sb, tip, from, stroke.strokeWidth);
        }
        if (stroke.arrowEnd) {
          final tip = rawPts.last;
          final from = rawPts[rawPts.length - 2];
          _writePdfSpearhead(sb, tip, from, stroke.strokeWidth);
        }
      }
      sb.writeln('Q');
      return sb.toString();
    }

    final sb = StringBuffer('q\n/GS1 gs\n$r $g $b rg\n');

    final outline = StrokeGenerator.generateOutlinePoints(
      points: pts,
      brushType: stroke.brushType,
      baseStrokeWidth: stroke.strokeWidth,
      scale: 1.0,
    );

    if (outline.length < 3) {
      final cx = pts.first.x - originX;
      final cy = pts.first.y - originY;
      final radius = math.max(0.5, (stroke.strokeWidth * (0.5 + pts.first.pressure * 0.5)) / 2.0);
      const k = 0.5522847498;
      final kr = radius * k;
      sb.writeln('${(cx + radius).toStringAsFixed(2)} ${cy.toStringAsFixed(2)} m');
      sb.writeln(
        '${(cx + radius).toStringAsFixed(2)} ${(cy + kr).toStringAsFixed(2)} ${(cx + kr).toStringAsFixed(2)} ${(cy + radius).toStringAsFixed(2)} ${cx.toStringAsFixed(2)} ${(cy + radius).toStringAsFixed(2)} c',
      );
      sb.writeln(
        '${(cx - kr).toStringAsFixed(2)} ${(cy + radius).toStringAsFixed(2)} ${(cx - radius).toStringAsFixed(2)} ${(cy + kr).toStringAsFixed(2)} ${(cx - radius).toStringAsFixed(2)} ${cy.toStringAsFixed(2)} c',
      );
      sb.writeln(
        '${(cx - radius).toStringAsFixed(2)} ${(cy - kr).toStringAsFixed(2)} ${(cx - kr).toStringAsFixed(2)} ${(cy - radius).toStringAsFixed(2)} ${cx.toStringAsFixed(2)} ${(cy - radius).toStringAsFixed(2)} c',
      );
      sb.writeln(
        '${(cx + kr).toStringAsFixed(2)} ${(cy - radius).toStringAsFixed(2)} ${(cx + radius).toStringAsFixed(2)} ${(cy - kr).toStringAsFixed(2)} ${(cx + radius).toStringAsFixed(2)} ${cy.toStringAsFixed(2)} c',
      );
      sb.writeln('h\nf\nQ');
      return sb.toString();
    }

    Offset ptAt(int idx) {
      final o = outline[idx % outline.length];
      return Offset(o.dx - originX, o.dy - originY);
    }

    final firstP0 = ptAt(0);
    final firstP1 = ptAt(1);
    Offset prevStart = Offset((firstP0.dx + firstP1.dx) * 0.5, (firstP0.dy + firstP1.dy) * 0.5);
    sb.writeln('${prevStart.dx.toStringAsFixed(2)} ${prevStart.dy.toStringAsFixed(2)} m');

    for (int i = 1; i <= outline.length; i++) {
      final p0 = ptAt(i);
      final p1 = ptAt(i + 1);
      final mid = Offset((p0.dx + p1.dx) * 0.5, (p0.dy + p1.dy) * 0.5);
      final cp1 = prevStart + (p0 - prevStart) * (2.0 / 3.0);
      final cp2 = mid + (p0 - mid) * (2.0 / 3.0);
      sb.writeln(
        '${cp1.dx.toStringAsFixed(2)} ${cp1.dy.toStringAsFixed(2)} ${cp2.dx.toStringAsFixed(2)} ${cp2.dy.toStringAsFixed(2)} ${mid.dx.toStringAsFixed(2)} ${mid.dy.toStringAsFixed(2)} c',
      );
      prevStart = mid;
    }

    sb.writeln('h\nf\nQ');
    return sb.toString();
  }

  static String? _replacePageAnnots(String pageBody, List<String> finalRefs) {
    final annotsSpan = _extractTopLevelKeySpan(pageBody, 'Annots');
    final newAnnotsEntry = finalRefs.isEmpty ? '' : '/Annots [${finalRefs.join(' ')}]';

    if (annotsSpan != null) {
      final before = pageBody.substring(0, annotsSpan.keyStart);
      final after = pageBody.substring(annotsSpan.valueEnd);
      if (newAnnotsEntry.isEmpty) {
        return '$before$after';
      }
      return '$before$newAnnotsEntry$after';
    }

    if (newAnnotsEntry.isEmpty) return pageBody;

    final insertPos = pageBody.lastIndexOf('>>');
    if (insertPos == -1) return null;
    return '${pageBody.substring(0, insertPos)}  $newAnnotsEntry\n${pageBody.substring(insertPos)}';
  }

  // ---------------------------------------------------------------------------
  // أدوات ترميز وقراءة بيانات تعليقات CAESIUM وخصائص PDF القياسية
  // ---------------------------------------------------------------------------

  static String _encodeCesiumMeta(Map<String, dynamic> meta) {
    return base64Url.encode(utf8.encode(jsonEncode(meta))).replaceAll('=', '');
  }

  static Rect _computeInkBoundingBox(List<InkPoint> points, double strokeWidth) {
    if (points.isEmpty) return Rect.zero;
    double minX = points.first.x;
    double maxX = points.first.x;
    double minY = points.first.y;
    double maxY = points.first.y;
    for (final pt in points) {
      minX = math.min(minX, pt.x);
      maxX = math.max(maxX, pt.x);
      minY = math.min(minY, pt.y);
      maxY = math.max(maxY, pt.y);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY).inflate(strokeWidth);
  }

  static Rect? _readPdfRect(_ParsedPdfDocument doc, String annotBody) {
    final span = _extractTopLevelKeySpan(annotBody, 'Rect');
    if (span == null) return null;
    String arrayText = span.value.trim();
    if (!arrayText.startsWith('[')) {
      final refMatch = RegExp(r'^(\d+)\s+\d+\s+R$').firstMatch(arrayText);
      if (refMatch != null) {
        arrayText = _readObjectBody(doc, int.parse(refMatch.group(1)!)) ?? '';
      }
    }
    final nums = _pdfNumRegex
        .allMatches(arrayText)
        .map((m) => double.tryParse(m.group(0)!))
        .whereType<double>()
        .toList();
    if (nums.length < 4) return null;
    return Rect.fromLTRB(
      math.min(nums[0], nums[2]),
      math.min(nums[1], nums[3]),
      math.max(nums[0], nums[2]),
      math.max(nums[1], nums[3]),
    );
  }

  /// قراءة /CropBox (أو /MediaBox) و /Rotate الموروثين للصفحة وفق معيار ISO 32000-1
  static _PdfPageGeometry _readPageGeometry(
    _ParsedPdfDocument doc,
    int pageObjNum,
  ) {
    List<double>? cropNums;
    List<double>? mediaNums;
    int? rotateDeg;

    final visited = <int>{};
    int? current = pageObjNum;
    for (int depth = 0; depth < 20 && current != null; depth++) {
      if (!visited.add(current)) break;
      final body = _readObjectBody(doc, current);
      if (body == null) break;

      cropNums ??= _readPdfBoxNums(doc, body, 'CropBox');
      mediaNums ??= _readPdfBoxNums(doc, body, 'MediaBox');
      if (rotateDeg == null) {
        final rotSpan = _extractTopLevelKeySpan(body, 'Rotate');
        if (rotSpan != null) {
          final parsed = int.tryParse(rotSpan.value.trim());
          if (parsed != null) {
            rotateDeg = ((parsed % 360) + 360) % 360;
          }
        }
      }

      if (cropNums != null && mediaNums != null && rotateDeg != null) break;

      final parentSpan = _extractTopLevelKeySpan(body, 'Parent');
      if (parentSpan == null) break;
      final parentRef =
          RegExp(r'^(\d+)\s+\d+\s+R$').firstMatch(parentSpan.value.trim());
      current = parentRef != null ? int.parse(parentRef.group(1)!) : null;
    }

    double llx = 0.0;
    double lly = 0.0;
    double urx = 0.0;
    double ury = 0.0;

    if (cropNums != null && mediaNums != null) {
      llx = math.max(cropNums[0], mediaNums[0]);
      lly = math.max(cropNums[1], mediaNums[1]);
      urx = math.min(cropNums[2], mediaNums[2]);
      ury = math.min(cropNums[3], mediaNums[3]);
      if (urx <= llx || ury <= lly) {
        llx = mediaNums[0];
        lly = mediaNums[1];
        urx = mediaNums[2];
        ury = mediaNums[3];
      }
    } else if (cropNums != null) {
      llx = cropNums[0];
      lly = cropNums[1];
      urx = cropNums[2];
      ury = cropNums[3];
    } else if (mediaNums != null) {
      llx = mediaNums[0];
      lly = mediaNums[1];
      urx = mediaNums[2];
      ury = mediaNums[3];
    }

    final rot = (rotateDeg == 90 || rotateDeg == 180 || rotateDeg == 270)
        ? rotateDeg!
        : 0;

    if (urx <= llx || ury <= lly) {
      return const _PdfPageGeometry.identity();
    }

    return _PdfPageGeometry(
      llx: llx,
      lly: lly,
      urx: urx,
      ury: ury,
      rotate: rot,
    );
  }

  static List<double>? _readPdfBoxNums(
    _ParsedPdfDocument doc,
    String dictBody,
    String key,
  ) {
    final span = _extractTopLevelKeySpan(dictBody, key);
    if (span == null) return null;
    String arrayText = span.value.trim();
    if (!arrayText.startsWith('[')) {
      final refMatch = RegExp(r'^(\d+)\s+\d+\s+R$').firstMatch(arrayText);
      if (refMatch != null) {
        arrayText = _readObjectBody(doc, int.parse(refMatch.group(1)!)) ?? '';
      }
    }
    final nums = _pdfNumRegex
        .allMatches(arrayText)
        .map((m) => double.tryParse(m.group(0)!))
        .whereType<double>()
        .toList();
    if (nums.length < 4) return null;
    return [
      math.min(nums[0], nums[2]),
      math.min(nums[1], nums[3]),
      math.max(nums[0], nums[2]),
      math.max(nums[1], nums[3]),
    ];
  }

  /// استخراج معرفات الضربات الأعضاء داخل تعليق مجموعة `/Ink` محفوظ بـ `ink_grp`
  static Set<String>? _readCesiumGroupMemberIds(String annotBody) {
    final metaMatch = _cesiumMetaRegex.firstMatch(annotBody);
    if (metaMatch == null) return null;
    try {
      var encoded = metaMatch.group(1)!;
      final padLen = (4 - (encoded.length % 4)) % 4;
      if (padLen > 0) {
        encoded = '$encoded${'=' * padLen}';
      }
      final decoded = jsonDecode(utf8.decode(base64Url.decode(encoded)));
      if (decoded is! Map<String, dynamic> || decoded['k'] != 'ink_grp') {
        return null;
      }
      final items = decoded['items'];
      if (items is! List) return null;
      final ids = <String>{};
      for (final item in items) {
        if (item is Map<String, dynamic>) {
          final id = item['id'];
          if (id is String && id.isNotEmpty) ids.add(id);
        }
      }
      return ids;
    } catch (_) {
      return null;
    }
  }

  /// تجميع ضربات القلم في كائنات `/Ink` متماسكة (يدوياً عبر `groupId` ثم تلقائياً حسب التقارب واللون)
  static List<List<InkStroke>> _groupInkStrokesForExport(
    List<InkStroke> strokes,
  ) {
    if (strokes.isEmpty) return const [];

    final manualGroups = <String, List<InkStroke>>{};
    final ungrouped = <InkStroke>[];

    for (final s in strokes) {
      if (s.groupId != null && s.groupId!.isNotEmpty) {
        manualGroups.putIfAbsent(s.groupId!, () => []).add(s);
      } else {
        ungrouped.add(s);
      }
    }

    final result = <List<InkStroke>>[...manualGroups.values];
    if (ungrouped.isEmpty) return result;

    // تجميع تلقائي ذكي للضربات غير المجمّعة يدوياً:
    // نفس اللون ونفس وضع المزج وشفافية متقاربة ومستطيلات محيطة متقاربة (مثل حروف ونقط الكلمة الواحدة)
    const double proximityGap = 28.0;
    final n = ungrouped.length;
    final parent = List<int>.generate(n, (i) => i);

    int find(int x) {
      while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
      }
      return x;
    }

    void union(int a, int b) {
      final ra = find(a);
      final rb = find(b);
      if (ra != rb) parent[rb] = ra;
    }

    final expandedBoxes = ungrouped
        .map((s) {
          final b = s.boundingBox;
          return Rect.fromLTRB(
            math.min(b.left, b.right) - proximityGap * 0.5,
            math.min(b.top, b.bottom) - proximityGap * 0.5,
            math.max(b.left, b.right) + proximityGap * 0.5,
            math.max(b.top, b.bottom) + proximityGap * 0.5,
          );
        })
        .toList(growable: false);

    for (int i = 0; i < n; i++) {
      final si = ungrouped[i];
      for (int j = i + 1; j < n; j++) {
        final sj = ungrouped[j];
        if (si.color.value != sj.color.value) continue;
        if (si.blendMode != sj.blendMode) continue;
        if ((si.opacity - sj.opacity).abs() > 0.05) continue;
        if (expandedBoxes[i].overlaps(expandedBoxes[j])) {
          union(i, j);
        }
      }
    }

    final autoClusters = <int, List<InkStroke>>{};
    for (int i = 0; i < n; i++) {
      autoClusters.putIfAbsent(find(i), () => []).add(ungrouped[i]);
    }
    result.addAll(autoClusters.values);
    return result;
  }

  static List<List<({double x, double y})>> _readInkListGroups(
    _ParsedPdfDocument doc,
    String annotBody,
  ) {
    final span = _extractTopLevelKeySpan(annotBody, 'InkList');
    if (span == null) return const [];
    String arrayText = span.value.trim();
    if (!arrayText.startsWith('[')) {
      final refMatch = RegExp(r'^(\d+)\s+\d+\s+R$').firstMatch(arrayText);
      if (refMatch != null) {
        arrayText = _readObjectBody(doc, int.parse(refMatch.group(1)!)) ?? '';
      }
    }
    final groups = <List<({double x, double y})>>[];
    final subArrays = RegExp(r'\[([^\[\]]+)\]').allMatches(arrayText);
    for (final sub in subArrays) {
      final nums = _pdfNumRegex
          .allMatches(sub.group(1)!)
          .map((m) => double.tryParse(m.group(0)!))
          .whereType<double>()
          .toList();
      final pts = <({double x, double y})>[];
      for (int i = 0; i + 1 < nums.length; i += 2) {
        pts.add((x: nums[i], y: nums[i + 1]));
      }
      groups.add(pts);
    }
    return groups;
  }

  static List<({double x, double y})> _readInkListPoints(
    _ParsedPdfDocument doc,
    String annotBody,
  ) {
    final groups = _readInkListGroups(doc, annotBody);
    final points = <({double x, double y})>[];
    for (final g in groups) {
      points.addAll(g);
    }
    return points;
  }

  static Color? _readPdfColor(String annotBody, String keyName) {
    final span = _extractTopLevelKeySpan(annotBody, keyName);
    if (span == null) return null;
    final nums = _pdfNumRegex
        .allMatches(span.value)
        .map((m) => double.tryParse(m.group(0)!))
        .whereType<double>()
        .toList();
    if (nums.length >= 3) {
      final r = (nums[0] * 255.0).round().clamp(0, 255).toInt();
      final g = (nums[1] * 255.0).round().clamp(0, 255).toInt();
      final b = (nums[2] * 255.0).round().clamp(0, 255).toInt();
      return Color.fromARGB(255, r, g, b);
    } else if (nums.length == 1) {
      final gray = (nums[0] * 255.0).round().clamp(0, 255).toInt();
      return Color.fromARGB(255, gray, gray, gray);
    }
    return null;
  }

  static double? _readPdfDouble(String annotBody, String keyName) {
    final span = _extractTopLevelKeySpan(annotBody, keyName);
    if (span == null) return null;
    final match = _pdfNumRegex.firstMatch(span.value);
    return match != null ? double.tryParse(match.group(0)!) : null;
  }

  static double? _readBorderWidth(String annotBody) {
    final bsSpan = _extractTopLevelKeySpan(annotBody, 'BS');
    if (bsSpan == null) return null;
    return _readPdfDouble(bsSpan.value, 'W');
  }

  static ({String? blendMode, double? strokeOpacity, double? fillOpacity})
      _readAppearanceExtGState(_ParsedPdfDocument doc, String annotBody) {
    final apSpan = _extractTopLevelKeySpan(annotBody, 'AP');
    if (apSpan == null) {
      return (blendMode: null, strokeOpacity: null, fillOpacity: null);
    }
    final nSpan = _extractTopLevelKeySpan(apSpan.value, 'N');
    if (nSpan == null) {
      return (blendMode: null, strokeOpacity: null, fillOpacity: null);
    }

    String? resolveDict(String raw) {
      final trimmed = raw.trim();
      final refMatch = RegExp(r'^(\d+)\s+\d+\s+R$').firstMatch(trimmed);
      if (refMatch != null) {
        final body = _readObjectBody(doc, int.parse(refMatch.group(1)!));
        if (body == null) return null;
        final dictStart = body.indexOf('<<');
        return dictStart != -1
            ? (_extractBalancedDict(body, dictStart)?.content ?? body)
            : body;
      }
      return trimmed.startsWith('<<') ? trimmed : null;
    }

    final formDict = resolveDict(nSpan.value);
    if (formDict == null) {
      return (blendMode: null, strokeOpacity: null, fillOpacity: null);
    }

    final searchDicts = <String>[formDict];
    final resSpan = _extractTopLevelKeySpan(formDict, 'Resources');
    if (resSpan != null) {
      final resDict = resolveDict(resSpan.value);
      if (resDict != null) {
        searchDicts.add(resDict);
        final gsSpan = _extractTopLevelKeySpan(resDict, 'ExtGState');
        if (gsSpan != null) {
          final gsDict = resolveDict(gsSpan.value);
          if (gsDict != null) {
            searchDicts.add(gsDict);
            for (final m in RegExp(r'(\d+)\s+\d+\s+R').allMatches(gsDict)) {
              final target = resolveDict(m.group(0)!);
              if (target != null) searchDicts.add(target);
            }
          }
        }
      }
    }

    String? bm;
    double? caStroke;
    double? caFill;
    for (final d in searchDicts) {
      bm ??= RegExp(r'/BM\s*/([A-Za-z]+)').firstMatch(d)?.group(1);
      caStroke ??= _readPdfDouble(d, 'CA');
      caFill ??= _readPdfDouble(d, 'ca');
      if (bm != null && caStroke != null && caFill != null) break;
    }

    return (blendMode: bm, strokeOpacity: caStroke, fillOpacity: caFill);
  }

  static AnnotationBlendMode _annotationBlendModeFromPdfName(String? bmName) {
    switch (bmName) {
      case 'Multiply':
        return AnnotationBlendMode.multiply;
      case 'Screen':
        return AnnotationBlendMode.screen;
      case 'Overlay':
        return AnnotationBlendMode.overlay;
      case 'Lighten':
        return AnnotationBlendMode.lighten;
      case 'Color':
        return AnnotationBlendMode.color;
      case 'Difference':
        return AnnotationBlendMode.difference;
      case 'Normal':
        return AnnotationBlendMode.normal;
      default:
        return AnnotationBlendMode.multiply;
    }
  }

  // ---------------------------------------------------------------------------
  // أدوات مساعدة لقراءة القواميس والمصفوفات في PDF بأمان
  // ---------------------------------------------------------------------------

  static int _skipWhitespace(String text, int pos) {
    while (pos < text.length) {
      final c = text.codeUnitAt(pos);
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C || c == 0x00) {
        pos++;
      } else {
        break;
      }
    }
    return pos;
  }

  static List<int> _parseIntList(String raw) {
    return RegExp(r'-?\d+')
        .allMatches(raw)
        .map((m) => int.parse(m.group(0)!))
        .toList();
  }

  static int _readBigEndianInt(Uint8List data, int offset, int length) {
    int val = 0;
    for (int i = 0; i < length; i++) {
      val = (val << 8) | data[offset + i];
    }
    return val;
  }

  static ({String content, int end})? _extractBalancedDict(String text, int startIdx) {
    if (startIdx + 1 >= text.length ||
        text[startIdx] != '<' ||
        text[startIdx + 1] != '<') {
      return null;
    }
    int depth = 0;
    int parenDepth = 0;
    int i = startIdx;

    while (i < text.length) {
      final ch = text[i];
      if (parenDepth > 0) {
        if (ch == r'\') {
          i += 2;
          continue;
        } else if (ch == '(') {
          parenDepth++;
        } else if (ch == ')') {
          parenDepth--;
        }
        i++;
        continue;
      }

      if (ch == '(') {
        parenDepth = 1;
        i++;
      } else if (ch == '<' && i + 1 < text.length && text[i + 1] == '<') {
        depth++;
        i += 2;
      } else if (ch == '>' && i + 1 < text.length && text[i + 1] == '>') {
        depth--;
        i += 2;
        if (depth == 0) {
          return (content: text.substring(startIdx, i), end: i);
        }
      } else {
        i++;
      }
    }
    return null;
  }

  static ({int keyStart, int valueEnd, String value})? _extractTopLevelKeySpan(
    String dictBody,
    String keyName,
  ) {
    final dictStart = dictBody.indexOf('<<');
    if (dictStart == -1) return null;

    int dictDepth = 0;
    int arrayDepth = 0;
    int parenDepth = 0;
    int i = dictStart;
    final targetKey = '/$keyName';

    while (i < dictBody.length) {
      final ch = dictBody[i];

      if (parenDepth > 0) {
        if (ch == r'\') {
          i += 2;
          continue;
        } else if (ch == '(') {
          parenDepth++;
        } else if (ch == ')') {
          parenDepth--;
        }
        i++;
        continue;
      }

      if (ch == '(') {
        parenDepth = 1;
        i++;
        continue;
      }

      if (ch == '%') {
        while (i < dictBody.length && dictBody[i] != '\n' && dictBody[i] != '\r') {
          i++;
        }
        continue;
      }

      if (ch == '<' && i + 1 < dictBody.length && dictBody[i + 1] == '<') {
        dictDepth++;
        i += 2;
        continue;
      }
      if (ch == '>' && i + 1 < dictBody.length && dictBody[i + 1] == '>') {
        dictDepth--;
        i += 2;
        if (dictDepth <= 0) break;
        continue;
      }
      if (ch == '[') {
        arrayDepth++;
        i++;
        continue;
      }
      if (ch == ']') {
        arrayDepth--;
        i++;
        continue;
      }

      if (dictDepth == 1 && arrayDepth == 0 && ch == '/') {
        if (dictBody.startsWith(targetKey, i)) {
          final afterKey = i + targetKey.length;
          if (afterKey < dictBody.length && _isPdfDelimiterOrSpace(dictBody.codeUnitAt(afterKey))) {
            final valStart = _skipWhitespace(dictBody, afterKey);
            final valEnd = _findValueEnd(dictBody, valStart);
            if (valEnd != null) {
              return (
                keyStart: i,
                valueEnd: valEnd,
                value: dictBody.substring(valStart, valEnd),
              );
            }
          }
        }
      }

      i++;
    }
    return null;
  }

  static bool _isPdfDelimiterOrSpace(int code) {
    return code == 0x20 ||
        code == 0x09 ||
        code == 0x0A ||
        code == 0x0D ||
        code == 0x0C ||
        code == 0x00 ||
        code == 0x2F || // /
        code == 0x5B || // [
        code == 0x5D || // ]
        code == 0x3C || // <
        code == 0x3E || // >
        code == 0x28 || // (
        code == 0x29; // )
  }

  static int? _findValueEnd(String text, int start) {
    if (start >= text.length) return null;
    final ch = text[start];

    if (ch == '[') {
      int depth = 0;
      int paren = 0;
      int i = start;
      while (i < text.length) {
        final c = text[i];
        if (paren > 0) {
          if (c == r'\') {
            i += 2;
            continue;
          } else if (c == '(') {
            paren++;
          } else if (c == ')') {
            paren--;
          }
          i++;
          continue;
        }
        if (c == '(') {
          paren = 1;
        } else if (c == '[') {
          depth++;
        } else if (c == ']') {
          depth--;
          if (depth == 0) return i + 1;
        }
        i++;
      }
      return null;
    }

    if (ch == '<' && start + 1 < text.length && text[start + 1] == '<') {
      return _extractBalancedDict(text, start)?.end;
    }

    if (ch == '<') {
      final close = text.indexOf('>', start + 1);
      return close != -1 ? close + 1 : null;
    }

    if (ch == '(') {
      int paren = 1;
      int i = start + 1;
      while (i < text.length) {
        if (text[i] == r'\') {
          i += 2;
          continue;
        } else if (text[i] == '(') {
          paren++;
        } else if (text[i] == ')') {
          paren--;
          if (paren == 0) return i + 1;
        }
        i++;
      }
      return null;
    }

    // التحقق من مرجع غير مباشر مثل "45 0 R"
    final refMatch = RegExp(r'^\d+\s+\d+\s+R\b').firstMatch(text.substring(start));
    if (refMatch != null) {
      return start + refMatch.end;
    }

    // قيمة مفردة مثل /Name أو رقم أو null
    int i = start;
    if (text[i] == '/') i++;
    while (i < text.length && !_isPdfDelimiterOrSpace(text.codeUnitAt(i))) {
      i++;
    }
    return i;
  }
}
