import 'dart:ui';
import 'package:flutter/gestures.dart';

/// نظام رفض راحة اليد التلقائي وتمييز نوع المؤشر (Hardware Palm Rejection Engine)
class StylusInputFilter {
  static final Set<int> _activeStylusPointers = <int>{};
  static DateTime? _lastStylusHoverAt;
  static DateTime? _lastStylusUpAt;

  static const double _maxPalmContactRadius = 26.0; // عتبة مساحة لمس اليد
  static const Duration _hoverPalmGracePeriod = Duration(milliseconds: 280);
  static const Duration _postStrokePalmGracePeriod = Duration(milliseconds: 180);

  /// تتبع قرب وحالة القلم الرقمي (لمس أو تحويم فوق الشاشة)
  static void trackPointer(PointerEvent event) {
    if (event.kind != PointerDeviceKind.stylus &&
        event.kind != PointerDeviceKind.invertedStylus) {
      return;
    }

    if (event is PointerDownEvent) {
      _activeStylusPointers.add(event.pointer);
      _lastStylusHoverAt = null;
    } else if (event is PointerHoverEvent) {
      _lastStylusHoverAt = DateTime.now();
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _activeStylusPointers.remove(event.pointer);
      _lastStylusUpAt = DateTime.now();
    }
  }

  /// هل القلم يكتب حالياً أو يحوّم فوق الشاشة؟
  static bool get isStylusNearOrActive {
    if (_activeStylusPointers.isNotEmpty) return true;
    final now = DateTime.now();
    if (_lastStylusHoverAt != null &&
        now.difference(_lastStylusHoverAt!) <= _hoverPalmGracePeriod) {
      return true;
    }
    if (_lastStylusUpAt != null &&
        now.difference(_lastStylusUpAt!) <= _postStrokePalmGracePeriod) {
      return true;
    }
    return false;
  }

  /// فحص ما إذا كان حدث اللمس ناتجاً عن راحة اليد ويجب إهماله
  static bool isPalmEvent(PointerEvent event) {
    // 1. إذا كان الإدخال من قلم رقمي (Stylus أو Inverted Stylus للممحاة)، فهو مدخل سليم 100%
    if (event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus) {
      trackPointer(event);
      return false; // ليس راحة يد
    }

    // 2. إذا كان القلم الرقمي يكتب أو يحوّم حالياً فوق الشاشة، يتم حجب لمسات الأصابع/راحة اليد المتكئة
    if (event.kind == PointerDeviceKind.touch && isStylusNearOrActive) {
      return true; // حجب راحة اليد
    }

    // 3. فحص مساحة التلامس السطحي (Contact Radius): راحة اليد تغطي مساحة أكبر بكثير من سن القلم
    if (event.radiusMajor > _maxPalmContactRadius) {
      return true; // حجب راحة اليد
    }

    // 4. لمس إصبع طبيعي بدون وجود قلم قريب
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
