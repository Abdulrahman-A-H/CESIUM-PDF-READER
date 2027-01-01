import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/services/backup_service.dart';
import '../../../../core/services/intent_handler.dart';
import '../../../../core/utils/coordinate_converter.dart';
import '../../data/annotation_storage_service.dart';
import '../../data/pdf_incremental_saver.dart';
import '../../domain/models/pdf_annotation.dart';
import '../../../stamps/data/stamp_storage_service.dart';
import '../../../drawing_engine/domain/models/brush_type.dart';
import '../../../drawing_engine/domain/models/ink_point.dart';

/// وضع عمل الممحاة: مسح الضربة كاملة أو مسح جزئي (Pixel)
enum EraserMode {
  stroke,
  pixel,
}

/// وضع تثبيت زاوية أداة الخط المستقيم
enum LineSnapMode {
  orthogonal, // الاتجاهات الأربعة الرئيسية: 0°، 90°، 180°، 270°
  diagonal45, // مضاعفات 45°: 0°، 45°، 90°، 135°، 180°، 225°، 270°، 315°
  free,       // رسم حر بأي درجة ميل
}

/// حالة مزامنة التعديلات مع ملف الـ PDF الفعلي على القرص
enum PdfSyncStatus {
  idle,
  saving,
  savedToPdf,
  draftOnly,
  error,
}

class _HistorySnapshot {
  final List<PdfAnnotation> annotations;
  final List<InkStroke> inkStrokes;

  const _HistorySnapshot(this.annotations, this.inkStrokes);
}

/// مزود مستقل لحالة لوحة خيارات الأداة المفتوحة حتى لا يُعاد بناء طبقة الرسم عند فتح/إغلاق اللوحة
final openToolPanelProvider = StateProvider<AnnotationType?>((ref) => null);

/// حالة نظام الإضافات والرسم الحبري الحالي
class AnnotationState {
  final String? currentFilePath;
  final String? viewerFilePath;
  final String? sourceUri;
  final bool isReadOnly;
  final AnnotationType? activeTool;
  final AnnotationType lastStylusTool;
  final BrushType activeBrush;
  final Color penColor;
  final double penThickness;
  final StrokeLineStyle penLineStyle;
  final double penDashLength;
  final double penDashGap;
  final Color fountainColor;
  final double fountainThickness;
  final FountainSensitivity fountainSensitivity;
  final LineSnapMode lineSnapMode;
  final bool alignmentSnapEnabled;
  final Color lineColor;
  final double lineThickness;
  final StrokeLineStyle lineStyle;
  final double lineDashLength;
  final double lineDashGap;
  final bool lineArrowStart;
  final bool lineArrowEnd;
  final Color highlighterColor;
  final double highlighterOpacity;
  final Color activeColor;
  final double activeOpacity;
  final AnnotationBlendMode activeBlendMode;
  final bool overlayBoost;
  final double strokeSizeMultiplier;
  final EraserMode eraserMode;
  final double eraserSize;
  final bool drawWithFinger;
  final bool isSaving;
  final bool isDirty;
  final PdfSyncStatus pdfSyncStatus;
  final String? pdfSyncError;
  final DateTime? lastSavedAt;
  final List<PdfAnnotation> annotations;
  final List<InkStroke> inkStrokes;
  final Set<String> embeddedInPdfIds;
  final Set<String> pendingDeletedIds;
  final Set<String> undecodableEmbeddedIds;
  final int pdfReloadTrigger;
  final Set<String> selectedAnnotationIds;
  final Set<String> selectedInkStrokeIds;
  final int? selectedPageNumber;
  final bool canUndo;
  final bool canRedo;

  const AnnotationState({
    this.currentFilePath,
    this.viewerFilePath,
    this.sourceUri,
    this.isReadOnly = false,
    this.activeTool = AnnotationType.ballpoint,
    this.lastStylusTool = AnnotationType.ballpoint,
    this.activeBrush = BrushType.ballpoint,
    this.penColor = const Color(0xFF1E88E5),
    this.penThickness = 2.5,
    this.penLineStyle = StrokeLineStyle.solid,
    this.penDashLength = 8.0,
    this.penDashGap = 6.0,
    this.fountainColor = const Color(0xFF111111),
    this.fountainThickness = 3.5,
    this.fountainSensitivity = FountainSensitivity.normal,
    this.lineSnapMode = LineSnapMode.orthogonal,
    this.alignmentSnapEnabled = true,
    this.lineColor = const Color(0xFFE53935),
    this.lineThickness = 2.5,
    this.lineStyle = StrokeLineStyle.solid,
    this.lineDashLength = 8.0,
    this.lineDashGap = 6.0,
    this.lineArrowStart = false,
    this.lineArrowEnd = false,
    this.highlighterColor = const Color(0xFFFFEB3B),
    this.highlighterOpacity = 0.45,
    this.activeColor = const Color(0xFF1E88E5),
    this.activeOpacity = 1.0,
    this.activeBlendMode = AnnotationBlendMode.multiply,
    this.overlayBoost = false,
    this.strokeSizeMultiplier = 1.0,
    this.eraserMode = EraserMode.stroke,
    this.eraserSize = 20.0,
    this.drawWithFinger = false,
    this.isSaving = false,
    this.isDirty = false,
    this.pdfSyncStatus = PdfSyncStatus.idle,
    this.pdfSyncError,
    this.lastSavedAt,
    this.annotations = const [],
    this.inkStrokes = const [],
    this.embeddedInPdfIds = const {},
    this.pendingDeletedIds = const {},
    this.undecodableEmbeddedIds = const {},
    this.pdfReloadTrigger = 0,
    this.selectedAnnotationIds = const {},
    this.selectedInkStrokeIds = const {},
    this.selectedPageNumber,
    this.canUndo = false,
    this.canRedo = false,
  });

  bool get isDrawingActive => activeTool != null;
  bool get isLassoActive => activeTool == AnnotationType.lasso;
  bool get isLineToolActive => activeTool == AnnotationType.line;
  bool get isStampToolActive => activeTool == AnnotationType.stamp;
  bool get hasSelection =>
      selectedAnnotationIds.isNotEmpty || selectedInkStrokeIds.isNotEmpty;
  bool get isInkDrawingActive =>
      activeTool == AnnotationType.fountainPen ||
      activeTool == AnnotationType.pencil ||
      activeTool == AnnotationType.ballpoint ||
      activeTool == AnnotationType.chiselHighlighter ||
      activeTool == AnnotationType.eraser;

  AnnotationState copyWith({
    String? currentFilePath,
    bool clearFilePath = false,
    String? viewerFilePath,
    bool clearViewerFilePath = false,
    String? sourceUri,
    bool clearSourceUri = false,
    bool? isReadOnly,
    AnnotationType? activeTool,
    bool clearActiveTool = false,
    AnnotationType? lastStylusTool,
    BrushType? activeBrush,
    Color? penColor,
    double? penThickness,
    StrokeLineStyle? penLineStyle,
    double? penDashLength,
    double? penDashGap,
    Color? fountainColor,
    double? fountainThickness,
    FountainSensitivity? fountainSensitivity,
    LineSnapMode? lineSnapMode,
    bool? alignmentSnapEnabled,
    Color? lineColor,
    double? lineThickness,
    StrokeLineStyle? lineStyle,
    double? lineDashLength,
    double? lineDashGap,
    bool? lineArrowStart,
    bool? lineArrowEnd,
    Color? highlighterColor,
    double? highlighterOpacity,
    Color? activeColor,
    double? activeOpacity,
    AnnotationBlendMode? activeBlendMode,
    bool? overlayBoost,
    double? strokeSizeMultiplier,
    EraserMode? eraserMode,
    double? eraserSize,
    bool? drawWithFinger,
    bool? isSaving,
    bool? isDirty,
    PdfSyncStatus? pdfSyncStatus,
    String? pdfSyncError,
    bool clearPdfSyncError = false,
    DateTime? lastSavedAt,
    List<PdfAnnotation>? annotations,
    List<InkStroke>? inkStrokes,
    Set<String>? embeddedInPdfIds,
    Set<String>? pendingDeletedIds,
    Set<String>? undecodableEmbeddedIds,
    int? pdfReloadTrigger,
    Set<String>? selectedAnnotationIds,
    Set<String>? selectedInkStrokeIds,
    int? selectedPageNumber,
    bool clearSelection = false,
    bool? canUndo,
    bool? canRedo,
  }) {
    return AnnotationState(
      currentFilePath: clearFilePath ? null : (currentFilePath ?? this.currentFilePath),
      viewerFilePath: clearViewerFilePath
          ? null
          : (viewerFilePath ?? this.viewerFilePath),
      sourceUri: clearSourceUri ? null : (sourceUri ?? this.sourceUri),
      isReadOnly: isReadOnly ?? this.isReadOnly,
      activeTool: clearActiveTool ? null : (activeTool ?? this.activeTool),
      lastStylusTool: lastStylusTool ?? this.lastStylusTool,
      activeBrush: activeBrush ?? this.activeBrush,
      penColor: penColor ?? this.penColor,
      penThickness: penThickness ?? this.penThickness,
      penLineStyle: penLineStyle ?? this.penLineStyle,
      penDashLength: penDashLength ?? this.penDashLength,
      penDashGap: penDashGap ?? this.penDashGap,
      fountainColor: fountainColor ?? this.fountainColor,
      fountainThickness: fountainThickness ?? this.fountainThickness,
      fountainSensitivity: fountainSensitivity ?? this.fountainSensitivity,
      lineSnapMode: lineSnapMode ?? this.lineSnapMode,
      alignmentSnapEnabled: alignmentSnapEnabled ?? this.alignmentSnapEnabled,
      lineColor: lineColor ?? this.lineColor,
      lineThickness: lineThickness ?? this.lineThickness,
      lineStyle: lineStyle ?? this.lineStyle,
      lineDashLength: lineDashLength ?? this.lineDashLength,
      lineDashGap: lineDashGap ?? this.lineDashGap,
      lineArrowStart: lineArrowStart ?? this.lineArrowStart,
      lineArrowEnd: lineArrowEnd ?? this.lineArrowEnd,
      highlighterColor: highlighterColor ?? this.highlighterColor,
      highlighterOpacity: highlighterOpacity ?? this.highlighterOpacity,
      activeColor: activeColor ?? this.activeColor,
      activeOpacity: activeOpacity ?? this.activeOpacity,
      activeBlendMode: activeBlendMode ?? this.activeBlendMode,
      overlayBoost: overlayBoost ?? this.overlayBoost,
      strokeSizeMultiplier: strokeSizeMultiplier ?? this.strokeSizeMultiplier,
      eraserMode: eraserMode ?? this.eraserMode,
      eraserSize: eraserSize ?? this.eraserSize,
      drawWithFinger: drawWithFinger ?? this.drawWithFinger,
      isSaving: isSaving ?? this.isSaving,
      isDirty: isDirty ?? this.isDirty,
      pdfSyncStatus: pdfSyncStatus ?? this.pdfSyncStatus,
      pdfSyncError: clearPdfSyncError ? null : (pdfSyncError ?? this.pdfSyncError),
      lastSavedAt: lastSavedAt ?? this.lastSavedAt,
      annotations: annotations ?? this.annotations,
      inkStrokes: inkStrokes ?? this.inkStrokes,
      embeddedInPdfIds: embeddedInPdfIds ?? this.embeddedInPdfIds,
      pendingDeletedIds: pendingDeletedIds ?? this.pendingDeletedIds,
      undecodableEmbeddedIds: undecodableEmbeddedIds ?? this.undecodableEmbeddedIds,
      pdfReloadTrigger: pdfReloadTrigger ?? this.pdfReloadTrigger,
      selectedAnnotationIds: clearSelection
          ? const {}
          : (selectedAnnotationIds ?? this.selectedAnnotationIds),
      selectedInkStrokeIds: clearSelection
          ? const {}
          : (selectedInkStrokeIds ?? this.selectedInkStrokeIds),
      selectedPageNumber: clearSelection
          ? null
          : (selectedPageNumber ?? this.selectedPageNumber),
      canUndo: canUndo ?? this.canUndo,
      canRedo: canRedo ?? this.canRedo,
    );
  }
}

