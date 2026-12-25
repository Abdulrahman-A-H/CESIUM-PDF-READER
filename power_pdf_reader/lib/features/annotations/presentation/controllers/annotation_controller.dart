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

/// حالة نظام الإضافات والرسم الحبري الحالي
class AnnotationState {
  final String? currentFilePath;
  final String? sourceUri;
  final bool isReadOnly;
  final AnnotationType? activeTool;
  final BrushType activeBrush;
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
  final List<dynamic> undoStack;

  const AnnotationState({
    this.currentFilePath,
    this.sourceUri,
    this.isReadOnly = false,
    this.activeTool = AnnotationType.fountainPen,
    this.activeBrush = BrushType.fountainPen,
    this.activeColor = const Color(0xFFFFEB3B),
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
    this.undoStack = const [],
  });

  bool get isDrawingActive => activeTool != null;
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
    BrushType? activeBrush,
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
    List<dynamic>? undoStack,
  }) {
    return AnnotationState(
      currentFilePath: clearFilePath ? null : (currentFilePath ?? this.currentFilePath),
      sourceUri: clearSourceUri ? null : (sourceUri ?? this.sourceUri),
      isReadOnly: isReadOnly ?? this.isReadOnly,
      activeTool: clearActiveTool ? null : (activeTool ?? this.activeTool),
      activeBrush: activeBrush ?? this.activeBrush,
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
      undoStack: undoStack ?? this.undoStack,
    );
  }
}

/// متحكم إدارة الإضافات والفرش مع الحفظ التلقائي الفعلي في ملف الـ PDF الأصلي
class AnnotationNotifier extends StateNotifier<AnnotationState> {
  Timer? _draftTimer;
  Timer? _pdfSyncTimer;
  Future<PdfSaveResult> _saveQueue = Future.value(PdfSaveResult.ok(modifiedFile: false));

  AnnotationNotifier() : super(const AnnotationState());

  @override
  void dispose() {
    _draftTimer?.cancel();
    _pdfSyncTimer?.cancel();
    super.dispose();
  }

  /// تحميل تعديلات ملف معين وفحص التعديلات المضمنة فعلياً داخل الـ PDF
  Future<void> loadForFile(
    String filePath, {
    String? sourceUri,
    bool isWritable = true,
  }) async {
    _draftTimer?.cancel();
    _pdfSyncTimer?.cancel();

    state = state.copyWith(
      currentFilePath: filePath,
      sourceUri: sourceUri,
      clearSourceUri: sourceUri == null,
      isReadOnly: !isWritable,
      annotations: const [],
      inkStrokes: const [],
      embeddedInPdfIds: const {},
      undoStack: const [],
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
    );
  }

