import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../domain/models/pdf_annotation.dart';
import '../controllers/annotation_controller.dart';
import '../../../../core/utils/coordinate_converter.dart';

/// طبقة الرسم التفاعلية فوق صفحة الـ PDF (Interactive Annotation Overlay)
/// ترسم الإضافات الحالية بنمط المزج المختار (Multiply, Screen, etc.) وتلتقط الرسم المباشر
class AnnotationOverlay extends ConsumerStatefulWidget {
  final int pageNumber;
  final Size pageSizeOnScreen;
  final Size originalPdfPageSize;
  final VoidCallback? onAnnotationCommitted;

  const AnnotationOverlay({
    super.key,
    required this.pageNumber,
    required this.pageSizeOnScreen,
    required this.originalPdfPageSize,
    this.onAnnotationCommitted,
  });

  @override
  ConsumerState<AnnotationOverlay> createState() => _AnnotationOverlayState();
}

class _AnnotationOverlayState extends ConsumerState<AnnotationOverlay> {
  Offset? _dragStart;
  Offset? _dragCurrent;

  void _onPanStart(DragStartDetails details) {
    final state = ref.read(annotationProvider);
    if (!state.isDrawingActive) return;

    setState(() {
      _dragStart = details.localPosition;
      _dragCurrent = details.localPosition;
    });
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final state = ref.read(annotationProvider);
    if (!state.isDrawingActive || _dragStart == null) return;

    setState(() {
      _dragCurrent = details.localPosition;
    });
  }

  void _onPanEnd(DragEndDetails details) {
    final state = ref.read(annotationProvider);
    if (!state.isDrawingActive || _dragStart == null || _dragCurrent == null) {
      _resetDrag();
      return;
    }

    final screenRect = Rect.fromPoints(_dragStart!, _dragCurrent!);

    // تجاهل اللمسات العشوائية الصغيرة جداً
    if (screenRect.width > 5 && screenRect.height > 5) {
      // تحويل مستطيل الشاشة إلى إحداثيات الـ PDF القياسية (72 DPI)
      final pdfRect = CoordinateConverter.screenRectToPdfRect(
        screenRect: screenRect,
        pageSizeOnScreen: widget.pageSizeOnScreen,
        originalPdfPageSize: widget.originalPdfPageSize,
      );

      final newAnnotation = PdfAnnotation(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        pageNumber: widget.pageNumber,
        type: state.activeTool ?? AnnotationType.highlightRect,
        pdfRect: pdfRect,
        color: state.activeColor,
        opacity: state.activeOpacity,
        blendMode: state.activeBlendMode,
        isFilled: true,
        createdAt: DateTime.now(),
      );

      ref.read(annotationProvider.notifier).addAnnotation(newAnnotation);
      widget.onAnnotationCommitted?.call();
    }

    _resetDrag();
  }

  void _resetDrag() {
    setState(() {
      _dragStart = null;
      _dragCurrent = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final annotState = ref.watch(annotationProvider);
    final pageAnnotations = annotState.annotations.where((a) => a.pageNumber == widget.pageNumber).toList();

    Widget overlay = CustomPaint(
      size: widget.pageSizeOnScreen,
      painter: _AnnotationPainter(
        annotations: pageAnnotations,
        pageSizeOnScreen: widget.pageSizeOnScreen,
        originalPdfPageSize: widget.originalPdfPageSize,
        currentDragRect: (_dragStart != null && _dragCurrent != null)
            ? Rect.fromPoints(_dragStart!, _dragCurrent!)
            : null,
        activeColor: annotState.activeColor,
        activeOpacity: annotState.activeOpacity,
        activeBlendMode: annotState.activeBlendMode,
      ),
    );

    // إذا كانت أداة الرسم نشطة، تلتقط الطبقة اللمسات للرسم
    // وإذا لم تكن نشطة، يمرر اللمس للعارض لتقليب الصفحات والزوم بحرية
    if (annotState.isDrawingActive) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: _onPanStart,
        onPanUpdate: _onPanUpdate,
        onPanEnd: _onPanEnd,
        child: overlay,
      );
    } else {
      return IgnorePointer(
        child: overlay,
      );
    }
  }
}

/// الرسام المخصص لرسم الإضافات بوضع المزج الحقيقي (Multiply / Screen / etc.)
class _AnnotationPainter extends CustomPainter {
  final List<PdfAnnotation> annotations;
  final Size pageSizeOnScreen;
  final Size originalPdfPageSize;
  final Rect? currentDragRect;
  final Color activeColor;
  final double activeOpacity;
  final AnnotationBlendMode activeBlendMode;

  _AnnotationPainter({
    required this.annotations,
    required this.pageSizeOnScreen,
    required this.originalPdfPageSize,
    this.currentDragRect,
    required this.activeColor,
    required this.activeOpacity,
    required this.activeBlendMode,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. رسم الإضافات المؤكدة السابقة المحفوظة في هذه الصفحة
    for (final annot in annotations) {
      final screenRect = CoordinateConverter.pdfRectToScreenRect(
        pdfRect: annot.pdfRect,
        pageSizeOnScreen: pageSizeOnScreen,
        originalPdfPageSize: originalPdfPageSize,
      );

      final paint = Paint()
        ..color = annot.color.withOpacity(annot.opacity)
        ..style = annot.isFilled ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = annot.strokeWidth
        ..blendMode = annot.blendMode.flutterBlendMode;

      canvas.drawRect(screenRect, paint);
    }

    // 2. رسم المستطيل النشط أثناء سحب الإصبع حالياً
    if (currentDragRect != null) {
      final activePaint = Paint()
        ..color = activeColor.withOpacity(activeOpacity)
        ..style = PaintingStyle.fill
        ..blendMode = activeBlendMode.flutterBlendMode;

      canvas.drawRect(currentDragRect!, activePaint);

      // رسم إطار خفيف لتوضيح حدود التحديد أثناء السحب
      final borderPaint = Paint()
        ..color = Colors.white.withOpacity(0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawRect(currentDragRect!, borderPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _AnnotationPainter oldDelegate) => true;
}
