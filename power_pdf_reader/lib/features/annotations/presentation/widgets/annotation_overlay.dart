import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../domain/models/pdf_annotation.dart';
import '../controllers/annotation_controller.dart';
import '../../../../core/utils/coordinate_converter.dart';
import '../../../drawing_engine/domain/models/brush_type.dart';
import '../../../drawing_engine/domain/models/ink_point.dart';
import '../../../drawing_engine/domain/stylus_input_filter.dart';
import '../../../drawing_engine/domain/stroke_generator.dart';
import '../../../palette/presentation/widgets/advanced_color_picker_sheet.dart';
import '../../../stamps/data/stamp_image_cache.dart';
import '../../../stamps/presentation/controllers/stamp_controller.dart';
import 'selection_properties_sheet.dart';

enum _LiveMode { none, ink, line, rect, lasso, dragSelection, resizeSelection, rotateSelection, eraser }

enum _ResizeHandleType { corner, horizontal, vertical }

class _SelectedRectDrawable {
  final Rect rect;
  final Color color;
  final double opacity;
  final BlendMode blendMode;
  final bool isFilled;
  final double strokeWidth;
  final bool isStamp;
  final ui.Image? stampImage;
  final double rotation;
  final bool overlayBoost;

  const _SelectedRectDrawable({
    required this.rect,
    required this.color,
    required this.opacity,
    required this.blendMode,
    required this.isFilled,
    required this.strokeWidth,
    this.isStamp = false,
    this.stampImage,
    this.rotation = 0.0,
    this.overlayBoost = false,
  });
}

class _SelectedStrokeDrawable {
  final Path? path;
  final Offset? singlePoint;
  final Color color;
  final double opacity;
  final double strokeWidth;
  final BlendMode blendMode;
  final bool isStrokeStyle;
  final Offset? arrowStartTip;
  final Offset? arrowStartFrom;
  final Offset? arrowEndTip;
  final Offset? arrowEndFrom;

  const _SelectedStrokeDrawable({
    this.path,
    this.singlePoint,
    required this.color,
    required this.opacity,
    required this.strokeWidth,
    required this.blendMode,
    required this.isStrokeStyle,
    this.arrowStartTip,
    this.arrowStartFrom,
    this.arrowEndTip,
    this.arrowEndFrom,
  });
}

class _LiveDrawNotifier extends ChangeNotifier {
  _LiveMode mode = _LiveMode.none;

  // للرسم الحبري الحي
  Path? liveInkPath;
  Path? liveFountainPath;
  Offset? lastPoint;
  Offset? lastMid;
  Offset? singlePoint;
  int pointCount = 0;

  // للتظليل المستطيل الحي
  Rect? liveDragRect;

  // خطوط المحاذاة التلقائية (Smart Guides)
  double? snapGuideX;
  double? snapGuideY;

  // لأداة الخط المستقيم الحي
  Offset? lineStart;
  Offset? lineEnd;
  double lineAngleDeg = 0.0;
  bool lineArrowStart = false;
  bool lineArrowEnd = false;

  // لأداة التحديد الحر (Lasso)
  final List<Offset> lassoPoints = [];

  // لمؤشر الممحاة الحي
  Offset? eraserPos;
  double eraserRadius = 10.0;

  // لتحريك وتغيير حجم العناصر المحددة بدون إعادة بناء الويدجت
  Offset dragOffset = Offset.zero;
  Offset? resizeAnchor;
  double resizeScaleX = 1.0;
  double resizeScaleY = 1.0;
  double liveRotationDelta = 0.0;
  bool hasStampSelected = false;
  bool allowFreeResize = false;
  Rect? selectionBox;
  List<_SelectedRectDrawable> selectedRects = const [];
  List<_SelectedStrokeDrawable> selectedStrokes = const [];

  Color color = const Color(0xFF1E88E5);
  double opacity = 1.0;
  double strokeWidth = 2.5;
  BlendMode blendMode = BlendMode.srcOver;
  bool overlayBoost = false;
  StrokeLineStyle lineStyle = StrokeLineStyle.solid;
  double dashLength = 8.0;
  double dashGap = 6.0;

  void resetTransient() {
    mode = _LiveMode.none;
    liveInkPath = null;
    liveFountainPath = null;
    lastPoint = null;
    lastMid = null;
    singlePoint = null;
    pointCount = 0;
    liveDragRect = null;
    snapGuideX = null;
    snapGuideY = null;
    lineStart = null;
    lineEnd = null;
    lineAngleDeg = 0.0;
    lineArrowStart = false;
    lineArrowEnd = false;
    lassoPoints.clear();
    eraserPos = null;
    dragOffset = Offset.zero;
    resizeAnchor = null;
    resizeScaleX = 1.0;
    resizeScaleY = 1.0;
    liveRotationDelta = 0.0;
    overlayBoost = false;
    notifyListeners();
  }

  void notify() => notifyListeners();
}

