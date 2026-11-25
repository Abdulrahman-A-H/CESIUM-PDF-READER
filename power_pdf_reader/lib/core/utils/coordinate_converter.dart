import 'package:flutter/material.dart';

/// محول الإحداثيات الهندسية الدقيق بين شاشة العرض (Screen Pixels) وصفحة الـ PDF (72 DPI Points)
/// يحل المشكلة الهندسية المعقدة لتحويل الإحداثيات مع مراعاة التكبير (Zoom) والتحريك (Pan)
class CoordinateConverter {
  /// تحويل نقطة من بكسلات الشاشة (Local Viewport) إلى نقاط الـ PDF القياسية (PDF Points)
  ///
  /// * في Flutter: نقطة البداية (0, 0) تكون في أعلى اليسار (Top-Left)، وتتزايد Y للأسفل.
  /// * في معيار PDF (ISO 32000): نقطة البداية (0, 0) تكون في أسفل اليسار (Bottom-Left)، وتتزايد Y للأعلى.
  static Offset screenToPdfPoint({
    required Offset screenPoint,
    required Size pageSizeOnScreen,
    required Size originalPdfPageSize,
  }) {
    final scaleX = originalPdfPageSize.width / pageSizeOnScreen.width;
    final scaleY = originalPdfPageSize.height / pageSizeOnScreen.height;

    // حساب الإحداثيات بالنسبة لحجم الصفحة المعروضة
    final pdfX = screenPoint.dx * scaleX;
    // قلب محور Y ليتطابق مع معيار الـ PDF (Bottom-Left Origin)
    final pdfY = (pageSizeOnScreen.height - screenPoint.dy) * scaleY;

    return Offset(pdfX, pdfY);
  }

  /// تحويل نقطة من معيار الـ PDF (Bottom-Left) إلى بكسلات الشاشة (Top-Left)
  static Offset pdfPointToScreen({
    required Offset pdfPoint,
    required Size pageSizeOnScreen,
    required Size originalPdfPageSize,
  }) {
    final scaleX = pageSizeOnScreen.width / originalPdfPageSize.width;
    final scaleY = pageSizeOnScreen.height / originalPdfPageSize.height;

    final screenX = pdfPoint.dx * scaleX;
    // إعادة قلب محور Y ليتطابق مع الشاشة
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
}
