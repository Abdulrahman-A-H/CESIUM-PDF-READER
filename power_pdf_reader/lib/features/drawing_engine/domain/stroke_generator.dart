import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'models/brush_type.dart';
import 'models/ink_point.dart';

/// محرك تنعيم المسارات وتوليد المضلعات الديناميكية (Dynamic Spline Mesh Generator)
/// مطبق لخوارزمية "Perfect Freehand" في دارت الصافية لمحاكاة استجابة Apple PencilKit
class StrokeGenerator {
  /// مسار خط مركزي فائق السرعة للقلم العادي بدون حسابات الضغط
  static Path generateCenterlinePath(List<Offset> points) {
    final path = Path();
    if (points.isEmpty) return path;

    path.moveTo(points.first.dx, points.first.dy);
    if (points.length == 1) return path;

    for (int i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final mid = Offset((p0.dx + p1.dx) * 0.5, (p0.dy + p1.dy) * 0.5);
      path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    path.lineTo(points.last.dx, points.last.dy);
    return path;
  }

  /// توليد مسار فيكتور ناعم (Flutter Path) من سلسلة نقاط وضغط القلم
  static Path generateStrokePath({
    required List<InkPoint> points,
    required BrushType brushType,
    double sizeMultiplier = 1.0,
    double? baseStrokeWidth,
    double scale = 1.0,
  }) {
    final path = Path();
    if (points.isEmpty) return path;

    final effectiveBaseSize = (baseStrokeWidth ?? (brushType.baseSize * sizeMultiplier)) * scale;

    if (points.length == 1) {
      final p = points.first;
      final radius = (effectiveBaseSize * (0.5 + p.pressure * 0.5)) / 2;
      path.addOval(Rect.fromCircle(center: p.offset, radius: radius));
      return path;
    }

    // حساب النقاط الخارجية للضلع الأيمن والأيسر لتكوين مضلع الحبر الديناميكي
    final leftPoints = <Offset>[];
    final rightPoints = <Offset>[];

    for (int i = 0; i < points.length; i++) {
      final current = points[i];
      final prev = i > 0 ? points[i - 1] : current;
      final next = i < points.length - 1 ? points[i + 1] : current;

      // حساب متجه اتجاه الحركة
      double dx = next.x - prev.x;
      double dy = next.y - prev.y;

      if (dx == 0 && dy == 0) {
        dx = 1.0;
      }

      final len = math.sqrt(dx * dx + dy * dy);
      final nx = -dy / len; // المتجه العمودي Normal X
      final ny = dx / len;  // المتجه العمودي Normal Y

      // حساب سمك الخط عند هذه النقطة بناءً على قوة الضغط ومقياس التكبير
      // كلما زاد الضغط زاد السمك، مع تأثير الترقق (Thinning)
      final pressureFactor = 0.3 + (current.pressure * (1.0 - brushType.thinning + 0.7));
      final halfWidth = (effectiveBaseSize * pressureFactor) / 2.0;

      leftPoints.add(Offset(current.x + nx * halfWidth, current.y + ny * halfWidth));
      rightPoints.add(Offset(current.x - nx * halfWidth, current.y - ny * halfWidth));
    }

    // ربط النقاط بمنحنيات Bezier ناعمة
    path.moveTo(leftPoints.first.dx, leftPoints.first.dy);

    for (int i = 0; i < leftPoints.length - 1; i++) {
      final p0 = leftPoints[i];
      final p1 = leftPoints[i + 1];
      final mid = Offset((p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);
      path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    path.lineTo(leftPoints.last.dx, leftPoints.last.dy);

    // غطاء نهاية الخط المنحني (Cap)
    path.lineTo(rightPoints.last.dx, rightPoints.last.dy);

    for (int i = rightPoints.length - 1; i > 0; i--) {
      final p0 = rightPoints[i];
      final p1 = rightPoints[i - 1];
      final mid = Offset((p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);
      path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    path.lineTo(rightPoints.first.dx, rightPoints.first.dy);

    path.close();
    return path;
  }
}
