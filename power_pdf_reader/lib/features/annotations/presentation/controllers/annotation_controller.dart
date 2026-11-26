import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/annotation_storage_service.dart';
import '../../data/pdf_incremental_saver.dart';
import '../../domain/models/pdf_annotation.dart';
import '../../../drawing_engine/domain/models/brush_type.dart';
import '../../../drawing_engine/domain/models/ink_point.dart';

/// حالة نظام الإضافات والرسم الحبري الحالي
class AnnotationState {
  final String? currentFilePath;
  final AnnotationType? activeTool;
  final BrushType activeBrush;
  final Color activeColor;
  final double activeOpacity;
  final AnnotationBlendMode activeBlendMode;
  final double strokeSizeMultiplier;
  final bool drawWithFinger; // false = القلم للرسم والإصبع للتمرير والزوم تلقائياً
  final bool isSaving;
  final bool isDirty;
  final DateTime? lastSavedAt;
  final List<PdfAnnotation> annotations;
  final List<InkStroke> inkStrokes;
  final List<dynamic> undoStack; // يحمل كائنات PdfAnnotation أو InkStroke بالتسلسل

  const AnnotationState({
    this.currentFilePath,
    this.activeTool = AnnotationType.fountainPen,
    this.activeBrush = BrushType.fountainPen,
    this.activeColor = const Color(0xFFFFEB3B), // أصفر نيون افتراضي
    this.activeOpacity = 1.0,
    this.activeBlendMode = AnnotationBlendMode.multiply,
    this.strokeSizeMultiplier = 1.0,
    this.drawWithFinger = false,
    this.isSaving = false,
    this.isDirty = false,
    this.lastSavedAt,
    this.annotations = const [],
    this.inkStrokes = const [],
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
    DateTime? lastSavedAt,
    List<PdfAnnotation>? annotations,
    List<InkStroke>? inkStrokes,
    List<dynamic>? undoStack,
  }) {
    return AnnotationState(
      currentFilePath: clearFilePath ? null : (currentFilePath ?? this.currentFilePath),
      activeTool: clearActiveTool ? null : (activeTool ?? this.activeTool),
      activeBrush: activeBrush ?? this.activeBrush,
      activeColor: activeColor ?? this.activeColor,
      activeOpacity: activeOpacity ?? this.activeOpacity,
      activeBlendMode: activeBlendMode ?? this.activeBlendMode,
      strokeSizeMultiplier: strokeSizeMultiplier ?? this.strokeSizeMultiplier,
      drawWithFinger: drawWithFinger ?? this.drawWithFinger,
      isSaving: isSaving ?? this.isSaving,
      isDirty: isDirty ?? this.isDirty,
      lastSavedAt: lastSavedAt ?? this.lastSavedAt,
      annotations: annotations ?? this.annotations,
      inkStrokes: inkStrokes ?? this.inkStrokes,
      undoStack: undoStack ?? this.undoStack,
    );
  }
}

/// متحكم إدارة الإضافات والفرش مع الحفظ التلقائي الفوري لكل ملف على حدة
class AnnotationNotifier extends StateNotifier<AnnotationState> {
  Timer? _autoSaveTimer;

