import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'models/brush_type.dart';
import 'models/ink_point.dart';

class _StreamlinedPoint {
  final Offset pt;
  final double pressure;
  final double distance;
  final double runningLength;
  final Offset vector;

  const _StreamlinedPoint({
    required this.pt,
    required this.pressure,
    required this.distance,
    required this.runningLength,
    required this.vector,
  });
}

/// محرك تنعيم المسارات وتوليد المضلعات الديناميكية (Perfect Freehand Outline Engine)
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

  /// محاكاة ضغط طبيعي من سرعة الحركة عند الرسم بالإصبع بدون قلم رقمي
  static List<InkPoint> simulateTouchPressures(List<InkPoint> points) {
    if (points.isEmpty) return points;
    if (points.length == 1) {
      return [points.first.copyWith(pressure: 0.5)];
    }

    final result = <InkPoint>[points.first.copyWith(pressure: 0.45)];
    double prevPressure = 0.45;

    for (int i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final curr = points[i];
      final dist = (curr.offset - prev.offset).distance;
      final dt = math.max(1, curr.timestamp - prev.timestamp);
      // سرعة أعلى => خط أنحف، سرعة أبطأ => خط أعرض
      final velocity = dist / dt;
      final target = (0.78 - (velocity * 0.38)).clamp(0.18, 0.82).toDouble();
      final smoothed = prevPressure + (target - prevPressure) * 0.35;
      prevPressure = smoothed;
      result.add(curr.copyWith(pressure: smoothed));
    }
    return result;
  }

  static Offset _rotAround(Offset center, Offset point, double angle) {
    final s = math.sin(angle);
    final c = math.cos(angle);
    final dx = point.dx - center.dx;
    final dy = point.dy - center.dy;
    return Offset(
      center.dx + dx * c - dy * s,
      center.dy + dx * s + dy * c,
    );
  }

  static double _strokeRadius(double size, double thinning, double pressure) {
    // عندما يكون الضغط 0.5 يكون نصف القطر = 0.5 * size (أي القطر = size)
    return math.max(0.01, size * (0.5 - thinning * (0.5 - pressure)));
  }

  static List<_StreamlinedPoint> _streamlinePoints(
    List<InkPoint> points,
    double streamline,
  ) {
    if (points.isEmpty) return const [];

    final t = 0.15 + (1.0 - streamline.clamp(0.0, 1.0)) * 0.85;
    final first = points.first;

    final result = <_StreamlinedPoint>[
      _StreamlinedPoint(
        pt: first.offset,
        pressure: first.pressure.clamp(0.0, 1.0).toDouble(),
        distance: 0.0,
        runningLength: 0.0,
        vector: const Offset(1.0, 0.0),
      ),
    ];

    var prev = result.first;
    for (int i = 1; i < points.length; i++) {
      final curr = points[i];
      final isLast = i == points.length - 1;
      final raw = curr.offset;
      final pt = isLast ? raw : Offset.lerp(prev.pt, raw, t)!;

      final delta = pt - prev.pt;
      final dist = delta.distance;

      if (!isLast && dist < 1e-4) continue;

      final vector = dist > 1e-6 ? delta / dist : prev.vector;
      final runningLength = prev.runningLength + dist;

      // تنعيم خفيف جداً لقراءة الضغط لتقليل ارتعاش السنسور بدون إضعاف الاستجابة
      final rawP = curr.pressure.clamp(0.0, 1.0).toDouble();
      final smoothedP = prev.pressure + (rawP - prev.pressure) * 0.65;

      final sp = _StreamlinedPoint(
        pt: pt,
        pressure: smoothedP,
        distance: dist,
        runningLength: runningLength,
        vector: vector,
      );
      result.add(sp);
      prev = sp;
    }

    // ضبط متجه النقطة الأولى ليشير إلى النقطة الثانية
    if (result.length >= 2) {
      final second = result[1];
      result[0] = _StreamlinedPoint(
        pt: result[0].pt,
        pressure: result[0].pressure,
        distance: result[0].distance,
        runningLength: 0.0,
        vector: second.vector,
      );
    }

    return result;
  }

  /// توليد نقاط المضلع المحيط بالضربة وفق خوارزمية Perfect Freehand
  /// يُستخدم لكلٍّ من شاشة الرسم (Flutter Path) وحفظ المظهر داخل الـ PDF لضمان تطابق 100%
  static List<Offset> generateOutlinePoints({
    required List<InkPoint> points,
    required BrushType brushType,
    double sizeMultiplier = 1.0,
    double? baseStrokeWidth,
    double scale = 1.0,
  }) {
    if (points.isEmpty) return const [];

    final size =
        (baseStrokeWidth ?? (brushType.baseSize * sizeMultiplier)) * scale;
    if (size <= 0.0) return const [];

    final streamlined = _streamlinePoints(points, brushType.streamline);
    if (streamlined.isEmpty) return const [];

    final thinning = brushType.thinning;
    final smoothing = brushType.smoothing;
    final totalLength = streamlined.last.runningLength;

    // نقطة واحدة أو حركة دقيقة جداً => دائرة ناعمة
    if (streamlined.length == 1 || totalLength <= size * 0.15) {
      final first = streamlined.first;
      final r = _strokeRadius(size, thinning, first.pressure);
      final circle = <Offset>[];
      const steps = 12;
      final stepAngle = (math.pi * 2.0) / steps;
      for (int i = 0; i < steps; i++) {
        final a = i * stepAngle;
        circle.add(
          Offset(
            first.pt.dx + math.cos(a) * r,
            first.pt.dy + math.sin(a) * r,
          ),
        );
      }
      return circle;
    }

    final minDistSq = math.pow(size * smoothing, 2).toDouble();

    // تدرج البداية والنهاية (Taper) يتناسب مع طول الضربة حتى لا تختفي النقاط والحركات القصيرة
    final taperScale = (totalLength / (size * 2.5)).clamp(0.0, 1.0).toDouble();
    final taperStartDist = size * 1.15 * taperScale;
    final taperEndDist = size * 1.55 * taperScale;

    final leftPts = <Offset>[];
    final rightPts = <Offset>[];

    Offset prevLeft = streamlined.first.pt;
    Offset prevRight = streamlined.first.pt;
    Offset prevVector = streamlined.first.vector;
    double prevRadius = _strokeRadius(size, thinning, streamlined.first.pressure);
    double firstRadius = prevRadius;
    double lastRadius = prevRadius;

    for (int i = 0; i < streamlined.length; i++) {
      final curr = streamlined[i];
      double r = _strokeRadius(size, thinning, curr.pressure);

      if (taperStartDist > 1e-4 && curr.runningLength < taperStartDist) {
        final u = (curr.runningLength / taperStartDist).clamp(0.0, 1.0);
        final ease = u * (2.0 - u);
        r *= 0.28 + 0.72 * ease;
      }

      final distFromEnd = totalLength - curr.runningLength;
      if (taperEndDist > 1e-4 && distFromEnd < taperEndDist) {
        final u = (distFromEnd / taperEndDist).clamp(0.0, 1.0);
        final ease = u * (2.0 - u);
        r *= 0.18 + 0.82 * ease;
      }

      r = math.max(0.01, r);
      if (i == 0) firstRadius = r;
      if (i == streamlined.length - 1) lastRadius = r;

      // حماية الزوايا الحادة (> 90 درجة) من التواء المضلع (Bowtie / Self-Intersection)
      if (i > 0) {
        final dot = prevVector.dx * curr.vector.dx + prevVector.dy * curr.vector.dy;
        if (dot < 0.0) {
          final offset = Offset(-prevVector.dy, prevVector.dx) * prevRadius;
          const capSteps = 6;
          for (double step = 1 / capSteps; step <= 1.0 + 1e-6; step += 1 / capSteps) {
            final tStep = step.clamp(0.0, 1.0);
            leftPts.add(_rotAround(curr.pt, curr.pt - offset, math.pi * tStep));
            rightPts.add(_rotAround(curr.pt, curr.pt + offset, -math.pi * tStep));
          }
          prevLeft = leftPts.last;
          prevRight = rightPts.last;
          prevVector = curr.vector;
          prevRadius = r;
          continue;
        }
      }

      final perp = Offset(-curr.vector.dy, curr.vector.dx) * r;
      final pl = curr.pt - perp;
      final pr = curr.pt + perp;

      if (i == 0 || i == streamlined.length - 1) {
        leftPts.add(pl);
        rightPts.add(pr);
        prevLeft = pl;
        prevRight = pr;
      } else {
        if ((pl - prevLeft).distanceSquared >= minDistSq) {
          leftPts.add(pl);
          prevLeft = pl;
        }
        if ((pr - prevRight).distanceSquared >= minDistSq) {
          rightPts.add(pr);
          prevRight = pr;
        }
      }

      prevVector = curr.vector;
      prevRadius = r;
    }

    if (leftPts.isEmpty || rightPts.isEmpty) return const [];

    // غطاء دائري ناعم للبداية والنهاية (Round Caps)
    final firstPt = streamlined.first.pt;
    final lastPt = streamlined.last.pt;

    final startCap = <Offset>[];
    if (firstRadius > 0.1) {
      const steps = 6;
      for (int i = 1; i < steps; i++) {
        final t = i / steps;
        startCap.add(_rotAround(firstPt, rightPts.first, math.pi * t));
      }
    }

    final endCap = <Offset>[];
    if (lastRadius > 0.1) {
      const steps = 8;
      for (int i = 1; i < steps; i++) {
        final t = i / steps;
        endCap.add(_rotAround(lastPt, leftPts.last, math.pi * t));
      }
    }

    return <Offset>[
      ...leftPts,
      ...endCap,
      ...rightPts.reversed,
      ...startCap,
    ];
  }

  /// توليد مسار فيكتور ناعم (Flutter Path) من سلسلة نقاط وضغط القلم
  static Path generateStrokePath({
    required List<InkPoint> points,
    required BrushType brushType,
    double sizeMultiplier = 1.0,
    double? baseStrokeWidth,
    double scale = 1.0,
  }) {
    final outline = generateOutlinePoints(
      points: points,
      brushType: brushType,
      sizeMultiplier: sizeMultiplier,
      baseStrokeWidth: baseStrokeWidth,
      scale: scale,
    );

    final path = Path();
    if (outline.length < 3) return path;

    final firstMid = Offset(
      (outline.first.dx + outline[1].dx) * 0.5,
      (outline.first.dy + outline[1].dy) * 0.5,
    );
    path.moveTo(firstMid.dx, firstMid.dy);

    for (int i = 1; i < outline.length; i++) {
      final p0 = outline[i];
      final p1 = outline[(i + 1) % outline.length];
      final mid = Offset((p0.dx + p1.dx) * 0.5, (p0.dy + p1.dy) * 0.5);
      path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }

    path.close();
    return path;
  }
}
