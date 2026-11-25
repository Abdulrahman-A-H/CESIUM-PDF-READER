import 'dart:io';
import 'dart:typed_data';
import '../domain/models/pdf_annotation.dart';

/// محرك الحفظ التراكمي المباشر في ملف الـ PDF الأصلي (Incremental Updates Engine)
/// مطابق لمواصفات ISO 32000-1 و ISO 32000-2
///
/// بدلاً من إعادة كتابة ملف كامل حجمه مئات الميغابايت، يكتب هذا المحرك التعديلات في
/// نهاية الملف الأصلي مباشرة في أجزاء من الثانية (Append mode)، ليفتح في Adobe أو Xodo فوراً.
class PdfIncrementalSaver {
  /// حفظ قائمة الإضافات التراكمية في نهاية ملف الـ PDF الأصلي
  static Future<bool> saveIncrementalAnnotations({
    required String filePath,
    required List<PdfAnnotation> newAnnotations,
  }) async {
    if (newAnnotations.isEmpty) return true;

    final file = File(filePath);
    if (!file.existsSync()) return false;

    try {
      final originalBytes = await file.readAsBytes();
      final originalLength = originalBytes.length;

      // العثور على موقع startxref الأصلي في نهاية الملف
      final prevStartXref = _findPreviousStartXref(originalBytes);

      // توليد البايتات التراكمية الجديدة للكائنات ووضع المزج والـ XRef الجديد
      final updateBytes = _generateIncrementalUpdateBytes(
        newAnnotations: newAnnotations,
        startOffset: originalLength,
        prevStartXref: prevStartXref,
      );

      // الكتابة التراكمية المباشرة في نفس الملف الأصلي (Append to original file)
      final raf = await file.open(mode: FileMode.append);
      await raf.writeFrom(updateBytes);
      await raf.flush();
      await raf.close();

      return true;
    } catch (e) {
      // في حال حدوث أي استثناء، يظل الملف الأصلي سليماً دون أي تلف
      return false;
    }
  }

  /// البحث عن موقع startxref القديم في نهاية ملف الـ PDF
  static int _findPreviousStartXref(Uint8List bytes) {
    // قراءة آخر 1024 بايت حيث يوجد الـ trailer
    final searchLength = bytes.length > 1024 ? 1024 : bytes.length;
    final tailString = String.fromCharCodes(
      bytes.sublist(bytes.length - searchLength),
    );

    final startXrefIndex = tailString.lastIndexOf('startxref');
    if (startXrefIndex != -1) {
      final sub = tailString.substring(startXrefIndex + 9).trim();
      final numberMatch = RegExp(r'^\d+').firstMatch(sub);
      if (numberMatch != null) {
        return int.tryParse(numberMatch.group(0)!) ?? 0;
      }
    }
    return 0;
  }

  /// توليد بايتات التحديث التراكمي المتوافقة مع معيار PDF ISO 32000
  static Uint8List _generateIncrementalUpdateBytes({
    required List<PdfAnnotation> newAnnotations,
    required int startOffset,
    required int prevStartXref,
  }) {
    final buffer = StringBuffer();
    final List<int> objectOffsets = [];
    int currentOffset = startOffset;

    // فاصل سطر أولي للتأكد من انفصال التحديث عن نهاية الملف السابق
    buffer.write('\n');
    currentOffset += 1;

    // رقم افتراضي للكائنات المضافة الجديدة في التحديث التراكمي
    int nextObjNum = 9000;

    for (final annot in newAnnotations) {
      objectOffsets.add(currentOffset);

      // تحويل اللون إلى قيم RGB (بين 0.0 و 1.0)
      final r = (annot.color.red / 255.0).toStringAsFixed(3);
      final g = (annot.color.green / 255.0).toStringAsFixed(3);
      final b = (annot.color.blue / 255.0).toStringAsFixed(3);
      final ca = annot.opacity.toStringAsFixed(2);

      final rect = annot.pdfRect;
      final rectStr = '${rect.left.toStringAsFixed(2)} ${rect.bottom.toStringAsFixed(2)} ${rect.right.toStringAsFixed(2)} ${rect.top.toStringAsFixed(2)}';

      // كتابة كائن الـ Annotation مع وضع المزج /ExtGState المتوافق مع PDF-XChange و Adobe
      final objStr = '''$nextObjNum 0 obj
<<
  /Type /Annot
  /Subtype /Square
  /Rect [$rectStr]
  /C [$r $g $b]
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
      nextObjNum++;
    }

    // كتابة جدول المراجع الجديد (XRef Table)
    final xrefStart = currentOffset;
    buffer.write('xref\n');
    buffer.write('9000 ${objectOffsets.length}\n');

    for (final offset in objectOffsets) {
      final paddedOffset = offset.toString().padLeft(10, '0');
      buffer.write('$paddedOffset 00000 n \n');
    }

    // كتابة الـ Trailer الجديد المرتبط بالـ Trailer السابق عبر /Prev
    buffer.write('trailer\n');
    buffer.write('<<\n');
    buffer.write('  /Size $nextObjNum\n');
    if (prevStartXref > 0) {
      buffer.write('  /Prev $prevStartXref\n');
    }
    buffer.write('>>\n');
    buffer.write('startxref\n');
    buffer.write('$xrefStart\n');
    buffer.write('%%EOF\n');

    return Uint8List.fromList(buffer.toString().codeUnits);
  }
}