/// متحكم إدارة الإضافات والفرش وأداة التحديد الحر مع الحفظ التلقائي الفعلي في ملف الـ PDF
class AnnotationNotifier extends StateNotifier<AnnotationState> {
  static const int _maxHistory = 50;

  static const String _keyActiveTool = 'cesium_tool_settings_v1_active_tool';
  static const String _keyLastStylusTool = 'cesium_tool_settings_v1_last_stylus_tool';
  static const String _keyPenColor = 'cesium_tool_settings_v1_pen_color';
  static const String _keyPenThickness = 'cesium_tool_settings_v1_pen_thickness';
  static const String _keyPenLineStyle = 'cesium_tool_settings_v1_pen_line_style';
  static const String _keyPenDashLength = 'cesium_tool_settings_v1_pen_dash_length';
  static const String _keyPenDashGap = 'cesium_tool_settings_v1_pen_dash_gap';
  static const String _keyFountainColor = 'cesium_tool_settings_v1_fountain_color';
  static const String _keyFountainThickness = 'cesium_tool_settings_v1_fountain_thickness';
  static const String _keyFountainSensitivity = 'cesium_tool_settings_v1_fountain_sensitivity';
  static const String _keyLineSnapMode = 'cesium_tool_settings_v1_line_snap_mode';
  static const String _keyAlignmentSnapEnabled = 'cesium_tool_settings_v1_alignment_snap_enabled';
  static const String _keyLineColor = 'cesium_tool_settings_v1_line_color';
  static const String _keyLineThickness = 'cesium_tool_settings_v1_line_thickness';
  static const String _keyLineStyle = 'cesium_tool_settings_v1_line_style';
  static const String _keyLineDashLength = 'cesium_tool_settings_v1_line_dash_length';
  static const String _keyLineDashGap = 'cesium_tool_settings_v1_line_dash_gap';
  static const String _keyLineArrowStart = 'cesium_tool_settings_v1_line_arrow_start';
  static const String _keyLineArrowEnd = 'cesium_tool_settings_v1_line_arrow_end';
  static const String _keyHighlighterColor = 'cesium_tool_settings_v1_highlighter_color';
  static const String _keyHighlighterOpacity = 'cesium_tool_settings_v1_highlighter_opacity';
  static const String _keyBlendMode = 'cesium_tool_settings_v1_blend_mode';
  static const String _keyOverlayBoost = 'cesium_tool_settings_v1_overlay_boost';
  static const String _keyStrokeSizeMultiplier = 'cesium_tool_settings_v1_stroke_size_multiplier';
  static const String _keyEraserMode = 'cesium_tool_settings_v1_eraser_mode';
  static const String _keyEraserSize = 'cesium_tool_settings_v1_eraser_size';
  static const String _keyDrawWithFinger = 'cesium_tool_settings_v1_draw_with_finger';

  Timer? _draftTimer;
  Future<PdfSaveResult> _saveQueue = Future.value(PdfSaveResult.ok(modifiedFile: false));

  final List<_HistorySnapshot> _undoStack = [];
  final List<_HistorySnapshot> _redoStack = [];
  final Set<String> _sessionModifiedSettingKeys = {};
  int _idSeed = 0;

  AnnotationNotifier() : super(const AnnotationState()) {
    _loadToolSettings();
  }

  static T? _enumByName<T extends Enum>(List<T> values, String? name) {
    if (name == null) return null;
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }

  static BrushType _brushForTool(AnnotationType? tool) {
    if (tool == AnnotationType.fountainPen) return BrushType.fountainPen;
    if (tool == AnnotationType.pencil) return BrushType.pencil;
    if (tool == AnnotationType.chiselHighlighter) return BrushType.chiselHighlighter;
    if (tool == AnnotationType.eraser) return BrushType.eraser;
    return BrushType.ballpoint;
  }

  Future<void> _loadToolSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;

      final modified = _sessionModifiedSettingKeys;

      final rawActiveTool = prefs.getString(_keyActiveTool);
      AnnotationType? activeTool = state.activeTool;
      bool clearActiveTool = false;
      if (!modified.contains(_keyActiveTool) && rawActiveTool != null) {
        if (rawActiveTool.isEmpty) {
          activeTool = null;
          clearActiveTool = true;
        } else {
          final parsed = _enumByName(AnnotationType.values, rawActiveTool);
          if (parsed != null) activeTool = parsed;
        }
      }

      final lastStylusTool = modified.contains(_keyLastStylusTool)
          ? state.lastStylusTool
          : (_enumByName(
                  AnnotationType.values, prefs.getString(_keyLastStylusTool)) ??
              state.lastStylusTool);

      final penColorInt = prefs.getInt(_keyPenColor);
      final penColor = modified.contains(_keyPenColor) || penColorInt == null
          ? state.penColor
          : Color(penColorInt);

      final savedPenThickness = prefs.getDouble(_keyPenThickness);
      final penThickness =
          modified.contains(_keyPenThickness) || savedPenThickness == null
              ? state.penThickness
              : savedPenThickness.clamp(0.8, 14.0).toDouble();

      final penLineStyle = modified.contains(_keyPenLineStyle)
          ? state.penLineStyle
          : (_enumByName(
                  StrokeLineStyle.values, prefs.getString(_keyPenLineStyle)) ??
              state.penLineStyle);

      final savedDashLength = prefs.getDouble(_keyPenDashLength);
      final penDashLength =
          modified.contains(_keyPenDashLength) || savedDashLength == null
              ? state.penDashLength
              : savedDashLength.clamp(2.0, 28.0).toDouble();

      final savedDashGap = prefs.getDouble(_keyPenDashGap);
      final penDashGap =
          modified.contains(_keyPenDashGap) || savedDashGap == null
              ? state.penDashGap
              : savedDashGap.clamp(2.0, 24.0).toDouble();

      final fountainColorInt = prefs.getInt(_keyFountainColor);
      final fountainColor =
          modified.contains(_keyFountainColor) || fountainColorInt == null
              ? state.fountainColor
              : Color(fountainColorInt);

      final savedFountainThickness = prefs.getDouble(_keyFountainThickness);
      final fountainThickness =
          modified.contains(_keyFountainThickness) || savedFountainThickness == null
              ? state.fountainThickness
              : savedFountainThickness.clamp(0.8, 14.0).toDouble();

      final fountainSensitivity = modified.contains(_keyFountainSensitivity)
          ? state.fountainSensitivity
          : (_enumByName(
                  FountainSensitivity.values, prefs.getString(_keyFountainSensitivity)) ??
              state.fountainSensitivity);

      final lineSnapMode = modified.contains(_keyLineSnapMode)
          ? state.lineSnapMode
          : (_enumByName(
                  LineSnapMode.values, prefs.getString(_keyLineSnapMode)) ??
              state.lineSnapMode);

      final savedAlignmentSnap = prefs.getBool(_keyAlignmentSnapEnabled);
      final alignmentSnapEnabled =
          modified.contains(_keyAlignmentSnapEnabled) || savedAlignmentSnap == null
              ? state.alignmentSnapEnabled
              : savedAlignmentSnap;

      final lineColorInt = prefs.getInt(_keyLineColor);
      final lineColor = modified.contains(_keyLineColor) || lineColorInt == null
          ? state.lineColor
          : Color(lineColorInt);

      final savedLineThickness = prefs.getDouble(_keyLineThickness);
      final lineThickness =
          modified.contains(_keyLineThickness) || savedLineThickness == null
              ? state.lineThickness
              : savedLineThickness.clamp(0.8, 14.0).toDouble();

      final rawLineStyle = modified.contains(_keyLineStyle)
          ? state.lineStyle
          : (_enumByName(
                  StrokeLineStyle.values, prefs.getString(_keyLineStyle)) ??
              state.lineStyle);
      final lineStyle = rawLineStyle == StrokeLineStyle.dashed
          ? StrokeLineStyle.dashed
          : StrokeLineStyle.solid;

      final savedLineDashLength = prefs.getDouble(_keyLineDashLength);
      final lineDashLength =
          modified.contains(_keyLineDashLength) || savedLineDashLength == null
              ? state.lineDashLength
              : savedLineDashLength.clamp(2.0, 28.0).toDouble();

      final savedLineDashGap = prefs.getDouble(_keyLineDashGap);
      final lineDashGap =
          modified.contains(_keyLineDashGap) || savedLineDashGap == null
              ? state.lineDashGap
              : savedLineDashGap.clamp(2.0, 24.0).toDouble();

      final savedLineArrowStart = prefs.getBool(_keyLineArrowStart);
      final lineArrowStart =
          modified.contains(_keyLineArrowStart) || savedLineArrowStart == null
              ? state.lineArrowStart
              : savedLineArrowStart;

      final savedLineArrowEnd = prefs.getBool(_keyLineArrowEnd);
      final lineArrowEnd =
          modified.contains(_keyLineArrowEnd) || savedLineArrowEnd == null
              ? state.lineArrowEnd
              : savedLineArrowEnd;