/// طبقة الرسم التفاعلية منخفضة الكمون (Zero-Latency Stylus Pen + Rectangle Highlighter + Lasso)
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
  final _LiveDrawNotifier _liveNotifier = _LiveDrawNotifier();
  final List<Offset> _activeScreenPoints = [];
  final List<InkPoint> _activeFountainPoints = [];
  bool _isFingerFountain = false;
  final Map<String, Path> _cachedStrokePaths = {};
  Size? _cachedPageSize;

  Offset? _shapeDragStart;
  Offset? _shapeDragCurrent;
  Offset? _lineStart;
  final List<double> _snapTargetXs = [];
  final List<double> _snapTargetYs = [];
  Offset? _dragStartScreen;
  Offset? _resizeAnchorScreen;
  Offset? _resizeInitialVec;
  _ResizeHandleType _resizeHandleType = _ResizeHandleType.corner;
  double _rotateStartAngle = 0.0;
  Offset? _rotateCenterScreen;
  int _stampImageRevision = 0;
  final Set<String> _loadingStampIds = {};
  int? _activePointerId;
  int _lassoLookupSeq = 0;
  bool _erasedDuringGesture = false;
  bool _pushedEraseHistory = false;

  @override
  void dispose() {
    if (_activePointerId != null) {
      StylusInputFilter.releasePointer(_activePointerId!);
      _activePointerId = null;
    }
    _liveNotifier.dispose();
    super.dispose();
  }

  void _closeOpenPanelIfAny() {
    if (ref.read(openToolPanelProvider) != null) {
      ref.read(openToolPanelProvider.notifier).state = null;
    }
  }

  Rect? _computeSelectionScreenBox(
    List<PdfAnnotation> selectedAnnots,
    List<InkStroke> selectedStrokes,
  ) {
    if (selectedAnnots.isEmpty && selectedStrokes.isEmpty) return null;

    double minX = double.infinity;
    double minY = double.infinity;
    double maxX = double.negativeInfinity;
    double maxY = double.negativeInfinity;

    for (final a in selectedAnnots) {
      final r = CoordinateConverter.pdfRectToScreenRect(
        pdfRect: a.pdfRect,
        pageSizeOnScreen: widget.pageSizeOnScreen,
        originalPdfPageSize: widget.originalPdfPageSize,
      );
      minX = math.min(minX, r.left);
      minY = math.min(minY, r.top);
      maxX = math.max(maxX, r.right);
      maxY = math.max(maxY, r.bottom);
    }

    final scale = CoordinateConverter.computeScale(
      pageSizeOnScreen: widget.pageSizeOnScreen,
      originalPdfPageSize: widget.originalPdfPageSize,
    );

    for (final s in selectedStrokes) {
      final pad = (s.strokeWidth * scale) * 0.6;
      for (final p in s.points) {
        final sp = CoordinateConverter.pdfPointToScreen(
          pdfPoint: p.offset,
          pageSizeOnScreen: widget.pageSizeOnScreen,
          originalPdfPageSize: widget.originalPdfPageSize,
        );
        minX = math.min(minX, sp.dx - pad);
        minY = math.min(minY, sp.dy - pad);
        maxX = math.max(maxX, sp.dx + pad);
        maxY = math.max(maxY, sp.dy + pad);
      }
    }

    if (!minX.isFinite) return null;
    return Rect.fromLTRB(minX, minY, maxX, maxY).inflate(8.0);
  }

  void _syncSelectedDrawables(
    AnnotationState state,
    List<PdfAnnotation> pageAnnotations,
    List<InkStroke> pageInkStrokes,
  ) {
    if (!state.isLassoActive ||
        !state.hasSelection ||
        state.selectedPageNumber != widget.pageNumber) {
      _liveNotifier.selectionBox = null;
      _liveNotifier.selectedRects = const [];
      _liveNotifier.selectedStrokes = const [];
      return;
    }

    final selAnnots = pageAnnotations
        .where((a) => state.selectedAnnotationIds.contains(a.id))
        .toList();
    final selStrokes = pageInkStrokes
        .where((s) => state.selectedInkStrokeIds.contains(s.id))
        .toList();

    final box = _computeSelectionScreenBox(selAnnots, selStrokes);
    final scale = CoordinateConverter.computeScale(
      pageSizeOnScreen: widget.pageSizeOnScreen,
      originalPdfPageSize: widget.originalPdfPageSize,
    );

    final rectDrawables = selAnnots.map((a) {
      final r = CoordinateConverter.pdfRectToScreenRect(
        pdfRect: a.pdfRect,
        pageSizeOnScreen: widget.pageSizeOnScreen,
        originalPdfPageSize: widget.originalPdfPageSize,
      );
      return _SelectedRectDrawable(
        rect: r,
        color: a.color,
        opacity: a.opacity,
        blendMode: a.blendMode.flutterBlendMode,
        isFilled: a.isFilled,
        strokeWidth: a.strokeWidth * scale,
        isStamp: a.type == AnnotationType.stamp,
        stampImage: a.type == AnnotationType.stamp && a.stampId != null
            ? StampImageCache.getCached(a.stampId!)
            : null,
        rotation: a.rotation,
        overlayBoost:
            a.overlayBoost && a.blendMode == AnnotationBlendMode.lighten,
      );
    }).toList(growable: false);

    final strokeDrawables = <_SelectedStrokeDrawable>[];
    for (final s in selStrokes) {
      if (s.points.isEmpty) continue;
      if (s.brushType == BrushType.ballpoint) {
        if (s.points.length == 1) {
          final sp = CoordinateConverter.pdfPointToScreen(
            pdfPoint: s.points.first.offset,
            pageSizeOnScreen: widget.pageSizeOnScreen,
            originalPdfPageSize: widget.originalPdfPageSize,
          );
          strokeDrawables.add(
            _SelectedStrokeDrawable(
              singlePoint: sp,
              color: s.color,
              opacity: s.opacity,
              strokeWidth: s.strokeWidth * scale,
              blendMode: s.blendMode,
              isStrokeStyle: false,
            ),
          );
        } else {
          final basePath = _cachedStrokePaths.putIfAbsent(s.id, () {
            final pts = CoordinateConverter.pdfToScreenInkPoints(
              pdfPoints: s.points,
              pageSizeOnScreen: widget.pageSizeOnScreen,
              originalPdfPageSize: widget.originalPdfPageSize,
            ).map((p) => p.offset).toList(growable: false);
            return StrokeGenerator.generateCenterlinePath(pts);
          });
          final sw = s.strokeWidth * scale;
          final trimmedPath = (s.arrowStart || s.arrowEnd)
              ? _trimPathForArrows(
                  basePath,
                  strokeWidth: sw,
                  trimStart: s.arrowStart,
                  trimEnd: s.arrowEnd,
                )
              : basePath;
          final path = _applyStrokeLineStyle(
            trimmedPath,
            style: s.lineStyle,
            dash: s.dashLength * scale,
            gap: s.dashGap * scale,
            strokeWidth: sw,
          );
          Offset? startTip, startFrom, endTip, endFrom;
          if (s.arrowStart && s.points.length >= 2) {
            startTip = CoordinateConverter.pdfPointToScreen(
              pdfPoint: s.points.first.offset,
              pageSizeOnScreen: widget.pageSizeOnScreen,
              originalPdfPageSize: widget.originalPdfPageSize,
            );
            startFrom = CoordinateConverter.pdfPointToScreen(
              pdfPoint: s.points[1].offset,
              pageSizeOnScreen: widget.pageSizeOnScreen,
              originalPdfPageSize: widget.originalPdfPageSize,
            );
          }
          if (s.arrowEnd && s.points.length >= 2) {
            endTip = CoordinateConverter.pdfPointToScreen(
              pdfPoint: s.points.last.offset,
              pageSizeOnScreen: widget.pageSizeOnScreen,
              originalPdfPageSize: widget.originalPdfPageSize,
            );
            endFrom = CoordinateConverter.pdfPointToScreen(
              pdfPoint: s.points[s.points.length - 2].offset,
              pageSizeOnScreen: widget.pageSizeOnScreen,
              originalPdfPageSize: widget.originalPdfPageSize,
            );
          }
          strokeDrawables.add(
            _SelectedStrokeDrawable(
              path: path,
              color: s.color,
              opacity: s.opacity,
              strokeWidth: s.strokeWidth * scale,
              blendMode: s.blendMode,
              isStrokeStyle: true,
              arrowStartTip: startTip,
              arrowStartFrom: startFrom,
              arrowEndTip: endTip,
              arrowEndFrom: endFrom,
            ),
          );
        }
      } else {
        final path = _cachedStrokePaths.putIfAbsent(s.id, () {
          final screenPoints = CoordinateConverter.pdfToScreenInkPoints(
            pdfPoints: s.points,
            pageSizeOnScreen: widget.pageSizeOnScreen,
            originalPdfPageSize: widget.originalPdfPageSize,
          );
          return StrokeGenerator.generateStrokePath(
            points: screenPoints,
            brushType: s.brushType,
            baseStrokeWidth: s.strokeWidth,
            scale: scale,
          );
        });
        strokeDrawables.add(
          _SelectedStrokeDrawable(
            path: path,
            color: s.color,
            opacity: s.opacity,
            strokeWidth: s.strokeWidth * scale,
            blendMode: s.blendMode,
            isStrokeStyle: false,
          ),
        );
      }
    }

    final hasStampSel = selAnnots.any((a) => a.type == AnnotationType.stamp);
    final isLineSelection = selAnnots.isEmpty &&
        selStrokes.isNotEmpty &&
        selStrokes.every(
          (s) => s.brushType == BrushType.ballpoint && s.points.length == 2,
        );
    _liveNotifier
      ..selectionBox = box
      ..hasStampSelected = hasStampSel
      ..allowFreeResize =
          !hasStampSel &&
          ((selAnnots.isNotEmpty && selStrokes.isEmpty) || isLineSelection)
      ..selectedRects = rectDrawables
      ..selectedStrokes = strokeDrawables;
  }

  void _onPointerDown(PointerDownEvent event) {
    var state = ref.read(annotationProvider);
    final isStylus = event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;

    if (!state.isDrawingActive && !isStylus) return;

    _closeOpenPanelIfAny();

    final localPos = event.localPosition;

    if (event.kind == PointerDeviceKind.invertedStylus ||
        state.activeTool == AnnotationType.eraser) {
      _activePointerId = event.pointer;
      _erasedDuringGesture = false;
      _pushedEraseHistory = false;
      _liveNotifier
        ..mode = _LiveMode.eraser
        ..eraserPos = localPos
        ..eraserRadius = state.eraserSize * 0.5;
      _liveNotifier.notify();
      _eraseAtScreenPos(localPos);
      return;
    }

    // عند الكتابة بالستايلس أثناء وضع التصفح، يتم تفعيل أداة القلم الأخيرة تلقائياً
    if (!state.isDrawingActive && isStylus) {
      ref.read(annotationProvider.notifier).activateStylusTool();
      state = ref.read(annotationProvider);
      if (!state.isDrawingActive) return;
    }

    // وضع أداة التحديد الحر (Lasso Tool)
    if (state.isLassoActive) {
      _activePointerId = event.pointer;
      final selBox = _liveNotifier.selectionBox;
      if (state.hasSelection &&
          state.selectedPageNumber == widget.pageNumber &&
          selBox != null) {
        final resizeHit = _hitTestResizeHandle(
          selBox,
          localPos,
          allowFreeResize: _liveNotifier.allowFreeResize,
        );
        if (resizeHit != null) {
          _resizeAnchorScreen = resizeHit.anchor;
          _resizeInitialVec = resizeHit.handle - resizeHit.anchor;
          _resizeHandleType = resizeHit.type;
          _liveNotifier
            ..mode = _LiveMode.resizeSelection
            ..resizeAnchor = resizeHit.anchor
            ..resizeScaleX = 1.0
            ..resizeScaleY = 1.0;
          _liveNotifier.notify();
          return;
        }
        if (_liveNotifier.hasStampSelected) {
          final rotHandle = Offset(selBox.center.dx, selBox.top - 28.0);
          if ((localPos - rotHandle).distance <= 18.0) {
            _rotateCenterScreen = selBox.center;
            _rotateStartAngle = math.atan2(
              localPos.dy - selBox.center.dy,
              localPos.dx - selBox.center.dx,
            );
            _liveNotifier
              ..mode = _LiveMode.rotateSelection
              ..liveRotationDelta = 0.0;
            _liveNotifier.notify();
            return;
          }
        }
        if (selBox.inflate(14.0).contains(localPos)) {
          // سحب وتحريك العناصر المحددة بزمن استجابة صفري
          if (state.alignmentSnapEnabled) {
            _collectSnapTargets(
              state,
              excludeAnnotationIds: state.selectedAnnotationIds,
              excludeInkStrokeIds: state.selectedInkStrokeIds,
            );
          } else {
            _snapTargetXs.clear();
            _snapTargetYs.clear();
          }
          _dragStartScreen = localPos;
          _liveNotifier
            ..mode = _LiveMode.dragSelection
            ..dragOffset = Offset.zero
            ..snapGuideX = null
            ..snapGuideY = null;
          _liveNotifier.notify();
          return;
        }
      }
      // بدء رسم حلقة تحديد جديدة
      _dragStartScreen = null;
      _resizeAnchorScreen = null;
      _resizeInitialVec = null;
      _liveNotifier
        ..mode = _LiveMode.lasso
        ..dragOffset = Offset.zero
        ..lassoPoints.clear()
        ..lassoPoints.add(localPos);
      _liveNotifier.notify();
      return;
    }

    final scale = CoordinateConverter.computeScale(
      pageSizeOnScreen: widget.pageSizeOnScreen,
      originalPdfPageSize: widget.originalPdfPageSize,
    );

    if (state.isStampToolActive) {
      final stampState = ref.read(stampLibraryProvider);
      final selectedStamp = stampState.selectedStamp;
      if (selectedStamp == null) return;

      var centerScreen = localPos;
      if (state.alignmentSnapEnabled) {
        _collectSnapTargets(state);
        centerScreen = _snapPointToGuides(localPos).point;
      }

      final defaultPdfWidth = selectedStamp.placementPdfWidth;
      final defaultPdfHeight = defaultPdfWidth / selectedStamp.aspectRatio;
      final pdfCenter = CoordinateConverter.screenToPdfPoint(
        screenPoint: centerScreen,
        pageSizeOnScreen: widget.pageSizeOnScreen,
        originalPdfPageSize: widget.originalPdfPageSize,
      );
      final pdfRect = Rect.fromCenter(
        center: pdfCenter,
        width: defaultPdfWidth,
        height: defaultPdfHeight,
      );

      final newAnnotation = PdfAnnotation(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        pageNumber: widget.pageNumber,
        type: AnnotationType.stamp,
        pdfRect: pdfRect,
        color: Colors.white,
        opacity: selectedStamp.defaultOpacity,
        blendMode: selectedStamp.defaultBlendMode,
        isFilled: true,
        stampId: selectedStamp.id,
        rotation: 0.0,
        createdAt: DateTime.now(),
      );

      _ensureStampImageLoaded(selectedStamp.id);
      ref.read(annotationProvider.notifier).addAnnotation(newAnnotation);
      widget.onAnnotationCommitted?.call();
      return;
    }

    if (state.isLineToolActive) {
      _activePointerId = event.pointer;
      var startPos = localPos;
      double? guideX;
      double? guideY;
      if (state.alignmentSnapEnabled) {
        _collectSnapTargets(state);
        final snapped = _snapPointToGuides(localPos);
        startPos = snapped.point;
        guideX = snapped.guideX;
        guideY = snapped.guideY;
      } else {
        _snapTargetXs.clear();
        _snapTargetYs.clear();
      }
      _lineStart = startPos;
      _liveNotifier
        ..mode = _LiveMode.line
        ..lineStart = startPos
        ..lineEnd = startPos
        ..snapGuideX = guideX
        ..snapGuideY = guideY
        ..lineAngleDeg = 0.0
        ..lineArrowStart = state.lineArrowStart
        ..lineArrowEnd = state.lineArrowEnd
        ..liveInkPath = null
        ..liveDragRect = null
        ..color = state.lineColor
        ..opacity = 1.0
        ..strokeWidth = state.lineThickness * scale
        ..blendMode = BlendMode.srcOver
        ..lineStyle = state.lineStyle
        ..dashLength = state.lineDashLength * scale
        ..dashGap = state.lineDashGap * scale;
      _liveNotifier.notify();
    } else if (state.isInkDrawingActive) {
      _activePointerId = event.pointer;
      final isFountain = state.activeBrush == BrushType.fountainPen;

      if (isFountain) {
        _activeScreenPoints.clear();
        _activeFountainPoints.clear();
        _isFingerFountain = event.kind != PointerDeviceKind.stylus &&
            event.kind != PointerDeviceKind.invertedStylus;
        final initialPressure = _isFingerFountain
            ? 0.45
            : StylusInputFilter.resolveFountainPressure(
                event,
                gamma: state.fountainSensitivity.gamma,
              );
        _activeFountainPoints.add(
          InkPoint(
            x: localPos.dx,
            y: localPos.dy,
            pressure: initialPressure,
            tilt: event.tilt,
            timestamp: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        final fountainPath = StrokeGenerator.generateStrokePath(
          points: _activeFountainPoints,
          brushType: BrushType.fountainPen,
          baseStrokeWidth: state.fountainThickness,
          scale: scale,
        );

        _liveNotifier
          ..mode = _LiveMode.ink
          ..liveInkPath = null
          ..liveFountainPath = fountainPath
          ..lastPoint = localPos
          ..lastMid = localPos
          ..singlePoint = localPos
          ..pointCount = 1
          ..liveDragRect = null
          ..color = state.fountainColor
          ..opacity = 1.0
          ..strokeWidth = state.fountainThickness * scale
          ..blendMode = BrushType.fountainPen.blendMode
          ..lineStyle = StrokeLineStyle.solid
          ..dashLength = 8.0
          ..dashGap = 6.0;
        _liveNotifier.notify();
        return;
      }

      _activeFountainPoints.clear();
      _activeScreenPoints
        ..clear()
        ..add(localPos);

      final isNormalPen = state.activeBrush == BrushType.ballpoint;
      final basePdfWidth = isNormalPen
          ? state.penThickness
          : (state.activeBrush.baseSize * state.strokeSizeMultiplier);

      _liveNotifier
        ..mode = _LiveMode.ink
        ..liveInkPath = (Path()..moveTo(localPos.dx, localPos.dy))
        ..liveFountainPath = null
        ..lastPoint = localPos
        ..lastMid = localPos
        ..singlePoint = localPos
        ..pointCount = 1
        ..liveDragRect = null
        ..color = state.penColor
        ..opacity = 1.0
        ..strokeWidth = basePdfWidth * scale
        ..blendMode = state.activeBrush.blendMode
        ..lineStyle = isNormalPen ? state.penLineStyle : StrokeLineStyle.solid
        ..dashLength = state.penDashLength * scale
        ..dashGap = state.penDashGap * scale;
      _liveNotifier.notify();
    } else {
      _activePointerId = event.pointer;
      var startPos = localPos;
      double? guideX;
      double? guideY;
      if (state.alignmentSnapEnabled) {
        _collectSnapTargets(state);
        final snapped = _snapPointToGuides(localPos);
        startPos = snapped.point;
        guideX = snapped.guideX;
        guideY = snapped.guideY;
      } else {
        _snapTargetXs.clear();
        _snapTargetYs.clear();
      }
      _shapeDragStart = startPos;
      _shapeDragCurrent = startPos;

      _liveNotifier
        ..mode = _LiveMode.rect
        ..liveInkPath = null
        ..liveDragRect = Rect.fromPoints(startPos, startPos)
        ..snapGuideX = guideX
        ..snapGuideY = guideY
        ..color = state.highlighterColor
        ..opacity = state.highlighterOpacity
        ..blendMode = state.activeBlendMode.flutterBlendMode
        ..overlayBoost = state.overlayBoost &&
            state.activeBlendMode == AnnotationBlendMode.lighten;
      _liveNotifier.notify();
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_activePointerId != null && event.pointer != _activePointerId) return;

    final state = ref.read(annotationProvider);
    final isInvertedStylus = event.kind == PointerDeviceKind.invertedStylus;
    if (!state.isDrawingActive && !isInvertedStylus) return;

    final localPos = event.localPosition;

    if (isInvertedStylus || state.activeTool == AnnotationType.eraser) {
      _liveNotifier
        ..mode = _LiveMode.eraser
        ..eraserPos = localPos
        ..eraserRadius = state.eraserSize * 0.5;
      _liveNotifier.notify();
      _eraseAtScreenPos(localPos);
      return;
    }

    if (_liveNotifier.mode == _LiveMode.rotateSelection &&
        _rotateCenterScreen != null) {
      final curAngle = math.atan2(
        localPos.dy - _rotateCenterScreen!.dy,
        localPos.dx - _rotateCenterScreen!.dx,
      );
      var delta = curAngle - _rotateStartAngle;
      // التثبيت الخفيف للزوايا الرئيسية (0°، 90°، 180°، 270°) في حدود ±4°
      const snapStep = math.pi / 2.0;
      const snapTolerance = 4.0 * math.pi / 180.0;
      final nearest = (delta / snapStep).round() * snapStep;
      if ((delta - nearest).abs() <= snapTolerance) {
        delta = nearest;
      }
      _liveNotifier.liveRotationDelta = delta;
      _liveNotifier.notify();
      return;
    }

    if (_liveNotifier.mode == _LiveMode.resizeSelection &&
        _resizeAnchorScreen != null &&
        _resizeInitialVec != null) {
      final anchor = _resizeAnchorScreen!;
      final initVec = _resizeInitialVec!;

      if (_resizeHandleType == _ResizeHandleType.horizontal) {
        if (initVec.dx.abs() > 1e-3) {
          _liveNotifier
            ..resizeScaleX = ((localPos.dx - anchor.dx) / initVec.dx).clamp(0.1, 10.0)
            ..resizeScaleY = 1.0;
          _liveNotifier.notify();
        }
        return;
      }

      if (_resizeHandleType == _ResizeHandleType.vertical) {
        if (initVec.dy.abs() > 1e-3) {
          _liveNotifier
            ..resizeScaleX = 1.0
            ..resizeScaleY = ((localPos.dy - anchor.dy) / initVec.dy).clamp(0.1, 10.0);
          _liveNotifier.notify();
        }
        return;
      }

      if (_liveNotifier.allowFreeResize) {
        final sx = initVec.dx.abs() > 1e-3
            ? ((localPos.dx - anchor.dx) / initVec.dx).clamp(0.1, 10.0)
            : 1.0;
        final sy = initVec.dy.abs() > 1e-3
            ? ((localPos.dy - anchor.dy) / initVec.dy).clamp(0.1, 10.0)
            : 1.0;
        _liveNotifier
          ..resizeScaleX = sx
          ..resizeScaleY = sy;
        _liveNotifier.notify();
        return;
      }

      // تحديد حر (Ink): تغيير أبعاد متناسب دائماً
      final len0 = initVec.distance;
      if (len0 > 1e-3) {
        final dir = initVec / len0;
        final curVec = localPos - anchor;
        final proj = curVec.dx * dir.dx + curVec.dy * dir.dy;
        final s = (proj / len0).clamp(0.15, 8.0);
        _liveNotifier
          ..resizeScaleX = s
          ..resizeScaleY = s;
        _liveNotifier.notify();
      }
      return;
    }

    if (_liveNotifier.mode == _LiveMode.dragSelection && _dragStartScreen != null) {
      var delta = localPos - _dragStartScreen!;
      double? guideX;
      double? guideY;
      final baseBox = _liveNotifier.selectionBox;
      if (state.alignmentSnapEnabled && baseBox != null) {
        final snapped = _snapRectDelta(baseBox, delta);
        delta = snapped.delta;
        guideX = snapped.guideX;
        guideY = snapped.guideY;
      }
      _liveNotifier
        ..dragOffset = delta
        ..snapGuideX = guideX
        ..snapGuideY = guideY;
      _liveNotifier.notify();
      return;
    }

    if (_liveNotifier.mode == _LiveMode.lasso) {
      final pts = _liveNotifier.lassoPoints;
      if (pts.isNotEmpty) {
        final last = pts.last;
        final dx = localPos.dx - last.dx;
        final dy = localPos.dy - last.dy;
        if (dx * dx + dy * dy < 4.0) return;
      }
      pts.add(localPos);
      _liveNotifier.notify();
      return;
    }

    if (_liveNotifier.mode == _LiveMode.line && _lineStart != null) {
      final snapped = _snapLineEnd(_lineStart!, localPos, state.lineSnapMode);
      var endPos = snapped.end;
      double? guideX;
      double? guideY;
      if (state.alignmentSnapEnabled) {
        if (state.lineSnapMode == LineSnapMode.orthogonal) {
          final isHorizontal = (endPos.dy - _lineStart!.dy).abs() <=
              (endPos.dx - _lineStart!.dx).abs();
          final align = _snapPointToGuides(
            endPos,
            snapX: isHorizontal,
            snapY: !isHorizontal,
          );
          endPos = align.point;
          guideX = align.guideX;
          guideY = align.guideY;
        } else {
          final align = _snapPointToGuides(endPos);
          endPos = align.point;
          guideX = align.guideX;
          guideY = align.guideY;
        }
      }
      _liveNotifier
        ..lineEnd = endPos
        ..lineAngleDeg = snapped.angleDeg
        ..snapGuideX = guideX
        ..snapGuideY = guideY;
      _liveNotifier.notify();
    } else if (_liveNotifier.mode == _LiveMode.ink) {
      if (_activeFountainPoints.isNotEmpty) {
        final lastPt = _activeFountainPoints.last;
        final dx = localPos.dx - lastPt.x;
        final dy = localPos.dy - lastPt.y;
        final pressure = _isFingerFountain
            ? 0.45
            : StylusInputFilter.resolveFountainPressure(
                event,
                gamma: state.fountainSensitivity.gamma,
              );
        if ((dx * dx + dy * dy) < 0.8 &&
            (pressure - lastPt.pressure).abs() < 0.04) {
          return;
        }
        _activeFountainPoints.add(
          InkPoint(
            x: localPos.dx,
            y: localPos.dy,
            pressure: pressure,
            tilt: event.tilt,
            timestamp: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        final scale = CoordinateConverter.computeScale(
          pageSizeOnScreen: widget.pageSizeOnScreen,
          originalPdfPageSize: widget.originalPdfPageSize,
        );
        final previewPts = _isFingerFountain
            ? StrokeGenerator.simulateTouchPressures(_activeFountainPoints)
            : _activeFountainPoints;
        _liveNotifier
          ..liveFountainPath = StrokeGenerator.generateStrokePath(
            points: previewPts,
            brushType: BrushType.fountainPen,
            baseStrokeWidth: state.fountainThickness,
            scale: scale,
          )
          ..lastPoint = localPos
          ..pointCount = _activeFountainPoints.length;
        _liveNotifier.notify();
        return;
      }

      final last = _liveNotifier.lastPoint;
      if (last == null) return;

      final dx = localPos.dx - last.dx;
      final dy = localPos.dy - last.dy;
      if (dx * dx + dy * dy < 0.25) return;

      final mid = Offset((last.dx + localPos.dx) * 0.5, (last.dy + localPos.dy) * 0.5);
      _liveNotifier.liveInkPath?.quadraticBezierTo(last.dx, last.dy, mid.dx, mid.dy);
      _liveNotifier
        ..lastPoint = localPos
        ..lastMid = mid
        ..pointCount += 1;
      _activeScreenPoints.add(localPos);
      _liveNotifier.notify();
    } else if (_liveNotifier.mode == _LiveMode.rect && _shapeDragStart != null) {
      var currentPos = localPos;
      double? guideX;
      double? guideY;
      if (state.alignmentSnapEnabled) {
        final align = _snapPointToGuides(localPos);
        currentPos = align.point;
        guideX = align.guideX;
        guideY = align.guideY;
      }
      _shapeDragCurrent = currentPos;
      _liveNotifier
        ..liveDragRect = Rect.fromPoints(_shapeDragStart!, currentPos)
        ..snapGuideX = guideX
        ..snapGuideY = guideY;
      _liveNotifier.notify();
    }
  }

  void _eraseAtScreenPos(Offset localPos) {
    final state = ref.read(annotationProvider);
    final scale = CoordinateConverter.computeScale(
      pageSizeOnScreen: widget.pageSizeOnScreen,
      originalPdfPageSize: widget.originalPdfPageSize,
    );
    final pdfPoint = CoordinateConverter.screenToPdfPoint(
      screenPoint: localPos,
      pageSizeOnScreen: widget.pageSizeOnScreen,
      originalPdfPageSize: widget.originalPdfPageSize,
    );
    final pdfThreshold = (state.eraserSize * 0.5) / (scale > 0 ? scale : 1.0);
    final changed = ref.read(annotationProvider.notifier).eraseAtPoint(
          pdfPoint,
          widget.pageNumber,
          threshold: pdfThreshold,
          recordHistory: !_pushedEraseHistory,
        );
    if (changed) {
      _pushedEraseHistory = true;
      _erasedDuringGesture = true;
      widget.onAnnotationCommitted?.call();
    }
  }

  void _finalizeEraseGesture() {
    final didErase = _erasedDuringGesture;
    _erasedDuringGesture = false;
    _pushedEraseHistory = false;
    if (didErase) {
      ref.read(annotationProvider.notifier).syncPendingDeletesIfNeeded();
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (_activePointerId != null && event.pointer != _activePointerId) return;
    _activePointerId = null;

    if (_liveNotifier.mode == _LiveMode.eraser) {
      _liveNotifier.resetTransient();
      _finalizeEraseGesture();
      return;
    }

    final state = ref.read(annotationProvider);
    if (!state.isDrawingActive) {
      _liveNotifier.resetTransient();
      return;
    }

    if (_liveNotifier.mode == _LiveMode.rotateSelection) {
      final delta = _liveNotifier.liveRotationDelta;
      _rotateCenterScreen = null;
      _liveNotifier.resetTransient();
      if (delta.abs() >= 0.01) {
        // محور Y معكوس في الـ PDF مقارنة بالشاشة، لذلك نعكس إشارة الزاوية
        ref.read(annotationProvider.notifier).rotateSelection(delta);
        widget.onAnnotationCommitted?.call();
      }
      return;
    }

    if (_liveNotifier.mode == _LiveMode.resizeSelection) {
      final anchorScreen = _resizeAnchorScreen;
      final finalScaleX = _liveNotifier.resizeScaleX;
      final finalScaleY = _liveNotifier.resizeScaleY;
      _resizeAnchorScreen = null;
      _resizeInitialVec = null;
      _resizeHandleType = _ResizeHandleType.corner;
      _liveNotifier.resetTransient();

      if (anchorScreen != null &&
          ((finalScaleX - 1.0).abs() >= 0.005 ||
              (finalScaleY - 1.0).abs() >= 0.005) &&
          widget.pageSizeOnScreen.width > 0 &&
          widget.pageSizeOnScreen.height > 0) {
        final anchorPdf = CoordinateConverter.screenToPdfPoint(
          screenPoint: anchorScreen,
          pageSizeOnScreen: widget.pageSizeOnScreen,
          originalPdfPageSize: widget.originalPdfPageSize,
        );
        if (state.selectedInkStrokeIds.isEmpty &&
            state.selectedAnnotationIds.length == 1) {
          final selId = state.selectedAnnotationIds.first;
          for (final a in state.annotations) {
            if (a.id == selId &&
                a.type == AnnotationType.stamp &&
                a.stampId != null) {
              final newWidth = a.pdfRect.width.abs() * finalScaleX;
              ref
                  .read(stampLibraryProvider.notifier)
                  .updateLastPdfWidth(a.stampId!, newWidth);
              break;
            }
          }
        }
        ref.read(annotationProvider.notifier).scaleSelection(
              anchorPdf: anchorPdf,
              scaleX: finalScaleX,
              scaleY: finalScaleY,
            );
        widget.onAnnotationCommitted?.call();
      }
      return;
    }

    if (_liveNotifier.mode == _LiveMode.dragSelection) {
      final screenDelta = _liveNotifier.dragOffset;
      _dragStartScreen = null;
      _liveNotifier.resetTransient();

      if (screenDelta.distance > 1.0 &&
          widget.pageSizeOnScreen.width > 0 &&
          widget.pageSizeOnScreen.height > 0) {
        final scaleX = widget.originalPdfPageSize.width / widget.pageSizeOnScreen.width;
        final scaleY = widget.originalPdfPageSize.height / widget.pageSizeOnScreen.height;
        // في نظام إحداثيات الـ PDF يتجه محور Y للأعلى عكس الشاشة
        final pdfDelta = Offset(screenDelta.dx * scaleX, -screenDelta.dy * scaleY);
        ref.read(annotationProvider.notifier).moveSelection(pdfDelta);
        widget.onAnnotationCommitted?.call();
      }
      return;
    }

    if (_liveNotifier.mode == _LiveMode.lasso) {
      final polyScreen = List<Offset>.from(_liveNotifier.lassoPoints);
      _liveNotifier.resetTransient();
      _selectItemsInsideLasso(polyScreen, state);
      return;
    }

    if (_liveNotifier.mode == _LiveMode.line && _lineStart != null) {
      final startScreen = _lineStart!;
      final endScreen = _liveNotifier.lineEnd ?? startScreen;
      _lineStart = null;
      _liveNotifier.resetTransient();

      if ((endScreen - startScreen).distance >= 4.0) {
        final pdfStart = CoordinateConverter.screenToPdfPoint(
          screenPoint: startScreen,
          pageSizeOnScreen: widget.pageSizeOnScreen,
          originalPdfPageSize: widget.originalPdfPageSize,
        );
        final pdfEnd = CoordinateConverter.screenToPdfPoint(
          screenPoint: endScreen,
          pageSizeOnScreen: widget.pageSizeOnScreen,
          originalPdfPageSize: widget.originalPdfPageSize,
        );
        final pdfPoints = List<InkPoint>.unmodifiable([
          InkPoint(x: pdfStart.dx, y: pdfStart.dy, pressure: 0.5, tilt: 0.0, timestamp: 0),
          InkPoint(x: pdfEnd.dx, y: pdfEnd.dy, pressure: 0.5, tilt: 0.0, timestamp: 0),
        ]);
        final pdfStrokeWidth = state.lineThickness;
        final bounds = CoordinateConverter.computePdfBoundingBox(pdfPoints, pdfStrokeWidth);
        final strokeId = DateTime.now().microsecondsSinceEpoch.toString();

        _cachedPageSize = widget.pageSizeOnScreen;
        _cachedStrokePaths[strokeId] = Path()
          ..moveTo(startScreen.dx, startScreen.dy)
          ..lineTo(endScreen.dx, endScreen.dy);

        final newStroke = InkStroke(
          id: strokeId,
          pageNumber: widget.pageNumber,
          brushType: BrushType.ballpoint,
          points: pdfPoints,
          color: state.lineColor,
          strokeWidth: pdfStrokeWidth,
          opacity: 1.0,
          blendMode: BlendMode.srcOver,
          boundingBox: bounds,
          lineStyle: state.lineStyle,
          dashLength: state.lineDashLength,
          dashGap: state.lineDashGap,
          arrowStart: state.lineArrowStart,
          arrowEnd: state.lineArrowEnd,
        );

        ref.read(annotationProvider.notifier).addInkStroke(newStroke);
        widget.onAnnotationCommitted?.call();
      }
      return;
    }

    if (_liveNotifier.mode == _LiveMode.ink && _activeFountainPoints.isNotEmpty) {
      final finalScreenPoints = _isFingerFountain
          ? StrokeGenerator.simulateTouchPressures(_activeFountainPoints)
          : List<InkPoint>.from(_activeFountainPoints);
      final pdfPoints = List<InkPoint>.unmodifiable(
        CoordinateConverter.screenToPdfInkPoints(
          screenPoints: finalScreenPoints,
          pageSizeOnScreen: widget.pageSizeOnScreen,
          originalPdfPageSize: widget.originalPdfPageSize,
        ),
      );
      final pdfStrokeWidth = state.fountainThickness;
      final bounds = CoordinateConverter.computePdfBoundingBox(pdfPoints, pdfStrokeWidth);
      final strokeId = DateTime.now().microsecondsSinceEpoch.toString();
      final scale = CoordinateConverter.computeScale(
        pageSizeOnScreen: widget.pageSizeOnScreen,
        originalPdfPageSize: widget.originalPdfPageSize,
      );

      _cachedPageSize = widget.pageSizeOnScreen;
      _cachedStrokePaths[strokeId] = StrokeGenerator.generateStrokePath(
        points: finalScreenPoints,
        brushType: BrushType.fountainPen,
        baseStrokeWidth: pdfStrokeWidth,
        scale: scale,
      );

      final newStroke = InkStroke(
        id: strokeId,
        pageNumber: widget.pageNumber,
        brushType: BrushType.fountainPen,
        points: pdfPoints,
        color: state.fountainColor,
        strokeWidth: pdfStrokeWidth,
        opacity: 1.0,
        blendMode: BrushType.fountainPen.blendMode,
        boundingBox: bounds,
      );

      _activeFountainPoints.clear();
      _isFingerFountain = false;
      _liveNotifier.resetTransient();
      ref.read(annotationProvider.notifier).addInkStroke(newStroke);
      widget.onAnnotationCommitted?.call();
      return;
    }

    if (_liveNotifier.mode == _LiveMode.ink && _activeScreenPoints.isNotEmpty) {
      final isNormalPen = state.activeBrush == BrushType.ballpoint;
      final pdfStrokeWidth = isNormalPen
          ? state.penThickness
          : (state.activeBrush.baseSize * state.strokeSizeMultiplier);

      final scaleX = widget.originalPdfPageSize.width /
          (widget.pageSizeOnScreen.width > 0 ? widget.pageSizeOnScreen.width : 1.0);
      final scaleY = widget.originalPdfPageSize.height /
          (widget.pageSizeOnScreen.height > 0 ? widget.pageSizeOnScreen.height : 1.0);
      final pageHeight = widget.pageSizeOnScreen.height;

      final pdfPoints = List<InkPoint>.generate(_activeScreenPoints.length, (i) {
        final sp = _activeScreenPoints[i];
        return InkPoint(
          x: sp.dx * scaleX,
          y: (pageHeight - sp.dy) * scaleY,
          pressure: 0.5,
          tilt: 0.0,
          timestamp: 0,
        );
      }, growable: false);

      final bounds = CoordinateConverter.computePdfBoundingBox(pdfPoints, pdfStrokeWidth);
      final strokeId = DateTime.now().microsecondsSinceEpoch.toString();

      if (isNormalPen && _liveNotifier.liveInkPath != null) {
        final committedPath = Path.from(_liveNotifier.liveInkPath!);
        if (_liveNotifier.lastPoint != null) {
          committedPath.lineTo(_liveNotifier.lastPoint!.dx, _liveNotifier.lastPoint!.dy);
        }
        _cachedPageSize = widget.pageSizeOnScreen;
        _cachedStrokePaths[strokeId] = committedPath;
      }

      final newStroke = InkStroke(
        id: strokeId,
        pageNumber: widget.pageNumber,
        brushType: state.activeBrush,
        points: pdfPoints,
        color: state.penColor,
        strokeWidth: pdfStrokeWidth,
        opacity: 1.0,
        blendMode: state.activeBrush.blendMode,
        boundingBox: bounds,
        lineStyle: isNormalPen ? state.penLineStyle : StrokeLineStyle.solid,
        dashLength: state.penDashLength,
        dashGap: state.penDashGap,
      );

      _activeScreenPoints.clear();
      _liveNotifier.resetTransient();
      ref.read(annotationProvider.notifier).addInkStroke(newStroke);
      widget.onAnnotationCommitted?.call();
      return;
    }

    if (_liveNotifier.mode == _LiveMode.rect &&
        _shapeDragStart != null &&
        _shapeDragCurrent != null) {
      final screenRect = Rect.fromPoints(_shapeDragStart!, _shapeDragCurrent!);
      _shapeDragStart = null;
      _shapeDragCurrent = null;
      _liveNotifier.resetTransient();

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
          color: state.highlighterColor,
          opacity: state.highlighterOpacity,
          blendMode: state.activeBlendMode,
          isFilled: true,
          overlayBoost: state.overlayBoost &&
              state.activeBlendMode == AnnotationBlendMode.lighten,
          createdAt: DateTime.now(),
        );

        ref.read(annotationProvider.notifier).addAnnotation(newAnnotation);
        widget.onAnnotationCommitted?.call();
      }
      return;
    }

    _liveNotifier.resetTransient();
  }

  void _selectItemsInsideLasso(List<Offset> polyScreen, AnnotationState state) {
    if (polyScreen.length < 3) {
      ref.read(annotationProvider.notifier).clearSelection();
      return;
    }

    double minSx = polyScreen.first.dx, maxSx = polyScreen.first.dx;
    double minSy = polyScreen.first.dy, maxSy = polyScreen.first.dy;
    for (final p in polyScreen) {
      minSx = math.min(minSx, p.dx);
      maxSx = math.max(maxSx, p.dx);
      minSy = math.min(minSy, p.dy);
      maxSy = math.max(maxSy, p.dy);
    }
    if ((maxSx - minSx) < 8 && (maxSy - minSy) < 8) {
      ref.read(annotationProvider.notifier).clearSelection();
      return;
    }

    final pdfPoly = polyScreen
        .map(
          (sp) => CoordinateConverter.screenToPdfPoint(
            screenPoint: sp,
            pageSizeOnScreen: widget.pageSizeOnScreen,
            originalPdfPageSize: widget.originalPdfPageSize,
          ),
        )
        .toList(growable: false);

    double minPx = pdfPoly.first.dx, maxPx = pdfPoly.first.dx;
    double minPy = pdfPoly.first.dy, maxPy = pdfPoly.first.dy;
    for (final p in pdfPoly) {
      minPx = math.min(minPx, p.dx);
      maxPx = math.max(maxPx, p.dx);
      minPy = math.min(minPy, p.dy);
      maxPy = math.max(maxPy, p.dy);
    }
    final polyPdfBounds = Rect.fromLTRB(minPx, minPy, maxPx, maxPy);

    final selectedAnnots = <String>{};
    for (final a in state.annotations) {
      if (a.pageNumber != widget.pageNumber) continue;
      final norm = Rect.fromLTRB(
        math.min(a.pdfRect.left, a.pdfRect.right),
        math.min(a.pdfRect.top, a.pdfRect.bottom),
        math.max(a.pdfRect.left, a.pdfRect.right),
        math.max(a.pdfRect.top, a.pdfRect.bottom),
      );
      if (!polyPdfBounds.overlaps(norm)) continue;

      final cornersAndCenter = [
        norm.center,
        norm.topLeft,
        norm.topRight,
        norm.bottomLeft,
        norm.bottomRight,
      ];
      if (cornersAndCenter.any((pt) => _pointInPolygon(pt, pdfPoly)) ||
          pdfPoly.any((v) => norm.contains(v))) {
        selectedAnnots.add(a.id);
      }
    }

    final selectedStrokes = <String>{};
    for (final s in state.inkStrokes) {
      if (s.pageNumber != widget.pageNumber || s.points.isEmpty) continue;
      final norm = Rect.fromLTRB(
        math.min(s.boundingBox.left, s.boundingBox.right),
        math.min(s.boundingBox.top, s.boundingBox.bottom),
        math.max(s.boundingBox.left, s.boundingBox.right),
        math.max(s.boundingBox.top, s.boundingBox.bottom),
      );
      if (!polyPdfBounds.overlaps(norm)) continue;

      bool hit = false;
      for (int i = 0; i < s.points.length; i++) {
        final pt = s.points[i].offset;
        if (_pointInPolygon(pt, pdfPoly)) {
          hit = true;
          break;
        }
        if (i + 1 < s.points.length) {
          final mid = Offset(
            (pt.dx + s.points[i + 1].x) * 0.5,
            (pt.dy + s.points[i + 1].y) * 0.5,
          );
          if (_pointInPolygon(mid, pdfPoly)) {
            hit = true;
            break;
          }
        }
      }
      if (hit) {
        selectedStrokes.add(s.id);
      }
    }

    ref.read(annotationProvider.notifier).setLassoSelection(
          pageNumber: widget.pageNumber,
          annotationIds: selectedAnnots,
          inkStrokeIds: selectedStrokes,
        );

    // خلع نظارة الشمس عند الطلب فقط: فحص تعليقات البرامج الأخرى داخل نطاق حلقة الـ Lasso
    final lookupSeq = ++_lassoLookupSeq;
    if (state.currentFilePath != null) {
      _checkForeignInsideLasso(
        lookupSeq: lookupSeq,
        pdfPoly: pdfPoly,
        polyPdfBounds: polyPdfBounds,
        baseSelectedAnnots: selectedAnnots,
        baseSelectedStrokes: selectedStrokes,
      );
    }
  }

  Future<void> _checkForeignInsideLasso({
    required int lookupSeq,
    required List<Offset> pdfPoly,
    required Rect polyPdfBounds,
    required Set<String> baseSelectedAnnots,
    required Set<String> baseSelectedStrokes,
  }) async {
    final notifier = ref.read(annotationProvider.notifier);
    final found = await notifier.lookupForeignInPolygon(
      pageNumber: widget.pageNumber,
      polyAppBounds: polyPdfBounds,
    );
    if (!mounted || lookupSeq != _lassoLookupSeq) return;
    if (found.annotations.isEmpty && found.inkStrokes.isEmpty) return;

    final matchedAnnots = <PdfAnnotation>[];
    for (final a in found.annotations) {
      final norm = Rect.fromLTRB(
        math.min(a.pdfRect.left, a.pdfRect.right),
        math.min(a.pdfRect.top, a.pdfRect.bottom),
        math.max(a.pdfRect.left, a.pdfRect.right),
        math.max(a.pdfRect.top, a.pdfRect.bottom),
      );
      if (!polyPdfBounds.overlaps(norm)) continue;
      final cornersAndCenter = [
        norm.center,
        norm.topLeft,
        norm.topRight,
        norm.bottomLeft,
        norm.bottomRight,
      ];
      if (cornersAndCenter.any((pt) => _pointInPolygon(pt, pdfPoly)) ||
          pdfPoly.any((v) => norm.contains(v))) {
        matchedAnnots.add(a);
      }
    }

    final matchedStrokes = <InkStroke>[];
    for (final s in found.inkStrokes) {
      if (s.points.isEmpty) continue;
      final norm = Rect.fromLTRB(
        math.min(s.boundingBox.left, s.boundingBox.right),
        math.min(s.boundingBox.top, s.boundingBox.bottom),
        math.max(s.boundingBox.left, s.boundingBox.right),
        math.max(s.boundingBox.top, s.boundingBox.bottom),
      );
      if (!polyPdfBounds.overlaps(norm)) continue;
      bool hit = false;
      for (int i = 0; i < s.points.length; i++) {
        final pt = s.points[i].offset;
        if (_pointInPolygon(pt, pdfPoly)) {
          hit = true;
          break;
        }
        if (i + 1 < s.points.length) {
          final mid = Offset(
            (pt.dx + s.points[i + 1].x) * 0.5,
            (pt.dy + s.points[i + 1].y) * 0.5,
          );
          if (_pointInPolygon(mid, pdfPoly)) {
            hit = true;
            break;
          }
        }
      }
      if (hit) matchedStrokes.add(s);
    }

    if (matchedAnnots.isEmpty && matchedStrokes.isEmpty) return;

    final current = ref.read(annotationProvider);
    if (!current.isLassoActive) return;

    notifier.adoptForeignAndSelect(
      pageNumber: widget.pageNumber,
      annotationIds: {...baseSelectedAnnots, ...matchedAnnots.map((a) => a.id)},
      inkStrokeIds: {...baseSelectedStrokes, ...matchedStrokes.map((s) => s.id)},
      foreignAnnotations: matchedAnnots,
      foreignStrokes: matchedStrokes,
    );
  }

  static bool _pointInPolygon(Offset p, List<Offset> poly) {
    bool inside = false;
    for (int i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final xi = poly[i].dx;
      final yi = poly[i].dy;
      final xj = poly[j].dx;
      final yj = poly[j].dy;
      final denom = (yj - yi) == 0 ? 1e-9 : (yj - yi);
      final intersect = ((yi > p.dy) != (yj > p.dy)) &&
          (p.dx < (xj - xi) * (p.dy - yi) / denom + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  ({Offset anchor, Offset handle, _ResizeHandleType type})? _hitTestResizeHandle(
    Rect box,
    Offset pos, {
    required bool allowFreeResize,
  }) {
    const hitRadius = 18.0;
    final candidates = <({Offset anchor, Offset handle, _ResizeHandleType type})>[
      (anchor: box.bottomRight, handle: box.topLeft, type: _ResizeHandleType.corner),
      (anchor: box.bottomLeft, handle: box.topRight, type: _ResizeHandleType.corner),
      (anchor: box.topRight, handle: box.bottomLeft, type: _ResizeHandleType.corner),
      (anchor: box.topLeft, handle: box.bottomRight, type: _ResizeHandleType.corner),
      if (allowFreeResize) ...[
        (anchor: box.centerLeft, handle: box.centerRight, type: _ResizeHandleType.horizontal),
        (anchor: box.centerRight, handle: box.centerLeft, type: _ResizeHandleType.horizontal),
        (anchor: box.topCenter, handle: box.bottomCenter, type: _ResizeHandleType.vertical),
        (anchor: box.bottomCenter, handle: box.topCenter, type: _ResizeHandleType.vertical),
      ],
    ];
    ({Offset anchor, Offset handle, _ResizeHandleType type})? best;
    double bestDist = hitRadius;
    for (final c in candidates) {
      final dist = (pos - c.handle).distance;
      if (dist <= bestDist) {
        bestDist = dist;
        best = c;
      }
    }
    return best;
  }

  void _collectSnapTargets(
    AnnotationState state, {
    Set<String> excludeAnnotationIds = const {},
    Set<String> excludeInkStrokeIds = const {},
  }) {
    _snapTargetXs.clear();
    _snapTargetYs.clear();

    for (final a in state.annotations) {
      if (a.pageNumber != widget.pageNumber) continue;
      if (excludeAnnotationIds.contains(a.id)) continue;
      final r = CoordinateConverter.pdfRectToScreenRect(
        pdfRect: a.pdfRect,
        pageSizeOnScreen: widget.pageSizeOnScreen,
        originalPdfPageSize: widget.originalPdfPageSize,
      );
      _snapTargetXs
        ..add(r.left)
        ..add(r.right);
      _snapTargetYs
        ..add(r.top)
        ..add(r.bottom);
    }

    for (final s in state.inkStrokes) {
      if (s.pageNumber != widget.pageNumber) continue;
      if (excludeInkStrokeIds.contains(s.id)) continue;
      if (s.brushType != BrushType.ballpoint || s.points.length != 2) continue;
      final p0 = CoordinateConverter.pdfPointToScreen(
        pdfPoint: s.points[0].offset,
        pageSizeOnScreen: widget.pageSizeOnScreen,
        originalPdfPageSize: widget.originalPdfPageSize,
      );
      final p1 = CoordinateConverter.pdfPointToScreen(
        pdfPoint: s.points[1].offset,
        pageSizeOnScreen: widget.pageSizeOnScreen,
        originalPdfPageSize: widget.originalPdfPageSize,
      );
      _snapTargetXs
        ..add(p0.dx)
        ..add(p1.dx);
      _snapTargetYs
        ..add(p0.dy)
        ..add(p1.dy);
    }
  }

  ({Offset point, double? guideX, double? guideY}) _snapPointToGuides(
    Offset pt, {
    bool snapX = true,
    bool snapY = true,
    double threshold = 10.0,
  }) {
    double x = pt.dx;
    double y = pt.dy;
    double? guideX;
    double? guideY;

    if (snapX && _snapTargetXs.isNotEmpty) {
      double bestDist = threshold;
      for (final tx in _snapTargetXs) {
        final d = (pt.dx - tx).abs();
        if (d <= bestDist) {
          bestDist = d;
          x = tx;
          guideX = tx;
        }
      }
    }

    if (snapY && _snapTargetYs.isNotEmpty) {
      double bestDist = threshold;
      for (final ty in _snapTargetYs) {
        final d = (pt.dy - ty).abs();
        if (d <= bestDist) {
          bestDist = d;
          y = ty;
          guideY = ty;
        }
      }
    }

    return (point: Offset(x, y), guideX: guideX, guideY: guideY);
  }

  ({Offset delta, double? guideX, double? guideY}) _snapRectDelta(
    Rect baseBox,
    Offset rawDelta, {
    double threshold = 10.0,
  }) {
    double dx = rawDelta.dx;
    double dy = rawDelta.dy;
    double? guideX;
    double? guideY;

    if (_snapTargetXs.isNotEmpty) {
      final movedLeft = baseBox.left + rawDelta.dx;
      final movedRight = baseBox.right + rawDelta.dx;
      double bestDist = threshold;
      for (final tx in _snapTargetXs) {
        final dLeft = (movedLeft - tx).abs();
        if (dLeft <= bestDist) {
          bestDist = dLeft;
          dx = tx - baseBox.left;
          guideX = tx;
        }
        final dRight = (movedRight - tx).abs();
        if (dRight <= bestDist) {
          bestDist = dRight;
          dx = tx - baseBox.right;
          guideX = tx;
        }
      }
    }

    if (_snapTargetYs.isNotEmpty) {
      final movedTop = baseBox.top + rawDelta.dy;
      final movedBottom = baseBox.bottom + rawDelta.dy;
      double bestDist = threshold;
      for (final ty in _snapTargetYs) {
        final dTop = (movedTop - ty).abs();
        if (dTop <= bestDist) {
          bestDist = dTop;
          dy = ty - baseBox.top;
          guideY = ty;
        }
        final dBottom = (movedBottom - ty).abs();
        if (dBottom <= bestDist) {
          bestDist = dBottom;
          dy = ty - baseBox.bottom;
          guideY = ty;
        }
      }
    }

    return (delta: Offset(dx, dy), guideX: guideX, guideY: guideY);
  }

  static ({Offset end, double angleDeg}) _snapLineEnd(
    Offset start,
    Offset current,
    LineSnapMode mode,
  ) {
    final dx = current.dx - start.dx;
    final dy = current.dy - start.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist < 1e-3) {
      return (end: start, angleDeg: 0.0);
    }

    final rawAngle = math.atan2(dy, dx);
    double snappedAngle = rawAngle;
    if (mode == LineSnapMode.orthogonal) {
      const step = math.pi / 2.0;
      snappedAngle = (rawAngle / step).round() * step;
    } else if (mode == LineSnapMode.diagonal45) {
      const step = math.pi / 4.0;
      snappedAngle = (rawAngle / step).round() * step;
    }

    final end = mode == LineSnapMode.free
        ? current
        : Offset(
            start.dx + dist * math.cos(snappedAngle),
            start.dy + dist * math.sin(snappedAngle),
          );

    // زاوية العرض للمستخدم (0°..359°، حيث 0° يمين، 90° أسفل/عمودي، 180° يسار، 270° أعلى/عمودي)
    var deg = snappedAngle * 180.0 / math.pi;
    deg = ((deg % 360.0) + 360.0) % 360.0;
    if (deg >= 359.5) deg = 0.0;

    return (end: end, angleDeg: deg);
  }

  void _ensureStampImageLoaded(String? stampId) {
    if (stampId == null || stampId.isEmpty) return;
    if (StampImageCache.getCached(stampId) != null) return;
    if (_loadingStampIds.contains(stampId)) return;
    final stamp = ref.read(stampLibraryProvider).findById(stampId);
    if (stamp == null) return;
    _loadingStampIds.add(stampId);
    StampImageCache.loadImage(
      stampId: stamp.id,
      fileName: stamp.fileName,
    ).then((img) {
      _loadingStampIds.remove(stampId);
      if (img != null && mounted) {
        setState(() => _stampImageRevision++);
      }
    });
  }

  void _onPointerCancel() {
    final wasErasing = _liveNotifier.mode == _LiveMode.eraser;
    _activePointerId = null;
    _activeScreenPoints.clear();
    _activeFountainPoints.clear();
    _isFingerFountain = false;
    _shapeDragStart = null;
    _shapeDragCurrent = null;
    _lineStart = null;
    _dragStartScreen = null;
    _resizeAnchorScreen = null;
    _resizeInitialVec = null;
    _resizeHandleType = _ResizeHandleType.corner;
    _rotateCenterScreen = null;
    _liveNotifier.resetTransient();
    if (wasErasing) {
      _finalizeEraseGesture();
    }
  }

  Future<void> _openSelectionColorSheet() async {
    final state = ref.read(annotationProvider);
    Color initialColor = state.penColor;
    bool isHighlighter = false;
    if (state.selectedAnnotationIds.isNotEmpty) {
      final match = state.annotations.where((a) => state.selectedAnnotationIds.contains(a.id));
      if (match.isNotEmpty) {
        initialColor = match.first.color;
        isHighlighter = true;
      }
    } else if (state.selectedInkStrokeIds.isNotEmpty) {
      final match = state.inkStrokes.where((s) => state.selectedInkStrokeIds.contains(s.id));
      if (match.isNotEmpty) {
        initialColor = match.first.color;
      }
    }

    final result = await AdvancedColorPickerSheet.show(
      context,
      initialColor: initialColor,
      showOpacitySlider: false,
      isHighlighter: isHighlighter,
    );
    if (result != null && mounted) {
      ref.read(annotationProvider.notifier).recolorSelection(result.color);
    }
  }

  @override
  Widget build(BuildContext context) {
    // مراقبة حقول الرسم فقط حتى لا يُعاد بناء طبقة الرسم عند تغيّر حالة الحفظ أو التراجع
    ref.watch(
      annotationProvider.select(
        (s) => (
          s.annotations,
          s.inkStrokes,
          s.embeddedInPdfIds,
          s.undecodableEmbeddedIds,
          s.viewerFilePath,
          s.activeTool,
          s.drawWithFinger,
          s.selectedAnnotationIds,
          s.selectedInkStrokeIds,
          s.selectedPageNumber,
        ),
      ),
    );
    final annotState = ref.read(annotationProvider);

    if (_cachedPageSize != widget.pageSizeOnScreen) {
      _cachedStrokePaths.clear();
      _cachedPageSize = widget.pageSizeOnScreen;
    }

    // في وضع نسخة العرض النظيفة تُرسم تعليقات Cesium فوق الـ Canvas مباشرةً (0ms)،
    // بينما تبقى تعليقات البرامج الأخرى غير المعدّلة (ext_p...) معروضةً بواسطة PDFium
    // مطابقةً تماماً للأصل ما لم يقم المستخدم بتعديلها
    final hiddenInViewerIds = annotState.viewerFilePath != null
        ? annotState.undecodableEmbeddedIds
        : annotState.embeddedInPdfIds;

    bool isVisibleInOverlay(String id) =>
        !hiddenInViewerIds.contains(id) &&
        !(id.startsWith('ext_p') && annotState.embeddedInPdfIds.contains(id));

    final pageAnnotations = annotState.annotations
        .where((a) =>
            a.pageNumber == widget.pageNumber && isVisibleInOverlay(a.id))
        .toList();
    final pageInkStrokes = annotState.inkStrokes
        .where((s) =>
            s.pageNumber == widget.pageNumber && isVisibleInOverlay(s.id))
        .toList();

    final hasPageSelection = annotState.isLassoActive &&
        annotState.hasSelection &&
        annotState.selectedPageNumber == widget.pageNumber;

    // تمرير العناصر غير المحددة للرسام الثابت، والمحددة للرسام الحي حتى تتحرك بسرعة 120Hz
    final allPageAnnots = annotState.annotations
        .where((a) => a.pageNumber == widget.pageNumber)
        .toList();
    final allPageStrokes = annotState.inkStrokes
        .where((s) => s.pageNumber == widget.pageNumber)
        .toList();

    _syncSelectedDrawables(annotState, allPageAnnots, allPageStrokes);

    final committedAnnotations = hasPageSelection
        ? pageAnnotations
            .where((a) => !annotState.selectedAnnotationIds.contains(a.id))
            .toList()
        : pageAnnotations;
    for (final a in pageAnnotations) {
      if (a.type == AnnotationType.stamp) {
        _ensureStampImageLoaded(a.stampId);
      }
    }
    final committedInkStrokes = hasPageSelection
        ? pageInkStrokes
            .where((s) => !annotState.selectedInkStrokeIds.contains(s.id))
            .toList()
        : pageInkStrokes;

    final selectionSig = hasPageSelection
        ? '${annotState.selectedAnnotationIds.join(",")}|${annotState.selectedInkStrokeIds.join(",")}|${widget.pageSizeOnScreen}'
        : '';

    final layers = Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            size: widget.pageSizeOnScreen,
            isComplex: true,
            painter: _CommittedAnnotationsPainter(
              annotations: committedAnnotations,
              inkStrokes: committedInkStrokes,
              cachedPaths: _cachedStrokePaths,
              pageSizeOnScreen: widget.pageSizeOnScreen,
              originalPdfPageSize: widget.originalPdfPageSize,
              stampImageRevision: _stampImageRevision,
            ),
          ),
        ),
        RepaintBoundary(
          child: CustomPaint(
            size: widget.pageSizeOnScreen,
            painter: _LiveDrawingPainter(
              _liveNotifier,
              selectionSignature: selectionSig,
            ),
          ),
        ),
      ],
    );

    if (!annotState.isDrawingActive) {
      return IgnorePointer(child: layers);
    }

    final allowFingerHere = annotState.drawWithFinger;

    final gestureLayer = RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _StylusDrawingGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<_StylusDrawingGestureRecognizer>(
          () => _StylusDrawingGestureRecognizer(
            allowFingerDrawing: allowFingerHere,
            onDown: _onPointerDown,
            onMove: _onPointerMove,
            onUp: _onPointerUp,
            onCancel: _onPointerCancel,
          ),
          (_StylusDrawingGestureRecognizer instance) {
            instance
              ..allowFingerDrawing = allowFingerHere
              ..onDown = _onPointerDown
              ..onMove = _onPointerMove
              ..onUp = _onPointerUp
              ..onCancel = _onPointerCancel;
          },
        ),
      },
      child: layers,
    );

    if (!hasPageSelection || _liveNotifier.selectionBox == null) {
      return gestureLayer;
    }

    final selBox = _liveNotifier.selectionBox!;
    final canGroupStrokes = annotState.selectedInkStrokeIds.length >= 2;
    final pillWidth = canGroupStrokes ? 300.0 : 256.0;
    final double pillLeft = selBox.center.dx - pillWidth * 0.5;
    final double clampedLeft = pillLeft
        .clamp(
          8.0,
          math.max(8.0, widget.pageSizeOnScreen.width - pillWidth - 8.0),
        )
        .toDouble();
    final double aboveTop = _liveNotifier.hasStampSelected
        ? selBox.top - 86.0
        : selBox.top - 48.0;
    final double belowTop = (selBox.bottom + 8.0)
        .clamp(
          8.0,
          math.max(8.0, widget.pageSizeOnScreen.height - 44.0),
        )
        .toDouble();
    final double pillTop = aboveTop >= 8.0 ? aboveTop : belowTop;

    return Stack(
      fit: StackFit.expand,
      children: [
        gestureLayer,
        Positioned(
          left: clampedLeft,
          top: pillTop,
          child: Material(
            color: const Color(0xFF222222),
            elevation: 8,
            borderRadius: BorderRadius.circular(22),
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: const Color(0xFF2979FF).withOpacity(0.6)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.tune_rounded, size: 19, color: Colors.amber),
                    tooltip: 'خصائص المحدد',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => SelectionPropertiesSheet.show(
                      context,
                      ref: ref,
                      onAnnotationCommitted: widget.onAnnotationCommitted,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.palette_outlined, size: 19, color: Colors.amber),
                    tooltip: 'تغيير اللون',
                    visualDensity: VisualDensity.compact,
                    onPressed: _openSelectionColorSheet,
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.align_horizontal_left_rounded,
                      size: 19,
                      color: annotState.alignmentSnapEnabled
                          ? const Color(0xFF40C4FF)
                          : Colors.white54,
                    ),
                    tooltip: annotState.alignmentSnapEnabled
                        ? 'إيقاف المحاذاة التلقائية'
                        : 'تفعيل المحاذاة التلقائية',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => ref
                        .read(annotationProvider.notifier)
                        .setAlignmentSnapEnabled(!annotState.alignmentSnapEnabled),
                  ),
                  if (canGroupStrokes)
                    IconButton(
                      icon: const Icon(Icons.layers_rounded, size: 19, color: Color(0xFF00E676)),
                      tooltip: 'تجميع الضربات كتعليق واحد',
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        final count =
                            ref.read(annotationProvider.notifier).groupSelection();
                        if (count >= 2 && mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('تم تجميع $count ضربات كتعليق واحد'),
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        }
                      },
                    ),
                  IconButton(
                    icon: const Icon(Icons.copy_rounded, size: 18, color: Colors.white),
                    tooltip: 'تكرار',
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        ref.read(annotationProvider.notifier).duplicateSelection(),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 19, color: Colors.redAccent),
                    tooltip: 'حذف المحدد',
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        ref.read(annotationProvider.notifier).deleteSelection(),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18, color: Colors.white60),
                    tooltip: 'إلغاء التحديد',
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        ref.read(annotationProvider.notifier).clearSelection(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// مُعرّف إيماءات ذكي يقبل القلم فوراً في حلبة الإيماءات ويرفض لمسات الإصبع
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
      StylusInputFilter.trackPointer(event);
      return true;
    }

    if (allowFingerDrawing &&
        event.kind == PointerDeviceKind.touch &&
        !StylusInputFilter.isPalmEvent(event)) {
      return true;
    }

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
      if (event.kind == PointerDeviceKind.stylus ||
          event.kind == PointerDeviceKind.invertedStylus) {
        StylusInputFilter.trackPointer(event);
      }
      onMove?.call(event);
    } else if (event is PointerUpEvent) {
      if (event.kind == PointerDeviceKind.stylus ||
          event.kind == PointerDeviceKind.invertedStylus) {
        StylusInputFilter.trackPointer(event);
      }
      onUp?.call(event);
      stopTrackingPointer(event.pointer);
    } else if (event is PointerCancelEvent) {
      if (event.kind == PointerDeviceKind.stylus ||
          event.kind == PointerDeviceKind.invertedStylus) {
        StylusInputFilter.trackPointer(event);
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

/// رسام الطبقة الثابتة للضربات والمستطيلات المكتملة (مع Cache للمسارات)
class _CommittedAnnotationsPainter extends CustomPainter {
  final List<PdfAnnotation> annotations;
  final List<InkStroke> inkStrokes;
  final Map<String, Path> cachedPaths;
  final Size pageSizeOnScreen;
  final Size originalPdfPageSize;
  final int stampImageRevision;

  _CommittedAnnotationsPainter({
    required this.annotations,
    required this.inkStrokes,
    required this.cachedPaths,
    required this.pageSizeOnScreen,
    required this.originalPdfPageSize,
    this.stampImageRevision = 0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final scale = CoordinateConverter.computeScale(
      pageSizeOnScreen: pageSizeOnScreen,
      originalPdfPageSize: originalPdfPageSize,
    );

    for (final annot in annotations) {
      final screenRect = CoordinateConverter.pdfRectToScreenRect(
        pdfRect: annot.pdfRect,
        pageSizeOnScreen: pageSizeOnScreen,
        originalPdfPageSize: originalPdfPageSize,
      );

      if (annot.type == AnnotationType.stamp) {
        final img = annot.stampId != null
            ? StampImageCache.getCached(annot.stampId!)
            : null;
        if (img != null) {
          _drawStampImage(
            canvas,
            img,
            screenRect,
            opacity: annot.opacity,
            blendMode: annot.blendMode.flutterBlendMode,
            rotation: annot.rotation,
          );
        } else {
          canvas.drawRect(
            screenRect,
            Paint()
              ..color = const Color(0xFF40C4FF).withOpacity(0.2)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2,
          );
        }
        continue;
      }

      final paint = Paint()
        ..color = annot.color.withOpacity(annot.opacity)
        ..style = annot.isFilled ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = annot.strokeWidth * scale
        ..blendMode = annot.blendMode.flutterBlendMode;

      canvas.drawRect(screenRect, paint);
      if (annot.overlayBoost && annot.blendMode == AnnotationBlendMode.lighten) {
        canvas.drawRect(
          screenRect,
          paint..blendMode = BlendMode.overlay,
        );
      }
    }

    for (final stroke in inkStrokes) {
      if (stroke.points.isEmpty) continue;

      if (stroke.brushType == BrushType.ballpoint) {
        if (stroke.points.length == 1) {
          final sp = CoordinateConverter.pdfPointToScreen(
            pdfPoint: stroke.points.first.offset,
            pageSizeOnScreen: pageSizeOnScreen,
            originalPdfPageSize: originalPdfPageSize,
          );
          final dotPaint = Paint()
            ..color = stroke.color.withOpacity(stroke.opacity)
            ..style = PaintingStyle.fill
            ..blendMode = stroke.blendMode;
          canvas.drawCircle(sp, (stroke.strokeWidth * scale) * 0.5, dotPaint);
          continue;
        }

        final basePath = cachedPaths.putIfAbsent(stroke.id, () {
          final pts = CoordinateConverter.pdfToScreenInkPoints(
            pdfPoints: stroke.points,
            pageSizeOnScreen: pageSizeOnScreen,
            originalPdfPageSize: originalPdfPageSize,
          ).map((p) => p.offset).toList(growable: false);
          return StrokeGenerator.generateCenterlinePath(pts);
        });
        final sw = stroke.strokeWidth * scale;
        final trimmedPath = (stroke.arrowStart || stroke.arrowEnd)
            ? _trimPathForArrows(
                basePath,
                strokeWidth: sw,
                trimStart: stroke.arrowStart,
                trimEnd: stroke.arrowEnd,
              )
            : basePath;
        final path = _applyStrokeLineStyle(
          trimmedPath,
          style: stroke.lineStyle,
          dash: stroke.dashLength * scale,
          gap: stroke.dashGap * scale,
          strokeWidth: sw,
        );

        final paint = Paint()
          ..color = stroke.color.withOpacity(stroke.opacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke.strokeWidth * scale
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true
          ..blendMode = stroke.blendMode;

        canvas.drawPath(path, paint);

        if ((stroke.arrowStart || stroke.arrowEnd) && stroke.points.length >= 2) {
          final arrowPaint = Paint()
            ..color = stroke.color.withOpacity(stroke.opacity)
            ..style = PaintingStyle.fill
            ..isAntiAlias = true
            ..blendMode = stroke.blendMode;
          final sw = stroke.strokeWidth * scale;
          if (stroke.arrowStart) {
            final tip = CoordinateConverter.pdfPointToScreen(
              pdfPoint: stroke.points.first.offset,
              pageSizeOnScreen: pageSizeOnScreen,
              originalPdfPageSize: originalPdfPageSize,
            );
            final from = CoordinateConverter.pdfPointToScreen(
              pdfPoint: stroke.points[1].offset,
              pageSizeOnScreen: pageSizeOnScreen,
              originalPdfPageSize: originalPdfPageSize,
            );
            _drawSpearhead(canvas, tip, from, sw, arrowPaint);
          }
          if (stroke.arrowEnd) {
            final tip = CoordinateConverter.pdfPointToScreen(
              pdfPoint: stroke.points.last.offset,
              pageSizeOnScreen: pageSizeOnScreen,
              originalPdfPageSize: originalPdfPageSize,
            );
            final from = CoordinateConverter.pdfPointToScreen(
              pdfPoint: stroke.points[stroke.points.length - 2].offset,
              pageSizeOnScreen: pageSizeOnScreen,
              originalPdfPageSize: originalPdfPageSize,
            );
            _drawSpearhead(canvas, tip, from, sw, arrowPaint);
          }
        }
      } else {
        final path = cachedPaths.putIfAbsent(stroke.id, () {
          final screenPoints = CoordinateConverter.pdfToScreenInkPoints(
            pdfPoints: stroke.points,
            pageSizeOnScreen: pageSizeOnScreen,
            originalPdfPageSize: originalPdfPageSize,
          );
          return StrokeGenerator.generateStrokePath(
            points: screenPoints,
            brushType: stroke.brushType,
            baseStrokeWidth: stroke.strokeWidth,
            scale: scale,
          );
        });

        final paint = Paint()
          ..color = stroke.color.withOpacity(stroke.opacity)
          ..style = PaintingStyle.fill
          ..blendMode = stroke.blendMode;

        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CommittedAnnotationsPainter oldDelegate) {
    if (oldDelegate.pageSizeOnScreen != pageSizeOnScreen ||
        oldDelegate.originalPdfPageSize != originalPdfPageSize ||
        oldDelegate.stampImageRevision != stampImageRevision ||
        oldDelegate.annotations.length != annotations.length ||
        oldDelegate.inkStrokes.length != inkStrokes.length) {
      return true;
    }
    for (int i = 0; i < annotations.length; i++) {
      if (annotations[i].id != oldDelegate.annotations[i].id) return true;
    }
    for (int i = 0; i < inkStrokes.length; i++) {
      if (inkStrokes[i].id != oldDelegate.inkStrokes[i].id) return true;
    }
    return false;
  }
}

/// رسام الطبقة الحية فائقة السرعة للقلم، المربع، والـ Lasso والتحريك المباشر
class _LiveDrawingPainter extends CustomPainter {
  final _LiveDrawNotifier notifier;
  final String selectionSignature;

  _LiveDrawingPainter(this.notifier, {this.selectionSignature = ''})
      : super(repaint: notifier);

  @override
  void paint(Canvas canvas, Size size) {
    // 1. رسم العناصر المحددة بالـ Lasso (ثابتة أو أثناء سحبها بالـ dragOffset أو تغيير حجمها)
    if (notifier.selectionBox != null) {
      final isDragging = notifier.mode == _LiveMode.dragSelection;
      final isResizing =
          notifier.mode == _LiveMode.resizeSelection && notifier.resizeAnchor != null;
      final dx = isDragging ? notifier.dragOffset.dx : 0.0;
      final dy = isDragging ? notifier.dragOffset.dy : 0.0;
      final anchor = notifier.resizeAnchor;
      final scaleX = isResizing ? notifier.resizeScaleX : 1.0;
      final scaleY = isResizing ? notifier.resizeScaleY : 1.0;

      canvas.save();
      if (isResizing && anchor != null && (scaleX != 1.0 || scaleY != 1.0)) {
        canvas.translate(anchor.dx, anchor.dy);
        canvas.scale(scaleX, scaleY);
        canvas.translate(-anchor.dx, -anchor.dy);
      } else if (dx != 0.0 || dy != 0.0) {
        canvas.translate(dx, dy);
      }

      for (final r in notifier.selectedRects) {
        if (r.isStamp && r.stampImage != null) {
          final isRotating = notifier.mode == _LiveMode.rotateSelection;
          _drawStampImage(
            canvas,
            r.stampImage!,
            r.rect,
            opacity: r.opacity,
            blendMode: r.blendMode,
            rotation: r.rotation + (isRotating ? notifier.liveRotationDelta : 0.0),
          );
          continue;
        }
        final p = Paint()
          ..color = r.color.withOpacity(r.opacity)
          ..style = r.isFilled ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = r.strokeWidth
          ..blendMode = r.blendMode;
        canvas.drawRect(r.rect, p);
        if (r.overlayBoost) {
          canvas.drawRect(r.rect, p..blendMode = BlendMode.overlay);
        }
      }

      for (final s in notifier.selectedStrokes) {
        if (s.singlePoint != null) {
          final p = Paint()
            ..color = s.color.withOpacity(s.opacity)
            ..style = PaintingStyle.fill
            ..blendMode = s.blendMode;
          canvas.drawCircle(s.singlePoint!, s.strokeWidth * 0.5, p);
        } else if (s.path != null) {
          final p = Paint()
            ..color = s.color.withOpacity(s.opacity)
            ..style = s.isStrokeStyle ? PaintingStyle.stroke : PaintingStyle.fill
            ..strokeWidth = s.strokeWidth
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..isAntiAlias = true
            ..blendMode = s.blendMode;
          canvas.drawPath(s.path!, p);
          if (s.arrowStartTip != null && s.arrowStartFrom != null) {
            final ap = Paint()
              ..color = s.color.withOpacity(s.opacity)
              ..style = PaintingStyle.fill
              ..isAntiAlias = true
              ..blendMode = s.blendMode;
            _drawSpearhead(canvas, s.arrowStartTip!, s.arrowStartFrom!, s.strokeWidth, ap);
          }
          if (s.arrowEndTip != null && s.arrowEndFrom != null) {
            final ap = Paint()
              ..color = s.color.withOpacity(s.opacity)
              ..style = PaintingStyle.fill
              ..isAntiAlias = true
              ..blendMode = s.blendMode;
            _drawSpearhead(canvas, s.arrowEndTip!, s.arrowEndFrom!, s.strokeWidth, ap);
          }
        }
      }

      final box = notifier.selectionBox!;
      final boxFill = Paint()
        ..color = const Color(0xFF2979FF).withOpacity(0.06)
        ..style = PaintingStyle.fill;
      canvas.drawRect(box, boxFill);

      canvas.restore();

      if (isDragging) {
        _drawSnapGuides(canvas, size, notifier.snapGuideX, notifier.snapGuideY);
      }

      Offset transformPt(Offset pt) {
        if (isResizing && anchor != null && (scaleX != 1.0 || scaleY != 1.0)) {
          return Offset(
            anchor.dx + (pt.dx - anchor.dx) * scaleX,
            anchor.dy + (pt.dy - anchor.dy) * scaleY,
          );
        }
        return Offset(pt.dx + dx, pt.dy + dy);
      }

      final displayBox = Rect.fromPoints(
        transformPt(box.topLeft),
        transformPt(box.bottomRight),
      );

      final boxBorder = Paint()
        ..color = const Color(0xFF2979FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;
      _drawDashedPolyline(
        canvas,
        [
          displayBox.topLeft,
          displayBox.topRight,
          displayBox.bottomRight,
          displayBox.bottomLeft,
          displayBox.topLeft,
        ],
        boxBorder,
        dash: 6.0,
        gap: 4.0,
      );

      final handleFill = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill;
      final handleBorder = Paint()
        ..color = const Color(0xFF2979FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8;
      for (final corner in [
        displayBox.topLeft,
        displayBox.topRight,
        displayBox.bottomRight,
        displayBox.bottomLeft,
      ]) {
        canvas.drawCircle(corner, 5.5, handleFill);
        canvas.drawCircle(corner, 5.5, handleBorder);
      }

      if (notifier.hasStampSelected) {
        final stemTop = Offset(displayBox.center.dx, displayBox.top - 28.0);
        canvas.drawLine(
          Offset(displayBox.center.dx, displayBox.top),
          stemTop,
          Paint()
            ..color = const Color(0xFF2979FF)
            ..strokeWidth = 1.6,
        );
        canvas.drawCircle(stemTop, 8.0, handleFill);
        canvas.drawCircle(stemTop, 8.0, handleBorder);
        final iconPainter = TextPainter(
          text: const TextSpan(
            text: '↻',
            style: TextStyle(
              color: Color(0xFF2979FF),
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        iconPainter.paint(
          canvas,
          Offset(
            stemTop.dx - iconPainter.width * 0.5,
            stemTop.dy - iconPainter.height * 0.5,
          ),
        );
      }

      if (notifier.allowFreeResize) {
        for (final mid in [displayBox.centerLeft, displayBox.centerRight]) {
          final pill = RRect.fromRectAndRadius(
            Rect.fromCenter(center: mid, width: 7.0, height: 18.0),
            const Radius.circular(3.5),
          );
          canvas.drawRRect(pill, handleFill);
          canvas.drawRRect(pill, handleBorder);
        }
        for (final mid in [displayBox.topCenter, displayBox.bottomCenter]) {
          final pill = RRect.fromRectAndRadius(
            Rect.fromCenter(center: mid, width: 18.0, height: 7.0),
            const Radius.circular(3.5),
          );
          canvas.drawRRect(pill, handleFill);
          canvas.drawRRect(pill, handleBorder);
        }
      }
    }

    // 2. رسم حلقة الـ Lasso الحية
    if (notifier.mode == _LiveMode.lasso && notifier.lassoPoints.length >= 2) {
      final pts = notifier.lassoPoints;

      if (pts.length >= 3) {
        final fillPath = Path()..addPolygon(pts, true);
        canvas.drawPath(
          fillPath,
          Paint()
            ..color = const Color(0xFF2979FF).withOpacity(0.09)
            ..style = PaintingStyle.fill,
        );
      }

      final lassoPaint = Paint()
        ..color = const Color(0xFF2979FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;

      _drawDashedPolyline(canvas, pts, lassoPaint, dash: 7.0, gap: 5.0);

      // خط إغلاق متقطع خفيف يربط آخر نقطة ببداية الحلقة
      if (pts.length >= 3) {
        final closePaint = Paint()
          ..color = const Color(0xFF2979FF).withOpacity(0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4;
        _drawDashedPolyline(canvas, [pts.last, pts.first], closePaint, dash: 4.0, gap: 5.0);
      }
      return;
    }

    // 2.5. رسم أداة الخط المستقيم الحية مع شارة الزاوية
    if (notifier.mode == _LiveMode.line &&
        notifier.lineStart != null &&
        notifier.lineEnd != null) {
      _drawSnapGuides(canvas, size, notifier.snapGuideX, notifier.snapGuideY);
      final start = notifier.lineStart!;
      final end = notifier.lineEnd!;
      final linePaint = Paint()
        ..color = notifier.color.withOpacity(notifier.opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = notifier.strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true
        ..blendMode = notifier.blendMode;

      final lineDist = (end - start).distance;
      final hasArrows =
          lineDist >= 4.0 && (notifier.lineArrowStart || notifier.lineArrowEnd);
      if (lineDist < 0.5) {
        canvas.drawCircle(
          start,
          notifier.strokeWidth * 0.5,
          Paint()
            ..color = notifier.color.withOpacity(notifier.opacity)
            ..style = PaintingStyle.fill,
        );
      } else {
        final pullback = _spearheadNotch(notifier.strokeWidth);
        final trimStart = hasArrows && notifier.lineArrowStart ? pullback : 0.0;
        final trimEnd = hasArrows && notifier.lineArrowEnd ? pullback : 0.0;
        if (trimStart + trimEnd < lineDist) {
          final ux = (end.dx - start.dx) / lineDist;
          final uy = (end.dy - start.dy) / lineDist;
          final drawStart = Offset(start.dx + ux * trimStart, start.dy + uy * trimStart);
          final drawEnd = Offset(end.dx - ux * trimEnd, end.dy - uy * trimEnd);
          if (notifier.lineStyle == StrokeLineStyle.dashed) {
            final linePath = Path()
              ..moveTo(drawStart.dx, drawStart.dy)
              ..lineTo(drawEnd.dx, drawEnd.dy);
            canvas.drawPath(
              _applyStrokeLineStyle(
                linePath,
                style: StrokeLineStyle.dashed,
                dash: notifier.dashLength,
                gap: notifier.dashGap,
                strokeWidth: notifier.strokeWidth,
              ),
              linePaint,
            );
          } else {
            canvas.drawLine(drawStart, drawEnd, linePaint);
          }
        }
      }

      if (hasArrows) {
        final arrowPaint = Paint()
          ..color = notifier.color.withOpacity(notifier.opacity)
          ..style = PaintingStyle.fill
          ..isAntiAlias = true
          ..blendMode = notifier.blendMode;
        if (notifier.lineArrowStart) {
          _drawSpearhead(canvas, start, end, notifier.strokeWidth, arrowPaint);
        }
        if (notifier.lineArrowEnd) {
          _drawSpearhead(canvas, end, start, notifier.strokeWidth, arrowPaint);
        }
      }

      if ((end - start).distance >= 8.0) {
        final label = '${notifier.lineAngleDeg.round()}°';
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();

        final badgeRect = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(
              (end.dx + 22.0).clamp(tp.width * 0.5 + 8.0, size.width - tp.width * 0.5 - 8.0),
              (end.dy - 22.0).clamp(tp.height * 0.5 + 8.0, size.height - tp.height * 0.5 - 8.0),
            ),
            width: tp.width + 12.0,
            height: tp.height + 6.0,
          ),
          const Radius.circular(8.0),
        );
        canvas.drawRRect(
          badgeRect,
          Paint()..color = const Color(0xD91E1E1E),
        );
        canvas.drawRRect(
          badgeRect,
          Paint()
            ..color = Colors.white24
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        tp.paint(
          canvas,
          Offset(
            badgeRect.center.dx - tp.width * 0.5,
            badgeRect.center.dy - tp.height * 0.5,
          ),
        );
      }
      return;
    }

    // 3. رسم ضربة القلم الحية
    if (notifier.mode == _LiveMode.ink) {
      if (notifier.liveFountainPath != null) {
        final fillPaint = Paint()
          ..color = notifier.color.withOpacity(notifier.opacity)
          ..style = PaintingStyle.fill
          ..isAntiAlias = true
          ..blendMode = notifier.blendMode;
        canvas.drawPath(notifier.liveFountainPath!, fillPaint);
        return;
      }

      if (notifier.pointCount == 0) return;

      if (notifier.pointCount == 1 && notifier.singlePoint != null) {
        final dotPaint = Paint()
          ..color = notifier.color.withOpacity(notifier.opacity)
          ..style = PaintingStyle.fill
          ..blendMode = notifier.blendMode;
        canvas.drawCircle(notifier.singlePoint!, notifier.strokeWidth * 0.5, dotPaint);
        return;
      }

      final path = notifier.liveInkPath;
      if (path == null) return;

      final paint = Paint()
        ..color = notifier.color.withOpacity(notifier.opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = notifier.strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true
        ..blendMode = notifier.blendMode;

      if (notifier.lineStyle != StrokeLineStyle.solid) {
        final fullPath = Path.from(path);
        if (notifier.lastMid != null && notifier.lastPoint != null) {
          fullPath.lineTo(notifier.lastPoint!.dx, notifier.lastPoint!.dy);
        }
        canvas.drawPath(
          _applyStrokeLineStyle(
            fullPath,
            style: notifier.lineStyle,
            dash: notifier.dashLength,
            gap: notifier.dashGap,
            strokeWidth: notifier.strokeWidth,
          ),
          paint,
        );
      } else {
        canvas.drawPath(path, paint);

        if (notifier.lastMid != null && notifier.lastPoint != null) {
          canvas.drawLine(notifier.lastMid!, notifier.lastPoint!, paint);
        }
      }
      return;
    }

    // 5. مؤشر الممحاة الحي
    if (notifier.mode == _LiveMode.eraser && notifier.eraserPos != null) {
      final pos = notifier.eraserPos!;
      final radius = notifier.eraserRadius;
      canvas.drawCircle(
        pos,
        radius,
        Paint()
          ..color = const Color(0xFFFF7043).withOpacity(0.16)
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        pos,
        radius,
        Paint()
          ..color = const Color(0xFFFF7043).withOpacity(0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
      return;
    }

    // 4. رسم التظليل المستطيل الحي
    if (notifier.mode == _LiveMode.rect && notifier.liveDragRect != null) {
      _drawSnapGuides(canvas, size, notifier.snapGuideX, notifier.snapGuideY);
      final rect = notifier.liveDragRect!;
      final fillPaint = Paint()
        ..color = notifier.color.withOpacity(notifier.opacity)
        ..style = PaintingStyle.fill
        ..blendMode = notifier.blendMode;
      canvas.drawRect(rect, fillPaint);
      if (notifier.overlayBoost) {
        canvas.drawRect(rect, fillPaint..blendMode = BlendMode.overlay);
      }

      final borderPaint = Paint()
        ..color = Colors.white.withOpacity(0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawRect(rect, borderPaint);
    }
  }

  static void _drawSnapGuides(
    Canvas canvas,
    Size size,
    double? guideX,
    double? guideY,
  ) {
    if (guideX == null && guideY == null) return;
    final guidePaint = Paint()
      ..color = const Color(0xFF40C4FF).withOpacity(0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    if (guideX != null) {
      _drawDashedPolyline(
        canvas,
        [Offset(guideX, 0), Offset(guideX, size.height)],
        guidePaint,
        dash: 5.0,
        gap: 4.0,
      );
    }
    if (guideY != null) {
      _drawDashedPolyline(
        canvas,
        [Offset(0, guideY), Offset(size.width, guideY)],
        guidePaint,
        dash: 5.0,
        gap: 4.0,
      );
    }
  }

  static void _drawDashedPolyline(
    Canvas canvas,
    List<Offset> points,
    Paint paint, {
    required double dash,
    required double gap,
  }) {
    if (points.length < 2) return;
    double carry = 0.0;
    bool drawing = true;

    for (int i = 0; i < points.length - 1; i++) {
      final a = points[i];
      final b = points[i + 1];
      final dx = b.dx - a.dx;
      final dy = b.dy - a.dy;
      final segLen = math.sqrt(dx * dx + dy * dy);
      if (segLen <= 0.001) continue;

      final ux = dx / segLen;
      final uy = dy / segLen;
      double pos = 0.0;

      while (pos < segLen) {
        final limit = drawing ? dash : gap;
        final step = math.min(limit - carry, segLen - pos);
        if (drawing) {
          canvas.drawLine(
            Offset(a.dx + ux * pos, a.dy + uy * pos),
            Offset(a.dx + ux * (pos + step), a.dy + uy * (pos + step)),
            paint,
          );
        }
        pos += step;
        carry += step;
        if (carry >= limit - 1e-4) {
          carry = 0.0;
          drawing = !drawing;
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LiveDrawingPainter oldDelegate) =>
      oldDelegate.selectionSignature != selectionSignature;
}

/// رسم صورة ختم PNG داخل المستطيل مع تطبيق الشفافية ووضع المزج والدوران حول المركز
void _drawStampImage(
  Canvas canvas,
  ui.Image image,
  Rect rect, {
  required double opacity,
  required BlendMode blendMode,
  double rotation = 0.0,
}) {
  final src = Rect.fromLTWH(
    0,
    0,
    image.width.toDouble(),
    image.height.toDouble(),
  );
  final paint = Paint()
    ..color = Colors.white.withOpacity(opacity.clamp(0.0, 1.0))
    ..blendMode = blendMode
    ..filterQuality = FilterQuality.medium
    ..isAntiAlias = true;

  if (rotation.abs() < 1e-4) {
    canvas.drawImageRect(image, src, rect, paint);
    return;
  }

  final center = rect.center;
  canvas.save();
  canvas.translate(center.dx, center.dy);
  canvas.rotate(rotation);
  canvas.translate(-center.dx, -center.dy);
  canvas.drawImageRect(image, src, rect, paint);
  canvas.restore();
}

/// المسافة من طرف رأس الحربة (tip) إلى نقطة التقاء الخط بالرأس (notch)
double _spearheadNotch(double strokeWidth) {
  final len = math.max(10.0, strokeWidth * 4.5);
  return len * 0.72;
}

/// تقصير مسار الخط عند الطرف الذي يحمل رأس حربة حتى لا يبرز الخط خارج الطرف المدبب
Path _trimPathForArrows(
  Path source, {
  required double strokeWidth,
  required bool trimStart,
  required bool trimEnd,
}) {
  if (!trimStart && !trimEnd) return source;
  final metrics = source.computeMetrics().toList(growable: false);
  if (metrics.isEmpty) return source;
  final totalLen = metrics.fold<double>(0.0, (sum, m) => sum + m.length);
  final pullback = _spearheadNotch(strokeWidth);
  final startCut = trimStart ? pullback : 0.0;
  final endCut = trimEnd ? pullback : 0.0;
  if (startCut + endCut >= totalLen) return Path();

  final targetEnd = totalLen - endCut;
  final trimmed = Path();
  double offset = 0.0;
  for (final metric in metrics) {
    final segStart = offset;
    final segEnd = offset + metric.length;
    offset = segEnd;
    if (segEnd <= startCut || segStart >= targetEnd) continue;
    final localStart = math.max(0.0, startCut - segStart);
    final localEnd = math.min(metric.length, targetEnd - segStart);
    if (localEnd > localStart) {
      trimmed.addPath(metric.extractPath(localStart, localEnd), Offset.zero);
    }
  }
  return trimmed;
}

/// رسم رأس سهم مصمت بشكل رأس الحربة (Spearhead / Barbed Arrowhead)
void _drawSpearhead(
  Canvas canvas,
  Offset tip,
  Offset from,
  double strokeWidth,
  Paint paint,
) {
  final dx = tip.dx - from.dx;
  final dy = tip.dy - from.dy;
  final dist = math.sqrt(dx * dx + dy * dy);
  if (dist < 1e-3) return;
  final ux = dx / dist;
  final uy = dy / dist;
  final px = -uy;
  final py = ux;

  final len = math.max(10.0, strokeWidth * 4.5);
  final hw = len * 0.44;
  final notch = len * 0.72;

  final path = Path()
    ..moveTo(tip.dx, tip.dy)
    ..lineTo(tip.dx - ux * len + px * hw, tip.dy - uy * len + py * hw)
    ..lineTo(tip.dx - ux * notch, tip.dy - uy * notch)
    ..lineTo(tip.dx - ux * len - px * hw, tip.dy - uy * len - py * hw)
    ..close();

  canvas.drawPath(path, paint);
}

/// تحويل مسار حبر متصل إلى مسار متقطع بحواف دائرية أو منقّط عبر PathMetrics
Path _applyStrokeLineStyle(
  Path source, {
  required StrokeLineStyle style,
  required double dash,
  required double gap,
  required double strokeWidth,
}) {
  if (style == StrokeLineStyle.solid) return source;

  final isDotted = style == StrokeLineStyle.dotted;
  final segLen = isDotted ? 0.01 : math.max(0.5, dash);
  // تعويض امتداد الحواف الدائرية (StrokeCap.round) حتى تكون المسافة المرئية دقيقة
  final stepGap = math.max(0.5, gap + strokeWidth);

  final out = Path();
  for (final metric in source.computeMetrics()) {
    double dist = 0.0;
    while (dist < metric.length) {
      final end = math.min(dist + segLen, metric.length);
      out.addPath(metric.extractPath(dist, end), Offset.zero);
      dist += segLen + stepGap;
    }
  }
  return out;
}
