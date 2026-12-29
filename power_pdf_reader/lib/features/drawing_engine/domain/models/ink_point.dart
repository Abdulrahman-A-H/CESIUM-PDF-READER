import 'dart:ui';
import 'brush_type.dart';

/// نمط خط الحبر (متصل، متقطع بحواف دائرية، منقّط)
enum StrokeLineStyle {
  solid,
  dashed,
  dotted,
}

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
  final String? groupId;
  final StrokeLineStyle lineStyle;
  final double dashLength;
  final double dashGap;
  final bool arrowStart;
  final bool arrowEnd;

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
    this.groupId,
    this.lineStyle = StrokeLineStyle.solid,
    this.dashLength = 8.0,
    this.dashGap = 6.0,
    this.arrowStart = false,
    this.arrowEnd = false,
  });

  /// فحص ما إذا كانت نقطة لمس معينة تتقاطع مع هذه الضربة (لاستخدام الممحاة)
  bool intersectsWithPoint(Offset point, double threshold) {
    if (points.isEmpty) return false;

    // فحص أولي عبر المستطيل المحيط لتحقيق أقصى سرعة
    final effectiveThreshold = threshold + strokeWidth * 0.5;
    if (!boundingBox.inflate(effectiveThreshold).contains(point)) {
      return false;
    }

    final thresholdSq = effectiveThreshold * effectiveThreshold;

    if (points.length == 1) {
      final dx = points.first.x - point.dx;
      final dy = points.first.y - point.dy;
      return (dx * dx + dy * dy) <= thresholdSq;
    }

    // فحص دقيق عبر المسافة بين النقطة وكل قطعة مستقيمة في الضربة
    for (int i = 0; i < points.length - 1; i++) {
      final ax = points[i].x;
      final ay = points[i].y;
      final bx = points[i + 1].x;
      final by = points[i + 1].y;
      final abx = bx - ax;
      final aby = by - ay;
      final lenSq = abx * abx + aby * aby;
      final double t = lenSq <= 1e-12
          ? 0.0
          : (((point.dx - ax) * abx + (point.dy - ay) * aby) / lenSq)
              .clamp(0.0, 1.0);
      final cx = ax + abx * t;
      final cy = ay + aby * t;
      final dx = point.dx - cx;
      final dy = point.dy - cy;
      if ((dx * dx + dy * dy) <= thresholdSq) {
        return true;
      }
    }
    return false;
  }
}