  /// جدولة حفظ المسودة سريعاً ثم المزامنة الفعلية داخل ملف الـ PDF الأصلي
  void _scheduleAutoSave() {
    _draftTimer?.cancel();
    _pdfSyncTimer?.cancel();

    _draftTimer = Timer(const Duration(milliseconds: 300), () {
      _saveLocalDraftOnly();
    });

    if (!state.isReadOnly) {
      _pdfSyncTimer = Timer(const Duration(milliseconds: 1200), () {
        flushAutoSave(syncToPdf: true);
      });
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

  /// تنفيذ الحفظ التسلسلي الآمن في ملف الـ PDF الفعلي (بدون تداخل متزامن)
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

    // إذا كان الملف مفتوحاً عبر Content URI (SAF)، ننسخ التعديلات فوراً إلى الملف الأصلي في مكانه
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

    // إذا تم حذف عنصر كان مضمناً مسبقاً في الـ PDF، نحدث العارض ليمحو نسخة PDFium المخزنة
    final removedEmbedded = state.embeddedInPdfIds.any((id) => !activeIds.contains(id));
    final updatedEmbedded = state.embeddedInPdfIds.where(activeIds.contains).toSet();

    // التحقق إن أضيف شيء جديد أثناء الحفظ المتزامن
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

  /// حفظ نسخة جديدة من الملف المعدّل في مكان يختاره المستخدم (للملفات المحمية أو القراءة فقط)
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
    if (state.activeTool == tool) {
      state = state.copyWith(clearActiveTool: true);
    } else {
      BrushType brush = state.activeBrush;
      if (tool == AnnotationType.fountainPen) brush = BrushType.fountainPen;
      if (tool == AnnotationType.pencil) brush = BrushType.pencil;
      if (tool == AnnotationType.ballpoint) brush = BrushType.ballpoint;
      if (tool == AnnotationType.chiselHighlighter) brush = BrushType.chiselHighlighter;
      if (tool == AnnotationType.eraser) brush = BrushType.eraser;

      state = state.copyWith(activeTool: tool, activeBrush: brush);
    }
  }

  void setColor(Color color) {
    state = state.copyWith(activeColor: color);
  }

  void setBlendMode(AnnotationBlendMode blendMode) {
    state = state.copyWith(activeBlendMode: blendMode);
  }

  void setOpacity(double opacity) {
    state = state.copyWith(activeOpacity: opacity);
  }

  void setStrokeSizeMultiplier(double multiplier) {
    state = state.copyWith(strokeSizeMultiplier: multiplier);
  }

  void toggleFingerDrawing() {
    state = state.copyWith(drawWithFinger: !state.drawWithFinger);
  }

  void addAnnotation(PdfAnnotation annotation) {
    final updatedList = [...state.annotations, annotation];
    state = state.copyWith(
      annotations: updatedList,
      undoStack: [],
      isDirty: true,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave();
  }

  void addInkStroke(InkStroke stroke) {
    final updatedList = [...state.inkStrokes, stroke];
    state = state.copyWith(
      inkStrokes: updatedList,
      undoStack: [],
      isDirty: true,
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
      state = state.copyWith(
        inkStrokes: remainingStrokes,
        isDirty: true,
        pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
      );
      _scheduleAutoSave();
      return true;
    }
    return false;
  }

  void undo() {
    if (state.inkStrokes.isNotEmpty) {
      final lastStroke = state.inkStrokes.last;
      final updatedList = state.inkStrokes.sublist(0, state.inkStrokes.length - 1);
      state = state.copyWith(
        inkStrokes: updatedList,
        undoStack: [...state.undoStack, lastStroke],
        isDirty: true,
        pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
      );
      _scheduleAutoSave();
    } else if (state.annotations.isNotEmpty) {
      final lastAnnot = state.annotations.last;
      final updatedList = state.annotations.sublist(0, state.annotations.length - 1);
      state = state.copyWith(
        annotations: updatedList,
        undoStack: [...state.undoStack, lastAnnot],
        isDirty: true,
        pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
      );
      _scheduleAutoSave();
    }
  }

  void redo() {
    if (state.undoStack.isEmpty) return;

    final item = state.undoStack.last;
    final updatedUndo = state.undoStack.sublist(0, state.undoStack.length - 1);

    if (item is InkStroke) {
      state = state.copyWith(
        inkStrokes: [...state.inkStrokes, item],
        undoStack: updatedUndo,
        isDirty: true,
        pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
      );
      _scheduleAutoSave();
    } else if (item is PdfAnnotation) {
      state = state.copyWith(
        annotations: [...state.annotations, item],
        undoStack: updatedUndo,
        isDirty: true,
        pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
      );
      _scheduleAutoSave();
    }
  }

  void clearPage(int pageNumber) {
    final filteredAnnots = state.annotations.where((a) => a.pageNumber != pageNumber).toList();
    final filteredStrokes = state.inkStrokes.where((s) => s.pageNumber != pageNumber).toList();
    state = state.copyWith(
      annotations: filteredAnnots,
      inkStrokes: filteredStrokes,
      isDirty: true,
      pdfSyncStatus: state.isReadOnly ? PdfSyncStatus.error : PdfSyncStatus.draftOnly,
    );
    _scheduleAutoSave();
  }
}

final annotationProvider = StateNotifierProvider<AnnotationNotifier, AnnotationState>((ref) {
  return AnnotationNotifier();
});
