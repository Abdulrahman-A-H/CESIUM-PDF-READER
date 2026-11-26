import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../features/drawing_engine/domain/models/ink_point.dart';

/// محول الإحداثيات الهندسية الدقيق بين شاشة العرض (Screen Pixels) وصفحة الـ PDF (72 DPI Points)
/// يحل المشكلة الهندسية لتحويل الإحداثيات مع مراعاة التكبير (Zoom) والتحريك (Pan)
class CoordinateConverter {
  /// حساب معامل التكبير الحالي للصفحة مقارنة بأبعادها الأصلية في الـ PDF
  static double computeScale({
    required Size pageSizeOnScreen,
    required Size originalPdfPageSize,
  }) {
    if (originalPdfPageSize.width <= 0 || pageSizeOnScreen.width <= 0) {
      return 1.0;
    }
    return pageSizeOnScreen.width / originalPdfPageSize.width;
  }

  /// تحويل نقطة من بكسلات الشاشة (Local Viewport) إلى نقاط الـ PDF القياسية (PDF Points)
  ///
  /// * في Flutter: نقطة البداية (0, 0) تكون في أعلى اليسار (Top-Left)، وتتزايد Y للأسفل.
  /// * في معيار PDF (ISO 32000): نقطة البداية (0, 0) تكون في أسفل اليسار (Bottom-Left)، وتتزايد Y للأعلى.
  static Offset screenToPdfPoint({
    required Offset screenPoint,
    required Size pageSizeOnScreen,
    required Size originalPdfPageSize,
  }) {
    if (pageSizeOnScreen.width <= 0 || pageSizeOnScreen.height <= 0) {
      return screenPoint;
    }

    final scaleX = originalPdfPageSize.width / pageSizeOnScreen.width;
    final scaleY = originalPdfPageSize.height / pageSizeOnScreen.height;

    final pdfX = screenPoint.dx * scaleX;
    final pdfY = (pageSizeOnScreen.height - screenPoint.dy) * scaleY;

    return Offset(pdfX, pdfY);
  }

  /// تحويل نقطة من معيار الـ PDF (Bottom-Left) إلى بكسلات الشاشة (Top-Left)
  static Offset pdfPointToScreen({
    required Offset pdfPoint,
    required Size pageSizeOnScreen,
    required Size originalPdfPageSize,
  }) {
    if (originalPdfPageSize.width <= 0 || originalPdfPageSize.height <= 0) {
      return pdfPoint;
    }

    final scaleX = pageSizeOnScreen.width / originalPdfPageSize.width;
    final scaleY = pageSizeOnScreen.height / originalPdfPageSize.height;

    final screenX = pdfPoint.dx * scaleX;
    final screenY = pageSizeOnScreen.height - (pdfPoint.dy * scaleY);

    return Offset(screenX, screenY);
  }

  /// تحويل مستطيل مرسوم على الشاشة (Screen Rect) إلى مستطيل قياسي في الـ PDF
  static Rect screenRectToPdfRect({
    required Rect screenRect,
    required Size pageSizeOnScreen,
    required Size originalPdfPageSize,
  }) {
    final bottomLeft = screenToPdfPoint(
      screenPoint: Offset(screenRect.left, screenRect.bottom),
      pageSizeOnScreen: pageSizeOnScreen,
      originalPdfPageSize: originalPdfPageSize,
    );

    final topRight = screenToPdfPoint(
      screenPoint: Offset(screenRect.right, screenRect.top),
      pageSizeOnScreen: pageSizeOnScreen,
      originalPdfPageSize: originalPdfPageSize,
    );

    return Rect.fromPoints(bottomLeft, topRight);
  }

  /// تحويل مستطيل من الـ PDF إلى مستطيل على الشاشة للرسم بواسطة الـ Canvas
  static Rect pdfRectToScreenRect({
    required Rect pdfRect,
    required Size pageSizeOnScreen,
    required Size originalPdfPageSize,
  }) {
    final topLeft = pdfPointToScreen(
      pdfPoint: Offset(pdfRect.left, pdfRect.top),
      pageSizeOnScreen: pageSizeOnScreen,
      originalPdfPageSize: originalPdfPageSize,
    );

    final bottomRight = pdfPointToScreen(
      pdfPoint: Offset(pdfRect.right, pdfRect.bottom),
      pageSizeOnScreen: pageSizeOnScreen,
      originalPdfPageSize: originalPdfPageSize,
    );

    return Rect.fromPoints(topLeft, bottomRight);
  }

  /// تحويل مسار نقاط الحبر من بكسلات الشاشة إلى نقاط الـ PDF القياسية (مع الحفاظ على الضغط والميلان)
  static List<InkPoint> screenToPdfInkPoints({
    required List<InkPoint> screenPoints,
    required Size pageSizeOnScreen,
    required Size originalPdfPageSize,
  }) {
    return screenPoints.map((p) {
      final pdfOffset = screenToPdfPoint(
        screenPoint: p.offset,
        pageSizeOnScreen: pageSizeOnScreen,
        originalPdfPageSize: originalPdfPageSize,
      );
      return p.copyWith(x: pdfOffset.dx, y: pdfOffset.dy);
    }).toList();
  }

  /// تحويل مسار نقاط الحبر من نقاط الـ PDF إلى بكسلات الشاشة الحالية للرسم
  static List<InkPoint> pdfToScreenInkPoints({
    required List<InkPoint> pdfPoints,
    required Size pageSizeOnScreen,
    required Size originalPdfPageSize,
  }) {
    return pdfPoints.map((p) {
      final screenOffset = pdfPointToScreen(
        pdfPoint: p.offset,
        pageSizeOnScreen: pageSizeOnScreen,
        originalPdfPageSize: originalPdfPageSize,
      );
      return p.copyWith(x: screenOffset.dx, y: screenOffset.dy);
    }).toList();
  }

  /// حساب المستطيل المحيط لضربة الحبر في فضاء الـ PDF
  static Rect computePdfBoundingBox(List<InkPoint> pdfPoints, double pdfStrokeWidth) {
    if (pdfPoints.isEmpty) return Rect.zero;

    double minX = pdfPoints.first.x;
    double maxX = pdfPoints.first.x;
    double minY = pdfPoints.first.y;
    double maxY = pdfPoints.first.y;

    for (final p in pdfPoints) {
      minX = math.min(minX, p.x);
      maxX = math.max(maxX, p.x);
      minY = math.min(minY, p.y);
      maxY = math.max(maxY, p.y);
    }

    return Rect.fromLTRB(minX, minY, maxX, maxY).inflate(pdfStrokeWidth);
  }
}
