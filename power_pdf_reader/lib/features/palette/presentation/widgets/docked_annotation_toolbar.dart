import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:power_pdf_reader/features/annotations/domain/models/pdf_annotation.dart';
import 'package:power_pdf_reader/features/annotations/presentation/controllers/annotation_controller.dart';
import 'package:power_pdf_reader/features/annotations/presentation/widgets/blend_mode_selector_dialog.dart';
import 'package:power_pdf_reader/features/drawing_engine/domain/models/brush_type.dart';
import 'package:power_pdf_reader/features/drawing_engine/domain/models/ink_point.dart';
import 'package:power_pdf_reader/features/drawing_engine/domain/stroke_generator.dart';
import 'package:power_pdf_reader/features/stamps/data/stamp_storage_service.dart';
import 'package:power_pdf_reader/features/stamps/presentation/controllers/stamp_controller.dart';
import 'package:power_pdf_reader/features/stamps/presentation/stamp_manager_screen.dart';
import 'advanced_color_picker_sheet.dart';
import 'animated_tool_item.dart';

class _QuickAccessColorsState {
  final List<Color> penColors;
  final List<Color> highlighterColors;

  const _QuickAccessColorsState({
    required this.penColors,
    required this.highlighterColors,
  });

  _QuickAccessColorsState copyWith({
    List<Color>? penColors,
    List<Color>? highlighterColors,
  }) {
    return _QuickAccessColorsState(
      penColors: penColors ?? this.penColors,
      highlighterColors: highlighterColors ?? this.highlighterColors,
    );
  }
}

class _QuickAccessColorsNotifier extends StateNotifier<_QuickAccessColorsState> {
  static const _penKey = 'quick_access_pen_colors_v1';
  static const _highlighterKey = 'quick_access_highlighter_colors_v1';

  static const List<Color> _defaultPenColors = [
    Color(0xFF1E88E5),
    Color(0xFF111111),
    Color(0xFFE53935),
    Color(0xFF2E7D32),
    Color(0xFF8E24AA),
    Color(0xFFFFFFFF),
  ];

  static const List<Color> _defaultHighlighterColors = [
    Color(0xFFFFEB3B),
    Color(0xFF00E676),
    Color(0xFF00E5FF),
    Color(0xFFFF4081),
    Color(0xFFFF9100),
  ];

  _QuickAccessColorsNotifier()
      : super(
          const _QuickAccessColorsState(
            penColors: _defaultPenColors,
            highlighterColors: _defaultHighlighterColors,
          ),
        ) {
    _load();
  }

  static String _toHex(Color c) {
    return (c.value & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
  }

  static List<Color>? _parseList(List<String>? raw) {
    if (raw == null) return null;
    return raw
        .map((hex) => int.tryParse(hex, radix: 16))
        .whereType<int>()
        .map((val) => Color(0xFF000000 | val))
        .toList();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedPen = _parseList(prefs.getStringList(_penKey));
      final savedHighlighter = _parseList(prefs.getStringList(_highlighterKey));
      if (!mounted) return;
      if (savedPen != null || savedHighlighter != null) {
        state = state.copyWith(
          penColors: savedPen,
          highlighterColors: savedHighlighter,
        );
      }
    } catch (_) {}
  }

  Future<void> _save(String key, List<Color> colors) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(key, colors.map(_toHex).toList());
    } catch (_) {}
  }

  void addColor({required bool isHighlighter, required Color color}) {
    final normalized = Color(0xFF000000 | (color.value & 0xFFFFFF));
    final current = isHighlighter ? state.highlighterColors : state.penColors;
    if (current.any((c) => c.value == normalized.value)) return;
    final updated = [...current, normalized];
    if (isHighlighter) {
      state = state.copyWith(highlighterColors: updated);
      _save(_highlighterKey, updated);
    } else {
      state = state.copyWith(penColors: updated);
      _save(_penKey, updated);
    }
  }

  void removeColor({required bool isHighlighter, required Color color}) {
    final current = isHighlighter ? state.highlighterColors : state.penColors;
    final updated = current.where((c) => c.value != color.value).toList();
    if (updated.length == current.length) return;
    if (isHighlighter) {
      state = state.copyWith(highlighterColors: updated);
      _save(_highlighterKey, updated);
    } else {
      state = state.copyWith(penColors: updated);
      _save(_penKey, updated);
    }
  }
}

final _quickAccessColorsProvider =
    StateNotifierProvider<_QuickAccessColorsNotifier, _QuickAccessColorsState>(
  (ref) => _QuickAccessColorsNotifier(),
);

/// شريط أدوات عائم ومضغوط مع إمكانية نقله بين أعلى وأسفل الصفحة
class DockedAnnotationToolbar extends ConsumerWidget {
  final bool isAtTop;
  final VoidCallback? onTogglePosition;

