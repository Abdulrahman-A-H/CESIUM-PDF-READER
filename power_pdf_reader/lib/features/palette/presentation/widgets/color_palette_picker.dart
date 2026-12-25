import 'package:flutter/material.dart';
import 'package:power_pdf_reader/features/annotations/domain/models/pdf_annotation.dart';
import 'package:power_pdf_reader/features/palette/domain/tool_color_presets.dart';
import 'advanced_color_picker_sheet.dart';

/// ويدجت اختيار الألوان السريعة المخصص وعجلة الألوان
class ColorPalettePicker extends StatelessWidget {
  final AnnotationType? activeTool;
  final Color selectedColor;
  final ValueChanged<Color> onColorChanged;

  const ColorPalettePicker({
    super.key,
    required this.activeTool,
    required this.selectedColor,
    required this.onColorChanged,
  });

  /// فتح منتقي الألوان الحديث (Grid / Ring / HEX / الشفافية)
  Future<void> _openFullColorPicker(BuildContext context) async {
    final isHighlighter = activeTool == AnnotationType.highlightRect ||
        activeTool == AnnotationType.chiselHighlighter;
    final result = await AdvancedColorPickerSheet.show(
      context,
      initialColor: selectedColor,
      showOpacitySlider: false,
      isHighlighter: isHighlighter,
    );
    if (result != null) {
      onColorChanged(result.color);
    }
  }

  @override
  Widget build(BuildContext context) {
    final presets = ToolColorPresets.getPresetsForTool(activeTool);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // زر عجلة الألوان لاختيار لون مخصص
        GestureDetector(
          onTap: () => _openFullColorPicker(context),
          child: Container(
            width: 26,
            height: 26,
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
        ),

        const SizedBox(width: 8),

        // الألوان الأربعة السريعة المتكيفة تلقائياً
        ...presets.map((color) {
          final isSelected = selectedColor.value == color.value;
          return GestureDetector(
            onTap: () => onColorChanged(color),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 4),
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: isSelected
                    ? Border.all(color: Colors.white, width: 2.4)
                    : Border.all(color: Colors.black38, width: 1),
                boxShadow: isSelected
                    ? [
                        BoxShadow(
                          color: color.withOpacity(0.6),
                          blurRadius: 6,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
            ),
          );
        }),
      ],
    );
  }
}
