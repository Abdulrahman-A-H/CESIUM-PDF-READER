import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:power_pdf_reader/features/annotations/domain/models/pdf_annotation.dart';
import 'package:power_pdf_reader/features/annotations/presentation/controllers/annotation_controller.dart';
import 'package:power_pdf_reader/features/annotations/presentation/widgets/blend_mode_selector_dialog.dart';
import 'animated_tool_item.dart';

/// شريط الأدوات المركّز أسفل الشاشة مع لوحات خيارات منبثقة لكل أداة
class DockedAnnotationToolbar extends ConsumerWidget {
  const DockedAnnotationToolbar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(annotationProvider);
    final notifier = ref.read(annotationProvider.notifier);
    final openPanel = ref.watch(openToolPanelProvider);

    void toggleToolWithPanel(AnnotationType tool) {
      if (state.activeTool != tool) {
        notifier.selectTool(tool);
        ref.read(openToolPanelProvider.notifier).state = tool;
      } else {
        ref.read(openToolPanelProvider.notifier).state =
            openPanel == tool ? null : tool;
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // لوحة خيارات الأداة المنبثقة فوق الشريط مباشرة
        if (openPanel == AnnotationType.ballpoint)
          _PenOptionsPanel(
            color: state.penColor,
            thickness: state.penThickness,
            onColorChanged: notifier.setPenColor,
            onThicknessChanged: notifier.setPenThickness,
            onClose: () => ref.read(openToolPanelProvider.notifier).state = null,
          )
        else if (openPanel == AnnotationType.highlightRect)
          _HighlighterOptionsPanel(
            color: state.highlighterColor,
            opacity: state.highlighterOpacity,
            blendMode: state.activeBlendMode,
            onColorChanged: notifier.setHighlighterColor,
            onOpacityChanged: notifier.setHighlighterOpacity,
            onBlendModeChanged: notifier.setBlendMode,
            onClose: () => ref.read(openToolPanelProvider.notifier).state = null,
          ),

        // الشريط الرئيسي النظيف (صف واحد مركّز)
        Container(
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
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // 1. التصفح وتحديد النص بالإصبع (مع استمرار عمل القلم تلقائياً)
                    AnimatedToolItem(
                      icon: Icons.pan_tool_outlined,
                      tooltip: 'تصفح وتحديد النص بالإصبع (والكتابة بالستايلس تلقائياً)',
                      isSelected: !state.isDrawingActive,
                      activeColor: const Color(0xFF2979FF),
                      onTap: () {
                        ref.read(openToolPanelProvider.notifier).state = null;
                        notifier.selectTool(null);
                      },
                    ),
                    const SizedBox(width: 10),

                    // 2. التظليل المستطيل مع أوضاع المزج (Rectangle Highlighter)
                    _ToolBadgeButton(
                      icon: Icons.highlight_alt_rounded,
                      label: 'تظليل',
                      badgeColor: state.highlighterColor,
                      subLabel: state.activeBlendMode.name.toUpperCase(),
                      isSelected: state.activeTool == AnnotationType.highlightRect,
                      isPanelOpen: openPanel == AnnotationType.highlightRect,
                      onTap: () => toggleToolWithPanel(AnnotationType.highlightRect),
                    ),
                    const SizedBox(width: 10),

                    // 3. القلم العادي فائق الاستجابة (Zero-Latency Pen)
                    _ToolBadgeButton(
                      icon: Icons.edit_rounded,
                      label: 'قلم',
                      badgeColor: state.penColor,
                      subLabel: state.penThickness.toStringAsFixed(1),
                      isSelected: state.activeTool == AnnotationType.ballpoint,
                      isPanelOpen: openPanel == AnnotationType.ballpoint,
                      onTap: () => toggleToolWithPanel(AnnotationType.ballpoint),
                    ),
                    const SizedBox(width: 10),

                    // 4. أداة التحديد الحر منخفضة الكمون (Zero-Latency Lasso)
                    AnimatedToolItem(
                      icon: Icons.gesture_rounded,
                      tooltip: 'تحديد حر (Lasso)',
                      isSelected: state.activeTool == AnnotationType.lasso,
                      activeColor: const Color(0xFF2979FF),
                      onTap: () {
                        ref.read(openToolPanelProvider.notifier).state = null;
                        notifier.selectTool(AnnotationType.lasso);
                      },
                    ),

                    const SizedBox(width: 12),
                    Container(height: 24, width: 1, color: Colors.white12),
                    const SizedBox(width: 12),

                    // تبديل الرسم بالإصبع (مغلق افتراضياً: الإصبع للتمرير والزوم والستايلس للكتابة)
                    AnimatedToolItem(
                      icon: Icons.touch_app_rounded,
                      tooltip: state.drawWithFinger
                          ? 'الرسم بالإصبع مفعّل'
                          : 'فصل تلقائي: الإصبع للتمرير والزوم، والقلم للكتابة',
                      isSelected: state.drawWithFinger,
                      activeColor: const Color(0xFF00E676),
                      onTap: notifier.toggleFingerDrawing,
                    ),

                    const SizedBox(width: 8),

                    // تراجع / إعادة
                    IconButton(
                      icon: const Icon(Icons.undo_rounded, size: 20),
                      tooltip: 'تراجع',
                      color: state.canUndo ? Colors.white : Colors.white24,
                      onPressed: state.canUndo ? notifier.undo : null,
                    ),
                    IconButton(
                      icon: const Icon(Icons.redo_rounded, size: 20),
                      tooltip: 'إعادة',
                      color: state.canRedo ? Colors.white : Colors.white24,
                      onPressed: state.canRedo ? notifier.redo : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ToolBadgeButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subLabel;
  final Color badgeColor;
  final bool isSelected;
  final bool isPanelOpen;
  final VoidCallback onTap;

  const _ToolBadgeButton({
    required this.icon,
    required this.label,
    required this.subLabel,
    required this.badgeColor,
    required this.isSelected,
    required this.isPanelOpen,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected
              ? badgeColor.withOpacity(0.18)
              : Colors.white.withOpacity(0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? badgeColor.withOpacity(0.9)
                : Colors.white.withOpacity(0.08),
            width: 1.4,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 19,
              color: isSelected ? badgeColor : Colors.white70,
            ),
            const SizedBox(width: 6),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: isSelected ? Colors.white : Colors.white70,
                  ),
                ),
                Text(
                  subLabel,
                  style: TextStyle(
                    fontSize: 9,
                    color: isSelected ? badgeColor : Colors.white38,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(width: 4),
            Icon(
              isPanelOpen
                  ? Icons.keyboard_arrow_down_rounded
                  : Icons.keyboard_arrow_up_rounded,
              size: 16,
              color: isSelected ? Colors.white70 : Colors.white38,
            ),
          ],
        ),
      ),
    );
  }
}

/// لوحة خيارات القلم العادي (اللون + السُمك + معاينة حية)
class _PenOptionsPanel extends StatelessWidget {
  final Color color;
  final double thickness;
  final ValueChanged<Color> onColorChanged;
  final ValueChanged<double> onThicknessChanged;
  final VoidCallback onClose;

