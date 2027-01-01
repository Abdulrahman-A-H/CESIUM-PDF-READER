import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/models/pdf_annotation.dart';
import '../controllers/annotation_controller.dart';
import '../../../drawing_engine/domain/models/brush_type.dart';
import '../../../drawing_engine/domain/models/ink_point.dart';
import '../../../palette/presentation/widgets/advanced_color_picker_sheet.dart';

/// نافذة تعديل خصائص العناصر المحددة بأداة التحديد الحر (Lasso)
/// تتكيّف تلقائياً مع نوع العنصر: مستطيل/تظليل أو ضربة حبر/خط مستقيم
class SelectionPropertiesSheet extends ConsumerStatefulWidget {
  final VoidCallback? onAnnotationCommitted;

  const SelectionPropertiesSheet({
    super.key,
    this.onAnnotationCommitted,
  });

  static Future<void> show(
    BuildContext context, {
    required WidgetRef ref,
    VoidCallback? onAnnotationCommitted,
  }) async {
    final notifier = ref.read(annotationProvider.notifier);
    var didMutate = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black26,
      builder: (_) => SelectionPropertiesSheet(
        onAnnotationCommitted: () {
          didMutate = true;
          onAnnotationCommitted?.call();
        },
      ),
    );
    // مزامنة التعديلات مع ملف الـ PDF مرة واحدة فقط بعد إغلاق النافذة عند حدوث تعديل فعلي
    if (didMutate && notifier.mounted) {
      notifier.syncPendingDeletesIfNeeded();
    }
  }

  @override
  ConsumerState<SelectionPropertiesSheet> createState() =>
      _SelectionPropertiesSheetState();
}