      final highlighterColorInt = prefs.getInt(_keyHighlighterColor);
      final highlighterColor =
          modified.contains(_keyHighlighterColor) || highlighterColorInt == null
              ? state.highlighterColor
              : Color(highlighterColorInt);

      final savedHighlighterOpacity = prefs.getDouble(_keyHighlighterOpacity);
      final highlighterOpacity = modified.contains(_keyHighlighterOpacity) ||
              savedHighlighterOpacity == null
          ? state.highlighterOpacity
          : savedHighlighterOpacity.clamp(0.15, 1.0).toDouble();

      final activeBlendMode = modified.contains(_keyBlendMode)
          ? state.activeBlendMode
          : (_enumByName(
                  AnnotationBlendMode.values, prefs.getString(_keyBlendMode)) ??
              state.activeBlendMode);

      final savedOverlayBoost = prefs.getBool(_keyOverlayBoost);
      final overlayBoost =
          modified.contains(_keyOverlayBoost) || savedOverlayBoost == null
              ? state.overlayBoost
              : savedOverlayBoost;

      final savedMultiplier = prefs.getDouble(_keyStrokeSizeMultiplier);
      final strokeSizeMultiplier = modified.contains(_keyStrokeSizeMultiplier) ||
              savedMultiplier == null
          ? state.strokeSizeMultiplier
          : savedMultiplier.clamp(0.2, 5.0).toDouble();

      final eraserMode = modified.contains(_keyEraserMode)
          ? state.eraserMode
          : (_enumByName(EraserMode.values, prefs.getString(_keyEraserMode)) ??
              state.eraserMode);

      final savedEraserSize = prefs.getDouble(_keyEraserSize);
      final eraserSize =
          modified.contains(_keyEraserSize) || savedEraserSize == null
              ? state.eraserSize
              : savedEraserSize.clamp(6.0, 64.0).toDouble();

      final savedDrawWithFinger = prefs.getBool(_keyDrawWithFinger);
      final drawWithFinger =
          modified.contains(_keyDrawWithFinger) || savedDrawWithFinger == null
              ? state.drawWithFinger
              : savedDrawWithFinger;

      final isHighlighterTool = activeTool == AnnotationType.highlightRect ||
          activeTool == AnnotationType.boxShape;
      final isLineTool = activeTool == AnnotationType.line;
      final isFountainTool = activeTool == AnnotationType.fountainPen;

