import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:power_pdf_reader/features/annotations/domain/models/pdf_annotation.dart';
import 'package:power_pdf_reader/features/annotations/presentation/controllers/annotation_controller.dart';
import 'package:power_pdf_reader/features/annotations/presentation/widgets/blend_mode_selector_dialog.dart';
import 'animated_tool_item.dart';
import 'color_palette_picker.dart';

/// شريط الأدوات الثابت الاحترافي (Docked Toolbar)
/// مستقر أسفل الشاشة دون تداخل أو تغطية لمحتوى الـ PDF، مع تقسيم واضح للأدوات والخصائص.
class DockedAnnotationToolbar extends ConsumerWidget {
  const DockedAnnotationToolbar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(annotationProvider);
    final notifier = ref.read(annotationProvider.notifier);

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        border: Border(
          top: BorderSide(color: Colors.white.withOpacity(0.1), width: 1),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.35),
            blurRadius: 12,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // الصف الأول: أدوات الرسم والتحديد والتراجع
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    // أداة التصفح وتحديد النصوص (Hand / Text Select)
                    AnimatedToolItem(
                      icon: Icons.pan_tool_outlined,
                      tooltip: 'تصفح وتحديد النص',
                      isSelected: !state.isDrawingActive,
                      activeColor: const Color(0xFF2979FF),
                      onTap: () => notifier.selectTool(null),
                    ),
                    const SizedBox(width: 6),

                    // قلم الحبر السائل (Fountain Pen)
                    AnimatedToolItem(
                      icon: Icons.edit_rounded,
                      tooltip: 'قلم حبر سائل (Fountain Pen)',
                      isSelected: state.activeTool == AnnotationType.fountainPen,
                      activeColor: Colors.amber,
                      onTap: () => notifier.selectTool(AnnotationType.fountainPen),
                    ),
                    const SizedBox(width: 6),

                    // قلم الرصاص (Graphite Pencil)
                    AnimatedToolItem(
                      icon: Icons.draw_rounded,
                      tooltip: 'قلم رصاص (Pencil)',
                      isSelected: state.activeTool == AnnotationType.pencil,
                      activeColor: Colors.amber,
                      onTap: () => notifier.selectTool(AnnotationType.pencil),
                    ),
                    const SizedBox(width: 6),

                    // قلم التظليل المشطوف (Chisel Highlighter)
                    AnimatedToolItem(
                      icon: Icons.brush_rounded,
                      tooltip: 'تظليل حر مشطوف',
                      isSelected: state.activeTool == AnnotationType.chiselHighlighter,
                      activeColor: Colors.amber,
                      onTap: () => notifier.selectTool(AnnotationType.chiselHighlighter),
                    ),
                    const SizedBox(width: 6),

                    // أداة التظليل المستطيل (Rectangular Area Highlighter)
                    AnimatedToolItem(
                      icon: Icons.highlight_alt_rounded,
                      tooltip: 'تظليل مستطيل (Multiply)',
                      isSelected: state.activeTool == AnnotationType.highlightRect,
                      activeColor: Colors.amber,
                      onTap: () => notifier.selectTool(AnnotationType.highlightRect),
                    ),
                    const SizedBox(width: 6),

                    // أداة الصندوق الهندسي (Box Tool)
                    AnimatedToolItem(
                      icon: Icons.crop_square_rounded,
                      tooltip: 'صندوق هندسي (Box)',
                      isSelected: state.activeTool == AnnotationType.boxShape,
                      activeColor: const Color(0xFF2979FF),
                      onTap: () => notifier.selectTool(AnnotationType.boxShape),
                    ),
                    const SizedBox(width: 6),

                    // الممحاة الذكية (Eraser)
                    AnimatedToolItem(
                      icon: Icons.auto_fix_high_rounded,
                      tooltip: 'ممحاة ذكية',
                      isSelected: state.activeTool == AnnotationType.eraser,
                      activeColor: Colors.redAccent,
                      onTap: () => notifier.selectTool(AnnotationType.eraser),
                    ),

                    const SizedBox(width: 10),
                    Container(height: 24, width: 1, color: Colors.white12),
                    const SizedBox(width: 10),

                    // التبديل الاختياري للرسم بالإصبع (مغلق افتراضياً عند استخدام القلم)
                    AnimatedToolItem(
                      icon: Icons.touch_app_rounded,
                      tooltip: state.drawWithFinger
                          ? 'الرسم بالإصبع مفعّل'
                          : 'وضع القلم فقط (الإصبع للتمرير والزوم)',
                      isSelected: state.drawWithFinger,
                      activeColor: const Color(0xFF00E676),
                      onTap: notifier.toggleFingerDrawing,
                    ),

                    const SizedBox(width: 10),
                    Container(height: 24, width: 1, color: Colors.white12),
                    const SizedBox(width: 6),

                    // زر التراجع (Undo)
                    IconButton(
                      icon: const Icon(Icons.undo_rounded, size: 20),
                      tooltip: 'تراجع',
                      color: (state.annotations.isNotEmpty || state.inkStrokes.isNotEmpty)
                          ? Colors.white
                          : Colors.white24,
                      onPressed: (state.annotations.isNotEmpty || state.inkStrokes.isNotEmpty)
                          ? notifier.undo
                          : null,
                    ),

                    // زر الإعادة (Redo)
                    IconButton(
                      icon: const Icon(Icons.redo_rounded, size: 20),
                      tooltip: 'إعادة',
                      color: state.undoStack.isNotEmpty ? Colors.white : Colors.white24,
                      onPressed: state.undoStack.isNotEmpty ? notifier.redo : null,
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 8),

              // الصف الثاني: وضع المزج (Blend Mode) + الألوان + مقاس الخط
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    // زر اختيار وضع المزج (Blend Mode)
                    InkWell(
                      onTap: () async {
                        final newMode = await BlendModeSelectorDialog.show(
                          context,
                          currentMode: state.activeBlendMode,
                        );
                        if (newMode != null) {
                          notifier.setBlendMode(newMode);
                        }
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2C2C2C),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white.withOpacity(0.12)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.layers_rounded, size: 15, color: Colors.amber),
                            const SizedBox(width: 6),
                            Text(
                              state.activeBlendMode.name.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: Colors.white54),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(width: 12),
                    Container(height: 22, width: 1, color: Colors.white12),
                    const SizedBox(width: 12),

                    // عجلة الألوان و4 ألوان سريعة ذكية
                    ColorPalettePicker(
                      activeTool: state.activeTool,
                      selectedColor: state.activeColor,
                      onColorChanged: notifier.setColor,
                    ),

                    const SizedBox(width: 12),
                    Container(height: 22, width: 1, color: Colors.white12),
                    const SizedBox(width: 10),

                    // أزرار سريعة لسُمك الخط (رفيع / متوسط / عريض)
                    ...[
                      (label: 'S', value: 0.7),
                      (label: 'M', value: 1.0),
                      (label: 'L', value: 1.6),
                    ].map((preset) {
                      final isCurrent = (state.strokeSizeMultiplier - preset.value).abs() < 0.05;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: InkWell(
                          onTap: () => notifier.setStrokeSizeMultiplier(preset.value),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            width: 28,
                            height: 26,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isCurrent ? Colors.amber.withOpacity(0.2) : const Color(0xFF2C2C2C),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isCurrent ? Colors.amber : Colors.white.withOpacity(0.1),
                              ),
                            ),
                            child: Text(
                              preset.label,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: isCurrent ? Colors.amber : Colors.white70,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
