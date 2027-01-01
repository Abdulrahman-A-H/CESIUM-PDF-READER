import 'package:flutter/material.dart';

/// خيارات أوضاع المزج المتاحة للإضافات والأشكال
enum AnnotationBlendMode {
  multiply(BlendMode.multiply, 'Multiply (ضرب)', 'الأفضل للتظليل، يحافظ على سواد وحدة النص 100%'),
  screen(BlendMode.screen, 'Screen (شاشة)', 'ممتاز للوضع الداكن والمخططات المعكوسة'),
  overlay(BlendMode.overlay, 'Overlay (تراكب)', 'يدمج اللون بشكل طبيعي مع العناصر التحتية'),
  lighten(BlendMode.lighten, 'Lighten (تفتيح)', 'يظهر الأجزاء الفاتحة فقط'),
  color(BlendMode.color, 'Color (تلوين)', 'يفرض لون التظليل على النصوص الملوّنة مع الحفاظ على سطوعها'),
  difference(BlendMode.difference, 'Difference (فروق)', 'مفيد لمقارنة وتدقيق نسختين من المخططات'),
  normal(BlendMode.srcOver, 'Normal (عادي)', 'شفافية عادية مسطحة');

  final BlendMode flutterBlendMode;
  final String label;
  final String description;

  const AnnotationBlendMode(this.flutterBlendMode, this.label, this.description);

  /// اسم الـ Blend Mode وفق مواصفات ISO 32000 في ملفات الـ PDF
  String get pdfExtGStateName {
    switch (this) {
      case AnnotationBlendMode.multiply:
        return '/Multiply';
      case AnnotationBlendMode.screen:
        return '/Screen';
      case AnnotationBlendMode.overlay:
        return '/Overlay';
      case AnnotationBlendMode.lighten:
        return '/Lighten';
      case AnnotationBlendMode.color:
        return '/Color';
      case AnnotationBlendMode.difference:
        return '/Difference';
      case AnnotationBlendMode.normal:
        return '/Normal';
    }
  }
}

/// نوع الإضافة الهندسية أو أداة الرسم
enum AnnotationType {
  highlightRect,     // تظليل مستطيل
  boxShape,          // مربع أو مستطيل هندسي
  fountainPen,       // قلم الحبر السائل بحساسية الضغط
  pencil,            // قلم الرصاص
  ballpoint,         // قلم جاف كروي
  chiselHighlighter, // قلم تظليل حر مشطوف
  eraser,            // ممحاة ذكية
  lasso,             // أداة التحديد الحر (Lasso)
  line,              // أداة الخط المستقيم مع تثبيت الزوايا
  stamp,             // أداة الأختام المخصصة (PNG Stamps)
}

/// نموذج كائن التعليق التوضيحي للـ PDF (PDF Annotation)
class PdfAnnotation {
  final String id;
  final int pageNumber;
  final AnnotationType type;
  final Rect pdfRect; // إحداثيات المستطيل في فضاء الـ PDF (72 DPI Points)
  final Color color;
  final double opacity;
  final AnnotationBlendMode blendMode;
  final bool isFilled;
  final double strokeWidth;
  final String? stampId;
  final double rotation; // زاوية الدوران بالراديان (للأختام)
  final bool overlayBoost; // طبقة Overlay إضافية لتشديد اللون مع Lighten
  final DateTime createdAt;

  const PdfAnnotation({
    required this.id,
    required this.pageNumber,
    required this.type,
    required this.pdfRect,
    required this.color,
    this.opacity = 0.5,
    this.blendMode = AnnotationBlendMode.multiply,
    this.isFilled = true,
    this.strokeWidth = 2.0,
    this.stampId,
    this.rotation = 0.0,
    this.overlayBoost = false,
    required this.createdAt,
  });

  PdfAnnotation copyWith({
    String? id,
    int? pageNumber,
    AnnotationType? type,
    Rect? pdfRect,
    Color? color,
    double? opacity,
    AnnotationBlendMode? blendMode,
    bool? isFilled,
    double? strokeWidth,
    String? stampId,
    double? rotation,
    bool? overlayBoost,
    DateTime? createdAt,
  }) {
    return PdfAnnotation(
      id: id ?? this.id,
      pageNumber: pageNumber ?? this.pageNumber,
      type: type ?? this.type,
      pdfRect: pdfRect ?? this.pdfRect,
      color: color ?? this.color,
      opacity: opacity ?? this.opacity,
      blendMode: blendMode ?? this.blendMode,
      isFilled: isFilled ?? this.isFilled,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      stampId: stampId ?? this.stampId,
      rotation: rotation ?? this.rotation,
      overlayBoost: overlayBoost ?? this.overlayBoost,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
