import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../domain/models/pdf_annotation.dart';
import '../../../drawing_engine/domain/models/brush_type.dart';
import '../../../drawing_engine/domain/models/ink_point.dart';

/// حالة نظام الإضافات والرسم الحبري الحالي
class AnnotationState {
  final AnnotationType? activeTool;
  final BrushType activeBrush;
  final Color activeColor;
  final double activeOpacity;
  final AnnotationBlendMode activeBlendMode;
  final double strokeSizeMultiplier;
  final bool drawWithFinger; // false = القلم للرسم والإصبع للتمرير والزوم تلقائياً
  final List<PdfAnnotation> annotations;
  final List<InkStroke> inkStrokes;
  final List<dynamic> undoStack; // يحمل كائنات PdfAnnotation أو InkStroke بالتسلسل

  const AnnotationState({
    this.activeTool = AnnotationType.fountainPen,
    this.activeBrush = BrushType.fountainPen,
    this.activeColor = const Color(0xFFFFEB3B), // أصفر نيون افتراضي
    this.activeOpacity = 1.0,
    this.activeBlendMode = AnnotationBlendMode.multiply,
    this.strokeSizeMultiplier = 1.0,
    this.drawWithFinger = false,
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
    AnnotationType? activeTool,
    bool clearActiveTool = false,
    BrushType? activeBrush,
    Color? activeColor,
    double? activeOpacity,
    AnnotationBlendMode? activeBlendMode,
    double? strokeSizeMultiplier,
    bool? drawWithFinger,
    List<PdfAnnotation>? annotations,
    List<InkStroke>? inkStrokes,
    List<dynamic>? undoStack,
  }) {
    return AnnotationState(
      activeTool: clearActiveTool ? null : (activeTool ?? this.activeTool),
      activeBrush: activeBrush ?? this.activeBrush,
      activeColor: activeColor ?? this.activeColor,
      activeOpacity: activeOpacity ?? this.activeOpacity,
      activeBlendMode: activeBlendMode ?? this.activeBlendMode,
      strokeSizeMultiplier: strokeSizeMultiplier ?? this.strokeSizeMultiplier,
      drawWithFinger: drawWithFinger ?? this.drawWithFinger,
      annotations: annotations ?? this.annotations,
      inkStrokes: inkStrokes ?? this.inkStrokes,
      undoStack: undoStack ?? this.undoStack,
    );
  }
}

/// متحكم إدارة الإضافات والفرش والرسم بالقلم الرقمي
class AnnotationNotifier extends StateNotifier<AnnotationState> {
  AnnotationNotifier() : super(const AnnotationState());

  void selectTool(AnnotationType? tool) {
    if (state.activeTool == tool) {
      state = state.copyWith(clearActiveTool: true);
    } else {
      // مزامنة الفرشاة النشطة بحسب الأداة المختارة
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

  /// إضافة تعليق أو شكل هندسي جديد
  void addAnnotation(PdfAnnotation annotation) {
    final updatedList = [...state.annotations, annotation];
    state = state.copyWith(
      annotations: updatedList,
      undoStack: [],
    );
  }

  /// إضافة ضربة حبر جديدة من القلم الرقمي
  void addInkStroke(InkStroke stroke) {
    final updatedList = [...state.inkStrokes, stroke];
    state = state.copyWith(
      inkStrokes: updatedList,
      undoStack: [],
    );
  }

  /// تشغيل الممحاة لحذف أي ضربة حبر تتقاطع مع نقطة اللمس (في فضاء إحداثيات الـ PDF)
  bool eraseAtPoint(Offset pdfPoint, int pageNumber, {double threshold = 18.0}) {
    final originalCount = state.inkStrokes.length;
    final remainingStrokes = state.inkStrokes.where((stroke) {
      if (stroke.pageNumber != pageNumber) return true;
      return !stroke.intersectsWithPoint(pdfPoint, threshold);
    }).toList();

    if (remainingStrokes.length != originalCount) {
      state = state.copyWith(inkStrokes: remainingStrokes);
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
      );
    } else if (state.annotations.isNotEmpty) {
      final lastAnnot = state.annotations.last;
      final updatedList = state.annotations.sublist(0, state.annotations.length - 1);
      state = state.copyWith(
        annotations: updatedList,
        undoStack: [...state.undoStack, lastAnnot],
      );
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
      );
    } else if (item is PdfAnnotation) {
      state = state.copyWith(
        annotations: [...state.annotations, item],
        undoStack: updatedUndo,
      );
    }
  }

  void clearPage(int pageNumber) {
    final filteredAnnots = state.annotations.where((a) => a.pageNumber != pageNumber).toList();
    final filteredStrokes = state.inkStrokes.where((s) => s.pageNumber != pageNumber).toList();
    state = state.copyWith(
      annotations: filteredAnnots,
      inkStrokes: filteredStrokes,
    );
  }
}

final annotationProvider = StateNotifierProvider<AnnotationNotifier, AnnotationState>((ref) {
  return AnnotationNotifier();
});
