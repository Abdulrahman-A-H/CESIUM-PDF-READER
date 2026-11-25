import 'package:flutter/material.dart';
import 'package:power_pdf_reader/features/annotations/domain/models/pdf_annotation.dart';
import 'package:power_pdf_reader/features/palette/domain/tool_color_presets.dart';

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

  /// فتح نافذة عجلة الألوان الكاملة لاختيار أي لون حر
  void _openFullColorPicker(BuildContext context) {
    const fullPalette = [
      Color(0xFF000000), Color(0xFF424242), Color(0xFF757575), Color(0xFFBDBDBD), Color(0xFFFFFFFF),
      Color(0xFFD32F2F), Color(0xFFC2185B), Color(0xFF7B1FA2), Color(0xFF512DA8), Color(0xFF303F9F),
      Color(0xFF1976D2), Color(0xFF0288D1), Color(0xFF0097A7), Color(0xFF00796B), Color(0xFF388E3C),
      Color(0xFF689F38), Color(0xFFAFB42B), Color(0xFFFBC02D), Color(0xFFFFA000), Color(0xFFF57C00),
      Color(0xFFE64A19), Color(0xFF5D4037), Color(0xFFFFEB3B), Color(0xFF00E676), Color(0xFF00E5FF),
    ];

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
                  children: fullPalette.map((c) {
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
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.3),
                              blurRadius: 4,
                            ),
                          ],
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
