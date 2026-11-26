import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import '../domain/models/pdf_annotation.dart';
import '../../drawing_engine/domain/models/ink_point.dart';

/// محرك الحفظ التراكمي المباشر في ملف الـ PDF الأصلي (ISO 32000 Incremental Updates)
/// يربط التعليقات الجديدة بمصفوفة `/Annots` الخاصة بكل صفحة وبقاموس `/Root` في الـ `trailer`
/// دون إعادة كتابة الملف، مع تجنب تكرار الكائنات أو إتلاف ملفات الـ XRef المضغوطة.
class PdfIncrementalSaver {
  /// حفظ الإضافات وضربات القلم الجديدة فقط داخل ملف الـ PDF الأصلي
  static Future<bool> saveIncrementalAnnotations({
    required String filePath,
    required List<PdfAnnotation> newAnnotations,
    List<InkStroke> newInkStrokes = const [],
  }) async {
    if (newAnnotations.isEmpty && newInkStrokes.isEmpty) return true;

    final file = File(filePath);
    if (!file.existsSync()) return false;

    try {
      final originalBytes = await file.readAsBytes();
      final pdfText = latin1.decode(originalBytes, allowInvalid: true);

      // تصفية العناصر التي تم حفظها مسبقاً داخل نفس الملف عبر المعرف الفريد /NM
      final pendingAnnots = newAnnotations
          .where((a) => !pdfText.contains('/NM (cesium_${a.id})'))
          .toList();
      final pendingStrokes = newInkStrokes
          .where((s) => !pdfText.contains('/NM (cesium_${s.id})'))
          .toList();

      if (pendingAnnots.isEmpty && pendingStrokes.isEmpty) {
        return true;
      }

      final prevStartXref = _findPreviousStartXref(pdfText);
      if (prevStartXref <= 0 || prevStartXref >= originalBytes.length) {
        return false;
      }

      // التحقق أن الملف يستخدم جدول xref نصي قياسي وليس XRef Stream مضغوطاً
      final xrefHeaderSlice = pdfText.substring(
        prevStartXref,
        (prevStartXref + 32).clamp(0, pdfText.length),
      );
      if (!xrefHeaderSlice.trimLeft().startsWith('xref')) {
        // ملف يستخدم XRef Stream (PDF 1.5+)؛ نتجنب الكتابة النصية لحماية سلامة الملف
        return false;
      }

      final trailerInfo = _parseLastTrailer(pdfText);
      if (trailerInfo == null) return false;

      final pageObjNums = _resolvePageObjectNumbers(pdfText, trailerInfo.rootObjNum);
      if (pageObjNums.isEmpty) return false;

      final updateBytes = _buildIncrementalUpdate(
        pdfText: pdfText,
        startOffset: originalBytes.length,
        prevStartXref: prevStartXref,
        trailerInfo: trailerInfo,
        pageObjNums: pageObjNums,
        annotations: pendingAnnots,
        inkStrokes: pendingStrokes,
      );

      if (updateBytes.isEmpty) return false;

      final raf = await file.open(mode: FileMode.append);
      await raf.writeFrom(updateBytes);
      await raf.flush();
      await raf.close();
      return true;
    } catch (e) {
      debugPrint('PdfIncrementalSaver error: $e');
      return false;
    }
  }

  static int _findPreviousStartXref(String pdfText) {
    final idx = pdfText.lastIndexOf('startxref');
    if (idx == -1) return 0;
    final sub = pdfText.substring(idx + 9).trimLeft();
    final match = RegExp(r'^\d+').firstMatch(sub);
    return match != null ? (int.tryParse(match.group(0)!) ?? 0) : 0;
  }

  static ({int size, int rootObjNum})? _parseLastTrailer(String pdfText) {
    final idx = pdfText.lastIndexOf('trailer');
    if (idx == -1) return null;
    final dictEnd = pdfText.indexOf('>>', idx);
    if (dictEnd == -1) return null;
    final dict = pdfText.substring(idx, dictEnd + 2);

    final sizeMatch = RegExp(r'/Size\s+(\d+)').firstMatch(dict);
    final rootMatch = RegExp(r'/Root\s+(\d+)\s+\d+\s+R').firstMatch(dict);
    if (sizeMatch == null || rootMatch == null) return null;

    return (
      size: int.parse(sizeMatch.group(1)!),
      rootObjNum: int.parse(rootMatch.group(1)!),
    );
  }

