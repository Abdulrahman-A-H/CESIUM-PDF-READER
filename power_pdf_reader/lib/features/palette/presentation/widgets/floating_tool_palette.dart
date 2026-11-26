import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:power_pdf_reader/features/annotations/domain/models/pdf_annotation.dart';
import 'package:power_pdf_reader/features/annotations/presentation/controllers/annotation_controller.dart';
import 'package:power_pdf_reader/features/annotations/presentation/widgets/blend_mode_selector_dialog.dart';
import 'animated_tool_item.dart';
import 'color_palette_picker.dart';

/// لوحة الأدوات العائمة المجسمة الفخمة المستوحاة من آبل (The Skeuomorphic Floating Palette)
/// الخصائص:
/// 1. تصميم مستطيل بحواف دائرية ناعمة ولون رمادي داكن (#393939).
/// 2. قابلة للسحب الحر والتموضع في أي مكان على الشاشة (Draggable).
/// 3. ميزة الانكماش الكامل (Palette Shrinkage) للتقلص إلى زر عائم صغير والتوسع بلمسة واحدة.
/// 4. بروز فيزيائي ناعم للأدوات المختارة (-12px Y-pop) بحركة نابضة.
/// 5. عجلة الألوان و4 ألوان سريعة تتغير تلقائياً حسب الأداة.
/// 6. أزرار التراجع والإعادة وأداة التحديد الحر ومفتاح الـ BlendMode المباشر.
class FloatingToolPalette extends ConsumerStatefulWidget {
  const FloatingToolPalette({super.key});

  @override
  ConsumerState<FloatingToolPalette> createState() => _FloatingToolPaletteState();
}

class _FloatingToolPaletteState extends ConsumerState<FloatingToolPalette> with SingleTickerProviderStateMixin {
  Offset _position = const Offset(20, 580);
  bool _isCollapsed = false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(annotationProvider);
    final notifier = ref.read(annotationProvider.notifier);
    final screenSize = MediaQuery.of(context).size;

