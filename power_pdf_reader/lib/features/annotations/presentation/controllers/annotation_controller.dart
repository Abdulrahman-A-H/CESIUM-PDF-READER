import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../domain/models/pdf_annotation.dart';

/// حالة نظام الإضافات والتعليقات الحالية
class AnnotationState {
  final AnnotationType? activeTool;
  final Color activeColor;
  final double activeOpacity;
  final AnnotationBlendMode activeBlendMode;
  final List<PdfAnnotation> annotations;
  final List<PdfAnnotation> undoStack;

  const AnnotationState({
    this.activeTool,
    this.activeColor = const Color(0xFFFFEB3B), // أصفر نيون افتراضي للتظليل
    this.activeOpacity = 0.55,
    this.activeBlendMode = AnnotationBlendMode.multiply,
    this.annotations = const [],
    this.undoStack = const [],
  });

  bool get isDrawingActive => activeTool != null;

  AnnotationState copyWith({
    AnnotationType? activeTool,
    bool clearActiveTool = false,
    Color? activeColor,
    double? activeOpacity,
    AnnotationBlendMode? activeBlendMode,
    List<PdfAnnotation>? annotations,
    List<PdfAnnotation>? undoStack,
  }) {
    return AnnotationState(
      activeTool: clearActiveTool ? null : (activeTool ?? this.activeTool),
      activeColor: activeColor ?? this.activeColor,
      activeOpacity: activeOpacity ?? this.activeOpacity,
      activeBlendMode: activeBlendMode ?? this.activeBlendMode,
      annotations: annotations ?? this.annotations,
      undoStack: undoStack ?? this.undoStack,
    );
  }
}

/// متحكم إدارة الإضافات مع سجل التراجع والتقدم اللانهائي (Undo / Redo)
class AnnotationNotifier extends StateNotifier<AnnotationState> {
  AnnotationNotifier() : super(const AnnotationState());

  void selectTool(AnnotationType? tool) {
    if (state.activeTool == tool) {
      // إلغاء تفعيل الأداة عند النقر عليها مرة أخرى للرجوع لوضع التصفح العادي
      state = state.copyWith(clearActiveTool: true);
    } else {
      state = state.copyWith(activeTool: tool);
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

  /// إضافة تعليق أو شكل جديد وحفظه في السجل
  void addAnnotation(PdfAnnotation annotation) {
    final updatedList = [...state.annotations, annotation];
    // عند إضافة عنصر جديد، يتم مسح سجل التقدم (Redo stack)
    state = state.copyWith(
      annotations: updatedList,
      undoStack: [],
    );
  }

  /// التراجع عن آخر إضافة (Undo)
  void undo() {
    if (state.annotations.isEmpty) return;

    final lastAnnotation = state.annotations.last;
    final updatedList = state.annotations.sublist(0, state.annotations.length - 1);
    final updatedUndoStack = [...state.undoStack, lastAnnotation];

    state = state.copyWith(
      annotations: updatedList,
      undoStack: updatedUndoStack,
    );
  }

  /// إعادة آخر إضافة تم التراجع عنها (Redo)
  void redo() {
    if (state.undoStack.isEmpty) return;

    final restoredAnnotation = state.undoStack.last;
    final updatedUndoStack = state.undoStack.sublist(0, state.undoStack.length - 1);
    final updatedList = [...state.annotations, restoredAnnotation];

    state = state.copyWith(
      annotations: updatedList,
      undoStack: updatedUndoStack,
    );
  }

  /// تصفية إضافات صفحة معينة
  void clearPage(int pageNumber) {
    final filtered = state.annotations.where((a) => a.pageNumber != pageNumber).toList();
    state = state.copyWith(annotations: filtered);
  }
}

final annotationProvider = StateNotifierProvider<AnnotationNotifier, AnnotationState>((ref) {
  return AnnotationNotifier();
});
