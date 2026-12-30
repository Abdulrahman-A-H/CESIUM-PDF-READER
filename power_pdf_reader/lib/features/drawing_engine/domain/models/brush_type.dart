import 'package:flutter/material.dart';

/// حساسية منحنى الضغط لقلم الحبر السائل (Fountain Pen Pressure Curve)
enum FountainSensitivity {
  soft('خفيف', 0.65),
  normal('متوسط', 1.0),
  firm('قوي', 1.45);

  final String label;
  final double gamma;

  const FountainSensitivity(this.label, this.gamma);
}

/// أنواع الفرش والأقلام المتاحة لمحاكاة Apple PencilKit
enum BrushType {
  fountainPen(
    label: 'قلم الحبر السائل (Fountain Pen)',
    baseSize: 3.5,
    thinning: 0.62, // استجابة طبيعية للضغط مع الحفاظ على وضوح الخط
    smoothing: 0.55,
    streamline: 0.50,
    defaultOpacity: 1.0,
    blendMode: BlendMode.srcOver,
  ),
  pencil(
    label: 'قلم الرصاص (Graphite Pencil)',
    baseSize: 2.2,
    thinning: 0.35, // تدرج خفيف مع ضغط القلم
    smoothing: 0.45,
    streamline: 0.4,
    defaultOpacity: 0.85,
    blendMode: BlendMode.srcOver,
  ),
  ballpoint(
    label: 'قلم جاف كروي (Ballpoint Pen)',
    baseSize: 2.0,
    thinning: 0.15, // خط ثابت للكتابة والملاحظات السريعة
    smoothing: 0.5,
    streamline: 0.6,
    defaultOpacity: 1.0,
    blendMode: BlendMode.srcOver,
  ),
  chiselHighlighter(
    label: 'قلم تظليل مشطوف (Chisel Highlighter)',
    baseSize: 18.0,
    thinning: 0.0, // سمك عريض متناسق
    smoothing: 0.7,
    streamline: 0.7,
    defaultOpacity: 0.45,
    blendMode: BlendMode.multiply, // وضع الضرب ليظهر النص من تحته بوضوح تام
  ),
  eraser(
    label: 'ممحاة ذكية (Smart Eraser)',
    baseSize: 24.0,
    thinning: 0.0,
    smoothing: 0.0,
    streamline: 0.0,
    defaultOpacity: 1.0,
    blendMode: BlendMode.clear,
  );

  final String label;
  final double baseSize;
  final double thinning;
  final double smoothing;
  final double streamline;
  final double defaultOpacity;
  final BlendMode blendMode;

  const BrushType({
    required this.label,
    required this.baseSize,
    required this.thinning,
    required this.smoothing,
    required this.streamline,
    required this.defaultOpacity,
    required this.blendMode,
  });
}