class _SelectionPropertiesSheetState
    extends ConsumerState<SelectionPropertiesSheet> {
  static const _penColorsKey = 'quick_access_pen_colors_v1';
  static const _highlighterColorsKey = 'quick_access_highlighter_colors_v1';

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

  static const _quickSizes = [1.5, 2.5, 4.5, 7.5];

  List<Color> _penColors = _defaultPenColors;
  List<Color> _highlighterColors = _defaultHighlighterColors;
  bool _recordedHistory = false;
  int _activeTab = 0; // 0: تظليل، 1: حبر/خط (عند التحديد المختلط)

  @override
  void initState() {
    super.initState();
    _loadQuickColors();
  }

  Future<void> _loadQuickColors() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      List<Color>? parse(List<String>? raw) {
        if (raw == null || raw.isEmpty) return null;
        final list = raw
            .map((hex) => int.tryParse(hex, radix: 16))
            .whereType<int>()
            .map((v) => Color(0xFF000000 | v))
            .toList();
        return list.isEmpty ? null : list;
      }

      final pen = parse(prefs.getStringList(_penColorsKey));
      final hl = parse(prefs.getStringList(_highlighterColorsKey));
      if (!mounted) return;
      if (pen != null || hl != null) {
        setState(() {
          if (pen != null) _penColors = pen;
          if (hl != null) _highlighterColors = hl;
        });
      }
    } catch (_) {}
  }

  bool _consumeHistoryFlag() {
    if (_recordedHistory) return false;
    _recordedHistory = true;
    return true;
  }

  void _updateAnnotations({
    Color? color,
    double? opacity,
    AnnotationBlendMode? blendMode,
    bool? overlayBoost,
  }) {
    ref.read(annotationProvider.notifier).updateSelectedAnnotations(
          color: color,
          opacity: opacity,
          blendMode: blendMode,
          overlayBoost: overlayBoost,
          recordHistory: _consumeHistoryFlag(),
          syncNow: false,
        );
    widget.onAnnotationCommitted?.call();
  }

  void _updateStrokes({
    Color? color,
    double? strokeWidth,
    StrokeLineStyle? lineStyle,
    double? dashLength,
    double? dashGap,
    bool? arrowStart,
    bool? arrowEnd,
  }) {
    ref.read(annotationProvider.notifier).updateSelectedInkStrokes(
          color: color,
          strokeWidth: strokeWidth,
          lineStyle: lineStyle,
          dashLength: dashLength,
          dashGap: dashGap,
          arrowStart: arrowStart,
          arrowEnd: arrowEnd,
          recordHistory: _consumeHistoryFlag(),
          syncNow: false,
        );
    widget.onAnnotationCommitted?.call();
  }

  Future<void> _openColorPicker({
    required Color initialColor,
    required bool isHighlighter,
    required ValueChanged<Color> onPicked,
  }) async {
    final result = await AdvancedColorPickerSheet.show(
      context,
      initialColor: initialColor,
      showOpacitySlider: false,
      isHighlighter: isHighlighter,
    );
    if (result != null && mounted) {
      onPicked(result.color);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(annotationProvider);
    final selectedAnnots = state.annotations
        .where((a) => state.selectedAnnotationIds.contains(a.id))
        .toList(growable: false);
    final selectedStrokes = state.inkStrokes
        .where((s) => state.selectedInkStrokeIds.contains(s.id))
        .toList(growable: false);

    final hasAnnots = selectedAnnots.isNotEmpty;
    final hasStrokes = selectedStrokes.isNotEmpty;

    if (!hasAnnots && !hasStrokes) {
      return const SizedBox.shrink();
    }

    final isMixed = hasAnnots && hasStrokes;
    final showAnnotsTab = isMixed ? _activeTab == 0 : hasAnnots;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        margin: const EdgeInsets.fromLTRB(10, 0, 10, 12),
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          14 + MediaQuery.of(context).viewInsets.bottom,
        ),
        decoration: BoxDecoration(
          color: const Color(0xFF232323),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withOpacity(0.14)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.5),
              blurRadius: 20,
              offset: const Offset(0, -6),
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // العنوان
              Row(
                children: [
                  const Icon(Icons.tune_rounded, size: 18, color: Colors.amber),
                  const SizedBox(width: 8),
                  Text(
                    isMixed
                        ? 'خصائص المحدد (${selectedAnnots.length + selectedStrokes.length})'
                        : (hasAnnots
                            ? (selectedAnnots.length == 1
                                ? 'خصائص المستطيل / التظليل'
                                : 'خصائص التظليل (${selectedAnnots.length})')
                            : (selectedStrokes.length == 1
                                ? 'خصائص الخط / الحبر'
                                : 'خصائص الخطوط / الحبر (${selectedStrokes.length})')),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.amber,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text(
                      'تم',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),

              if (isMixed) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    ChoiceChip(
                      label: Text(
                        'تظليل (${selectedAnnots.length})',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: _activeTab == 0 ? Colors.black : Colors.white70,
                        ),
                      ),
                      selected: _activeTab == 0,
                      selectedColor: Colors.amber,
                      backgroundColor: const Color(0xFF333333),
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _activeTab = 0),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text(
                        'حبر / خط (${selectedStrokes.length})',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: _activeTab == 1 ? Colors.black : Colors.white70,
                        ),
                      ),
                      selected: _activeTab == 1,
                      selectedColor: Colors.amber,
                      backgroundColor: const Color(0xFF333333),
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _activeTab = 1),
                    ),
                  ],
                ),
              ],

              const SizedBox(height: 12),

              if (showAnnotsTab)
                _buildAnnotationSection(selectedAnnots.first)
              else
                _buildStrokeSection(selectedStrokes),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAnnotationSection(PdfAnnotation sample) {
    final opacityPct = (sample.opacity * 100).round();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'اللون',
          style: TextStyle(fontSize: 12, color: Colors.white70),
        ),
        const SizedBox(height: 8),
        _buildColorRow(
          colors: _highlighterColors,
          selectedColor: sample.color,
          isHighlighter: true,
          onSelect: (c) => _updateAnnotations(color: c),
        ),
        const SizedBox(height: 14),
        const Text(
          'وضع المزج (Blend Mode)',
          style: TextStyle(fontSize: 12, color: Colors.white70),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: AnnotationBlendMode.values.map((mode) {
            final isSel = sample.blendMode == mode;
            return ChoiceChip(
              label: Text(
                mode.label.split(' ').first,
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
              onSelected: (_) => _updateAnnotations(blendMode: mode),
            );
          }).toList(growable: false),
        ),
        const SizedBox(height: 12),
        if (sample.blendMode == AnnotationBlendMode.lighten) ...[
          FilterChip(
            avatar: Icon(
              Icons.layers_rounded,
              size: 14,
              color: sample.overlayBoost ? Colors.black : Colors.white70,
            ),
            label: Text(
              'تشديد (Overlay)',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: sample.overlayBoost ? Colors.black : Colors.white70,
              ),
            ),
            selected: sample.overlayBoost,
            selectedColor: Colors.amber,
            backgroundColor: const Color(0xFF333333),
            visualDensity: VisualDensity.compact,
            onSelected: (v) => _updateAnnotations(overlayBoost: v),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            const Text(
              'الشفافية',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
            const Spacer(),
            Text(
              '$opacityPct%',
              style: const TextStyle(
                fontSize: 12,
                color: Colors.amber,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
          ),
          child: Slider(
            value: sample.opacity.clamp(0.1, 1.0).toDouble(),
            min: 0.1,
            max: 1.0,
            activeColor: sample.color,
            inactiveColor: Colors.white24,
            onChanged: (v) => _updateAnnotations(opacity: v),
          ),
        ),
      ],
    );
  }

  Widget _buildStrokeSection(List<InkStroke> selectedStrokes) {
    final sample = selectedStrokes.first;
    final hasBallpoint =
        selectedStrokes.any((s) => s.brushType == BrushType.ballpoint);
    final canHaveArrows = selectedStrokes.any(
      (s) => s.brushType == BrushType.ballpoint && s.points.length >= 2,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // معاينة حية
        SizedBox(
          height: 20,
          width: double.infinity,
          child: CustomPaint(
            painter: _SelectionStrokePreviewPainter(
              color: sample.color,
              thickness: sample.strokeWidth.clamp(1.0, 10.0).toDouble(),
              lineStyle: sample.lineStyle,
              dashLength: sample.dashLength,
              dashGap: sample.dashGap,
              arrowStart: canHaveArrows && sample.arrowStart,
              arrowEnd: canHaveArrows && sample.arrowEnd,
            ),
          ),
        ),
        const SizedBox(height: 10),

        // اللون
        _buildColorRow(
          colors: _penColors,
          selectedColor: sample.color,
          isHighlighter: false,
          onSelect: (c) => _updateStrokes(color: c),
        ),
        const SizedBox(height: 12),

        // السُمك
        Row(
          children: [
            const Text(
              'السُمك',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
            const Spacer(),
            Text(
              '${sample.strokeWidth.toStringAsFixed(1)} pt',
              style: const TextStyle(
                fontSize: 12,
                color: Colors.amber,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            ..._quickSizes.map((sz) {
              final isSel = (sample.strokeWidth - sz).abs() < 0.25;
              return Padding(
                padding: const EdgeInsets.only(left: 6),
                child: InkWell(
                  onTap: () => _updateStrokes(strokeWidth: sz),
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
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 7),
                ),
                child: Slider(
                  value: sample.strokeWidth.clamp(0.8, 14.0).toDouble(),
                  min: 0.8,
                  max: 14.0,
                  activeColor: sample.color == const Color(0xFF111111)
                      ? Colors.amber
                      : sample.color,
                  inactiveColor: Colors.white24,
                  onChanged: (v) => _updateStrokes(strokeWidth: v),
                ),
              ),
            ),
          ],
        ),

        if (hasBallpoint) ...[
          const SizedBox(height: 10),
          const Text(
            'نمط الخط والأسهم',
            style: TextStyle(fontSize: 12, color: Colors.white70),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final entry in const [
                (StrokeLineStyle.solid, 'متصل'),
                (StrokeLineStyle.dashed, 'متقطع'),
                (StrokeLineStyle.dotted, 'منقّط'),
              ])
                ChoiceChip(
                  label: Text(
                    entry.$2,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: sample.lineStyle == entry.$1
                          ? Colors.black
                          : Colors.white70,
                    ),
                  ),
                  selected: sample.lineStyle == entry.$1,
                  selectedColor: Colors.amber,
                  backgroundColor: const Color(0xFF333333),
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => _updateStrokes(lineStyle: entry.$1),
                ),
              if (canHaveArrows) ...[
                FilterChip(
                  label: Text(
                    'سهم بداية',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: sample.arrowStart ? Colors.black : Colors.white70,
                    ),
                  ),
                  selected: sample.arrowStart,
                  selectedColor: Colors.amber,
                  checkmarkColor: Colors.black,
                  backgroundColor: const Color(0xFF333333),
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) => _updateStrokes(arrowStart: v),
                ),
                FilterChip(
                  label: Text(
                    'سهم نهاية',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: sample.arrowEnd ? Colors.black : Colors.white70,
                    ),
                  ),
                  selected: sample.arrowEnd,
                  selectedColor: Colors.amber,
                  checkmarkColor: Colors.black,
                  backgroundColor: const Color(0xFF333333),
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) => _updateStrokes(arrowEnd: v),
                ),
              ],
            ],
          ),

          if (sample.lineStyle == StrokeLineStyle.dashed) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const SizedBox(
                  width: 62,
                  child: Text(
                    'طول الشرطة',
                    style: TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 7),
                    ),
                    child: Slider(
                      value: sample.dashLength.clamp(2.0, 28.0).toDouble(),
                      min: 2.0,
                      max: 28.0,
                      activeColor: Colors.amber,
                      inactiveColor: Colors.white24,
                      onChanged: (v) => _updateStrokes(dashLength: v),
                    ),
                  ),
                ),
                SizedBox(
                  width: 28,
                  child: Text(
                    '${sample.dashLength.round()}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
              ],
            ),
          ],

          if (sample.lineStyle != StrokeLineStyle.solid) ...[
            Row(
              children: [
                const SizedBox(
                  width: 62,
                  child: Text(
                    'المسافة',
                    style: TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 7),
                    ),
                    child: Slider(
                      value: sample.dashGap.clamp(2.0, 24.0).toDouble(),
                      min: 2.0,
                      max: 24.0,
                      activeColor: Colors.amber,
                      inactiveColor: Colors.white24,
                      onChanged: (v) => _updateStrokes(dashGap: v),
                    ),
                  ),
                ),
                SizedBox(
                  width: 28,
                  child: Text(
                    '${sample.dashGap.round()}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildColorRow({
    required List<Color> colors,
    required Color selectedColor,
    required bool isHighlighter,
    required ValueChanged<Color> onSelect,
  }) {
    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final c in colors)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: GestureDetector(
                onTap: () => onSelect(c),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: (c.value & 0xFFFFFF) ==
                              (selectedColor.value & 0xFFFFFF)
                          ? Colors.amber
                          : Colors.white30,
                      width: (c.value & 0xFFFFFF) ==
                              (selectedColor.value & 0xFFFFFF)
                          ? 2.5
                          : 1.0,
                    ),
                  ),
                ),
              ),
            ),
          GestureDetector(
            onTap: () => _openColorPicker(
              initialColor: selectedColor,
              isHighlighter: isHighlighter,
              onPicked: onSelect,
            ),
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF3A3A3A),
                border: Border.all(color: Colors.white38),
              ),
              child: const Icon(
                Icons.colorize_rounded,
                size: 16,
                color: Colors.amber,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectionStrokePreviewPainter extends CustomPainter {
  final Color color;
  final double thickness;
  final StrokeLineStyle lineStyle;
  final double dashLength;
  final double dashGap;
  final bool arrowStart;
  final bool arrowEnd;

  const _SelectionStrokePreviewPainter({
    required this.color,
    required this.thickness,
    required this.lineStyle,
    required this.dashLength,
    required this.dashGap,
    required this.arrowStart,
    required this.arrowEnd,
  });

  static void _drawSpearhead(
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
        _drawSpearhead(canvas, 0.0, cy, -1.0, thickness, arrowPaint);
      }
      if (arrowEnd) {
        _drawSpearhead(canvas, size.width, cy, 1.0, thickness, arrowPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SelectionStrokePreviewPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.thickness != thickness ||
      oldDelegate.lineStyle != lineStyle ||
      oldDelegate.dashLength != dashLength ||
      oldDelegate.dashGap != dashGap ||
      oldDelegate.arrowStart != arrowStart ||
      oldDelegate.arrowEnd != arrowEnd;
}
