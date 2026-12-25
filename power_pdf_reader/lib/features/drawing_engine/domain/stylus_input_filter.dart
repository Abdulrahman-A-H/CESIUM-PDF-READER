import 'package:flutter/gestures.dart';

/// نظام رفض راحة اليد التلقائي وتمييز نوع المؤشر (Stylus-First Palm Rejection Engine)
///
/// يعتمد على نوع المؤشر الفعلي (PointerDeviceKind.stylus / invertedStylus)
/// مع مهلة أمان تلقائية حتى لا يتجمد اللمس أبداً إذا ضاع حدث Up/Cancel،
/// وبدون الاعتماد على عتبة radiusMajor الثابتة التي تختلف بين شاشات الأجهزة
/// (مثل Huawei MatePad) وتتسبب في ابتلاع لمسات الإصبع والتكبير.
class StylusInputFilter {
  static final Map<int, DateTime> _activeStylusPointers = <int, DateTime>{};
  static DateTime? _lastStylusUpAt;

  /// إذا لم يصل حدث Move/Up للقلم خلال هذه المدة يُعتبر المؤشر منتهياً تلقائياً
  static const Duration _stylusActiveTimeout = Duration(milliseconds: 500);

  /// مهلة قصيرة بعد رفع القلم لمنع تحرك الصفحة بسبب اتكاء راحة اليد لحظة الرفع
  static const Duration _postStrokePalmGracePeriod = Duration(milliseconds: 120);

  static void _pruneExpired(DateTime now) {
    _activeStylusPointers.removeWhere(
      (_, lastSeen) => now.difference(lastSeen) > _stylusActiveTimeout,
    );
  }

  /// تتبع حالة القلم الرقمي النشط (Down / Move / Up / Cancel)
  static void trackPointer(PointerEvent event) {
    if (event.kind != PointerDeviceKind.stylus &&
        event.kind != PointerDeviceKind.invertedStylus) {
      return;
    }

    final now = DateTime.now();
    _pruneExpired(now);

    if (event is PointerDownEvent || event is PointerMoveEvent) {
      _activeStylusPointers[event.pointer] = now;
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _activeStylusPointers.remove(event.pointer);
      _lastStylusUpAt = now;
    }
  }

  /// تحرير مؤشر قلم معين عند إتلاف طبقة صفحة أثناء الضربة
  static void releasePointer(int pointerId) {
    if (_activeStylusPointers.remove(pointerId) != null) {
      _lastStylusUpAt = DateTime.now();
    }
  }

  /// مسح كامل للحالة (مثلاً عند إغلاق العارض أو فتح ملف جديد)
  static void reset() {
    _activeStylusPointers.clear();
    _lastStylusUpAt = null;
  }

  /// هل القلم يكتب فعلياً على الشاشة الآن (أو رُفع للتو خلال مهلة قصيرة)؟
  static bool get isStylusNearOrActive {
    final now = DateTime.now();
    _pruneExpired(now);
    if (_activeStylusPointers.isNotEmpty) return true;
    if (_lastStylusUpAt != null &&
        now.difference(_lastStylusUpAt!) <= _postStrokePalmGracePeriod) {
      return true;
    }
    return false;
  }

  /// فحص ما إذا كان حدث اللمس ناتجاً عن راحة اليد أثناء ضربة قلم نشطة
  static bool isPalmEvent(PointerEvent event) {
    // 1. الإدخال من قلم رقمي (Stylus أو Inverted Stylus للممحاة) مقبول دائماً
    if (event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus) {
      trackPointer(event);
      return false;
    }

    // 2. رفض لمسات اللمس (الإصبع/راحة اليد) فقط أثناء الكتابة الفعلية بالقلم أو بعدها مباشرة
    if (event.kind == PointerDeviceKind.touch && isStylusNearOrActive) {
      return true;
    }

    // 3. في غير ذلك، لمسة إصبع طبيعية تمر بحرية كاملة
    return false;
  }

  /// استخراج قوة الضغط الحقيقية للقلم الرقمي مع توفير قيمة بديلة ذكية
  static double resolvePressure(PointerEvent event) {
    if (event.pressure > 0.0 && event.pressure <= 1.0) {
      return event.pressure;
    }
    return 0.5;
  }
}