    return Positioned(
      left: _position.dx.clamp(10.0, screenSize.width - (_isCollapsed ? 65.0 : 380.0)),
      top: _position.dy.clamp(60.0, screenSize.height - 110.0),
      child: GestureDetector(
        onPanUpdate: (details) {
          setState(() {
            _position += details.delta;
          });
        },
        child: AnimatedSize(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutBack,
          child: _isCollapsed
              ? _buildCollapsedPill(state, notifier)
              : _buildExpandedPalette(context, state, notifier),
        ),
      ),
    );
  }

  /// الحالة المنكمشة (The Collapsed FAB / Pill)
  Widget _buildCollapsedPill(AnnotationState state, AnnotationNotifier notifier) {
    return Container(
      width: 54,
      height: 54,
      decoration: BoxDecoration(
        color: const Color(0xFF393939),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withOpacity(0.18), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.5),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(28),
          onTap: () => setState(() => _isCollapsed = false),
          child: Icon(
            state.activeTool != null ? Icons.edit_rounded : Icons.palette_rounded,
            color: state.activeTool != null ? Colors.amber : Colors.white,
            size: 24,
          ),
        ),
      ),
    );
  }

  /// الحالة الكاملة الموسعة للوحة الأدوات (The Expanded Palette)
  Widget _buildExpandedPalette(
    BuildContext context,
    AnnotationState state,
    AnnotationNotifier notifier,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF393939).withOpacity(0.96),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withOpacity(0.14), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.5),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // مقبض السحب (Drag Handle)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(Icons.drag_indicator_rounded, color: Colors.white.withOpacity(0.35), size: 18),
            ),

            // أداة اليد / التصفح
            AnimatedToolItem(
              icon: Icons.pan_tool_outlined,
              tooltip: 'تصفح وتكبير',
              isSelected: !state.isDrawingActive,
              activeColor: const Color(0xFF2979FF),
              onTap: () => notifier.selectTool(null),
            ),

            const SizedBox(width: 4),

            // قلم الحبر السائل (Fountain Pen)
            AnimatedToolItem(
              icon: Icons.edit_rounded,
              tooltip: 'قلم حبر سائل (Fountain Pen)',
              isSelected: state.activeTool == AnnotationType.fountainPen,
              activeColor: Colors.amber,
              onTap: () => notifier.selectTool(AnnotationType.fountainPen),
            ),

            const SizedBox(width: 4),

            // قلم الرصاص (Graphite Pencil)
            AnimatedToolItem(
              icon: Icons.draw_rounded,
              tooltip: 'قلم رصاص (Pencil)',
              isSelected: state.activeTool == AnnotationType.pencil,
              activeColor: Colors.amber,
              onTap: () => notifier.selectTool(AnnotationType.pencil),
            ),

            const SizedBox(width: 4),

            // قلم التظليل المشطوف (Chisel Highlighter)
            AnimatedToolItem(
              icon: Icons.brush_rounded,
              tooltip: 'تظليل حر مشطوف',
              isSelected: state.activeTool == AnnotationType.chiselHighlighter,
              activeColor: Colors.amber,
              onTap: () => notifier.selectTool(AnnotationType.chiselHighlighter),
            ),

            const SizedBox(width: 4),

            // أداة التظليل المستطيل (Rectangular Area Highlighter)
            AnimatedToolItem(
              icon: Icons.highlight_alt_rounded,
              tooltip: 'تظليل مستطيل (Multiply)',
              isSelected: state.activeTool == AnnotationType.highlightRect,
              activeColor: Colors.amber,
              onTap: () => notifier.selectTool(AnnotationType.highlightRect),
            ),

            const SizedBox(width: 4),

            // أداة الصندوق (Box Tool)
            AnimatedToolItem(
              icon: Icons.crop_square_rounded,
              tooltip: 'صندوق هندسي (Box)',
              isSelected: state.activeTool == AnnotationType.boxShape,
              activeColor: const Color(0xFF2979FF),
              onTap: () => notifier.selectTool(AnnotationType.boxShape),
            ),

            const SizedBox(width: 4),

            // الممحاة الذكية (Eraser)
            AnimatedToolItem(
              icon: Icons.auto_fix_high_rounded,
              tooltip: 'ممحاة ذكية',
              isSelected: state.activeTool == AnnotationType.eraser,
              activeColor: Colors.redAccent,
              onTap: () => notifier.selectTool(AnnotationType.eraser),
            ),

            const SizedBox(width: 4),

            // زر السماح بالرسم بالإصبع (مغلق افتراضياً لتفريق القلم عن اليد تلقائياً)
            AnimatedToolItem(
              icon: Icons.touch_app_rounded,
              tooltip: state.drawWithFinger
                  ? 'الرسم بالإصبع مفعّل'
                  : 'وضع القلم فقط (الإصبع للتمرير والزوم)',
              isSelected: state.drawWithFinger,
              activeColor: const Color(0xFF00E676),
              onTap: notifier.toggleFingerDrawing,
            ),

            const SizedBox(width: 8),
            Container(height: 26, width: 1.2, color: Colors.white24),
            const SizedBox(width: 8),

            // زر اختيار وضع المزج المباشر (Blend Mode Button)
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
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white.withOpacity(0.12)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.layers_rounded, size: 14, color: Colors.amber),
                    const SizedBox(width: 4),
                    Text(
                      state.activeBlendMode.name.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(width: 8),
            Container(height: 26, width: 1.2, color: Colors.white24),
            const SizedBox(width: 8),

            // لوحة الألوان السريعة وعجلة الألوان
            ColorPalettePicker(
              activeTool: state.activeTool,
              selectedColor: state.activeColor,
              onColorChanged: notifier.setColor,
            ),

            const SizedBox(width: 8),
            Container(height: 26, width: 1.2, color: Colors.white24),
            const SizedBox(width: 4),

            // زر التراجع (Undo)
            IconButton(
              icon: const Icon(Icons.undo_rounded, size: 19),
              tooltip: 'تراجع',
              padding: const EdgeInsets.all(6),
              constraints: const BoxConstraints(),
              color: (state.annotations.isNotEmpty || state.inkStrokes.isNotEmpty)
                  ? Colors.white
                  : Colors.white24,
              onPressed: (state.annotations.isNotEmpty || state.inkStrokes.isNotEmpty)
                  ? notifier.undo
                  : null,
            ),

            const SizedBox(width: 4),

            // زر الإعادة (Redo)
            IconButton(
              icon: const Icon(Icons.redo_rounded, size: 19),
              tooltip: 'إعادة',
              padding: const EdgeInsets.all(6),
              constraints: const BoxConstraints(),
              color: state.undoStack.isNotEmpty ? Colors.white : Colors.white24,
              onPressed: state.undoStack.isNotEmpty ? notifier.redo : null,
            ),

            const SizedBox(width: 8),

            // زر الانكماش والتصغير (Shrinkage Toggle)
            IconButton(
              icon: const Icon(Icons.close_fullscreen_rounded, size: 17),
              tooltip: 'تصغير اللوحة',
              padding: const EdgeInsets.all(6),
              constraints: const BoxConstraints(),
              color: Colors.white70,
              onPressed: () => setState(() => _isCollapsed = true),
            ),
          ],
        ),
      ),
    );
  }
}