  const DockedAnnotationToolbar({
    super.key,
    this.isAtTop = false,
    this.onTogglePosition,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(annotationProvider);
    final notifier = ref.read(annotationProvider.notifier);
    final openPanel = ref.watch(openToolPanelProvider);

    void toggleToolWithPanel(AnnotationType tool) {
      if (state.activeTool != tool) {
        notifier.selectTool(tool);
        ref.read(openToolPanelProvider.notifier).state = null;
      } else {
        ref.read(openToolPanelProvider.notifier).state =
            openPanel == tool ? null : tool;
      }
    }

    Widget? optionsPanel;
    if (openPanel == AnnotationType.ballpoint) {
      optionsPanel = _PenOptionsPanel(
        color: state.penColor,
        thickness: state.penThickness,
        lineStyle: state.penLineStyle,
        dashLength: state.penDashLength,
        dashGap: state.penDashGap,
        onColorChanged: notifier.setPenColor,
        onThicknessChanged: notifier.setPenThickness,
        onLineStyleChanged: notifier.setPenLineStyle,
        onDashLengthChanged: notifier.setPenDashLength,
        onDashGapChanged: notifier.setPenDashGap,
        onClose: () => ref.read(openToolPanelProvider.notifier).state = null,
      );
    } else if (openPanel == AnnotationType.fountainPen) {
      optionsPanel = _FountainPenOptionsPanel(
        color: state.fountainColor,
        thickness: state.fountainThickness,
        sensitivity: state.fountainSensitivity,
        onColorChanged: notifier.setFountainColor,
        onThicknessChanged: notifier.setFountainThickness,
        onSensitivityChanged: notifier.setFountainSensitivity,
        onClose: () => ref.read(openToolPanelProvider.notifier).state = null,
      );
    } else if (openPanel == AnnotationType.line) {
      optionsPanel = _LineOptionsPanel(
        snapMode: state.lineSnapMode,
        alignmentSnapEnabled: state.alignmentSnapEnabled,
        color: state.lineColor,
        thickness: state.lineThickness,
        lineStyle: state.lineStyle,
        dashLength: state.lineDashLength,
        dashGap: state.lineDashGap,
        arrowStart: state.lineArrowStart,
        arrowEnd: state.lineArrowEnd,
        onSnapModeChanged: notifier.setLineSnapMode,
        onAlignmentSnapChanged: notifier.setAlignmentSnapEnabled,
        onColorChanged: notifier.setLineColor,
        onThicknessChanged: notifier.setLineThickness,
        onLineStyleChanged: notifier.setLineStyle,
        onDashLengthChanged: notifier.setLineDashLength,
        onDashGapChanged: notifier.setLineDashGap,
        onArrowStartChanged: notifier.setLineArrowStart,
        onArrowEndChanged: notifier.setLineArrowEnd,
        onClose: () => ref.read(openToolPanelProvider.notifier).state = null,
      );
    } else if (openPanel == AnnotationType.highlightRect) {
      optionsPanel = _HighlighterOptionsPanel(
        color: state.highlighterColor,
        opacity: state.highlighterOpacity,
        blendMode: state.activeBlendMode,
        overlayBoost: state.overlayBoost,
        alignmentSnapEnabled: state.alignmentSnapEnabled,
        onColorChanged: notifier.setHighlighterColor,
        onOpacityChanged: notifier.setHighlighterOpacity,
        onBlendModeChanged: notifier.setBlendMode,
        onOverlayBoostChanged: notifier.setOverlayBoost,
        onAlignmentSnapChanged: notifier.setAlignmentSnapEnabled,
        onClose: () => ref.read(openToolPanelProvider.notifier).state = null,
      );
    } else if (openPanel == AnnotationType.eraser) {
      optionsPanel = _EraserOptionsPanel(
        mode: state.eraserMode,
        size: state.eraserSize,
        onModeChanged: notifier.setEraserMode,
        onSizeChanged: notifier.setEraserSize,
        onClose: () => ref.read(openToolPanelProvider.notifier).state = null,
      );
    } else if (openPanel == AnnotationType.stamp) {
      optionsPanel = _StampPickerPanel(
        onClose: () => ref.read(openToolPanelProvider.notifier).state = null,
      );
    } else if (openPanel == AnnotationType.lasso) {
      optionsPanel = _LassoOptionsPanel(
        alignmentSnapEnabled: state.alignmentSnapEnabled,
        onAlignmentSnapChanged: notifier.setAlignmentSnapEnabled,
        onClose: () => ref.read(openToolPanelProvider.notifier).state = null,
      );
    }

    final bar = Container(
      margin: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E).withOpacity(0.95),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.12), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.35),
            blurRadius: 12,
            offset: Offset(0, isAtTop ? 3 : -3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // 1. وضع اليد: تمرير وتكبير بالإصبع (مع استمرار عمل القلم تلقائياً)
              AnimatedToolItem(
                icon: Icons.pan_tool_outlined,
                tooltip: 'وضع اليد: تمرير وتكبير بالإصبع (والكتابة بالستايلس تلقائياً)',
                isSelected: !state.isDrawingActive,
                activeColor: const Color(0xFF2979FF),
                onTap: () {
                  ref.read(openToolPanelProvider.notifier).state = null;
                  notifier.selectTool(null);
                },
              ),
              const SizedBox(width: 6),

              // 2. التظليل المستطيل مع أوضاع المزج (Rectangle Highlighter)
              _ToolBadgeButton(
                icon: Icons.highlight_alt_rounded,
                label: 'تظليل',
                badgeColor: state.highlighterColor,
                subLabel: state.activeBlendMode.name.toUpperCase(),
                isSelected: state.activeTool == AnnotationType.highlightRect,
                isPanelOpen: openPanel == AnnotationType.highlightRect,
                isAtTop: isAtTop,
                onTap: () => toggleToolWithPanel(AnnotationType.highlightRect),
              ),
              const SizedBox(width: 6),

              // 3. القلم العادي فائق الاستجابة (Zero-Latency Pen)
              _ToolBadgeButton(
                icon: Icons.edit_rounded,
                label: 'قلم',
                badgeColor: state.penColor,
                subLabel: state.penThickness.toStringAsFixed(1),
                isSelected: state.activeTool == AnnotationType.ballpoint,
                isPanelOpen: openPanel == AnnotationType.ballpoint,
                isAtTop: isAtTop,
                onTap: () => toggleToolWithPanel(AnnotationType.ballpoint),
              ),
              const SizedBox(width: 6),

              // 3.2. قلم الحبر السائل بحساسية الضغط (Fountain Pen)
              _ToolBadgeButton(
                iconBuilder: (color, size) => _FountainPenNibIcon(
                  color: color,
                  size: size,
                ),
                label: 'حبر',
                badgeColor: state.fountainColor,
                subLabel: state.fountainThickness.toStringAsFixed(1),
                isSelected: state.activeTool == AnnotationType.fountainPen,
                isPanelOpen: openPanel == AnnotationType.fountainPen,
                isAtTop: isAtTop,
                onTap: () => toggleToolWithPanel(AnnotationType.fountainPen),
              ),
              const SizedBox(width: 6),

              // 3.5. أداة الخط المستقيم المستقلة (90° / 45° / حر)
              _ToolBadgeButton(
                icon: Icons.horizontal_rule_rounded,
                label: 'خط',
                badgeColor: state.lineColor,
                subLabel: switch (state.lineSnapMode) {
                  LineSnapMode.orthogonal => '90°',
                  LineSnapMode.diagonal45 => '45°',
                  LineSnapMode.free => 'FREE',
                },
                isSelected: state.activeTool == AnnotationType.line,
                isPanelOpen: openPanel == AnnotationType.line,
                isAtTop: isAtTop,
                onTap: () => toggleToolWithPanel(AnnotationType.line),
              ),
              const SizedBox(width: 6),

              // 4. أداة الأختام المخصصة (Custom PNG Stamps)
              _ToolBadgeButton(
                icon: Icons.approval_outlined,
                label: 'ختم',
                badgeColor: const Color(0xFF40C4FF),
                subLabel: 'PNG',
                isSelected: state.activeTool == AnnotationType.stamp,
                isPanelOpen: openPanel == AnnotationType.stamp,
                isAtTop: isAtTop,
                onTap: () => toggleToolWithPanel(AnnotationType.stamp),
              ),
              const SizedBox(width: 6),

              // 5. أداة الممحاة (Stroke / Pixel Erasing)
              _ToolBadgeButton(
                iconBuilder: (color, size) => _EraserIcon(
                  color: color,
                  size: size,
                ),
                label: 'ممحاة',
                badgeColor: const Color(0xFFFF7043),
                subLabel: state.eraserMode == EraserMode.stroke
                    ? 'STROKE'
                    : 'PIXEL',
                isSelected: state.activeTool == AnnotationType.eraser,
                isPanelOpen: openPanel == AnnotationType.eraser,
                isAtTop: isAtTop,
                onTap: () => toggleToolWithPanel(AnnotationType.eraser),
              ),
              const SizedBox(width: 6),

              // 5. أداة التحديد الحر منخفضة الكمون (Zero-Latency Lasso)
              AnimatedToolItem(
                icon: Icons.gesture_rounded,
                tooltip: 'تحديد حر (Lasso)',
                isSelected: state.activeTool == AnnotationType.lasso,
                activeColor: const Color(0xFF2979FF),
                onTap: () => toggleToolWithPanel(AnnotationType.lasso),
              ),

              const SizedBox(width: 6),
              Container(height: 20, width: 1, color: Colors.white12),
              const SizedBox(width: 6),

              // تبديل الرسم بالإصبع (مغلق افتراضياً: الإصبع للتمرير والزوم والستايلس للكتابة)
              AnimatedToolItem(
                icon: Icons.touch_app_rounded,
                tooltip: state.drawWithFinger
                    ? 'الرسم بالإصبع مفعّل (أوقفه للتمرير والتكبير بالإصبع)'
                    : 'وضع القلم الذكي: الإصبع للتمرير والتكبير، والقلم للكتابة',
                isSelected: state.drawWithFinger,
                activeColor: const Color(0xFF00E676),
                onTap: notifier.toggleFingerDrawing,
              ),

              const SizedBox(width: 4),

              // تراجع / إعادة مضغوطين
              IconButton(
                icon: const Icon(Icons.undo_rounded, size: 18),
                tooltip: 'تراجع',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                visualDensity: VisualDensity.compact,
                color: state.canUndo ? Colors.white : Colors.white24,
                onPressed: state.canUndo ? notifier.undo : null,
              ),
              IconButton(
                icon: const Icon(Icons.redo_rounded, size: 18),
                tooltip: 'إعادة',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                visualDensity: VisualDensity.compact,
                color: state.canRedo ? Colors.white : Colors.white24,
                onPressed: state.canRedo ? notifier.redo : null,
              ),

              if (onTogglePosition != null) ...[
                const SizedBox(width: 2),
                Container(height: 20, width: 1, color: Colors.white12),
                const SizedBox(width: 2),
                IconButton(
                  icon: Icon(
                    isAtTop
                        ? Icons.vertical_align_bottom_rounded
                        : Icons.vertical_align_top_rounded,
                    size: 18,
                  ),
                  tooltip: isAtTop
                      ? 'نقل الشريط لأسفل الصفحة'
                      : 'نقل الشريط لأعلى الصفحة',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                  visualDensity: VisualDensity.compact,
                  color: Colors.white70,
                  onPressed: onTogglePosition,
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return SafeArea(
      top: isAtTop,
      bottom: !isAtTop,
      child: Padding(
        padding: EdgeInsets.only(top: isAtTop ? 8 : 0, bottom: isAtTop ? 0 : 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: isAtTop
              ? [
                  bar,
                  if (optionsPanel != null) ...[
                    const SizedBox(height: 6),
                    optionsPanel,
                  ],
                ]
              : [
                  if (optionsPanel != null) ...[
                    optionsPanel,
                    const SizedBox(height: 6),
                  ],
                  bar,
                ],
        ),
      ),
    );
  }
}

class _ToolBadgeButton extends StatelessWidget {
  final IconData? icon;
  final Widget Function(Color color, double size)? iconBuilder;
  final String label;
  final String subLabel;
  final Color badgeColor;
  final bool isSelected;
  final bool isPanelOpen;
  final bool isAtTop;
  final VoidCallback onTap;

  const _ToolBadgeButton({
    this.icon,
    this.iconBuilder,
    required this.label,
    required this.subLabel,
    required this.badgeColor,
    required this.isSelected,
    required this.isPanelOpen,
    required this.isAtTop,
    required this.onTap,
  }) : assert(icon != null || iconBuilder != null);

  @override
  Widget build(BuildContext context) {
    final arrowIcon = isAtTop
        ? (isPanelOpen
            ? Icons.keyboard_arrow_up_rounded
            : Icons.keyboard_arrow_down_rounded)
        : (isPanelOpen
            ? Icons.keyboard_arrow_down_rounded
            : Icons.keyboard_arrow_up_rounded);
    final iconColor = isSelected ? badgeColor : Colors.white70;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected
              ? badgeColor.withOpacity(0.18)
              : Colors.white.withOpacity(0.05),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? badgeColor.withOpacity(0.9)
                : Colors.white.withOpacity(0.08),
            width: 1.2,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconBuilder != null
                ? iconBuilder!(iconColor, 17)
                : Icon(
                    icon,
                    size: 17,
                    color: iconColor,
                  ),
            const SizedBox(width: 5),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isSelected ? Colors.white : Colors.white70,
                  ),
                ),
                Text(
                  subLabel,
                  style: TextStyle(
                    fontSize: 8.5,
                    color: isSelected ? badgeColor : Colors.white38,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(width: 2),
            Icon(
              arrowIcon,
              size: 14,
              color: isSelected ? Colors.white70 : Colors.white38,
            ),
          ],
        ),
      ),
    );
  }
}