      state = state.copyWith(
        activeTool: activeTool,
        clearActiveTool: clearActiveTool,
        lastStylusTool: lastStylusTool,
        activeBrush: activeTool == null ||
                activeTool == AnnotationType.lasso ||
                isHighlighterTool ||
                isLineTool
            ? state.activeBrush
            : _brushForTool(activeTool),
        penColor: penColor,
        penThickness: penThickness,
        penLineStyle: penLineStyle,
        penDashLength: penDashLength,
        penDashGap: penDashGap,
        fountainColor: fountainColor,
        fountainThickness: fountainThickness,
        fountainSensitivity: fountainSensitivity,
        lineSnapMode: lineSnapMode,
        alignmentSnapEnabled: alignmentSnapEnabled,
        lineColor: lineColor,
        lineThickness: lineThickness,
        lineStyle: lineStyle,
        lineDashLength: lineDashLength,
        lineDashGap: lineDashGap,
        lineArrowStart: lineArrowStart,
        lineArrowEnd: lineArrowEnd,
        highlighterColor: highlighterColor,
        highlighterOpacity: highlighterOpacity,
        activeColor: isHighlighterTool
            ? highlighterColor
            : (isLineTool
                ? lineColor
                : (isFountainTool ? fountainColor : penColor)),
        activeOpacity: isHighlighterTool ? highlighterOpacity : 1.0,
        activeBlendMode: activeBlendMode,
        overlayBoost: overlayBoost,
        strokeSizeMultiplier: strokeSizeMultiplier,
        eraserMode: eraserMode,
        eraserSize: eraserSize,
        drawWithFinger: drawWithFinger,
      );
    } catch (_) {}
  }

  Future<void> _saveSetting(
    String key,
    Future<bool> Function(SharedPreferences prefs) write,
  ) async {
    _sessionModifiedSettingKeys.add(key);
    try {
      final prefs = await SharedPreferences.getInstance();
      await write(prefs);
    } catch (_) {}
  }

  void _deleteTempViewerFile(String? path) {
    if (path == null || path.isEmpty) return;
    if (!path.contains('cesium_view_')) return;
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    _deleteTempViewerFile(state.viewerFilePath);
    super.dispose();
  }

  String _nextId() {
    _idSeed = (_idSeed + 1) & 0xFFFF;
    return '${DateTime.now().microsecondsSinceEpoch}_$_idSeed';
  }

  void _pushHistorySnapshot() {
    _undoStack.add(
      _HistorySnapshot(
        List<PdfAnnotation>.unmodifiable(state.annotations),
        List<InkStroke>.unmodifiable(state.inkStrokes),
      ),
    );
    if (_undoStack.length > _maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  Set<String> _computePendingDeletedIds(
    List<PdfAnnotation> annots,
    List<InkStroke> strokes,
  ) {
    if (state.embeddedInPdfIds.isEmpty) return const {};
    final activeIds = {
      ...annots.map((a) => a.id),
      ...strokes.map((s) => s.id),
    };
    return state.embeddedInPdfIds
        .difference(activeIds)
        .difference(state.undecodableEmbeddedIds);
  }

  /// تحميل تعديلات ملف معين بالاعتماد على الـ PDF كمصدر حقيقة وحيد،
  /// ودمج أي مسودة محلية غير متزامنة فقط (إضافات أو حذوفات صريحة)
  Future<void> loadForFile(
    String filePath, {
    String? sourceUri,
    bool isWritable = true,
  }) async {
    _draftTimer?.cancel();
    _undoStack.clear();
    _redoStack.clear();
    _deleteTempViewerFile(state.viewerFilePath);

    state = state.copyWith(
      currentFilePath: filePath,
      clearViewerFilePath: true,
      sourceUri: sourceUri,
      clearSourceUri: sourceUri == null,
      isReadOnly: !isWritable,
      annotations: const [],
      inkStrokes: const [],
      embeddedInPdfIds: const {},
      pendingDeletedIds: const {},
      undecodableEmbeddedIds: const {},
      clearSelection: true,
      canUndo: false,
      canRedo: false,
      isDirty: false,
      isSaving: false,
      pdfSyncStatus: PdfSyncStatus.idle,
      clearPdfSyncError: true,
    );

    final loadedFuture = AnnotationStorageService.loadForFile(
      filePath,
      sourceUri: sourceUri,
    );
    final embeddedFuture =
        PdfIncrementalSaver.readEmbeddedCesiumAnnotations(filePath);

    final loaded = await loadedFuture;
    final embedded = await embeddedFuture;

    if (!mounted || state.currentFilePath != filePath) return;

    final decodedEmbeddedIds = {
      ...embedded.annotations.map((a) => a.id),
      ...embedded.inkStrokes.map((s) => s.id),
    };
    final undecodableIds = embedded.allIds.difference(decodedEmbeddedIds);
    // تُنشأ نسخة العرض المؤقتة فقط عند وجود تعليقات Cesium أو مستطيلات أجنبية بدون /AP /N
    final viewerFilePath =
        await PdfIncrementalSaver.createViewerCopyWithoutCesiumIds(
      sourcePath: filePath,
      excludeIds: decodedEmbeddedIds,
    );

    if (!mounted || state.currentFilePath != filePath) {
      _deleteTempViewerFile(viewerFilePath);
      return;
    }

    // تنظيف أي بقايا تعليقات أجنبية (ext_p...) من مسودات JSON قديمة
    final cleanLoadedAnnotations =
        loaded.annotations.where((a) => !a.id.startsWith('ext_p')).toList();
    final cleanLoadedStrokes =
        loaded.inkStrokes.where((s) => !s.id.startsWith('ext_p')).toList();
    final draftDeleted =
        loaded.deletedIds.intersection(embedded.allIds).difference(undecodableIds);

    final mergedAnnotations = <PdfAnnotation>[
      ...embedded.annotations.where((a) => !draftDeleted.contains(a.id)),
      ...cleanLoadedAnnotations.where((a) => !embedded.allIds.contains(a.id)),
    ];
    final mergedStrokes = <InkStroke>[
      ...embedded.inkStrokes.where((s) => !draftDeleted.contains(s.id)),
      ...cleanLoadedStrokes.where((s) => !embedded.allIds.contains(s.id)),
    ];

    final hasUnsyncedAdditions =
        mergedAnnotations.any((a) => !embedded.allIds.contains(a.id)) ||
        mergedStrokes.any((s) => !embedded.allIds.contains(s.id));
    final hasUnsyncedChanges = hasUnsyncedAdditions || draftDeleted.isNotEmpty;

    final PdfSyncStatus initialStatus;
    if (!hasUnsyncedChanges) {
      initialStatus =
          embedded.allIds.isEmpty ? PdfSyncStatus.idle : PdfSyncStatus.savedToPdf;
    } else {
      initialStatus = PdfSyncStatus.draftOnly;
    }

    state = state.copyWith(
      viewerFilePath: viewerFilePath,
      clearViewerFilePath: viewerFilePath == null,
      annotations: mergedAnnotations,
      inkStrokes: mergedStrokes,
      embeddedInPdfIds: embedded.allIds,
      pendingDeletedIds: draftDeleted,
      undecodableEmbeddedIds: undecodableIds,
      isDirty: hasUnsyncedChanges,
      pdfSyncStatus: initialStatus,
      canUndo: false,
      canRedo: false,
    );
  }

  /// جدولة حفظ المسودة المحلية الخفيفة (JSON) بعد هدوء الرسم بـ 3 ثوانٍ.
  /// لا تتم الكتابة الثقيلة في ملف الـ PDF الأصلي أثناء الجلسة لمنع أي لاج أو تقطيع،
  /// بل تُنفَّذ عند الخروج أو انتقال التطبيق للخلفية أو الضغط اليدوي على أيقونة الحفظ.
  void _scheduleAutoSave() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(seconds: 3), () {
      _saveLocalDraftOnly();
    });
  }

  /// حفظ المسودة المحلية فقط في الخلفية بدون تعديل isSaving أو إعادة بناء طبقة الرسم
  Future<void> _saveLocalDraftOnly() async {
    if (!mounted) return;
    final path = state.currentFilePath;
    if (path == null) return;
    final srcUri = state.sourceUri;
    final annotationsSnapshot = List<PdfAnnotation>.from(state.annotations);
    final strokesSnapshot = List<InkStroke>.from(state.inkStrokes);
    final deletedSnapshot = Set<String>.from(state.pendingDeletedIds);
    await AnnotationStorageService.saveForFile(
      pdfPath: path,
      sourceUri: srcUri,
      annotations: annotationsSnapshot,
      inkStrokes: strokesSnapshot,
      deletedIds: deletedSnapshot,
    );
    if (!mounted || state.currentFilePath != path) return;
    if (srcUri != null && srcUri.isNotEmpty && state.isDirty) {
      await IntentHandler.setWorkingCopyDirty(path, true);
    }
    if (!mounted || state.currentFilePath != path) return;
    if (state.isDirty && state.pdfSyncStatus == PdfSyncStatus.idle) {
      state = state.copyWith(
        pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
        pdfSyncError: state.isReadOnly
            ? 'الملف مفتوح بصلاحية القراءة فقط؛ استخدم "حفظ نسخة" لحفظ تعديلاتك.'
            : null,
        clearPdfSyncError: !state.isReadOnly,
      );
    }
  }

  Future<Map<String, PdfStampImageData>> _prepareStampImagesForPdf(
    List<PdfAnnotation> annotations,
  ) async {
    final neededIds = annotations
        .where((a) => a.type == AnnotationType.stamp && a.stampId != null)
        .map((a) => a.stampId!)
        .toSet();
    if (neededIds.isEmpty) return const {};

    final result = <String, PdfStampImageData>{};
    for (final id in neededIds) {
      final pngBytes = await StampStorageService.readStampBytes('stamp_$id.png');
      if (pngBytes == null || pngBytes.isEmpty) continue;
      final decoded = await PdfIncrementalSaver.decodePngForPdf(pngBytes);
      if (decoded != null) {
        result[id] = decoded;
      }
    }
    return result;
  }

  Future<String> _loadAnnotationAuthor() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getString(BackupService.keyAnnotationAuthor) ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  /// تنفيذ الحفظ التسلسلي الآمن في ملف الـ PDF الفعلي (عند الخروج / الخلفية / الحفظ اليدوي)
  Future<PdfSaveResult> flushAutoSave({bool syncToPdf = true}) {
    _draftTimer?.cancel();

    final next = _saveQueue.then((_) => _performFlush(syncToPdf: syncToPdf));
    _saveQueue = next.catchError(
      (e) => PdfSaveResult.failure(PdfSaveErrorCode.writeFailed, e.toString()),
    );
    return next;
  }

  Future<PdfSaveResult> _performFlush({required bool syncToPdf}) async {
    if (!mounted) {
      return PdfSaveResult.ok(modifiedFile: false);
    }
    final path = state.currentFilePath;
    final srcUri = state.sourceUri;
    if (path == null) {
      return PdfSaveResult.ok(modifiedFile: false);
    }

    final annotationsSnapshot = List<PdfAnnotation>.from(state.annotations);
    final strokesSnapshot = List<InkStroke>.from(state.inkStrokes);
    final deletedSnapshot = Set<String>.from(state.pendingDeletedIds);
    final embeddedSnapshot = Set<String>.from(state.embeddedInPdfIds);
    final activeIds = {
      ...annotationsSnapshot.map((a) => a.id),
      ...strokesSnapshot.map((s) => s.id),
    };
    final hasNewItems = activeIds.any((id) => !embeddedSnapshot.contains(id));
    final needsSync = state.isDirty || hasNewItems || deletedSnapshot.isNotEmpty;

    if (!needsSync && (!syncToPdf || state.pdfSyncStatus == PdfSyncStatus.savedToPdf)) {
      return PdfSaveResult.ok(modifiedFile: false);
    }

    final isReadOnlySnapshot = state.isReadOnly;

    state = state.copyWith(
      isSaving: true,
      pdfSyncStatus: PdfSyncStatus.saving,
      clearPdfSyncError: true,
    );

    await AnnotationStorageService.saveForFile(
      pdfPath: path,
      sourceUri: srcUri,
      annotations: annotationsSnapshot,
      inkStrokes: strokesSnapshot,
      deletedIds: deletedSnapshot,
    );

    if (!syncToPdf) {
      if (srcUri != null && srcUri.isNotEmpty && needsSync) {
        await IntentHandler.setWorkingCopyDirty(path, true);
      }
      if (mounted && state.currentFilePath == path) {
        state = state.copyWith(
          isSaving: false,
          pdfSyncStatus: PdfSyncStatus.draftOnly,
        );
      }
      return PdfSaveResult.ok(modifiedFile: false);
    }

    if (isReadOnlySnapshot) {
      if (srcUri != null && srcUri.isNotEmpty) {
        await IntentHandler.setWorkingCopyDirty(path, true);
      }
      const msg = 'الملف مفتوح بصلاحية القراءة فقط ولا يسمح بالكتابة في مكانه.';
      if (mounted && state.currentFilePath == path) {
        state = state.copyWith(
          isSaving: false,
          isDirty: true,
          pdfSyncStatus: PdfSyncStatus.error,
          pdfSyncError: msg,
        );
      }
      return PdfSaveResult.failure(PdfSaveErrorCode.readOnlyOrPermissionDenied, msg);
    }

    final author = await _loadAnnotationAuthor();
    final stampImages = await _prepareStampImagesForPdf(annotationsSnapshot);
    final pdfResult = await PdfIncrementalSaver.saveIncrementalAnnotations(
      filePath: path,
      newAnnotations: annotationsSnapshot,
      newInkStrokes: strokesSnapshot,
      deletedIds: deletedSnapshot,
      stampImages: stampImages,
      author: author,
    );

    if (!pdfResult.success) {
      if (srcUri != null && srcUri.isNotEmpty) {
        await IntentHandler.setWorkingCopyDirty(path, true);
      }
      if (mounted && state.currentFilePath == path) {
        state = state.copyWith(
          isSaving: false,
          isDirty: true,
          pdfSyncStatus: PdfSyncStatus.error,
          pdfSyncError: pdfResult.errorMessage ?? 'تعذر حفظ التعديلات داخل ملف الـ PDF.',
        );
      }
      return pdfResult;
    }

    if (srcUri != null && srcUri.isNotEmpty && pdfResult.modifiedFile) {
      final uriSync = await IntentHandler.syncFileToContentUri(
        localPath: path,
        sourceUri: srcUri,
      );
      if (!uriSync.success) {
        await IntentHandler.setWorkingCopyDirty(path, true);
        final err = uriSync.error ?? 'تعذر مزامنة التعديلات مع الملف الأصلي';
        if (mounted && state.currentFilePath == path) {
          state = state.copyWith(
            isSaving: false,
            isDirty: true,
            pdfSyncStatus: PdfSyncStatus.error,
            pdfSyncError: err,
          );
        }
        return PdfSaveResult.failure(PdfSaveErrorCode.readOnlyOrPermissionDenied, err);
      }
    }

    final updatedEmbedded = embeddedSnapshot
        .union(activeIds)
        .difference(deletedSnapshot);

    if (!mounted || state.currentFilePath != path) {
      if (srcUri != null && srcUri.isNotEmpty) {
        await IntentHandler.setWorkingCopyDirty(path, false);
      }
      return pdfResult;
    }

    final currentIdsNow = {
      ...state.annotations.map((a) => a.id),
      ...state.inkStrokes.map((s) => s.id),
    };
    final newPendingDeletes = updatedEmbedded
        .difference(currentIdsNow)
        .difference(state.undecodableEmbeddedIds);
    final stillDirty =
        currentIdsNow.any((id) => !updatedEmbedded.contains(id)) ||
        newPendingDeletes.isNotEmpty;

    if (!stillDirty) {
      if (srcUri != null && srcUri.isNotEmpty) {
        await IntentHandler.setWorkingCopyDirty(path, false);
      }
      await AnnotationStorageService.clearDraftForFile(path, sourceUri: srcUri);
    } else if (srcUri != null && srcUri.isNotEmpty) {
      await IntentHandler.setWorkingCopyDirty(path, true);
    }

    if (!mounted || state.currentFilePath != path) {
      return pdfResult;
    }

    final hasDeletedForeign = deletedSnapshot.any((id) => id.startsWith('ext_p'));
    final shouldReloadViewer =
        deletedSnapshot.isNotEmpty && (state.viewerFilePath == null || hasDeletedForeign);
    final nextViewerPath = hasDeletedForeign
        ? await PdfIncrementalSaver.createViewerCopyWithoutCesiumIds(
            sourcePath: path,
            excludeIds: updatedEmbedded
                .difference(state.undecodableEmbeddedIds)
                .where((id) => !id.startsWith('ext_p'))
                .toSet(),
          )
        : state.viewerFilePath;
    if (hasDeletedForeign && nextViewerPath != state.viewerFilePath) {
      _deleteTempViewerFile(state.viewerFilePath);
    }

    state = state.copyWith(
      viewerFilePath: nextViewerPath,
      clearViewerFilePath: nextViewerPath == null,
      isSaving: false,
      isDirty: stillDirty,
      pdfSyncStatus: stillDirty ? PdfSyncStatus.draftOnly : PdfSyncStatus.savedToPdf,
      clearPdfSyncError: true,
      lastSavedAt: DateTime.now(),
      embeddedInPdfIds: updatedEmbedded,
      pendingDeletedIds: newPendingDeletes,
      pdfReloadTrigger: shouldReloadViewer
          ? state.pdfReloadTrigger + 1
          : state.pdfReloadTrigger,
    );

    if (shouldReloadViewer &&
        !isReadOnlySnapshot &&
        newPendingDeletes.any((id) => !deletedSnapshot.contains(id))) {
      unawaited(flushAutoSave(syncToPdf: true));
    }

    return pdfResult;
  }

  Future<PdfOpenResult?> saveCopyToUserLocation(String suggestedName) async {
    final path = state.currentFilePath;
    if (path == null) return null;

    final annotationsSnapshot = List<PdfAnnotation>.from(state.annotations);
    final strokesSnapshot = List<InkStroke>.from(state.inkStrokes);
    final deletedSnapshot = Set<String>.from(state.pendingDeletedIds);

    await AnnotationStorageService.saveForFile(
      pdfPath: path,
      sourceUri: state.sourceUri,
      annotations: annotationsSnapshot,
      inkStrokes: strokesSnapshot,
      deletedIds: deletedSnapshot,
    );

    final author = await _loadAnnotationAuthor();
    final stampImages = await _prepareStampImagesForPdf(annotationsSnapshot);
    final pdfResult = await PdfIncrementalSaver.saveIncrementalAnnotations(
      filePath: path,
      newAnnotations: annotationsSnapshot,
      newInkStrokes: strokesSnapshot,
      deletedIds: deletedSnapshot,
      stampImages: stampImages,
      author: author,
    );
    if (!pdfResult.success) return null;

    return IntentHandler.saveCopyViaSaf(
      localPath: path,
      suggestedName: suggestedName,
    );
  }

  void updateWritableStatus(bool isWritable) {
    state = state.copyWith(isReadOnly: !isWritable);
  }

  void selectTool(AnnotationType? tool) {
    final pruned = tool != AnnotationType.lasso ? _prunedState() : state;
    if (tool == null) {
      state = pruned.copyWith(clearActiveTool: true, clearSelection: true);
      unawaited(_saveSetting(_keyActiveTool, (p) => p.setString(_keyActiveTool, '')));
      return;
    }

    if (tool == AnnotationType.lasso) {
      state = pruned.copyWith(
        activeTool: AnnotationType.lasso,
        lastStylusTool: AnnotationType.lasso,
      );
      unawaited(_saveSetting(_keyActiveTool, (p) => p.setString(_keyActiveTool, tool.name)));
      unawaited(_saveSetting(_keyLastStylusTool, (p) => p.setString(_keyLastStylusTool, tool.name)));
      return;
    }

    if (tool == AnnotationType.line) {
      state = pruned.copyWith(
        activeTool: AnnotationType.line,
        lastStylusTool: AnnotationType.line,
        activeColor: state.lineColor,
        activeOpacity: 1.0,
        clearSelection: true,
      );
      unawaited(_saveSetting(_keyActiveTool, (p) => p.setString(_keyActiveTool, tool.name)));
      unawaited(_saveSetting(_keyLastStylusTool, (p) => p.setString(_keyLastStylusTool, tool.name)));
      return;
    }

    if (tool == AnnotationType.highlightRect || tool == AnnotationType.boxShape) {
      state = pruned.copyWith(
        activeTool: tool,
        lastStylusTool: tool,
        activeColor: state.highlighterColor,
        activeOpacity: state.highlighterOpacity,
        clearSelection: true,
      );
      unawaited(_saveSetting(_keyActiveTool, (p) => p.setString(_keyActiveTool, tool.name)));
      unawaited(_saveSetting(_keyLastStylusTool, (p) => p.setString(_keyLastStylusTool, tool.name)));
      return;
    }

    final brush = _brushForTool(tool);

    state = pruned.copyWith(
      activeTool: tool,
      lastStylusTool: tool,
      activeBrush: brush,
      activeColor: tool == AnnotationType.fountainPen
          ? state.fountainColor
          : state.penColor,
      activeOpacity: 1.0,
      clearSelection: true,
    );
    unawaited(_saveSetting(_keyActiveTool, (p) => p.setString(_keyActiveTool, tool.name)));
    unawaited(_saveSetting(_keyLastStylusTool, (p) => p.setString(_keyLastStylusTool, tool.name)));
  }

  /// تفعيل آخر أداة قلم تلقائياً عند لمس الشاشة بالستايلس أثناء وضع التصفح
  void activateStylusTool() {
    if (state.activeTool != null) return;
    selectTool(state.lastStylusTool);
  }

  void setColor(Color color) {
    if (state.activeTool == AnnotationType.highlightRect ||
        state.activeTool == AnnotationType.boxShape) {
      setHighlighterColor(color);
    } else if (state.activeTool == AnnotationType.line) {
      setLineColor(color);
    } else if (state.activeTool == AnnotationType.fountainPen) {
      setFountainColor(color);
    } else {
      setPenColor(color);
    }
  }

  void setPenColor(Color color) {
    state = state.copyWith(
      penColor: color,
      activeColor: state.isInkDrawingActive &&
              state.activeTool != AnnotationType.fountainPen
          ? color
          : state.activeColor,
    );
    unawaited(_saveSetting(_keyPenColor, (p) => p.setInt(_keyPenColor, color.value)));
  }

  void setFountainColor(Color color) {
    state = state.copyWith(
      fountainColor: color,
      activeColor: state.activeTool == AnnotationType.fountainPen
          ? color
          : state.activeColor,
    );
    unawaited(_saveSetting(_keyFountainColor, (p) => p.setInt(_keyFountainColor, color.value)));
  }

  void setFountainThickness(double thickness) {
    final clamped = thickness.clamp(0.8, 14.0).toDouble();
    state = state.copyWith(fountainThickness: clamped);
    unawaited(_saveSetting(_keyFountainThickness, (p) => p.setDouble(_keyFountainThickness, clamped)));
  }

  void setFountainSensitivity(FountainSensitivity sensitivity) {
    state = state.copyWith(fountainSensitivity: sensitivity);
    unawaited(_saveSetting(
        _keyFountainSensitivity, (p) => p.setString(_keyFountainSensitivity, sensitivity.name)));
  }

  void setPenThickness(double thickness) {
    final clamped = thickness.clamp(0.8, 14.0).toDouble();
    state = state.copyWith(penThickness: clamped);
    unawaited(_saveSetting(_keyPenThickness, (p) => p.setDouble(_keyPenThickness, clamped)));
  }

  void setPenLineStyle(StrokeLineStyle style) {
    state = state.copyWith(penLineStyle: style);
    unawaited(_saveSetting(_keyPenLineStyle, (p) => p.setString(_keyPenLineStyle, style.name)));
  }

  void setPenDashLength(double length) {
    final clamped = length.clamp(2.0, 28.0).toDouble();
    state = state.copyWith(penDashLength: clamped);
    unawaited(_saveSetting(_keyPenDashLength, (p) => p.setDouble(_keyPenDashLength, clamped)));
  }

  void setPenDashGap(double gap) {
    final clamped = gap.clamp(2.0, 24.0).toDouble();
    state = state.copyWith(penDashGap: clamped);
    unawaited(_saveSetting(_keyPenDashGap, (p) => p.setDouble(_keyPenDashGap, clamped)));
  }

  void setLineSnapMode(LineSnapMode mode) {
    state = state.copyWith(lineSnapMode: mode);
    unawaited(_saveSetting(_keyLineSnapMode, (p) => p.setString(_keyLineSnapMode, mode.name)));
  }

  void setAlignmentSnapEnabled(bool enabled) {
    state = state.copyWith(alignmentSnapEnabled: enabled);
    unawaited(_saveSetting(_keyAlignmentSnapEnabled, (p) => p.setBool(_keyAlignmentSnapEnabled, enabled)));
  }

  void setLineColor(Color color) {
    state = state.copyWith(
      lineColor: color,
      activeColor: state.isLineToolActive ? color : state.activeColor,
    );
    unawaited(_saveSetting(_keyLineColor, (p) => p.setInt(_keyLineColor, color.value)));
  }

  void setLineThickness(double thickness) {
    final clamped = thickness.clamp(0.8, 14.0).toDouble();
    state = state.copyWith(lineThickness: clamped);
    unawaited(_saveSetting(_keyLineThickness, (p) => p.setDouble(_keyLineThickness, clamped)));
  }

  void setLineStyle(StrokeLineStyle style) {
    final normalized = style == StrokeLineStyle.dashed
        ? StrokeLineStyle.dashed
        : StrokeLineStyle.solid;
    state = state.copyWith(lineStyle: normalized);
    unawaited(_saveSetting(_keyLineStyle, (p) => p.setString(_keyLineStyle, normalized.name)));
  }

  void setLineDashLength(double length) {
    final clamped = length.clamp(2.0, 28.0).toDouble();
    state = state.copyWith(lineDashLength: clamped);
    unawaited(_saveSetting(_keyLineDashLength, (p) => p.setDouble(_keyLineDashLength, clamped)));
  }

  void setLineDashGap(double gap) {
    final clamped = gap.clamp(2.0, 24.0).toDouble();
    state = state.copyWith(lineDashGap: clamped);
    unawaited(_saveSetting(_keyLineDashGap, (p) => p.setDouble(_keyLineDashGap, clamped)));
  }

  void setLineArrowStart(bool enabled) {
    state = state.copyWith(lineArrowStart: enabled);
    unawaited(_saveSetting(_keyLineArrowStart, (p) => p.setBool(_keyLineArrowStart, enabled)));
  }

  void setLineArrowEnd(bool enabled) {
    state = state.copyWith(lineArrowEnd: enabled);
    unawaited(_saveSetting(_keyLineArrowEnd, (p) => p.setBool(_keyLineArrowEnd, enabled)));
  }

  void setHighlighterColor(Color color) {
    state = state.copyWith(
      highlighterColor: color,
      activeColor: !state.isInkDrawingActive ? color : state.activeColor,
    );
    unawaited(_saveSetting(_keyHighlighterColor, (p) => p.setInt(_keyHighlighterColor, color.value)));
  }

  void setHighlighterOpacity(double opacity) {
    final clamped = opacity.clamp(0.15, 1.0).toDouble();
    state = state.copyWith(
      highlighterOpacity: clamped,
      activeOpacity: !state.isInkDrawingActive ? clamped : state.activeOpacity,
    );
    unawaited(_saveSetting(_keyHighlighterOpacity, (p) => p.setDouble(_keyHighlighterOpacity, clamped)));
  }

  void setBlendMode(AnnotationBlendMode blendMode) {
    state = state.copyWith(activeBlendMode: blendMode);
    unawaited(_saveSetting(_keyBlendMode, (p) => p.setString(_keyBlendMode, blendMode.name)));
  }

  void setOverlayBoost(bool enabled) {
    state = state.copyWith(overlayBoost: enabled);
    unawaited(_saveSetting(_keyOverlayBoost, (p) => p.setBool(_keyOverlayBoost, enabled)));
  }

  void setOpacity(double opacity) {
    setHighlighterOpacity(opacity);
  }

  void setStrokeSizeMultiplier(double multiplier) {
    state = state.copyWith(strokeSizeMultiplier: multiplier);
    unawaited(_saveSetting(_keyStrokeSizeMultiplier, (p) => p.setDouble(_keyStrokeSizeMultiplier, multiplier)));
  }

  void setEraserMode(EraserMode mode) {
    state = state.copyWith(eraserMode: mode);
    unawaited(_saveSetting(_keyEraserMode, (p) => p.setString(_keyEraserMode, mode.name)));
  }

  void setEraserSize(double size) {
    final clamped = size.clamp(6.0, 64.0).toDouble();
    state = state.copyWith(eraserSize: clamped);
    unawaited(_saveSetting(_keyEraserSize, (p) => p.setDouble(_keyEraserSize, clamped)));
  }

  void toggleFingerDrawing() {
    final next = !state.drawWithFinger;
    state = state.copyWith(drawWithFinger: next);
    unawaited(_saveSetting(_keyDrawWithFinger, (p) => p.setBool(_keyDrawWithFinger, next)));
  }

  void addAnnotation(PdfAnnotation annotation) {
    _pushHistorySnapshot();
    final updatedList = [...state.annotations, annotation];
    state = state.copyWith(
      annotations: updatedList,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave();
  }

  void addInkStroke(InkStroke stroke) {
    _pushHistorySnapshot();
    final updatedList = [...state.inkStrokes, stroke];
    state = state.copyWith(
      inkStrokes: updatedList,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave();
  }

  bool eraseAtPoint(
    Offset pdfPoint,
    int pageNumber, {
    double threshold = 18.0,
    bool recordHistory = true,
  }) {
    if (state.eraserMode == EraserMode.pixel) {
      return _erasePixelsAtPoint(
        pdfPoint,
        pageNumber,
        radius: threshold,
        recordHistory: recordHistory,
      );
    }

    final originalCount = state.inkStrokes.length;
    final remainingStrokes = state.inkStrokes.where((stroke) {
      if (stroke.pageNumber != pageNumber || stroke.id.startsWith('ext_p')) {
        return true;
      }
      return !stroke.intersectsWithPoint(pdfPoint, threshold);
    }).toList();

    if (remainingStrokes.length != originalCount) {
      if (recordHistory) _pushHistorySnapshot();
      state = state.copyWith(
        inkStrokes: remainingStrokes,
        pendingDeletedIds:
            _computePendingDeletedIds(state.annotations, remainingStrokes),
        isDirty: true,
        canUndo: true,
        canRedo: false,
        pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
      );
      _scheduleAutoSave();
      return true;
    }
    return false;
  }

  bool _erasePixelsAtPoint(
    Offset center,
    int pageNumber, {
    required double radius,
    required bool recordHistory,
  }) {
    bool changed = false;
    final updatedStrokes = <InkStroke>[];

    for (final stroke in state.inkStrokes) {
      if (stroke.pageNumber != pageNumber ||
          stroke.id.startsWith('ext_p') ||
          !stroke.intersectsWithPoint(center, radius)) {
        updatedStrokes.add(stroke);
        continue;
      }

      final fragments = _clipStrokeByCircle(stroke, center, radius);
      if (fragments == null) {
        updatedStrokes.add(stroke);
        continue;
      }

      changed = true;
      updatedStrokes.addAll(fragments);
    }

    if (!changed) return false;

    if (recordHistory) _pushHistorySnapshot();
    state = state.copyWith(
      inkStrokes: updatedStrokes,
      pendingDeletedIds:
          _computePendingDeletedIds(state.annotations, updatedStrokes),
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave();
    return true;
  }

  /// تقسيم ضربة حبر إلى أجزاء خارج دائرة الممحاة (Pixel Erasing على مستوى الفيكتور)
  List<InkStroke>? _clipStrokeByCircle(
    InkStroke stroke,
    Offset center,
    double radius,
  ) {
    final pts = stroke.points;
    if (pts.isEmpty) return null;

    final effectiveR = radius + stroke.strokeWidth * 0.5;
    final rSq = effectiveR * effectiveR;

    bool isInside(InkPoint p) {
      final dx = p.x - center.dx;
      final dy = p.y - center.dy;
      return (dx * dx + dy * dy) <= rSq;
    }

    if (pts.length == 1) {
      return isInside(pts.first) ? const [] : null;
    }

    InkPoint lerpPoint(InkPoint a, InkPoint b, double t) {
      return InkPoint(
        x: a.x + (b.x - a.x) * t,
        y: a.y + (b.y - a.y) * t,
        pressure: a.pressure + (b.pressure - a.pressure) * t,
        tilt: a.tilt + (b.tilt - a.tilt) * t,
        timestamp: (a.timestamp + (b.timestamp - a.timestamp) * t).round(),
      );
    }

    final chains = <List<InkPoint>>[];
    List<InkPoint>? current;
    bool clippedAny = false;

    void flushCurrent() {
      if (current != null && current!.isNotEmpty) {
        chains.add(current!);
      }
      current = null;
    }

    for (int i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final fx = a.x - center.dx;
      final fy = a.y - center.dy;

      final aCoeff = dx * dx + dy * dy;
      if (aCoeff < 1e-12) {
        if (fx * fx + fy * fy <= rSq) {
          clippedAny = true;
          flushCurrent();
        } else {
          current ??= [a];
        }
        continue;
      }

      final bCoeff = 2.0 * (fx * dx + fy * dy);
      final cCoeff = fx * fx + fy * fy - rSq;
      final disc = bCoeff * bCoeff - 4.0 * aCoeff * cCoeff;

      if (disc <= 0.0) {
        current ??= [a];
        current!.add(b);
        continue;
      }

      final sqrtDisc = math.sqrt(disc);
      final t1 = (-bCoeff - sqrtDisc) / (2.0 * aCoeff);
      final t2 = (-bCoeff + sqrtDisc) / (2.0 * aCoeff);

      // القطعة بالكامل خارج الدائرة
      if (t2 <= 0.0 || t1 >= 1.0) {
        current ??= [a];
        current!.add(b);
        continue;
      }

      clippedAny = true;

      // القطعة بالكامل داخل الدائرة
      if (t1 <= 0.0 && t2 >= 1.0) {
        flushCurrent();
        continue;
      }

      // القطعة تدخل الدائرة وتخرج منها في نفس المقطع
      if (t1 > 0.0 && t2 < 1.0) {
        current ??= [a];
        current!.add(lerpPoint(a, b, t1));
        flushCurrent();
        current = [lerpPoint(a, b, t2), b];
        continue;
      }

      // القطعة تبدأ خارج الدائرة وتدخل فيها
      if (t1 > 0.0 && t2 >= 1.0) {
        current ??= [a];
        current!.add(lerpPoint(a, b, t1));
        flushCurrent();
        continue;
      }

      // القطعة تبدأ داخل الدائرة وتخرج منها
      flushCurrent();
      current = [lerpPoint(a, b, t2), b];
    }

    flushCurrent();

    if (!clippedAny) return null;

    final minPoints = stroke.brushType == BrushType.ballpoint ? 1 : 2;
    final result = <InkStroke>[];
    for (int ci = 0; ci < chains.length; ci++) {
      final chain = chains[ci];
      if (chain.length < minPoints) continue;
      final unmod = List<InkPoint>.unmodifiable(chain);
      result.add(
        InkStroke(
          id: _nextId(),
          pageNumber: stroke.pageNumber,
          brushType: stroke.brushType,
          points: unmod,
          color: stroke.color,
          strokeWidth: stroke.strokeWidth,
          opacity: stroke.opacity,
          blendMode: stroke.blendMode,
          boundingBox:
              CoordinateConverter.computePdfBoundingBox(unmod, stroke.strokeWidth),
          groupId: stroke.groupId,
          lineStyle: stroke.lineStyle,
          dashLength: stroke.dashLength,
          dashGap: stroke.dashGap,
          arrowStart: stroke.arrowStart && ci == 0,
          arrowEnd: stroke.arrowEnd && ci == chains.length - 1,
        ),
      );
    }
    return result;
  }

  /// مزامنة فورية بعد انتهاء إيماءة المسح إذا حُذفت أو عُدّلت ضربات مضمّنة في الـ PDF
  void syncPendingDeletesIfNeeded() {
    if (state.isReadOnly || state.pendingDeletedIds.isEmpty) return;
    final hasForeignDelete =
        state.pendingDeletedIds.any((id) => id.startsWith('ext_p'));
    if (state.viewerFilePath != null && !hasForeignDelete) return;
    unawaited(flushAutoSave(syncToPdf: true));
  }

  // ---------------------------------------------------------------------------
  // إجراءات أداة التحديد الحر (Lasso Selection Actions)
  // ---------------------------------------------------------------------------

  /// إزالة أي تعليقات أجنبية غير معدّلة من الذاكرة فور إلغاء التحديد (إعادة ارتداء نظارة الشمس)
  AnnotationState _prunedState({Set<String> keepIds = const {}}) {
    bool isUntouchedForeign(String id) =>
        id.startsWith('ext_p') &&
        !keepIds.contains(id) &&
        state.embeddedInPdfIds.contains(id) &&
        !state.pendingDeletedIds.contains(id);

    final hasUntouched = state.annotations.any((a) => isUntouchedForeign(a.id)) ||
        state.inkStrokes.any((s) => isUntouchedForeign(s.id));
    if (!hasUntouched) return state;

    final nextAnnots =
        state.annotations.where((a) => !isUntouchedForeign(a.id)).toList();
    final nextStrokes =
        state.inkStrokes.where((s) => !isUntouchedForeign(s.id)).toList();
    final removedIds = <String>{
      ...state.annotations.where((a) => isUntouchedForeign(a.id)).map((a) => a.id),
      ...state.inkStrokes.where((s) => isUntouchedForeign(s.id)).map((s) => s.id),
    };
    final nextEmbedded = state.embeddedInPdfIds.difference(removedIds);

    return state.copyWith(
      annotations: nextAnnots,
      inkStrokes: nextStrokes,
      embeddedInPdfIds: nextEmbedded,
    );
  }

  /// قراءة عند الطلب لتعليقات البرامج الأخرى داخل نطاق حلقة الـ Lasso فقط
  Future<({
    List<PdfAnnotation> annotations,
    List<InkStroke> inkStrokes,
  })> lookupForeignInPolygon({
    required int pageNumber,
    required Rect polyAppBounds,
  }) async {
    final path = state.currentFilePath;
    if (path == null) {
      return (annotations: const <PdfAnnotation>[], inkStrokes: const <InkStroke>[]);
    }
    return PdfIncrementalSaver.readForeignAnnotationsInBounds(
      filePath: path,
      pageNumber: pageNumber,
      polyAppBounds: polyAppBounds,
      skipIds: {...state.embeddedInPdfIds, ...state.pendingDeletedIds},
    );
  }

  /// دمج تعليقات البرامج الأخرى التي التقطتها حلقة الـ Lasso وتحديدها معاً بدون تعديل الملف
  void adoptForeignAndSelect({
    required int pageNumber,
    required Set<String> annotationIds,
    required Set<String> inkStrokeIds,
    required List<PdfAnnotation> foreignAnnotations,
    required List<InkStroke> foreignStrokes,
  }) {
    final keepIds = {...annotationIds, ...inkStrokeIds};
    final base = _prunedState(keepIds: keepIds);

    final existingAnnotIds = base.annotations.map((a) => a.id).toSet();
    final existingStrokeIds = base.inkStrokes.map((s) => s.id).toSet();

    final addedAnnots = foreignAnnotations
        .where((a) => !existingAnnotIds.contains(a.id))
        .toList();
    final addedStrokes = foreignStrokes
        .where((s) => !existingStrokeIds.contains(s.id))
        .toList();
    final addedIds = <String>{
      ...addedAnnots.map((a) => a.id),
      ...addedStrokes.map((s) => s.id),
    };

    if (annotationIds.isEmpty && inkStrokeIds.isEmpty) {
      state = base.copyWith(clearSelection: true);
      return;
    }

    state = base.copyWith(
      annotations: addedAnnots.isEmpty
          ? base.annotations
          : [...base.annotations, ...addedAnnots],
      inkStrokes: addedStrokes.isEmpty
          ? base.inkStrokes
          : [...base.inkStrokes, ...addedStrokes],
      embeddedInPdfIds: addedIds.isEmpty
          ? base.embeddedInPdfIds
          : {...base.embeddedInPdfIds, ...addedIds},
      selectedPageNumber: pageNumber,
      selectedAnnotationIds: annotationIds,
      selectedInkStrokeIds: inkStrokeIds,
    );
  }

  void setLassoSelection({
    required int pageNumber,
    required Set<String> annotationIds,
    required Set<String> inkStrokeIds,
  }) {
    if (annotationIds.isEmpty && inkStrokeIds.isEmpty) {
      clearSelection();
      return;
    }
    final base = _prunedState(keepIds: {...annotationIds, ...inkStrokeIds});
    state = base.copyWith(
      selectedPageNumber: pageNumber,
      selectedAnnotationIds: annotationIds,
      selectedInkStrokeIds: inkStrokeIds,
    );
  }

  void clearSelection() {
    final base = _prunedState();
    if (!base.hasSelection && base.selectedPageNumber == null) {
      if (!identical(base, state)) state = base;
      return;
    }
    state = base.copyWith(clearSelection: true);
  }

  void _syncAfterSelectionMutation(
    Set<String> prevPendingDeleted,
    Set<String> newPendingDeleted,
  ) {
    final hasNewForeignDeletion = newPendingDeleted
        .any((id) => !prevPendingDeleted.contains(id) && id.startsWith('ext_p'));
    if (state.viewerFilePath != null && !hasNewForeignDeletion) {
      _scheduleAutoSave();
      return;
    }
    final hasNewEmbeddedDeletion =
        newPendingDeleted.any((id) => !prevPendingDeleted.contains(id));
    if (hasNewEmbeddedDeletion && !state.isReadOnly) {
      unawaited(flushAutoSave(syncToPdf: true));
    } else {
      _scheduleAutoSave();
    }
  }

  void moveSelection(Offset pdfDelta) {
    if (!state.hasSelection) return;
    if (pdfDelta.dx.abs() < 0.01 && pdfDelta.dy.abs() < 0.01) return;

    _pushHistorySnapshot();

    final prevPending = state.pendingDeletedIds;
    final newSelectedAnnots = <String>{};
    final newSelectedStrokes = <String>{};

    final updatedAnnots = state.annotations.map((a) {
      if (!state.selectedAnnotationIds.contains(a.id)) return a;
      final newId = _nextId();
      newSelectedAnnots.add(newId);
      return a.copyWith(id: newId, pdfRect: a.pdfRect.shift(pdfDelta));
    }).toList();

    final updatedStrokes = state.inkStrokes.map((s) {
      if (!state.selectedInkStrokeIds.contains(s.id)) return s;
      final newId = _nextId();
      newSelectedStrokes.add(newId);
      return InkStroke(
        id: newId,
        pageNumber: s.pageNumber,
        brushType: s.brushType,
        points: s.points
            .map((p) => p.copyWith(x: p.x + pdfDelta.dx, y: p.y + pdfDelta.dy))
            .toList(growable: false),
        color: s.color,
        strokeWidth: s.strokeWidth,
        opacity: s.opacity,
        blendMode: s.blendMode,
        boundingBox: s.boundingBox.shift(pdfDelta),
        groupId: s.groupId,
        lineStyle: s.lineStyle,
        dashLength: s.dashLength,
        dashGap: s.dashGap,
        arrowStart: s.arrowStart,
        arrowEnd: s.arrowEnd,
      );
    }).toList();

    final newPending = _computePendingDeletedIds(updatedAnnots, updatedStrokes);

    state = state.copyWith(
      annotations: updatedAnnots,
      inkStrokes: updatedStrokes,
      pendingDeletedIds: newPending,
      selectedAnnotationIds: newSelectedAnnots,
      selectedInkStrokeIds: newSelectedStrokes,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _syncAfterSelectionMutation(prevPending, newPending);
  }

  void rotateSelection(double deltaRadians) {
    if (!state.hasSelection || !deltaRadians.isFinite || deltaRadians.abs() < 1e-4) {
      return;
    }
    _pushHistorySnapshot();

    final prevPending = state.pendingDeletedIds;
    final newSelectedAnnots = <String>{};
    final updatedAnnots = state.annotations.map((a) {
      if (!state.selectedAnnotationIds.contains(a.id)) return a;
      final newId = _nextId();
      newSelectedAnnots.add(newId);
      return a.copyWith(
        id: newId,
        rotation: a.rotation + deltaRadians,
      );
    }).toList();

    final newPending = _computePendingDeletedIds(updatedAnnots, state.inkStrokes);
    state = state.copyWith(
      annotations: updatedAnnots,
      selectedAnnotationIds: newSelectedAnnots,
      pendingDeletedIds: newPending,
      canUndo: _undoStack.isNotEmpty,
      canRedo: _redoStack.isNotEmpty,
      isDirty: true,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _syncAfterSelectionMutation(prevPending, newPending);
  }

  void scaleSelection({
    required Offset anchorPdf,
    required double scaleX,
    required double scaleY,
  }) {
    if (!state.hasSelection) return;
    if (!scaleX.isFinite || !scaleY.isFinite || scaleX <= 0.0 || scaleY <= 0.0) {
      return;
    }
    if ((scaleX - 1.0).abs() < 0.005 && (scaleY - 1.0).abs() < 0.005) return;

    final strokeScale = (scaleX + scaleY) * 0.5;

    Rect scaleRect(Rect rect) {
      return Rect.fromLTRB(
        anchorPdf.dx + (rect.left - anchorPdf.dx) * scaleX,
        anchorPdf.dy + (rect.top - anchorPdf.dy) * scaleY,
        anchorPdf.dx + (rect.right - anchorPdf.dx) * scaleX,
        anchorPdf.dy + (rect.bottom - anchorPdf.dy) * scaleY,
      );
    }

    _pushHistorySnapshot();

    final prevPending = state.pendingDeletedIds;
    final newSelectedAnnots = <String>{};
    final newSelectedStrokes = <String>{};

    final updatedAnnots = state.annotations.map((a) {
      if (!state.selectedAnnotationIds.contains(a.id)) return a;
      final newId = _nextId();
      newSelectedAnnots.add(newId);
      return a.copyWith(
        id: newId,
        pdfRect: scaleRect(a.pdfRect),
        strokeWidth: (a.strokeWidth * strokeScale).clamp(0.2, 200.0),
      );
    }).toList();

    final updatedStrokes = state.inkStrokes.map((s) {
      if (!state.selectedInkStrokeIds.contains(s.id)) return s;
      final newId = _nextId();
      newSelectedStrokes.add(newId);
      final isStraightLine =
          s.brushType == BrushType.ballpoint && s.points.length == 2;
      final newPoints = s.points
          .map(
            (p) => p.copyWith(
              x: anchorPdf.dx + (p.x - anchorPdf.dx) * scaleX,
              y: anchorPdf.dy + (p.y - anchorPdf.dy) * scaleY,
            ),
          )
          .toList(growable: false);
      final newStrokeWidth = isStraightLine
          ? s.strokeWidth
          : (s.strokeWidth * strokeScale).clamp(0.2, 200.0);
      return InkStroke(
        id: newId,
        pageNumber: s.pageNumber,
        brushType: s.brushType,
        points: newPoints,
        color: s.color,
        strokeWidth: newStrokeWidth,
        opacity: s.opacity,
        blendMode: s.blendMode,
        boundingBox: isStraightLine
            ? CoordinateConverter.computePdfBoundingBox(newPoints, newStrokeWidth)
            : scaleRect(s.boundingBox),
        groupId: s.groupId,
        lineStyle: s.lineStyle,
        dashLength: s.dashLength,
        dashGap: s.dashGap,
        arrowStart: s.arrowStart,
        arrowEnd: s.arrowEnd,
      );
    }).toList();

    final newPending = _computePendingDeletedIds(updatedAnnots, updatedStrokes);

    state = state.copyWith(
      annotations: updatedAnnots,
      inkStrokes: updatedStrokes,
      pendingDeletedIds: newPending,
      selectedAnnotationIds: newSelectedAnnots,
      selectedInkStrokeIds: newSelectedStrokes,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _syncAfterSelectionMutation(prevPending, newPending);
  }

  /// تجميع الضربات المحددة يدوياً في كائن `/Ink` واحد عند التصدير للـ PDF
  int groupSelection() {
    if (state.selectedInkStrokeIds.length < 2) return 0;
    _pushHistorySnapshot();

    final prevPending = state.pendingDeletedIds;
    final newGroupId = 'g_${_nextId()}';
    final newSelectedStrokes = <String>{};

    final updatedStrokes = state.inkStrokes.map((s) {
      if (!state.selectedInkStrokeIds.contains(s.id)) return s;
      final newId = _nextId();
      newSelectedStrokes.add(newId);
      return InkStroke(
        id: newId,
        pageNumber: s.pageNumber,
        brushType: s.brushType,
        points: s.points,
        color: s.color,
        strokeWidth: s.strokeWidth,
        opacity: s.opacity,
        blendMode: s.blendMode,
        boundingBox: s.boundingBox,
        groupId: newGroupId,
        lineStyle: s.lineStyle,
        dashLength: s.dashLength,
        dashGap: s.dashGap,
        arrowStart: s.arrowStart,
        arrowEnd: s.arrowEnd,
      );
    }).toList();

    final newPending = _computePendingDeletedIds(state.annotations, updatedStrokes);

    state = state.copyWith(
      inkStrokes: updatedStrokes,
      pendingDeletedIds: newPending,
      selectedInkStrokeIds: newSelectedStrokes,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _syncAfterSelectionMutation(prevPending, newPending);
    return newSelectedStrokes.length;
  }

  void deleteSelection() {
    if (!state.hasSelection) return;
    _pushHistorySnapshot();

    final prevPending = state.pendingDeletedIds;
    final updatedAnnots = state.annotations
        .where((a) => !state.selectedAnnotationIds.contains(a.id))
        .toList();
    final updatedStrokes = state.inkStrokes
        .where((s) => !state.selectedInkStrokeIds.contains(s.id))
        .toList();

    final newPending = _computePendingDeletedIds(updatedAnnots, updatedStrokes);

    state = state.copyWith(
      annotations: updatedAnnots,
      inkStrokes: updatedStrokes,
      pendingDeletedIds: newPending,
      clearSelection: true,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _syncAfterSelectionMutation(prevPending, newPending);
  }

  void recolorSelection(Color newColor) {
    if (!state.hasSelection) return;
    _pushHistorySnapshot();

    final prevPending = state.pendingDeletedIds;
    final newSelectedAnnots = <String>{};
    final newSelectedStrokes = <String>{};

    final updatedAnnots = state.annotations.map((a) {
      if (!state.selectedAnnotationIds.contains(a.id)) return a;
      final newId = _nextId();
      newSelectedAnnots.add(newId);
      return a.copyWith(id: newId, color: newColor);
    }).toList();

    final updatedStrokes = state.inkStrokes.map((s) {
      if (!state.selectedInkStrokeIds.contains(s.id)) return s;
      final newId = _nextId();
      newSelectedStrokes.add(newId);
      return InkStroke(
        id: newId,
        pageNumber: s.pageNumber,
        brushType: s.brushType,
        points: s.points,
        color: newColor,
        strokeWidth: s.strokeWidth,
        opacity: s.opacity,
        blendMode: s.blendMode,
        boundingBox: s.boundingBox,
        groupId: s.groupId,
        lineStyle: s.lineStyle,
        dashLength: s.dashLength,
        dashGap: s.dashGap,
        arrowStart: s.arrowStart,
        arrowEnd: s.arrowEnd,
      );
    }).toList();

    final newPending = _computePendingDeletedIds(updatedAnnots, updatedStrokes);

    state = state.copyWith(
      annotations: updatedAnnots,
      inkStrokes: updatedStrokes,
      pendingDeletedIds: newPending,
      selectedAnnotationIds: newSelectedAnnots,
      selectedInkStrokeIds: newSelectedStrokes,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _syncAfterSelectionMutation(prevPending, newPending);
  }

  /// تعديل خصائص المستطيلات / التظليلات المحددة فقط
  void updateSelectedAnnotations({
    Color? color,
    double? opacity,
    AnnotationBlendMode? blendMode,
    bool? overlayBoost,
    bool recordHistory = true,
    bool syncNow = false,
  }) {
    if (state.selectedAnnotationIds.isEmpty) return;
    if (color == null &&
        opacity == null &&
        blendMode == null &&
        overlayBoost == null) return;

    if (recordHistory) _pushHistorySnapshot();

    final prevPending = state.pendingDeletedIds;
    final newSelectedAnnots = <String>{};

    final updatedAnnots = state.annotations.map((a) {
      if (!state.selectedAnnotationIds.contains(a.id)) return a;
      final newId = _nextId();
      newSelectedAnnots.add(newId);
      return a.copyWith(
        id: newId,
        color: color ?? a.color,
        opacity: opacity != null ? opacity.clamp(0.1, 1.0).toDouble() : a.opacity,
        blendMode: blendMode ?? a.blendMode,
        overlayBoost: overlayBoost ?? a.overlayBoost,
      );
    }).toList();

    final newPending = _computePendingDeletedIds(updatedAnnots, state.inkStrokes);

    state = state.copyWith(
      annotations: updatedAnnots,
      pendingDeletedIds: newPending,
      selectedAnnotationIds: newSelectedAnnots,
      isDirty: true,
      canUndo: recordHistory ? true : state.canUndo,
      canRedo: recordHistory ? false : state.canRedo,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );

    if (syncNow) {
      _syncAfterSelectionMutation(prevPending, newPending);
    } else {
      _scheduleAutoSave();
    }
  }

  /// تعديل خصائص ضربات الحبر / الخطوط المحددة فقط
  void updateSelectedInkStrokes({
    Color? color,
    double? strokeWidth,
    StrokeLineStyle? lineStyle,
    double? dashLength,
    double? dashGap,
    bool? arrowStart,
    bool? arrowEnd,
    bool recordHistory = true,
    bool syncNow = false,
  }) {
    if (state.selectedInkStrokeIds.isEmpty) return;
    if (color == null &&
        strokeWidth == null &&
        lineStyle == null &&
        dashLength == null &&
        dashGap == null &&
        arrowStart == null &&
        arrowEnd == null) {
      return;
    }

    if (recordHistory) _pushHistorySnapshot();

    final prevPending = state.pendingDeletedIds;
    final newSelectedStrokes = <String>{};

    final updatedStrokes = state.inkStrokes.map((s) {
      if (!state.selectedInkStrokeIds.contains(s.id)) return s;
      final newId = _nextId();
      newSelectedStrokes.add(newId);
      final nextWidth = strokeWidth != null
          ? strokeWidth.clamp(0.8, 14.0).toDouble()
          : s.strokeWidth;
      final nextBBox = strokeWidth != null
          ? CoordinateConverter.computePdfBoundingBox(s.points, nextWidth)
          : s.boundingBox;
      return InkStroke(
        id: newId,
        pageNumber: s.pageNumber,
        brushType: s.brushType,
        points: s.points,
        color: color ?? s.color,
        strokeWidth: nextWidth,
        opacity: s.opacity,
        blendMode: s.blendMode,
        boundingBox: nextBBox,
        groupId: s.groupId,
        lineStyle: lineStyle ?? s.lineStyle,
        dashLength: dashLength != null
            ? dashLength.clamp(2.0, 28.0).toDouble()
            : s.dashLength,
        dashGap: dashGap != null
            ? dashGap.clamp(2.0, 24.0).toDouble()
            : s.dashGap,
        arrowStart: arrowStart ?? s.arrowStart,
        arrowEnd: arrowEnd ?? s.arrowEnd,
      );
    }).toList();

    final newPending = _computePendingDeletedIds(state.annotations, updatedStrokes);

    state = state.copyWith(
      inkStrokes: updatedStrokes,
      pendingDeletedIds: newPending,
      selectedInkStrokeIds: newSelectedStrokes,
      isDirty: true,
      canUndo: recordHistory ? true : state.canUndo,
      canRedo: recordHistory ? false : state.canRedo,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );

    if (syncNow) {
      _syncAfterSelectionMutation(prevPending, newPending);
    } else {
      _scheduleAutoSave();
    }
  }

  void duplicateSelection() {
    if (!state.hasSelection) return;
    _pushHistorySnapshot();

    // إزاحة بسيطة للنسخة المكررة في فضاء الـ PDF (يميناً وللأسفل)
    const offset = Offset(18.0, -18.0);
    final newSelectedAnnots = <String>{};
    final newSelectedStrokes = <String>{};
    final duplicatedGroupIds = <String, String>{};

    final extraAnnots = <PdfAnnotation>[];
    for (final a in state.annotations) {
      if (!state.selectedAnnotationIds.contains(a.id)) continue;
      final newId = _nextId();
      newSelectedAnnots.add(newId);
      extraAnnots.add(
        a.copyWith(
          id: newId,
          pdfRect: a.pdfRect.shift(offset),
          createdAt: DateTime.now(),
        ),
      );
    }

    final extraStrokes = <InkStroke>[];
    for (final s in state.inkStrokes) {
      if (!state.selectedInkStrokeIds.contains(s.id)) continue;
      final newId = _nextId();
      newSelectedStrokes.add(newId);
      extraStrokes.add(
        InkStroke(
          id: newId,
          pageNumber: s.pageNumber,
          brushType: s.brushType,
          points: s.points
              .map((p) => p.copyWith(x: p.x + offset.dx, y: p.y + offset.dy))
              .toList(growable: false),
          color: s.color,
          strokeWidth: s.strokeWidth,
          opacity: s.opacity,
          blendMode: s.blendMode,
          boundingBox: s.boundingBox.shift(offset),
          groupId: s.groupId != null
              ? duplicatedGroupIds.putIfAbsent(s.groupId!, () => 'g_${_nextId()}')
              : null,
          lineStyle: s.lineStyle,
          dashLength: s.dashLength,
          dashGap: s.dashGap,
          arrowStart: s.arrowStart,
          arrowEnd: s.arrowEnd,
        ),
      );
    }

    state = state.copyWith(
      annotations: [...state.annotations, ...extraAnnots],
      inkStrokes: [...state.inkStrokes, ...extraStrokes],
      selectedAnnotationIds: newSelectedAnnots,
      selectedInkStrokeIds: newSelectedStrokes,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave();
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(
      _HistorySnapshot(
        List<PdfAnnotation>.unmodifiable(state.annotations),
        List<InkStroke>.unmodifiable(state.inkStrokes),
      ),
    );
    final prev = _undoStack.removeLast();

    state = state.copyWith(
      annotations: prev.annotations,
      inkStrokes: prev.inkStrokes,
      pendingDeletedIds:
          _computePendingDeletedIds(prev.annotations, prev.inkStrokes),
      clearSelection: true,
      isDirty: true,
      canUndo: _undoStack.isNotEmpty,
      canRedo: _redoStack.isNotEmpty,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave();
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(
      _HistorySnapshot(
        List<PdfAnnotation>.unmodifiable(state.annotations),
        List<InkStroke>.unmodifiable(state.inkStrokes),
      ),
    );
    final next = _redoStack.removeLast();

    state = state.copyWith(
      annotations: next.annotations,
      inkStrokes: next.inkStrokes,
      pendingDeletedIds:
          _computePendingDeletedIds(next.annotations, next.inkStrokes),
      clearSelection: true,
      isDirty: true,
      canUndo: _undoStack.isNotEmpty,
      canRedo: _redoStack.isNotEmpty,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave();
  }

  void clearPage(int pageNumber) {
    _pushHistorySnapshot();
    final filteredAnnots = state.annotations.where((a) => a.pageNumber != pageNumber).toList();
    final filteredStrokes = state.inkStrokes.where((s) => s.pageNumber != pageNumber).toList();
    state = state.copyWith(
      annotations: filteredAnnots,
      inkStrokes: filteredStrokes,
      pendingDeletedIds:
          _computePendingDeletedIds(filteredAnnots, filteredStrokes),
      clearSelection: true,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave();
  }
}

final annotationProvider = StateNotifierProvider<AnnotationNotifier, AnnotationState>((ref) {
  return AnnotationNotifier();
});
