import 'package:flutter/material.dart';
import 'page_type_detector.dart';

/// مصفوفات تحويل الألوان GPU (ColorMatrix Filters) المصممة خصيصاً للقراءة المريحة
class DarkModeFilters {
  /// مصفوفة تحويل الألوان الناعمة (Soft Dark Matrix)
  /// تحول الخلفية البيضاء إلى رمادي داكن فخم (#1E1E1E = ~30)، والنص الأسود إلى رمادي فاتح ناعم (#E0E0E0 = ~224)
  /// تمنع تآكل العين الناتج عن التباين الحاد للأسود والأبيض المطلق
  static const ColorFilter softDarkFilter = ColorFilter.matrix([
    -0.76,  0.0,   0.0,  0.0, 224.0, // Red
     0.0,  -0.76,  0.0,  0.0, 224.0, // Green
     0.0,   0.0,  -0.76, 0.0, 224.0, // Blue
     0.0,   0.0,   0.0,  1.0,   0.0, // Alpha
  ]);

  /// مصفوفة الوضع الداكن العميق لشاشات الـ OLED (Pure Black Inversion)
  /// تحول الأبيض لأسود عميق (#000000) لتوفير البطارية والنص لأبيض ناعم
  static const ColorFilter oledDarkFilter = ColorFilter.matrix([
    -1.0,  0.0,  0.0, 0.0, 245.0,
     0.0, -1.0,  0.0, 0.0, 245.0,
     0.0,  0.0, -1.0, 0.0, 245.0,
     0.0,  0.0,  0.0, 1.0,   0.0,
  ]);

  /// مصفوفة الوضع الكهرماني الدافئ (Warm Amber / Sepia Night)
  /// يقلل الأشعة الزرقاء الضارة ويعطي النصوص لوناً كهرمانياً ذهبياً على خلفية دافئة جداً
  static const ColorFilter amberWarmFilter = ColorFilter.matrix([
    -0.65,  0.0,   0.0,  0.0, 240.0, // تعزيز اللون الأحمر/الذهبي
     0.0,  -0.65,  0.0,  0.0, 200.0, // موازنة الأخضر
     0.0,   0.0,  -0.40, 0.0, 110.0, // خفض الأزرق بدرجة كبيرة
     0.0,   0.0,   0.0,  1.0,   0.0,
  ]);

  /// مصفوفة المستندات الرقمية الذكية (Digital Vector Smart Invert)
  /// تقوم بعكس درجات الإضاءة دون قلب عجلة الألوان الأساسية
  static const ColorFilter digitalSmartFilter = ColorFilter.matrix([
    -0.80,  0.0,   0.0,  0.0, 230.0,
     0.0,  -0.80,  0.0,  0.0, 230.0,
     0.0,   0.0,  -0.80, 0.0, 230.0,
     0.0,   0.0,   0.0,  1.0,   0.0,
  ]);

  /// اختيار الفلتر المناسب بحسب النمط المختار ونوع الصفحة
  static ColorFilter? getFilterForPage({
    required DarkModePreset preset,
    required PageContentType pageType,
  }) {
    switch (preset) {
      case DarkModePreset.off:
        return null;

      case DarkModePreset.softDark:
        return softDarkFilter;

      case DarkModePreset.oledPure:
        return oledDarkFilter;

      case DarkModePreset.amberWarm:
        return amberWarmFilter;

      case DarkModePreset.smartAdaptive:
        // في الوضع الذكي: إذا كان ممسوحاً ضوئياً يستخدم Soft Dark
        // وإذا كان نصوصاً رقمية يستخدم Digital Smart Filter
        if (pageType == PageContentType.scannedRaster) {
          return softDarkFilter;
        } else {
          return digitalSmartFilter;
        }
    }
  }
}
