import 'dart:ui';
import 'package:flutter/gestures.dart';

/// نظام رفض راحة اليد التلقائي وتمييز نوع المؤشر (Hardware Palm Rejection Engine)
class StylusInputFilter {
  static int? _activeStylusPointerId;
  static const double _maxPalmContactRadius = 26.0; // عتبة مساحة لمس اليد

  /// فحص ما إذا كان حدث اللمس ناتجاً عن راحة اليد ويجب إهماله
  static bool isPalmEvent(PointerEvent event) {
    // 1. إذا كان الإدخال من قلم رقمي (Stylus أو Inverted Stylus للممحاة)، فهو مدخل سليم 100%
    if (event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus) {
      if (event is PointerDownEvent) {
        _activeStylusPointerId = event.pointer;
      } else if (event is PointerUpEvent || event is PointerCancelEvent) {
        if (event.pointer == _activeStylusPointerId) {
          _activeStylusPointerId = null;
        }
      }
      return false; // ليس راحة يد
    }

    // 2. إذا كان القلم الرقمي يكتب حالياً على الشاشة، يتم تجاهل كافة لمسات الأصابع الأخرى (راحة اليد المتكئة)
    if (_activeStylusPointerId != null && event.kind == PointerDeviceKind.touch) {
      return true; // حجب راحة اليد
    }

    // 3. فحص مساحة التلامس السطحي (Contact Radius): راحة اليد تغطي مساحة أكبر بكثير من سن القلم
    if (event.radiusMajor > _maxPalmContactRadius) {
      return true; // حجب راحة اليد
    }

    // 4. في حالة عدم وجود قلم، السماح باللمس الفردي بالإصبع للرسم
    return false;
  }

  /// استخراج قوة الضغط الحقيقية للقلم الرقمي مع توفير قيمة بديلة ذكية
  static double resolvePressure(PointerEvent event) {
    if (event.pressure > 0.0 && event.pressure <= 1.0) {
      return event.pressure;
    }
    // إذا كان الجهاز لا يرسل قيمة الضغط (لمس عادي)، يتم افتراض قيمة متوسطة 0.5
    return 0.5;
  }
}