/// لوحة خيارات الممحاة (الوضع: Stroke / Pixel + المقاس + معاينة حية)
class _EraserOptionsPanel extends StatelessWidget {
  final EraserMode mode;
  final double size;
  final ValueChanged<EraserMode> onModeChanged;
  final ValueChanged<double> onSizeChanged;
  final VoidCallback onClose;

  static const _quickSizes = [10.0, 20.0, 34.0, 50.0];
  static const _accentColor = Color(0xFFFF7043);

  const _EraserOptionsPanel({
    required this.mode,
    required this.size,
    required this.onModeChanged,
    required this.onSizeChanged,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final previewSize = size.clamp(8.0, 26.0).toDouble();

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
              const _EraserIcon(
                size: 16,
                color: _accentColor,
              ),
              const SizedBox(width: 6),
              const Text(
                'إعدادات الممحاة',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              Container(
                width: previewSize,
                height: previewSize,
                decoration: BoxDecoration(
                  color: _accentColor.withOpacity(0.18),
                  shape: BoxShape.circle,
                  border: Border.all(color: _accentColor, width: 1.5),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${size.round()} px',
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

          Row(
            children: [
              ChoiceChip(
                label: Text(
                  'Stroke (خط كامل)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: mode == EraserMode.stroke
                        ? Colors.black
                        : Colors.white70,
                  ),
                ),
                selected: mode == EraserMode.stroke,
                selectedColor: _accentColor,
                backgroundColor: const Color(0xFF333333),
                visualDensity: VisualDensity.compact,
                onSelected: (_) => onModeChanged(EraserMode.stroke),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: Text(
                  'Pixel (جزئي)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: mode == EraserMode.pixel
                        ? Colors.black
                        : Colors.white70,
                  ),
                ),
                selected: mode == EraserMode.pixel,
                selectedColor: _accentColor,
                backgroundColor: const Color(0xFF333333),
                visualDensity: VisualDensity.compact,
                onSelected: (_) => onModeChanged(EraserMode.pixel),
              ),
            ],
          ),
          const SizedBox(height: 10),

          Row(
            children: [
              ..._quickSizes.map((sz) {
                final isSel = (size - sz).abs() < 2.0;
                final dot = (sz * 0.42).clamp(5.0, 20.0).toDouble();
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: InkWell(
                    onTap: () => onSizeChanged(sz),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isSel
                            ? _accentColor.withOpacity(0.22)
                            : Colors.white.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSel ? _accentColor : Colors.white12,
                        ),
                      ),
                      child: Container(
                        width: dot,
                        height: dot,
                        decoration: BoxDecoration(
                          color: isSel
                              ? _accentColor.withOpacity(0.35)
                              : Colors.transparent,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSel ? _accentColor : Colors.white70,
                            width: 1.4,
                          ),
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
                    value: size.clamp(6.0, 64.0).toDouble(),
                    min: 6.0,
                    max: 64.0,
                    activeColor: _accentColor,
                    inactiveColor: Colors.white24,
                    onChanged: onSizeChanged,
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

/// لوحة خيارات أداة الخط المستقيم (إعدادات مستقلة عن القلم: الزوايا + اللون + السُمك + متصل/متقطع)
class _LineOptionsPanel extends ConsumerWidget {
  final LineSnapMode snapMode;
  final bool alignmentSnapEnabled;
  final Color color;
  final double thickness;
  final StrokeLineStyle lineStyle;
  final double dashLength;
  final double dashGap;
  final bool arrowStart;
  final bool arrowEnd;
  final ValueChanged<LineSnapMode> onSnapModeChanged;
  final ValueChanged<bool> onAlignmentSnapChanged;
  final ValueChanged<Color> onColorChanged;
  final ValueChanged<double> onThicknessChanged;
  final ValueChanged<StrokeLineStyle> onLineStyleChanged;
  final ValueChanged<double> onDashLengthChanged;
  final ValueChanged<double> onDashGapChanged;
  final ValueChanged<bool> onArrowStartChanged;
  final ValueChanged<bool> onArrowEndChanged;
  final VoidCallback onClose;

  static const _quickSizes = [1.5, 2.5, 4.5, 7.5];

  const _LineOptionsPanel({
    required this.snapMode,
    required this.alignmentSnapEnabled,
    required this.color,
    required this.thickness,
    required this.lineStyle,
    required this.dashLength,
    required this.dashGap,
    required this.arrowStart,
    required this.arrowEnd,
    required this.onSnapModeChanged,
    required this.onAlignmentSnapChanged,
    required this.onColorChanged,
    required this.onThicknessChanged,
    required this.onLineStyleChanged,
    required this.onDashLengthChanged,
    required this.onDashGapChanged,
    required this.onArrowStartChanged,
    required this.onArrowEndChanged,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quickColors = ref.watch(
      _quickAccessColorsProvider.select((s) => s.penColors),
    );
    final quickNotifier = ref.read(_quickAccessColorsProvider.notifier);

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
              const Icon(Icons.horizontal_rule_rounded, size: 16, color: Colors.amber),
              const SizedBox(width: 6),
              const Text(
                'إعدادات الخط',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 16,
                  child: CustomPaint(
                    painter: _PenLinePreviewPainter(
                      color: color,
                      thickness: thickness.clamp(1.0, 10.0).toDouble(),
                      lineStyle: lineStyle,
                      dashLength: dashLength,
                      dashGap: dashGap,
                      arrowStart: arrowStart,
                      arrowEnd: arrowEnd,
                    ),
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

          // أوضاع تثبيت زاوية الخط (90° افتراضي / 45° / حر) + محاذاة تلقائية
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final entry in const [
                  (LineSnapMode.orthogonal, '90° (أفقي/رأسي)'),
                  (LineSnapMode.diagonal45, '45°'),
                  (LineSnapMode.free, 'حر'),
                ]) ...[
                  ChoiceChip(
                    label: Text(
                      entry.$2,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: snapMode == entry.$1 ? Colors.black : Colors.white70,
                      ),
                    ),
                    selected: snapMode == entry.$1,
                    selectedColor: Colors.amber,
                    backgroundColor: const Color(0xFF333333),
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => onSnapModeChanged(entry.$1),
                  ),
                  const SizedBox(width: 6),
                ],
                FilterChip(
                  avatar: Icon(
                    Icons.align_horizontal_left_rounded,
                    size: 14,
                    color: alignmentSnapEnabled ? Colors.black : Colors.white70,
                  ),
                  label: Text(
                    'محاذاة',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: alignmentSnapEnabled ? Colors.black : Colors.white70,
                    ),
                  ),
                  selected: alignmentSnapEnabled,
                  selectedColor: const Color(0xFF40C4FF),
                  backgroundColor: const Color(0xFF333333),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: onAlignmentSnapChanged,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // الألوان السريعة
          _QuickAccessColorsRow(
            colors: quickColors,
            selectedColor: color,
            selectedBorderColor: Colors.amber,
            isHighlighter: false,
            onColorChanged: onColorChanged,
            onAddColor: (c) {
              quickNotifier.addColor(isHighlighter: false, color: c);
              onColorChanged(c);
            },
            onRemoveColor: (c) {
              quickNotifier.removeColor(isHighlighter: false, color: c);
            },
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
          const SizedBox(height: 8),

          // نمط الخط (متصل / متقطع بحواف دائرية فقط) + رؤوس الأسهم (بداية / نهاية)
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final entry in const [
                (StrokeLineStyle.solid, 'متصل'),
                (StrokeLineStyle.dashed, 'متقطع'),
              ])
                ChoiceChip(
                  label: Text(
                    entry.$2,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: lineStyle == entry.$1 ? Colors.black : Colors.white70,
                    ),
                  ),
                  selected: lineStyle == entry.$1,
                  selectedColor: Colors.amber,
                  backgroundColor: const Color(0xFF333333),
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => onLineStyleChanged(entry.$1),
                ),
              FilterChip(
                label: Text(
                  'سهم بداية',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: arrowStart ? Colors.black : Colors.white70,
                  ),
                ),
                selected: arrowStart,
                selectedColor: Colors.amber,
                checkmarkColor: Colors.black,
                backgroundColor: const Color(0xFF333333),
                visualDensity: VisualDensity.compact,
                onSelected: onArrowStartChanged,
              ),
              FilterChip(
                label: Text(
                  'سهم نهاية',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: arrowEnd ? Colors.black : Colors.white70,
                  ),
                ),
                selected: arrowEnd,
                selectedColor: Colors.amber,
                checkmarkColor: Colors.black,
                backgroundColor: const Color(0xFF333333),
                visualDensity: VisualDensity.compact,
                onSelected: onArrowEndChanged,
              ),
            ],
          ),

          if (lineStyle == StrokeLineStyle.dashed) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const SizedBox(
                  width: 58,
                  child: Text(
                    'طول الشرطة',
                    style: TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                    ),
                    child: Slider(
                      value: dashLength.clamp(2.0, 28.0).toDouble(),
                      min: 2.0,
                      max: 28.0,
                      activeColor: Colors.amber,
                      inactiveColor: Colors.white24,
                      onChanged: onDashLengthChanged,
                    ),
                  ),
                ),
                SizedBox(
                  width: 28,
                  child: Text(
                    '${dashLength.round()}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                const SizedBox(
                  width: 58,
                  child: Text(
                    'المسافة',
                    style: TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                    ),
                    child: Slider(
                      value: dashGap.clamp(2.0, 24.0).toDouble(),
                      min: 2.0,
                      max: 24.0,
                      activeColor: Colors.amber,
                      inactiveColor: Colors.white24,
                      onChanged: onDashGapChanged,
                    ),
                  ),
                ),
                SizedBox(
                  width: 28,
                  child: Text(
                    '${dashGap.round()}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// لوحة خيارات القلم العادي (اللون + السُمك + نمط الخط + معاينة حية)
class _PenOptionsPanel extends ConsumerWidget {
  final Color color;
  final double thickness;
  final StrokeLineStyle lineStyle;
  final double dashLength;
  final double dashGap;
  final ValueChanged<Color> onColorChanged;
  final ValueChanged<double> onThicknessChanged;
  final ValueChanged<StrokeLineStyle> onLineStyleChanged;
  final ValueChanged<double> onDashLengthChanged;
  final ValueChanged<double> onDashGapChanged;
  final VoidCallback onClose;

  static const _quickSizes = [1.5, 2.5, 4.5, 7.5];

  const _PenOptionsPanel({
    required this.color,
    required this.thickness,
    required this.lineStyle,
    required this.dashLength,
    required this.dashGap,
    required this.onColorChanged,
    required this.onThicknessChanged,
    required this.onLineStyleChanged,
    required this.onDashLengthChanged,
    required this.onDashGapChanged,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quickColors = ref.watch(
      _quickAccessColorsProvider.select((s) => s.penColors),
    );
    final quickNotifier = ref.read(_quickAccessColorsProvider.notifier);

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
                child: SizedBox(
                  height: 16,
                  child: CustomPaint(
                    painter: _PenLinePreviewPainter(
                      color: color,
                      thickness: thickness.clamp(1.0, 10.0).toDouble(),
                      lineStyle: lineStyle,
                      dashLength: dashLength,
                      dashGap: dashGap,
                    ),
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

          // الألوان السريعة القابلة للتخصيص + زر إضافة (+) + عجلة الألوان الكاملة
          _QuickAccessColorsRow(
            colors: quickColors,
            selectedColor: color,
            selectedBorderColor: Colors.amber,
            isHighlighter: false,
            onColorChanged: onColorChanged,
            onAddColor: (c) {
              quickNotifier.addColor(isHighlighter: false, color: c);
              onColorChanged(c);
            },
            onRemoveColor: (c) {
              quickNotifier.removeColor(isHighlighter: false, color: c);
            },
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
          const SizedBox(height: 8),

          // نمط الخط (متصل / متقطع بحواف دائرية / منقّط)
          Row(
            children: [
              for (final entry in const [
                (StrokeLineStyle.solid, 'متصل'),
                (StrokeLineStyle.dashed, 'متقطع'),
                (StrokeLineStyle.dotted, 'منقّط'),
              ]) ...[
                ChoiceChip(
                  label: Text(
                    entry.$2,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: lineStyle == entry.$1 ? Colors.black : Colors.white70,
                    ),
                  ),
                  selected: lineStyle == entry.$1,
                  selectedColor: Colors.amber,
                  backgroundColor: const Color(0xFF333333),
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => onLineStyleChanged(entry.$1),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),

          if (lineStyle == StrokeLineStyle.dashed) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const SizedBox(
                  width: 58,
                  child: Text(
                    'طول الشرطة',
                    style: TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                    ),
                    child: Slider(
                      value: dashLength.clamp(2.0, 28.0).toDouble(),
                      min: 2.0,
                      max: 28.0,
                      activeColor: Colors.amber,
                      inactiveColor: Colors.white24,
                      onChanged: onDashLengthChanged,
                    ),
                  ),
                ),
                SizedBox(
                  width: 28,
                  child: Text(
                    '${dashLength.round()}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
              ],
            ),
          ],

          if (lineStyle != StrokeLineStyle.solid) ...[
            Row(
              children: [
                const SizedBox(
                  width: 58,
                  child: Text(
                    'المسافة',
                    style: TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                    ),
                    child: Slider(
                      value: dashGap.clamp(2.0, 24.0).toDouble(),
                      min: 2.0,
                      max: 24.0,
                      activeColor: Colors.amber,
                      inactiveColor: Colors.white24,
                      onChanged: onDashGapChanged,
                    ),
                  ),
                ),
                SizedBox(
                  width: 28,
                  child: Text(
                    '${dashGap.round()}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PenLinePreviewPainter extends CustomPainter {
  final Color color;
  final double thickness;
  final StrokeLineStyle lineStyle;
  final double dashLength;
  final double dashGap;
  final bool arrowStart;
  final bool arrowEnd;

  const _PenLinePreviewPainter({
    required this.color,
    required this.thickness,
    required this.lineStyle,
    required this.dashLength,
    required this.dashGap,
    this.arrowStart = false,
    this.arrowEnd = false,
  });

  static void _drawPreviewSpearhead(
    Canvas canvas,
    double tipX,
    double cy,
    double dir,
    double thickness,
    Paint paint,
  ) {
    final len = math.max(8.0, thickness * 3.0).clamp(8.0, 14.0).toDouble();
    final hw = len * 0.44;
    final notch = len * 0.72;
    final path = Path()
      ..moveTo(tipX, cy)
      ..lineTo(tipX - dir * len, cy - hw)
      ..lineTo(tipX - dir * notch, cy)
      ..lineTo(tipX - dir * len, cy + hw)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.5;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = thickness
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    final arrowNotch =
        math.max(8.0, thickness * 3.0).clamp(8.0, 14.0).toDouble() * 0.72;
    final startX = arrowStart ? arrowNotch : 0.0;
    final endXLimit = arrowEnd ? size.width - arrowNotch : size.width;

    if (lineStyle == StrokeLineStyle.solid) {
      canvas.drawLine(Offset(startX, cy), Offset(endXLimit, cy), paint);
    } else {
      final segLen = lineStyle == StrokeLineStyle.dotted ? 0.01 : dashLength;
      final step = segLen + dashGap + thickness;
      double x = startX + thickness * 0.5;
      final maxX = endXLimit - thickness * 0.5;
      while (x <= maxX) {
        final endX = math.min(x + segLen, maxX);
        canvas.drawLine(Offset(x, cy), Offset(endX, cy), paint);
        x += step;
      }
    }

    if (arrowStart || arrowEnd) {
      final arrowPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      if (arrowStart) {
        _drawPreviewSpearhead(canvas, 0.0, cy, -1.0, thickness, arrowPaint);
      }
      if (arrowEnd) {
        _drawPreviewSpearhead(canvas, size.width, cy, 1.0, thickness, arrowPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PenLinePreviewPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.thickness != thickness ||
      oldDelegate.lineStyle != lineStyle ||
      oldDelegate.dashLength != dashLength ||
      oldDelegate.dashGap != dashGap ||
      oldDelegate.arrowStart != arrowStart ||
      oldDelegate.arrowEnd != arrowEnd;
}

/// لوحة خيارات قلم الحبر السائل بحساسية الضغط (Fountain Pen)
class _FountainPenOptionsPanel extends ConsumerWidget {
  final Color color;
  final double thickness;
  final FountainSensitivity sensitivity;
  final ValueChanged<Color> onColorChanged;
  final ValueChanged<double> onThicknessChanged;
  final ValueChanged<FountainSensitivity> onSensitivityChanged;
  final VoidCallback onClose;

  static const _quickSizes = [2.0, 3.5, 5.5, 8.0];

  const _FountainPenOptionsPanel({
    required this.color,
    required this.thickness,
    required this.sensitivity,
    required this.onColorChanged,
    required this.onThicknessChanged,
    required this.onSensitivityChanged,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quickColors = ref.watch(
      _quickAccessColorsProvider.select((s) => s.penColors),
    );
    final quickNotifier = ref.read(_quickAccessColorsProvider.notifier);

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
              const _FountainPenNibIcon(size: 16, color: Colors.amber),
              const SizedBox(width: 6),
              const Text(
                'إعدادات قلم الحبر',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 20,
                  child: CustomPaint(
                    painter: _FountainPreviewPainter(
                      color: color,
                      thickness: thickness.clamp(1.0, 10.0).toDouble(),
                    ),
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

          _QuickAccessColorsRow(
            colors: quickColors,
            selectedColor: color,
            selectedBorderColor: Colors.amber,
            isHighlighter: false,
            onColorChanged: onColorChanged,
            onAddColor: (c) {
              quickNotifier.addColor(isHighlighter: false, color: c);
              onColorChanged(c);
            },
            onRemoveColor: (c) {
              quickNotifier.removeColor(isHighlighter: false, color: c);
            },
          ),
          const SizedBox(height: 10),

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
          const SizedBox(height: 8),

          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                const Text(
                  'حساسية الضغط:',
                  style: TextStyle(fontSize: 11, color: Colors.white70),
                ),
                const SizedBox(width: 8),
                for (final preset in FountainSensitivity.values) ...[
                  ChoiceChip(
                    label: Text(
                      preset.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: sensitivity == preset ? Colors.black : Colors.white70,
                      ),
                    ),
                    selected: sensitivity == preset,
                    selectedColor: Colors.amber,
                    backgroundColor: const Color(0xFF333333),
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => onSensitivityChanged(preset),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FountainPreviewPainter extends CustomPainter {
  final Color color;
  final double thickness;

  const _FountainPreviewPainter({
    required this.color,
    required this.thickness,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 4) return;
    final cy = size.height * 0.5;
    final amp = math.min(size.height * 0.3, 4.5);
    const steps = 16;
    final pts = List<InkPoint>.generate(steps, (i) {
      final t = i / (steps - 1);
      final x = 4.0 + (size.width - 8.0) * t;
      final y = cy + math.sin(t * math.pi * 2.0) * amp;
      final pressure = 0.15 + 0.8 * math.sin(t * math.pi);
      return InkPoint(x: x, y: y, pressure: pressure, timestamp: i);
    });
    final path = StrokeGenerator.generateStrokePath(
      points: pts,
      brushType: BrushType.fountainPen,
      baseStrokeWidth: thickness,
      scale: 1.0,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant _FountainPreviewPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.thickness != thickness;
}

/// لوحة خيارات التظليل المستطيل (اللون + Blend Mode + الشفافية)
class _HighlighterOptionsPanel extends ConsumerWidget {
  final Color color;
  final double opacity;
  final AnnotationBlendMode blendMode;
  final bool overlayBoost;
  final bool alignmentSnapEnabled;
  final ValueChanged<Color> onColorChanged;
  final ValueChanged<double> onOpacityChanged;
  final ValueChanged<AnnotationBlendMode> onBlendModeChanged;
  final ValueChanged<bool> onOverlayBoostChanged;
  final ValueChanged<bool> onAlignmentSnapChanged;
  final VoidCallback onClose;

  const _HighlighterOptionsPanel({
    required this.color,
    required this.opacity,
    required this.blendMode,
    required this.overlayBoost,
    required this.alignmentSnapEnabled,
    required this.onColorChanged,
    required this.onOpacityChanged,
    required this.onBlendModeChanged,
    required this.onOverlayBoostChanged,
    required this.onAlignmentSnapChanged,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quickColors = ref.watch(
      _quickAccessColorsProvider.select((s) => s.highlighterColors),
    );
    final quickNotifier = ref.read(_quickAccessColorsProvider.notifier);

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

          // ألوان التظليل السريعة القابلة للتخصيص + زر إضافة (+) + عجلة الألوان
          _QuickAccessColorsRow(
            colors: quickColors,
            selectedColor: color,
            selectedBorderColor: Colors.white,
            initialOpacity: opacity,
            showOpacitySlider: true,
            isHighlighter: true,
            onColorChanged: onColorChanged,
            onOpacityChanged: onOpacityChanged,
            onAddColor: (c) {
              quickNotifier.addColor(isHighlighter: true, color: c);
              onColorChanged(c);
            },
            onRemoveColor: (c) {
              quickNotifier.removeColor(isHighlighter: true, color: c);
            },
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

          if (blendMode == AnnotationBlendMode.lighten) ...[
            FilterChip(
              avatar: Icon(
                Icons.layers_rounded,
                size: 14,
                color: overlayBoost ? Colors.black : Colors.white70,
              ),
              label: Text(
                'تشديد (Overlay)',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: overlayBoost ? Colors.black : Colors.white70,
                ),
              ),
              tooltip: 'يضيف طبقة Overlay فوق Lighten لتقوية التشبّع والحدة في كائن PDF واحد',
              selected: overlayBoost,
              selectedColor: Colors.amber,
              backgroundColor: const Color(0xFF333333),
              visualDensity: VisualDensity.compact,
              onSelected: onOverlayBoostChanged,
            ),
            const SizedBox(height: 4),
          ],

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
                    value: opacity.clamp(0.15, 1.0).toDouble(),
                    min: 0.15,
                    max: 1.0,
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
              const SizedBox(width: 8),
              FilterChip(
                avatar: Icon(
                  Icons.align_horizontal_left_rounded,
                  size: 14,
                  color: alignmentSnapEnabled ? Colors.black : Colors.white70,
                ),
                label: Text(
                  'محاذاة',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: alignmentSnapEnabled ? Colors.black : Colors.white70,
                  ),
                ),
                selected: alignmentSnapEnabled,
                selectedColor: const Color(0xFF40C4FF),
                backgroundColor: const Color(0xFF333333),
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: onAlignmentSnapChanged,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LassoOptionsPanel extends StatelessWidget {
  final bool alignmentSnapEnabled;
  final ValueChanged<bool> onAlignmentSnapChanged;
  final VoidCallback onClose;

  const _LassoOptionsPanel({
    required this.alignmentSnapEnabled,
    required this.onAlignmentSnapChanged,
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
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.gesture_rounded, size: 16, color: Color(0xFF2979FF)),
          const SizedBox(width: 6),
          const Text(
            'أداة التحديد الحر',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
          ),
          const SizedBox(width: 12),
          FilterChip(
            avatar: Icon(
              Icons.align_horizontal_left_rounded,
              size: 14,
              color: alignmentSnapEnabled ? Colors.black : Colors.white70,
            ),
            label: Text(
              'محاذاة',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: alignmentSnapEnabled ? Colors.black : Colors.white70,
              ),
            ),
            selected: alignmentSnapEnabled,
            selectedColor: const Color(0xFF40C4FF),
            backgroundColor: const Color(0xFF333333),
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            onSelected: onAlignmentSnapChanged,
          ),
          const SizedBox(width: 8),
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
    );
  }
}

class _QuickAccessColorsRow extends StatelessWidget {
  final List<Color> colors;
  final Color selectedColor;
  final Color selectedBorderColor;
  final double initialOpacity;
  final bool showOpacitySlider;
  final bool isHighlighter;
  final ValueChanged<Color> onColorChanged;
  final ValueChanged<double>? onOpacityChanged;
  final ValueChanged<Color> onAddColor;
  final ValueChanged<Color> onRemoveColor;

  const _QuickAccessColorsRow({
    required this.colors,
    required this.selectedColor,
    required this.selectedBorderColor,
    required this.isHighlighter,
    required this.onColorChanged,
    required this.onAddColor,
    required this.onRemoveColor,
    this.initialOpacity = 1.0,
    this.showOpacitySlider = false,
    this.onOpacityChanged,
  });

  Future<void> _openAddColorPicker(BuildContext context) async {
    final result = await AdvancedColorPickerSheet.show(
      context,
      initialColor: selectedColor,
      initialOpacity: initialOpacity,
      showOpacitySlider: showOpacitySlider,
      minOpacity: isHighlighter ? 0.15 : 0.0,
      maxOpacity: 1.0,
      isHighlighter: isHighlighter,
    );
    if (result == null) return;
    onAddColor(result.color);
    if (showOpacitySlider && onOpacityChanged != null) {
      onOpacityChanged!(result.opacity);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _ColorWheelTrigger(
          selectedColor: selectedColor,
          initialOpacity: initialOpacity,
          showOpacitySlider: showOpacitySlider,
          isHighlighter: isHighlighter,
          onColorChanged: onColorChanged,
          onOpacityChanged: onOpacityChanged,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ...colors.map((c) {
                  final isSel = c.value == selectedColor.value;
                  return Tooltip(
                    message: 'ضغطة مطولة للحذف',
                    child: GestureDetector(
                      onTap: () => onColorChanged(c),
                      onLongPress: () {
                        onRemoveColor(c);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('تمت إزالة اللون من الوصول السريع'),
                            duration: Duration(milliseconds: 1200),
                          ),
                        );
                      },
                      child: Container(
                        margin: const EdgeInsets.only(left: 10),
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: isSel
                              ? Border.all(color: selectedBorderColor, width: 2.5)
                              : Border.all(
                                  color: isHighlighter ? Colors.black38 : Colors.white24,
                                  width: 1.2,
                                ),
                        ),
                      ),
                    ),
                  );
                }),
                Tooltip(
                  message: 'إضافة لون للوصول السريع',
                  child: GestureDetector(
                    onTap: () => _openAddColorPicker(context),
                    child: Container(
                      margin: const EdgeInsets.only(left: 10),
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.08),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white38, width: 1.2),
                      ),
                      child: const Icon(
                        Icons.add_rounded,
                        size: 16,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ColorWheelTrigger extends StatelessWidget {
  final Color selectedColor;
  final double initialOpacity;
  final bool showOpacitySlider;
  final bool isHighlighter;
  final ValueChanged<Color> onColorChanged;
  final ValueChanged<double>? onOpacityChanged;

  const _ColorWheelTrigger({
    required this.selectedColor,
    required this.onColorChanged,
    this.initialOpacity = 1.0,
    this.showOpacitySlider = false,
    this.isHighlighter = false,
    this.onOpacityChanged,
  });

  Future<void> _open(BuildContext context) async {
    final result = await AdvancedColorPickerSheet.show(
      context,
      initialColor: selectedColor,
      initialOpacity: initialOpacity,
      showOpacitySlider: showOpacitySlider,
      minOpacity: isHighlighter ? 0.15 : 0.0,
      maxOpacity: 1.0,
      isHighlighter: isHighlighter,
    );
    if (result == null) return;
    onColorChanged(result.color);
    if (showOpacitySlider && onOpacityChanged != null) {
      onOpacityChanged!(result.opacity);
    }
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

/// لوحة اختيار سريعة للأختام المخصصة داخل شريط أدوات قارئ الـ PDF
class _StampPickerPanel extends ConsumerWidget {
  final VoidCallback onClose;

  const _StampPickerPanel({required this.onClose});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stampState = ref.watch(stampLibraryProvider);
    final stampNotifier = ref.read(stampLibraryProvider.notifier);
    final catStamps = stampState.stampsInCategory(stampState.activeCategoryId);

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
              const Icon(Icons.approval_outlined, size: 16, color: Color(0xFF40C4FF)),
              const SizedBox(width: 6),
              const Text(
                'الأختام المخصصة',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: () => StampManagerScreen.open(context),
                icon: const Icon(Icons.settings_outlined, size: 15),
                label: const Text('إدارة', style: TextStyle(fontSize: 12)),
              ),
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
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final cat in stampState.categories) ...[
                  ChoiceChip(
                    label: Text(
                      cat.name,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: stampState.activeCategoryId == cat.id
                            ? Colors.black
                            : Colors.white70,
                      ),
                    ),
                    selected: stampState.activeCategoryId == cat.id,
                    selectedColor: const Color(0xFF40C4FF),
                    backgroundColor: const Color(0xFF333333),
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => stampNotifier.setActiveCategory(cat.id),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (catStamps.isEmpty)
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'لا توجد أختام بعد. اضغط "إدارة" لإضافة صور PNG.',
                    style: TextStyle(fontSize: 11, color: Colors.white54),
                  ),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () => StampManagerScreen.open(context),
                  icon: const Icon(Icons.add_photo_alternate_outlined, size: 16),
                  label: const Text('إضافة', style: TextStyle(fontSize: 12)),
                ),
              ],
            )
          else
            SizedBox(
              height: 68,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: catStamps.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final stamp = catStamps[index];
                  final isSel = stampState.selectedStampId == stamp.id;
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => stampNotifier.selectStamp(stamp.id),
                    child: Container(
                      width: 64,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEEEEE),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSel ? const Color(0xFF40C4FF) : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                      child: FutureBuilder<File>(
                        future: StampStorageService.getStampFile(stamp.fileName),
                        builder: (_, snap) => snap.hasData
                            ? Image.file(snap.data!, fit: BoxFit.contain)
                            : const SizedBox.shrink(),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// أيقونة ممحاة احترافية واضحة (ممحاة مطاطية مائلة بجزء مملوء + خط مسح سفلي)
class _EraserIcon extends StatelessWidget {
  final Color color;
  final double size;

  const _EraserIcon({
    required this.color,
    this.size = 17,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _EraserIconPainter(color: color),
      ),
    );
  }
}

class _EraserIconPainter extends CustomPainter {
  final Color color;

  const _EraserIconPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // خط المسح السفلي لتمييز الممحاة فوراً عن أي أداة أخرى
    canvas.drawLine(
      const Offset(7.2, 19.8),
      const Offset(19.6, 19.8),
      strokePaint,
    );

    // جسم الممحاة المائل بزاوية 45 درجة مع غلاف مملوء وطرف مطاطي مفرغ
    canvas.translate(11.8, 11.2);
    canvas.rotate(-math.pi / 4);

    final body = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: 14.8, height: 8.6),
      const Radius.circular(2.1),
    );

    canvas.save();
    canvas.clipRRect(body);
    canvas.drawRect(
      const Rect.fromLTRB(-0.4, -5.0, 8.5, 5.0),
      fillPaint,
    );
    canvas.restore();

    canvas.drawRRect(body, strokePaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _EraserIconPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// أيقونة سن قلم حبر احترافي مبسّطة وواضحة للمقاسات الصغيرة (Fountain Pen Nib)
class _FountainPenNibIcon extends StatelessWidget {
  final Color color;
  final double size;

  const _FountainPenNibIcon({
    required this.color,
    this.size = 17,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _FountainPenNibPainter(color: color),
      ),
    );
  }
}

class _FountainPenNibPainter extends CustomPainter {
  final Color color;

  const _FountainPenNibPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // جسم سن القلم (مقوس انسيابي، متماثل، بدون تفاصيل مزدحمة)
    final nibPath = Path()
      ..moveTo(12.0, 2.6)
      ..lineTo(19.0, 10.9)
      ..lineTo(16.4, 16.4)
      ..lineTo(7.6, 16.4)
      ..lineTo(5.0, 10.9)
      ..close();

    canvas.drawPath(nibPath, strokePaint);

    // شق الحبر الرأسي من الرأس إلى فتحة التنفس
    canvas.drawLine(
      const Offset(12.0, 3.2),
      const Offset(12.0, 10.8),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );

    // فتحة التنفس (Breather Hole)
    canvas.drawCircle(const Offset(12.0, 11.8), 1.85, fillPaint);

    // طوق القاعدة (Collar)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(6.6, 18.2, 17.4, 21.4),
        const Radius.circular(1.3),
      ),
      fillPaint,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FountainPenNibPainter oldDelegate) =>
      oldDelegate.color != color;
}
