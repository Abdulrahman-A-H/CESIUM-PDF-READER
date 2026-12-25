import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../domain/models/pdf_annotation.dart';
import '../controllers/annotation_controller.dart';
import '../../../../core/utils/coordinate_converter.dart';
import '../../../drawing_engine/domain/models/brush_type.dart';
import '../../../drawing_engine/domain/models/ink_point.dart';
import '../../../drawing_engine/domain/stylus_input_filter.dart';
import '../../../drawing_engine/domain/stroke_generator.dart';

/// طبقة الرسم التفاعلية فوق صفحة الـ PDF (Interactive Annotation & Inking Overlay)
/// تدعم:
/// 1. حساسية الضغط العالية للأقلام الرقمية (Stylus Pressure Sensitivity)
/// 2. رفض راحة اليد التلقائي (Hardware Palm Rejection)
/// 3. تنعيم المسارات بخوارزمية Perfect Freehand لمختلف أنواع الفرش (Fountain, Pencil, Highlighter)
/// 4. أدوات الأشكال والتظليل المستطيل مع أوضاع المزج المتقدمة (Multiply, Screen, etc.)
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
  // لإدارة رسم الأشكال الهندسية (مستطيل، مربع)
  Offset? _shapeDragStart;
  Offset? _shapeDragCurrent;

  // لإدارة رسم ضربات القلم الحي بحساسية الضغط
  final List<InkPoint> _activeInkPoints = [];

  void _onPointerDown(PointerDownEvent event) {
    final state = ref.read(annotationProvider);
    if (!state.isDrawingActive) return;

    final localPos = event.localPosition;

    // إذا قُلب القلم (طرف الممحاة) أو كانت أداة الممحاة مختارة، يمسح تلقائياً
    if (event.kind == PointerDeviceKind.invertedStylus ||
        state.activeTool == AnnotationType.eraser) {
      _eraseAtScreenPos(localPos);
      return;
    }

    if (state.isInkDrawingActive) {
      // بدء ضربة قلم رقمي جديدة بحساسية الضغط
      final pressure = StylusInputFilter.resolvePressure(event);
      setState(() {
        _activeInkPoints.clear();
        _activeInkPoints.add(
          InkPoint(
            x: localPos.dx,
            y: localPos.dy,
            pressure: pressure,
            tilt: event.tilt,
            timestamp: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      });
    } else {
      // بدء رسم شكل هندسي (مستطيل)
      setState(() {
        _shapeDragStart = localPos;
        _shapeDragCurrent = localPos;
      });
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    final state = ref.read(annotationProvider);
    if (!state.isDrawingActive) return;

    final localPos = event.localPosition;

    if (event.kind == PointerDeviceKind.invertedStylus ||
        state.activeTool == AnnotationType.eraser) {
      _eraseAtScreenPos(localPos);
      return;
    }

    if (state.isInkDrawingActive) {
      final pressure = StylusInputFilter.resolvePressure(event);
      setState(() {
        _activeInkPoints.add(
          InkPoint(
            x: localPos.dx,
            y: localPos.dy,
            pressure: pressure,
            tilt: event.tilt,
            timestamp: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      });
    } else if (_shapeDragStart != null) {
      setState(() {
        _shapeDragCurrent = localPos;
      });
    }
  }

  void _eraseAtScreenPos(Offset localPos) {
    final scale = CoordinateConverter.computeScale(
      pageSizeOnScreen: widget.pageSizeOnScreen,
      originalPdfPageSize: widget.originalPdfPageSize,
    );
    final pdfPoint = CoordinateConverter.screenToPdfPoint(
      screenPoint: localPos,
      pageSizeOnScreen: widget.pageSizeOnScreen,
      originalPdfPageSize: widget.originalPdfPageSize,
    );
    final pdfThreshold = 18.0 / (scale > 0 ? scale : 1.0);
    final changed = ref.read(annotationProvider.notifier).eraseAtPoint(
      pdfPoint,
      widget.pageNumber,
      threshold: pdfThreshold,
    );
    if (changed) {
      widget.onAnnotationCommitted?.call();
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    final state = ref.read(annotationProvider);
    if (!state.isDrawingActive) return;

    if (state.isInkDrawingActive && _activeInkPoints.isNotEmpty) {
      // تحويل نقاط القلم من الشاشة إلى إحداثيات الـ PDF القياسية (72 DPI) لتثبت مع أي Zoom
      final pdfPoints = CoordinateConverter.screenToPdfInkPoints(
        screenPoints: _activeInkPoints,
        pageSizeOnScreen: widget.pageSizeOnScreen,
        originalPdfPageSize: widget.originalPdfPageSize,
      );
      final pdfStrokeWidth = state.activeBrush.baseSize * state.strokeSizeMultiplier;
      final bounds = CoordinateConverter.computePdfBoundingBox(pdfPoints, pdfStrokeWidth);

      final newStroke = InkStroke(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        pageNumber: widget.pageNumber,
        brushType: state.activeBrush,
        points: pdfPoints,
        color: state.activeColor,
        strokeWidth: pdfStrokeWidth,
        opacity: state.activeOpacity,
        blendMode: state.activeBrush.blendMode,
        boundingBox: bounds,
      );

      ref.read(annotationProvider.notifier).addInkStroke(newStroke);
      widget.onAnnotationCommitted?.call();
      setState(() {
        _activeInkPoints.clear();
      });
    } else if (_shapeDragStart != null && _shapeDragCurrent != null) {
      // إنهاء رسم الشكل الهندسي
      final screenRect = Rect.fromPoints(_shapeDragStart!, _shapeDragCurrent!);

      if (screenRect.width > 5 && screenRect.height > 5) {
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
      setState(() {
        _shapeDragStart = null;
        _shapeDragCurrent = null;
      });
    }
  }

  void _onPointerCancel() {
    setState(() {
      _activeInkPoints.clear();
      _shapeDragStart = null;
      _shapeDragCurrent = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final annotState = ref.watch(annotationProvider);
    // نتجنب إعادة رسم العناصر المضمنة فعلياً داخل الـ PDF منذ فتحه حتى لا تتضاعف الشفافية فوق طبقة PDFium
    final pageAnnotations = annotState.annotations
        .where((a) => a.pageNumber == widget.pageNumber && !annotState.embeddedInPdfIds.contains(a.id))
        .toList();
    final pageInkStrokes = annotState.inkStrokes
        .where((s) => s.pageNumber == widget.pageNumber && !annotState.embeddedInPdfIds.contains(s.id))
        .toList();

    Widget overlay = CustomPaint(
      size: widget.pageSizeOnScreen,
      painter: _AdvancedAnnotationPainter(
        annotations: pageAnnotations,
        inkStrokes: pageInkStrokes,
        activeInkPoints: _activeInkPoints,
        activeBrush: annotState.activeBrush,
        strokeSizeMultiplier: annotState.strokeSizeMultiplier,
        pageSizeOnScreen: widget.pageSizeOnScreen,
        originalPdfPageSize: widget.originalPdfPageSize,
        currentDragRect: (_shapeDragStart != null && _shapeDragCurrent != null)
            ? Rect.fromPoints(_shapeDragStart!, _shapeDragCurrent!)
            : null,
        activeColor: annotState.activeColor,
        activeOpacity: annotState.activeOpacity,
        activeBlendMode: annotState.activeBlendMode,
      ),
    );

    if (annotState.isDrawingActive) {
      return RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: <Type, GestureRecognizerFactory>{
          _StylusDrawingGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<_StylusDrawingGestureRecognizer>(
            () => _StylusDrawingGestureRecognizer(
              allowFingerDrawing: annotState.drawWithFinger,
              onDown: _onPointerDown,
              onMove: _onPointerMove,
              onUp: _onPointerUp,
              onCancel: _onPointerCancel,
            ),
            (_StylusDrawingGestureRecognizer instance) {
              instance
                ..allowFingerDrawing = annotState.drawWithFinger
                ..onDown = _onPointerDown
                ..onMove = _onPointerMove
                ..onUp = _onPointerUp
                ..onCancel = _onPointerCancel;
            },
          ),
        },
        child: overlay,
      );
    } else {
      return IgnorePointer(
        child: overlay,
      );
    }
  }
}

/// مُعرّف إيماءات ذكي يشارك في حلبة الإيماءات (Gesture Arena):
/// يقبل القلم الرقمي (Stylus) فوراً للرسم، ويرفض لمسات الإصبع (Touch)
/// لتمر بشفافية تامة إلى عارض الـ PDF للتمرير والتكبير تلقائياً بدون تبديل يدوي.
class _StylusDrawingGestureRecognizer extends OneSequenceGestureRecognizer {
  bool allowFingerDrawing;
  ValueChanged<PointerDownEvent>? onDown;
  ValueChanged<PointerMoveEvent>? onMove;
  ValueChanged<PointerUpEvent>? onUp;
  VoidCallback? onCancel;

  _StylusDrawingGestureRecognizer({
    required this.allowFingerDrawing,
    this.onDown,
    this.onMove,
    this.onUp,
    this.onCancel,
  });

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus) {
      StylusInputFilter.isPalmEvent(event);
      return true;
    }

    if (allowFingerDrawing &&
        event.kind == PointerDeviceKind.touch &&
        !StylusInputFilter.isPalmEvent(event)) {
      return true;
    }

    // رفض لمس الإصبع/راحة اليد حتى يمر مباشرة للـ PdfViewer للتمرير والزوم
    return false;
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    onDown?.call(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      onMove?.call(event);
    } else if (event is PointerUpEvent) {
      if (event.kind == PointerDeviceKind.stylus ||
          event.kind == PointerDeviceKind.invertedStylus) {
        StylusInputFilter.isPalmEvent(event);
      }
      onUp?.call(event);
      stopTrackingPointer(event.pointer);
    } else if (event is PointerCancelEvent) {
      if (event.kind == PointerDeviceKind.stylus ||
          event.kind == PointerDeviceKind.invertedStylus) {
        StylusInputFilter.isPalmEvent(event);
      }
      onCancel?.call();
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  String get debugDescription => 'stylus_drawing';

  @override
  void didStopTrackingLastPointer(int pointer) {}
}

/// الرسام الهندسي المتقدم لضربات الحبر والأشكال بأوضاع المزج
class _AdvancedAnnotationPainter extends CustomPainter {
  final List<PdfAnnotation> annotations;
  final List<InkStroke> inkStrokes;
  final List<InkPoint> activeInkPoints;
  final BrushType activeBrush;
  final double strokeSizeMultiplier;
  final Size pageSizeOnScreen;
  final Size originalPdfPageSize;
  final Rect? currentDragRect;
  final Color activeColor;
  final double activeOpacity;
  final AnnotationBlendMode activeBlendMode;

  _AdvancedAnnotationPainter({
    required this.annotations,
    required this.inkStrokes,
    required this.activeInkPoints,
    required this.activeBrush,
    required this.strokeSizeMultiplier,
    required this.pageSizeOnScreen,
    required this.originalPdfPageSize,
    this.currentDragRect,
    required this.activeColor,
    required this.activeOpacity,
    required this.activeBlendMode,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final scale = CoordinateConverter.computeScale(
      pageSizeOnScreen: pageSizeOnScreen,
      originalPdfPageSize: originalPdfPageSize,
    );

    // 1. رسم الإضافات الهندسية (المستطيلات والصناديق السابقة)
    for (final annot in annotations) {
      final screenRect = CoordinateConverter.pdfRectToScreenRect(
        pdfRect: annot.pdfRect,
        pageSizeOnScreen: pageSizeOnScreen,
        originalPdfPageSize: originalPdfPageSize,
      );

      final paint = Paint()
        ..color = annot.color.withOpacity(annot.opacity)
        ..style = annot.isFilled ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = annot.strokeWidth * scale
        ..blendMode = annot.blendMode.flutterBlendMode;

      canvas.drawRect(screenRect, paint);
    }

    // 2. رسم ضربات الحبر المكتملة السابقة بعد تحويلها من إحداثيات الـ PDF إلى الشاشة الحالية
    for (final stroke in inkStrokes) {
      final screenPoints = CoordinateConverter.pdfToScreenInkPoints(
        pdfPoints: stroke.points,
        pageSizeOnScreen: pageSizeOnScreen,
        originalPdfPageSize: originalPdfPageSize,
      );

      final path = StrokeGenerator.generateStrokePath(
        points: screenPoints,
        brushType: stroke.brushType,
        baseStrokeWidth: stroke.strokeWidth,
        scale: scale,
      );

      final paint = Paint()
        ..color = stroke.color.withOpacity(stroke.opacity)
        ..style = PaintingStyle.fill
        ..blendMode = stroke.blendMode;

      canvas.drawPath(path, paint);
    }

    // 3. رسم ضربة الحبر الحالية المباشرة أثناء حركة القلم
    if (activeInkPoints.isNotEmpty) {
      final activePath = StrokeGenerator.generateStrokePath(
        points: activeInkPoints,
        brushType: activeBrush,
        sizeMultiplier: strokeSizeMultiplier,
        scale: scale,
      );

      final activeInkPaint = Paint()
        ..color = activeColor.withOpacity(activeOpacity)
        ..style = PaintingStyle.fill
        ..blendMode = activeBrush.blendMode;

      canvas.drawPath(activePath, activeInkPaint);
    }

    // 4. رسم المستطيل النشط أثناء السحب للأشكال الهندسية
    if (currentDragRect != null) {
      final activePaint = Paint()
        ..color = activeColor.withOpacity(activeOpacity)
        ..style = PaintingStyle.fill
        ..blendMode = activeBlendMode.flutterBlendMode;

      canvas.drawRect(currentDragRect!, activePaint);

      final borderPaint = Paint()
        ..color = Colors.white.withOpacity(0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawRect(currentDragRect!, borderPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _AdvancedAnnotationPainter oldDelegate) => true;
}