  static String? _readObjectBody(String pdfText, int objNum) {
    final pattern = RegExp('(?:^|\\r|\\n)$objNum\\s+0\\s+obj\\b');
    final matches = pattern.allMatches(pdfText).toList();
    if (matches.isEmpty) return null;
    final start = matches.last.end;
    final endObj = pdfText.indexOf('endobj', start);
    if (endObj == -1) return null;
    return pdfText.substring(start, endObj).trim();
  }

  static List<int> _resolvePageObjectNumbers(String pdfText, int rootObjNum) {
    final catalogBody = _readObjectBody(pdfText, rootObjNum);
    if (catalogBody == null) return [];
    final pagesMatch = RegExp(r'/Pages\s+(\d+)\s+\d+\s+R').firstMatch(catalogBody);
    if (pagesMatch == null) return [];
    final pagesObjNum = int.parse(pagesMatch.group(1)!);

    final result = <int>[];
    final visited = <int>{};
    void walk(int nodeObjNum) {
      if (!visited.add(nodeObjNum)) return;
      final body = _readObjectBody(pdfText, nodeObjNum);
      if (body == null) return;
      if (RegExp(r'/Type\s*/Page\b').hasMatch(body) &&
          !RegExp(r'/Type\s*/Pages\b').hasMatch(body)) {
        result.add(nodeObjNum);
        return;
      }
      final kidsMatch = RegExp(r'/Kids\s*\[([^\]]*)\]').firstMatch(body);
      if (kidsMatch != null) {
        final refs = RegExp(r'(\d+)\s+\d+\s+R').allMatches(kidsMatch.group(1)!);
        for (final r in refs) {
          walk(int.parse(r.group(1)!));
        }
      }
    }

    walk(pagesObjNum);
    return result;
  }