  AnnotationNotifier() : super(const AnnotationState());

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    super.dispose();
  }

  /// تحميل تعديلات ملف معين فور فتحه ومنع تسرب تعديلات ملفات أخرى إليه
  Future<void> loadForFile(String filePath) async {
    _autoSaveTimer?.cancel();
    state = state.copyWith(
      currentFilePath: filePath,
      annotations: const [],
      inkStrokes: const [],
      undoStack: const [],
      isDirty: false,
      isSaving: false,
    );

    final loaded = await AnnotationStorageService.loadForFile(filePath);
    if (!mounted || state.currentFilePath != filePath) return;

    state = state.copyWith(
      annotations: loaded.annotations,
      inkStrokes: loaded.inkStrokes,
      isDirty: false,
    );
  }

  /// جدولة حفظ تلقائي سريع بعد 350ms من آخر تعديل
  void _scheduleAutoSave() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(milliseconds: 350), () {
      flushAutoSave(syncToPdf: false);
    });
  }

  /// تنفيذ الحفظ الفوري للتعديلات (ومزامنتها داخل الـ PDF عند الخروج أو الخلفية)
  Future<void> flushAutoSave({bool syncToPdf = false}) async {
    _autoSaveTimer?.cancel();
    final path = state.currentFilePath;
    if (path == null) return;
    if (!state.isDirty && !syncToPdf) return;
    if (state.annotations.isEmpty && state.inkStrokes.isEmpty && !state.isDirty) return;

    state = state.copyWith(isSaving: true);

    final savedLocal = await AnnotationStorageService.saveForFile(
      pdfPath: path,
      annotations: state.annotations,
      inkStrokes: state.inkStrokes,
    );

    if (syncToPdf && (state.annotations.isNotEmpty || state.inkStrokes.isNotEmpty)) {
      await PdfIncrementalSaver.saveIncrementalAnnotations(
        filePath: path,
        newAnnotations: state.annotations,
        newInkStrokes: state.inkStrokes,
      );
    }

    if (!mounted) return;
    state = state.copyWith(
      isSaving: false,
      isDirty: savedLocal ? false : state.isDirty,
      lastSavedAt: savedLocal ? DateTime.now() : state.lastSavedAt,
    );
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

  /// إضافة تعليق أو شكل هندسي جديد مع تفعيل الحفظ التلقائي
  void addAnnotation(PdfAnnotation annotation) {
    final updatedList = [...state.annotations, annotation];
    state = state.copyWith(
      annotations: updatedList,
      undoStack: [],
      isDirty: true,
    );
    _scheduleAutoSave();
  }

  /// إضافة ضربة حبر جديدة من القلم الرقمي مع تفعيل الحفظ التلقائي
  void addInkStroke(InkStroke stroke) {
    final updatedList = [...state.inkStrokes, stroke];
    state = state.copyWith(
      inkStrokes: updatedList,
      undoStack: [],
      isDirty: true,
    );
    _scheduleAutoSave();
  }

  /// تشغيل الممحاة لحذف أي ضربة حبر تتقاطع مع نقطة اللمس (في فضاء إحداثيات الـ PDF)
  bool eraseAtPoint(Offset pdfPoint, int pageNumber, {double threshold = 18.0}) {
    final originalCount = state.inkStrokes.length;
    final remainingStrokes = state.inkStrokes.where((stroke) {
      if (stroke.pageNumber != pageNumber) return true;
      return !stroke.intersectsWithPoint(pdfPoint, threshold);
    }).toList();

    if (remainingStrokes.length != originalCount) {
      state = state.copyWith(inkStrokes: remainingStrokes, isDirty: true);
      _scheduleAutoSave();
      return true;
    }
    return false;
  }

  /// التراجع عن آخر عنصر (Undo)
  void undo() {
    if (state.inkStrokes.isNotEmpty) {
      final lastStroke = state.inkStrokes.last;
      final updatedList = state.inkStrokes.sublist(0, state.inkStrokes.length - 1);
      state = state.copyWith(
        inkStrokes: updatedList,
        undoStack: [...state.undoStack, lastStroke],
        isDirty: true,
      );
      _scheduleAutoSave();
    } else if (state.annotations.isNotEmpty) {
      final lastAnnot = state.annotations.last;
      final updatedList = state.annotations.sublist(0, state.annotations.length - 1);
      state = state.copyWith(
        annotations: updatedList,
        undoStack: [...state.undoStack, lastAnnot],
        isDirty: true,
      );
      _scheduleAutoSave();
    }
  }

  /// إعادة آخر عنصر تم التراجع عنه (Redo)
  void redo() {
    if (state.undoStack.isEmpty) return;

    final item = state.undoStack.last;
    final updatedUndo = state.undoStack.sublist(0, state.undoStack.length - 1);

    if (item is InkStroke) {
      state = state.copyWith(
        inkStrokes: [...state.inkStrokes, item],
        undoStack: updatedUndo,
        isDirty: true,
      );
      _scheduleAutoSave();
    } else if (item is PdfAnnotation) {
      state = state.copyWith(
        annotations: [...state.annotations, item],
        undoStack: updatedUndo,
        isDirty: true,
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
    );
    _scheduleAutoSave();
  }
}

final annotationProvider = StateNotifierProvider<AnnotationNotifier, AnnotationState>((ref) {
  return AnnotationNotifier();
});
