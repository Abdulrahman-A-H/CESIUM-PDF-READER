import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/services/intent_handler.dart';
import '../../data/annotation_storage_service.dart';
import '../../data/pdf_incremental_saver.dart';
import '../../domain/models/pdf_annotation.dart';
import '../../../drawing_engine/domain/models/brush_type.dart';
import '../../../drawing_engine/domain/models/ink_point.dart';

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
  final String? sourceUri;
  final bool isReadOnly;
  final AnnotationType? activeTool;
  final AnnotationType lastStylusTool;
  final BrushType activeBrush;
  final Color penColor;
  final double penThickness;
  final Color highlighterColor;
  final double highlighterOpacity;
  final Color activeColor;
  final double activeOpacity;
  final AnnotationBlendMode activeBlendMode;
  final double strokeSizeMultiplier;
  final bool drawWithFinger;
  final bool isSaving;
  final bool isDirty;
  final PdfSyncStatus pdfSyncStatus;
  final String? pdfSyncError;
  final DateTime? lastSavedAt;
  final List<PdfAnnotation> annotations;
  final List<InkStroke> inkStrokes;
  final Set<String> embeddedInPdfIds;
  final int pdfReloadTrigger;
  final Set<String> selectedAnnotationIds;
  final Set<String> selectedInkStrokeIds;
  final int? selectedPageNumber;
  final bool canUndo;
  final bool canRedo;

  const AnnotationState({
    this.currentFilePath,
    this.sourceUri,
    this.isReadOnly = false,
    this.activeTool = AnnotationType.ballpoint,
    this.lastStylusTool = AnnotationType.ballpoint,
    this.activeBrush = BrushType.ballpoint,
    this.penColor = const Color(0xFF1E88E5),
    this.penThickness = 2.5,
    this.highlighterColor = const Color(0xFFFFEB3B),
    this.highlighterOpacity = 0.45,
    this.activeColor = const Color(0xFF1E88E5),
    this.activeOpacity = 1.0,
    this.activeBlendMode = AnnotationBlendMode.multiply,
    this.strokeSizeMultiplier = 1.0,
    this.drawWithFinger = false,
    this.isSaving = false,
    this.isDirty = false,
    this.pdfSyncStatus = PdfSyncStatus.idle,
    this.pdfSyncError,
    this.lastSavedAt,
    this.annotations = const [],
    this.inkStrokes = const [],
    this.embeddedInPdfIds = const {},
    this.pdfReloadTrigger = 0,
    this.selectedAnnotationIds = const {},
    this.selectedInkStrokeIds = const {},
    this.selectedPageNumber,
    this.canUndo = false,
    this.canRedo = false,
  });

  bool get isDrawingActive => activeTool != null;
  bool get isLassoActive => activeTool == AnnotationType.lasso;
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
    String? sourceUri,
    bool clearSourceUri = false,
    bool? isReadOnly,
    AnnotationType? activeTool,
    bool clearActiveTool = false,
    AnnotationType? lastStylusTool,
    BrushType? activeBrush,
    Color? penColor,
    double? penThickness,
    Color? highlighterColor,
    double? highlighterOpacity,
    Color? activeColor,
    double? activeOpacity,
    AnnotationBlendMode? activeBlendMode,
    double? strokeSizeMultiplier,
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
      sourceUri: clearSourceUri ? null : (sourceUri ?? this.sourceUri),
      isReadOnly: isReadOnly ?? this.isReadOnly,
      activeTool: clearActiveTool ? null : (activeTool ?? this.activeTool),
      lastStylusTool: lastStylusTool ?? this.lastStylusTool,
      activeBrush: activeBrush ?? this.activeBrush,
      penColor: penColor ?? this.penColor,
      penThickness: penThickness ?? this.penThickness,
      highlighterColor: highlighterColor ?? this.highlighterColor,
      highlighterOpacity: highlighterOpacity ?? this.highlighterOpacity,
      activeColor: activeColor ?? this.activeColor,
      activeOpacity: activeOpacity ?? this.activeOpacity,
      activeBlendMode: activeBlendMode ?? this.activeBlendMode,
      strokeSizeMultiplier: strokeSizeMultiplier ?? this.strokeSizeMultiplier,
      drawWithFinger: drawWithFinger ?? this.drawWithFinger,
      isSaving: isSaving ?? this.isSaving,
      isDirty: isDirty ?? this.isDirty,
      pdfSyncStatus: pdfSyncStatus ?? this.pdfSyncStatus,
      pdfSyncError: clearPdfSyncError ? null : (pdfSyncError ?? this.pdfSyncError),
      lastSavedAt: lastSavedAt ?? this.lastSavedAt,
      annotations: annotations ?? this.annotations,
      inkStrokes: inkStrokes ?? this.inkStrokes,
      embeddedInPdfIds: embeddedInPdfIds ?? this.embeddedInPdfIds,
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

  Timer? _draftTimer;
  Timer? _pdfSyncTimer;
  Future<PdfSaveResult> _saveQueue = Future.value(PdfSaveResult.ok(modifiedFile: false));

  final List<_HistorySnapshot> _undoStack = [];
  final List<_HistorySnapshot> _redoStack = [];
  int _idSeed = 0;

  AnnotationNotifier() : super(const AnnotationState());

  @override
  void dispose() {
    _draftTimer?.cancel();
    _pdfSyncTimer?.cancel();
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

  /// تحميل تعديلات ملف معين وفحص التعديلات المضمنة فعلياً داخل الـ PDF
  Future<void> loadForFile(
    String filePath, {
    String? sourceUri,
    bool isWritable = true,
  }) async {
    _draftTimer?.cancel();
    _pdfSyncTimer?.cancel();
    _undoStack.clear();
    _redoStack.clear();

    state = state.copyWith(
      currentFilePath: filePath,
      sourceUri: sourceUri,
      clearSourceUri: sourceUri == null,
      isReadOnly: !isWritable,
      annotations: const [],
      inkStrokes: const [],
      embeddedInPdfIds: const {},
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
    final embeddedFuture = PdfIncrementalSaver.findEmbeddedCesiumIds(filePath);

    final loaded = await loadedFuture;
    final embeddedIds = await embeddedFuture;

    if (!mounted || state.currentFilePath != filePath) return;

    final allCurrentIds = {
      ...loaded.annotations.map((a) => a.id),
      ...loaded.inkStrokes.map((s) => s.id),
    };
    final hasUnsyncedChanges =
        allCurrentIds.any((id) => !embeddedIds.contains(id)) ||
        embeddedIds.any((id) => !allCurrentIds.contains(id));

    final PdfSyncStatus initialStatus;
    if (allCurrentIds.isEmpty && embeddedIds.isEmpty) {
      initialStatus = PdfSyncStatus.idle;
    } else if (!hasUnsyncedChanges) {
      initialStatus = PdfSyncStatus.savedToPdf;
    } else {
      initialStatus = PdfSyncStatus.draftOnly;
    }

    state = state.copyWith(
      annotations: loaded.annotations,
      inkStrokes: loaded.inkStrokes,
      embeddedInPdfIds: embeddedIds,
      isDirty: hasUnsyncedChanges,
      pdfSyncStatus: initialStatus,
      canUndo: false,
      canRedo: false,
    );
  }

  void _scheduleAutoSave({bool immediatePdfIfEmbeddedTouched = false}) {
    _draftTimer?.cancel();
    _pdfSyncTimer?.cancel();

    _draftTimer = Timer(const Duration(milliseconds: 300), () {
      _saveLocalDraftOnly();
    });

    if (!state.isReadOnly) {
      if (immediatePdfIfEmbeddedTouched) {
        flushAutoSave(syncToPdf: true);
      } else {
        _pdfSyncTimer = Timer(const Duration(milliseconds: 1200), () {
          flushAutoSave(syncToPdf: true);
        });
      }
    }
  }

  Future<void> _saveLocalDraftOnly() async {
    final path = state.currentFilePath;
    if (path == null) return;
    await AnnotationStorageService.saveForFile(
      pdfPath: path,
      sourceUri: state.sourceUri,
      annotations: state.annotations,
      inkStrokes: state.inkStrokes,
    );
    if (!mounted || state.currentFilePath != path) return;
    if (state.isDirty && state.pdfSyncStatus != PdfSyncStatus.saving) {
      state = state.copyWith(
        pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
        pdfSyncError: state.isReadOnly
            ? 'الملف مفتوح بصلاحية القراءة فقط؛ استخدم "حفظ نسخة" لحفظ تعديلاتك.'
            : null,
        clearPdfSyncError: !state.isReadOnly,
      );
    }
  }

  /// تنفيذ الحفظ التسلسلي الآمن في ملف الـ PDF الفعلي
  Future<PdfSaveResult> flushAutoSave({bool syncToPdf = true}) {
    _draftTimer?.cancel();
    _pdfSyncTimer?.cancel();

    final next = _saveQueue.then((_) => _performFlush(syncToPdf: syncToPdf));
    _saveQueue = next.catchError(
      (e) => PdfSaveResult.failure(PdfSaveErrorCode.writeFailed, e.toString()),
    );
    return next;
  }

  Future<PdfSaveResult> _performFlush({required bool syncToPdf}) async {
    final path = state.currentFilePath;
    final srcUri = state.sourceUri;
    if (path == null) {
      return PdfSaveResult.ok(modifiedFile: false);
    }

    final annotationsSnapshot = List<PdfAnnotation>.from(state.annotations);
    final strokesSnapshot = List<InkStroke>.from(state.inkStrokes);
    final activeIds = {
      ...annotationsSnapshot.map((a) => a.id),
      ...strokesSnapshot.map((s) => s.id),
    };
    final needsSync = state.isDirty ||
        activeIds.any((id) => !state.embeddedInPdfIds.contains(id)) ||
        state.embeddedInPdfIds.any((id) => !activeIds.contains(id));

    if (!needsSync && (!syncToPdf || state.pdfSyncStatus == PdfSyncStatus.savedToPdf)) {
      return PdfSaveResult.ok(modifiedFile: false);
    }

    if (mounted) {
      state = state.copyWith(
        isSaving: true,
        pdfSyncStatus: PdfSyncStatus.saving,
        clearPdfSyncError: true,
      );
    }

    await AnnotationStorageService.saveForFile(
      pdfPath: path,
      sourceUri: srcUri,
      annotations: annotationsSnapshot,
      inkStrokes: strokesSnapshot,
    );

    if (!syncToPdf) {
      if (mounted && state.currentFilePath == path) {
        state = state.copyWith(
          isSaving: false,
          pdfSyncStatus: PdfSyncStatus.draftOnly,
        );
      }
      return PdfSaveResult.ok(modifiedFile: false);
    }

    if (state.isReadOnly) {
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

    final pdfResult = await PdfIncrementalSaver.saveIncrementalAnnotations(
      filePath: path,
      newAnnotations: annotationsSnapshot,
      newInkStrokes: strokesSnapshot,
    );

    if (!pdfResult.success) {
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

    if (!mounted || state.currentFilePath != path) {
      return pdfResult;
    }

    final removedEmbedded = state.embeddedInPdfIds.any((id) => !activeIds.contains(id));
    final updatedEmbedded = state.embeddedInPdfIds.where(activeIds.contains).toSet();

    final currentIdsNow = {
      ...state.annotations.map((a) => a.id),
      ...state.inkStrokes.map((s) => s.id),
    };
    final stillDirty = currentIdsNow.length != activeIds.length ||
        !currentIdsNow.containsAll(activeIds);

    state = state.copyWith(
      isSaving: false,
      isDirty: stillDirty,
      pdfSyncStatus: stillDirty ? PdfSyncStatus.draftOnly : PdfSyncStatus.savedToPdf,
      clearPdfSyncError: true,
      lastSavedAt: DateTime.now(),
      embeddedInPdfIds: updatedEmbedded,
      pdfReloadTrigger: removedEmbedded ? state.pdfReloadTrigger + 1 : state.pdfReloadTrigger,
    );

    return pdfResult;
  }

  Future<PdfOpenResult?> saveCopyToUserLocation(String suggestedName) async {
    final path = state.currentFilePath;
    if (path == null) return null;

    await AnnotationStorageService.saveForFile(
      pdfPath: path,
      sourceUri: state.sourceUri,
      annotations: state.annotations,
      inkStrokes: state.inkStrokes,
    );

    final pdfResult = await PdfIncrementalSaver.saveIncrementalAnnotations(
      filePath: path,
      newAnnotations: state.annotations,
      newInkStrokes: state.inkStrokes,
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
    if (tool == null) {
      state = state.copyWith(clearActiveTool: true, clearSelection: true);
      return;
    }

    if (tool == AnnotationType.lasso) {
      state = state.copyWith(
        activeTool: AnnotationType.lasso,
        lastStylusTool: AnnotationType.lasso,
      );
      return;
    }

    if (tool == AnnotationType.highlightRect || tool == AnnotationType.boxShape) {
      state = state.copyWith(
        activeTool: tool,
        lastStylusTool: tool,
        activeColor: state.highlighterColor,
        activeOpacity: state.highlighterOpacity,
        clearSelection: true,
      );
      return;
    }

    BrushType brush = BrushType.ballpoint;
    if (tool == AnnotationType.fountainPen) brush = BrushType.fountainPen;
    if (tool == AnnotationType.pencil) brush = BrushType.pencil;
    if (tool == AnnotationType.chiselHighlighter) brush = BrushType.chiselHighlighter;
    if (tool == AnnotationType.eraser) brush = BrushType.eraser;

    state = state.copyWith(
      activeTool: tool,
      lastStylusTool: tool,
      activeBrush: brush,
      activeColor: state.penColor,
      activeOpacity: 1.0,
      clearSelection: true,
    );
  }

  /// تفعيل آخر أداة قلم تلقائياً عند لمس الشاشة بالستايلس أثناء وضع التصفح
  void activateStylusTool() {
    if (state.activeTool != null) return;
    selectTool(state.lastStylusTool);
  }

  void setColor(Color color) {
    if (state.activeTool == AnnotationType.highlightRect ||
        state.activeTool == AnnotationType.boxShape) {
      state = state.copyWith(highlighterColor: color, activeColor: color);
    } else {
      state = state.copyWith(penColor: color, activeColor: color);
    }
  }

  void setPenColor(Color color) {
    state = state.copyWith(
      penColor: color,
      activeColor: state.isInkDrawingActive ? color : state.activeColor,
    );
  }

  void setPenThickness(double thickness) {
    state = state.copyWith(penThickness: thickness.clamp(0.8, 14.0).toDouble());
  }

  void setHighlighterColor(Color color) {
    state = state.copyWith(
      highlighterColor: color,
      activeColor: !state.isInkDrawingActive ? color : state.activeColor,
    );
  }

  void setHighlighterOpacity(double opacity) {
    final clamped = opacity.clamp(0.15, 0.95).toDouble();
    state = state.copyWith(
      highlighterOpacity: clamped,
      activeOpacity: !state.isInkDrawingActive ? clamped : state.activeOpacity,
    );
  }

  void setBlendMode(AnnotationBlendMode blendMode) {
    state = state.copyWith(activeBlendMode: blendMode);
  }

  void setOpacity(double opacity) {
    setHighlighterOpacity(opacity);
  }

  void setStrokeSizeMultiplier(double multiplier) {
    state = state.copyWith(strokeSizeMultiplier: multiplier);
  }

  void toggleFingerDrawing() {
    state = state.copyWith(drawWithFinger: !state.drawWithFinger);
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

  bool eraseAtPoint(Offset pdfPoint, int pageNumber, {double threshold = 18.0}) {
    final originalCount = state.inkStrokes.length;
    final remainingStrokes = state.inkStrokes.where((stroke) {
      if (stroke.pageNumber != pageNumber) return true;
      return !stroke.intersectsWithPoint(pdfPoint, threshold);
    }).toList();

    if (remainingStrokes.length != originalCount) {
      _pushHistorySnapshot();
      state = state.copyWith(
        inkStrokes: remainingStrokes,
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

  // ---------------------------------------------------------------------------
  // إجراءات أداة التحديد الحر (Lasso Selection Actions)
  // ---------------------------------------------------------------------------

  void setLassoSelection({
    required int pageNumber,
    required Set<String> annotationIds,
    required Set<String> inkStrokeIds,
  }) {
    if (annotationIds.isEmpty && inkStrokeIds.isEmpty) {
      clearSelection();
      return;
    }
    state = state.copyWith(
      selectedPageNumber: pageNumber,
      selectedAnnotationIds: annotationIds,
      selectedInkStrokeIds: inkStrokeIds,
    );
  }

  void clearSelection() {
    if (!state.hasSelection && state.selectedPageNumber == null) return;
    state = state.copyWith(clearSelection: true);
  }

  void moveSelection(Offset pdfDelta) {
    if (!state.hasSelection) return;
    if (pdfDelta.dx.abs() < 0.01 && pdfDelta.dy.abs() < 0.01) return;

    _pushHistorySnapshot();

    final newSelectedAnnots = <String>{};
    final newSelectedStrokes = <String>{};
    bool embeddedTouched = false;

    final updatedAnnots = state.annotations.map((a) {
      if (!state.selectedAnnotationIds.contains(a.id)) return a;
      if (state.embeddedInPdfIds.contains(a.id)) embeddedTouched = true;
      final newId = _nextId();
      newSelectedAnnots.add(newId);
      return a.copyWith(id: newId, pdfRect: a.pdfRect.shift(pdfDelta));
    }).toList();

    final updatedStrokes = state.inkStrokes.map((s) {
      if (!state.selectedInkStrokeIds.contains(s.id)) return s;
      if (state.embeddedInPdfIds.contains(s.id)) embeddedTouched = true;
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
      );
    }).toList();

    state = state.copyWith(
      annotations: updatedAnnots,
      inkStrokes: updatedStrokes,
      selectedAnnotationIds: newSelectedAnnots,
      selectedInkStrokeIds: newSelectedStrokes,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave(immediatePdfIfEmbeddedTouched: embeddedTouched);
  }

  void deleteSelection() {
    if (!state.hasSelection) return;
    _pushHistorySnapshot();

    final embeddedTouched =
        state.selectedAnnotationIds.any(state.embeddedInPdfIds.contains) ||
        state.selectedInkStrokeIds.any(state.embeddedInPdfIds.contains);

    final updatedAnnots = state.annotations
        .where((a) => !state.selectedAnnotationIds.contains(a.id))
        .toList();
    final updatedStrokes = state.inkStrokes
        .where((s) => !state.selectedInkStrokeIds.contains(s.id))
        .toList();

    state = state.copyWith(
      annotations: updatedAnnots,
      inkStrokes: updatedStrokes,
      clearSelection: true,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave(immediatePdfIfEmbeddedTouched: embeddedTouched);
  }

  void recolorSelection(Color newColor) {
    if (!state.hasSelection) return;
    _pushHistorySnapshot();

    final newSelectedAnnots = <String>{};
    final newSelectedStrokes = <String>{};
    bool embeddedTouched = false;

    final updatedAnnots = state.annotations.map((a) {
      if (!state.selectedAnnotationIds.contains(a.id)) return a;
      if (state.embeddedInPdfIds.contains(a.id)) embeddedTouched = true;
      final newId = _nextId();
      newSelectedAnnots.add(newId);
      return a.copyWith(id: newId, color: newColor);
    }).toList();

    final updatedStrokes = state.inkStrokes.map((s) {
      if (!state.selectedInkStrokeIds.contains(s.id)) return s;
      if (state.embeddedInPdfIds.contains(s.id)) embeddedTouched = true;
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
      );
    }).toList();

    state = state.copyWith(
      annotations: updatedAnnots,
      inkStrokes: updatedStrokes,
      selectedAnnotationIds: newSelectedAnnots,
      selectedInkStrokeIds: newSelectedStrokes,
      isDirty: true,
      canUndo: true,
      canRedo: false,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave(immediatePdfIfEmbeddedTouched: embeddedTouched);
  }

  void duplicateSelection() {
    if (!state.hasSelection) return;
    _pushHistorySnapshot();

    // إزاحة بسيطة للنسخة المكررة في فضاء الـ PDF (يميناً وللأسفل)
    const offset = Offset(18.0, -18.0);
    final newSelectedAnnots = <String>{};
    final newSelectedStrokes = <String>{};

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

    final prevIds = {
      ...prev.annotations.map((a) => a.id),
      ...prev.inkStrokes.map((s) => s.id),
    };
    final embeddedTouched = state.embeddedInPdfIds.any((id) => !prevIds.contains(id));

    state = state.copyWith(
      annotations: prev.annotations,
      inkStrokes: prev.inkStrokes,
      clearSelection: true,
      isDirty: true,
      canUndo: _undoStack.isNotEmpty,
      canRedo: _redoStack.isNotEmpty,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave(immediatePdfIfEmbeddedTouched: embeddedTouched);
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