  static Uint8List _buildIncrementalUpdate({
    required String pdfText,
    required int startOffset,
    required int prevStartXref,
    required ({int size, int rootObjNum}) trailerInfo,
    required List<int> pageObjNums,
    required List<PdfAnnotation> annotations,
    required List<InkStroke> inkStrokes,
  }) {
    final buffer = StringBuffer('\n');
    int currentOffset = startOffset + 1;
    int nextObjNum = trailerInfo.size;

    final Map<int, int> updatedEntries = {};
    final Map<int, List<int>> newAnnotsPerPage = {};

    // 1. بناء كائنات الأشكال الهندسية وربطها برقم كائن الصفحة /P
    for (final annot in annotations) {
      if (annot.pageNumber < 1 || annot.pageNumber > pageObjNums.length) continue;
      final pageObjNum = pageObjNums[annot.pageNumber - 1];
      final objNum = nextObjNum++;
      updatedEntries[objNum] = currentOffset;
      newAnnotsPerPage.putIfAbsent(pageObjNum, () => []).add(objNum);

      final r = (annot.color.red / 255.0).toStringAsFixed(3);
      final g = (annot.color.green / 255.0).toStringAsFixed(3);
      final b = (annot.color.blue / 255.0).toStringAsFixed(3);
      final ca = annot.opacity.toStringAsFixed(2);
      final rect = annot.pdfRect;
      final rectStr =
          '${rect.left.toStringAsFixed(2)} ${rect.bottom.toStringAsFixed(2)} ${rect.right.toStringAsFixed(2)} ${rect.top.toStringAsFixed(2)}';

      final objStr = '''$objNum 0 obj
<<
  /Type /Annot
  /Subtype /Square
  /NM (cesium_${annot.id})
  /P $pageObjNum 0 R
  /Rect [$rectStr]
  /C [$r $g $b]
  /IC [$r $g $b]
  /CA $ca
  /F 4
  /BS << /W 1 /S /S >>
  /Resources <<
    /ExtGState <<
      /GS1 <<
        /Type /ExtGState
        /BM ${annot.blendMode.pdfExtGStateName}
        /CA $ca
      >>
    >>
  >>
>>
endobj
''';
      buffer.write(objStr);
      currentOffset += objStr.length;
    }

    // 2. بناء كائنات ضربات القلم الحر /Subtype /Ink
    for (final stroke in inkStrokes) {
      if (stroke.pageNumber < 1 || stroke.pageNumber > pageObjNums.length) continue;
      final pageObjNum = pageObjNums[stroke.pageNumber - 1];
      final objNum = nextObjNum++;
      updatedEntries[objNum] = currentOffset;
      newAnnotsPerPage.putIfAbsent(pageObjNum, () => []).add(objNum);

      final r = (stroke.color.red / 255.0).toStringAsFixed(3);
      final g = (stroke.color.green / 255.0).toStringAsFixed(3);
      final b = (stroke.color.blue / 255.0).toStringAsFixed(3);
      final ca = stroke.opacity.toStringAsFixed(2);
      final bounds = stroke.boundingBox;
      final rectStr =
          '${bounds.left.toStringAsFixed(2)} ${bounds.bottom.toStringAsFixed(2)} ${bounds.right.toStringAsFixed(2)} ${bounds.top.toStringAsFixed(2)}';
      final inkPointsStr = stroke.points
          .map((p) => '${p.x.toStringAsFixed(2)} ${p.y.toStringAsFixed(2)}')
          .join(' ');

      final objStr = '''$objNum 0 obj
<<
  /Type /Annot
  /Subtype /Ink
  /NM (cesium_${stroke.id})
  /P $pageObjNum 0 R
  /Rect [$rectStr]
  /InkList [ [ $inkPointsStr ] ]
  /C [$r $g $b]
  /CA $ca
  /F 4
  /BS << /W ${stroke.strokeWidth.toStringAsFixed(1)} /S /S >>
>>
endobj
''';
      buffer.write(objStr);
      currentOffset += objStr.length;
    }

    if (updatedEntries.isEmpty) return Uint8List(0);

    // 3. تحديث كائن كل صفحة متأثرة بإضافة مراجع التعليقات الجديدة إلى /Annots
    for (final entry in newAnnotsPerPage.entries) {
      final pageObjNum = entry.key;
      final newRefs = entry.value.map((id) => '$id 0 R').join(' ');
      final existingBody = _readObjectBody(pdfText, pageObjNum);
      if (existingBody == null) continue;

      final String updatedBody;
      final annotsInline = RegExp(r'/Annots\s*\[([^\]]*)\]');
      if (annotsInline.hasMatch(existingBody)) {
        updatedBody = existingBody.replaceFirstMapped(annotsInline, (m) {
          final prev = m.group(1)!.trim();
          return prev.isEmpty ? '/Annots [$newRefs]' : '/Annots [$prev $newRefs]';
        });
      } else {
        final insertPos = existingBody.lastIndexOf('>>');
        if (insertPos == -1) continue;
        updatedBody =
            '${existingBody.substring(0, insertPos)}  /Annots [$newRefs]\n${existingBody.substring(insertPos)}';
      }

      updatedEntries[pageObjNum] = currentOffset;
      final pageStr = '$pageObjNum 0 obj\n$updatedBody\nendobj\n';
      buffer.write(pageStr);
      currentOffset += pageStr.length;
    }

    // 4. كتابة جدول المراجع XRef بأقسام فرعية مرتبة حسب أرقام الكائنات
    final xrefStart = currentOffset;
    buffer.write('xref\n');
    final sortedIds = updatedEntries.keys.toList()..sort();
    int i = 0;
    while (i < sortedIds.length) {
      final startId = sortedIds[i];
      int count = 1;
      while (i + count < sortedIds.length && sortedIds[i + count] == startId + count) {
        count++;
      }
      buffer.write('$startId $count\n');
      for (int k = 0; k < count; k++) {
        final paddedOffset = updatedEntries[startId + k]!.toString().padLeft(10, '0');
        buffer.write('$paddedOffset 00000 n \n');
      }
      i += count;
    }

    // 5. كتابة الـ Trailer مع /Root و /Prev
    buffer.write('''trailer
<<
  /Size $nextObjNum
  /Root ${trailerInfo.rootObjNum} 0 R
  /Prev $prevStartXref
>>
startxref
$xrefStart
%%EOF
''');

    return Uint8List.fromList(latin1.encode(buffer.toString()));
  }
}