  static const _quickColors = [
    Color(0xFF1E88E5), // أزرق ملكي
    Color(0xFF111111), // أسود
    Color(0xFFE53935), // أحمر
    Color(0xFF2E7D32), // أخضر
    Color(0xFF8E24AA), // بنفسجي
    Color(0xFFFFFFFF), // أبيض
  ];

  static const _quickSizes = [1.5, 2.5, 4.5, 7.5];

  const _PenOptionsPanel({
    required this.color,
    required this.thickness,
    required this.onColorChanged,
    required this.onThicknessChanged,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF252525),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withOpacity(0.12)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.45),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // العنوان والمعاينة الحية
          Row(
            children: [
              const Icon(Icons.edit_rounded, size: 16, color: Colors.amber),
              const SizedBox(width: 6),
              const Text(
                'إعدادات القلم',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  height: thickness.clamp(1.0, 12.0).toDouble(),
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${thickness.toStringAsFixed(1)} pt',
                style: const TextStyle(fontSize: 11, color: Colors.white70),
              ),
              const SizedBox(width: 4),
              InkWell(
                onTap: onClose,
                borderRadius: BorderRadius.circular(12),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.close_rounded, size: 18, color: Colors.white54),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // الألوان + عجلة الألوان الكاملة
          Row(
            children: [
              _ColorWheelTrigger(
                selectedColor: color,
                onColorChanged: onColorChanged,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _quickColors.map((c) {
                      final isSel = c.value == color.value;
                      return GestureDetector(
                        onTap: () => onColorChanged(c),
                        child: Container(
                          margin: const EdgeInsets.only(left: 10),
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                            border: isSel
                                ? Border.all(color: Colors.amber, width: 2.5)
                                : Border.all(color: Colors.white24, width: 1.2),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // مقاسات سريعة + شريط السُمك الدقيق
          Row(
            children: [
              ..._quickSizes.map((sz) {
                final isSel = (thickness - sz).abs() < 0.25;
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: InkWell(
                    onTap: () => onThicknessChanged(sz),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isSel
                            ? Colors.amber.withOpacity(0.22)
                            : Colors.white.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSel ? Colors.amber : Colors.white12,
                        ),
                      ),
                      child: Container(
                        width: (sz * 1.8).clamp(3.0, 16.0).toDouble(),
                        height: (sz * 1.8).clamp(3.0, 16.0).toDouble(),
                        decoration: BoxDecoration(
                          color: isSel ? Colors.amber : Colors.white70,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                );
              }),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  ),
                  child: Slider(
                    value: thickness.clamp(0.8, 12.0).toDouble(),
                    min: 0.8,
                    max: 12.0,
                    activeColor: color == const Color(0xFF111111) ? Colors.amber : color,
                    inactiveColor: Colors.white24,
                    onChanged: onThicknessChanged,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// لوحة خيارات التظليل المستطيل (اللون + Blend Mode + الشفافية)
class _HighlighterOptionsPanel extends StatelessWidget {
  final Color color;
  final double opacity;
  final AnnotationBlendMode blendMode;
  final ValueChanged<Color> onColorChanged;
  final ValueChanged<double> onOpacityChanged;
  final ValueChanged<AnnotationBlendMode> onBlendModeChanged;
  final VoidCallback onClose;

  static const _highlighterColors = [
    Color(0xFFFFEB3B), // أصفر
    Color(0xFF00E676), // أخضر نيون
    Color(0xFF00E5FF), // سماوي
    Color(0xFFFF4081), // وردي
    Color(0xFFFF9100), // برتقالي
  ];

  const _HighlighterOptionsPanel({
    required this.color,
    required this.opacity,
    required this.blendMode,
    required this.onColorChanged,
    required this.onOpacityChanged,
    required this.onBlendModeChanged,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF252525),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withOpacity(0.12)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.45),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.highlight_alt_rounded, size: 16, color: color),
              const SizedBox(width: 6),
              const Text(
                'التظليل المستطيل',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                icon: const Icon(Icons.info_outline_rounded, size: 17, color: Colors.white54),
                tooltip: 'شرح أوضاع المزج',
                onPressed: () async {
                  final picked = await BlendModeSelectorDialog.show(
                    context,
                    currentMode: blendMode,
                  );
                  if (picked != null) onBlendModeChanged(picked);
                },
              ),
              const SizedBox(width: 10),
              InkWell(
                onTap: onClose,
                borderRadius: BorderRadius.circular(12),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.close_rounded, size: 18, color: Colors.white54),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // ألوان التظليل + عجلة الألوان
          Row(
            children: [
              _ColorWheelTrigger(
                selectedColor: color,
                onColorChanged: onColorChanged,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _highlighterColors.map((c) {
                      final isSel = c.value == color.value;
                      return GestureDetector(
                        onTap: () => onColorChanged(c),
                        child: Container(
                          margin: const EdgeInsets.only(left: 10),
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                            border: isSel
                                ? Border.all(color: Colors.white, width: 2.5)
                                : Border.all(color: Colors.black38, width: 1),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // أوضاع المزج (Blend Modes)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: AnnotationBlendMode.values.map((mode) {
                final isSel = mode == blendMode;
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: ChoiceChip(
                    label: Text(
                      mode.name.toUpperCase(),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: isSel ? Colors.black : Colors.white70,
                      ),
                    ),
                    selected: isSel,
                    selectedColor: Colors.amber,
                    backgroundColor: const Color(0xFF333333),
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => onBlendModeChanged(mode),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 6),

          // شريط الشفافية
          Row(
            children: [
              const Text(
                'الشفافية',
                style: TextStyle(fontSize: 11, color: Colors.white70),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  ),
                  child: Slider(
                    value: opacity.clamp(0.15, 0.95).toDouble(),
                    min: 0.15,
                    max: 0.95,
                    activeColor: color,
                    inactiveColor: Colors.white24,
                    onChanged: onOpacityChanged,
                  ),
                ),
              ),
              Text(
                '${(opacity * 100).round()}%',
                style: const TextStyle(fontSize: 11, color: Colors.white70),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ColorWheelTrigger extends StatelessWidget {
  final Color selectedColor;
  final ValueChanged<Color> onColorChanged;

  const _ColorWheelTrigger({
    required this.selectedColor,
    required this.onColorChanged,
  });

  static const _fullPalette = [
    Color(0xFF000000), Color(0xFF424242), Color(0xFF757575), Color(0xFFBDBDBD), Color(0xFFFFFFFF),
    Color(0xFFD32F2F), Color(0xFFC2185B), Color(0xFF7B1FA2), Color(0xFF512DA8), Color(0xFF303F9F),
    Color(0xFF1976D2), Color(0xFF0288D1), Color(0xFF0097A7), Color(0xFF00796B), Color(0xFF388E3C),
    Color(0xFF689F38), Color(0xFFAFB42B), Color(0xFFFBC02D), Color(0xFFFFA000), Color(0xFFF57C00),
    Color(0xFFE64A19), Color(0xFF5D4037), Color(0xFFFFEB3B), Color(0xFF00E676), Color(0xFF00E5FF),
  ];

  void _open(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.palette_rounded, color: Colors.amber, size: 22),
                    SizedBox(width: 8),
                    Text(
                      'لوحة الألوان الكاملة',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: _fullPalette.map((c) {
                    final isCurrent = c.value == selectedColor.value;
                    return GestureDetector(
                      onTap: () {
                        onColorChanged(c);
                        Navigator.pop(ctx);
                      },
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: isCurrent
                              ? Border.all(color: Colors.white, width: 3)
                              : Border.all(color: Colors.white24, width: 1),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _open(context),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          gradient: const SweepGradient(
            colors: [
              Colors.red,
              Colors.yellow,
              Colors.green,
              Colors.cyan,
              Colors.blue,
              Colors.purple,
              Colors.red,
            ],
          ),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withOpacity(0.6), width: 1.5),
        ),
      ),
    );
  }
}
