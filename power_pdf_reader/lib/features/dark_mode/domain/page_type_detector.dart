import 'package:pdfrx/pdfrx.dart';

/// تصنيف نوع محتوى صفحة الـ PDF
enum PageContentType {
  scannedRaster, // مستند مصور بالسكانر (صور نقطية بدون نصوص فيكتور)
  digitalVector, // مستند رقمي حقيقي (نصوص وجداول وأشكال فيكتور)
  hybrid,        // مستند مدمج يضم نصوصاً وصوراً توضيحية
}

/// أنماط الوضع الداكن المتاحة للقارئ
enum DarkModePreset {
  off('الوضع العادي (فاتح)', 'ألوان المستند الأصلية دون أي تعديل'),
  smartAdaptive('الوضع الذكي التكيفي (Smart)', 'يكتشف نوع الصفحة تلقائياً؛ يعكس السكانر ويعدل نصوص الفيكتور'),
  softDark('الوضع الليلي الناعم (Soft Dark)', 'رمادي داكن مريح للعين بدلاً من الأسود الحاد القاتم'),
  oledPure('الوضع الليلي العميق (OLED Black)', 'أسود فاحم 100% لتوفير طاقة شاشات الـ OLED'),
  amberWarm('الوضع الكهرماني الدافئ (Amber / Sepia)', 'يقلل الضوء الأزرق لراحة العين أثناء القراءة ليلاً');

  final String title;
  final String description;

  const DarkModePreset(this.title, this.description);
}

/// خوارزمية الفحص التلقائي للصفحات لتحديد هل هي Scanned أم Digital
class PageTypeDetector {
  static final Map<String, Map<int, PageContentType>> _cache = {};

  /// فحص نوع محتوى الصفحة اعتماداً على استخراج النصوص ومقارنتها
  static Future<PageContentType> detectPageType({
    required String documentPath,
    required PdfPage page,
  }) async {
    final docCache = _cache.putIfAbsent(documentPath, () => {});
    if (docCache.containsKey(page.pageNumber)) {
      return docCache[page.pageNumber]!;
    }

    try {
      // فحص النصوص القابلة للاستخراج من الصفحة
      final pageText = await page.loadText();
      final String text = pageText != null ? pageText.fullText : '';
      final charCount = text.trim().length;

      PageContentType result;
      if (charCount < 30) {
        // أقل من 30 حرفاً قابلاً للاستخراج = مستند مصور بالسكانر (Scanned Page)
        result = PageContentType.scannedRaster;
      } else {
        // نصوص رقمية كثيرة قابلة للبحث والتحديد = مستند فيكتور رقمي
        result = PageContentType.digitalVector;
      }

      docCache[page.pageNumber] = result;
      return result;
    } catch (e) {
      // في حال حدوث خطأ، افتراض أنه مستند مصور لضمان راحة العين
      return PageContentType.scannedRaster;
    }
  }

  /// مسح ذاكرة الكاش عند إغلاق المستند
  static void clearCache(String documentPath) {
    _cache.remove(documentPath);
  }
}
