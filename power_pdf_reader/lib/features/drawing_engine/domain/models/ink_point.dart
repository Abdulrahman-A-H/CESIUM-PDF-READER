import 'dart:ui';
import 'brush_type.dart';

/// نقطة إدخال فردية مع قراءات حساسية الضغط وزاوية الميلان
class InkPoint {
  final double x;
  final double y;
  final double pressure; // قوة ضغط القلم (0.0 إلى 1.0)
  final double tilt;     // زاوية ميلان القلم
  final int timestamp;   // توقيت النقطة لحساب السرعة والتنعيم

  const InkPoint({
    required this.x,
    required this.y,
    required this.pressure,
    this.tilt = 0.0,
    required this.timestamp,
  });

  Offset get offset => Offset(x, y);

  InkPoint copyWith({
    double? x,
    double? y,
    double? pressure,
    double? tilt,
    int? timestamp,
  }) {
    return InkPoint(
      x: x ?? this.x,
      y: y ?? this.y,
      pressure: pressure ?? this.pressure,
      tilt: tilt ?? this.tilt,
      timestamp: timestamp ?? this.timestamp,
    );
  }
}

/// ضربة حبر كاملة مكونة من مجموعة نقاط فيكتور متصلة
class InkStroke {
  final String id;
  final int pageNumber;
  final BrushType brushType;
  final List<InkPoint> points;
  final Color color;
  final double strokeWidth;
  final double opacity;
  final BlendMode blendMode;
  final Rect boundingBox;

  const InkStroke({
    required this.id,
    required this.pageNumber,
    required this.brushType,
    required this.points,
    required this.color,
    required this.strokeWidth,
    required this.opacity,
    required this.blendMode,
    required this.boundingBox,
  });

  /// فحص ما إذا كانت نقطة لمس معينة تتقاطع مع هذه الضربة (لاستخدام الممحاة)
  bool intersectsWithPoint(Offset point, double threshold) {
    // فحص أولي عبر المستطيل المحيط لتحقيق أقصى سرعة
    if (!boundingBox.inflate(threshold).contains(point)) {
      return false;
    }

    // فحص دقيق عبر المسافة بين النقاط
    for (final p in points) {
      final dx = p.x - point.dx;
      final dy = p.y - point.dy;
      if ((dx * dx + dy * dy) <= (threshold * threshold)) {
        return true;
      }
    }
    return false;
  }
}
