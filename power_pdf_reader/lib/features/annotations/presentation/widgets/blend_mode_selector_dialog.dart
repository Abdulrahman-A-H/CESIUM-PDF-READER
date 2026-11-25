import 'package:flutter/material.dart';
import '../../domain/models/pdf_annotation.dart';

/// نافذة وشيت اختيار وضع المزج المتقدم (Blend Mode Selector)
class BlendModeSelectorDialog extends StatelessWidget {
  final AnnotationBlendMode selectedMode;
  final ValueChanged<AnnotationBlendMode> onModeSelected;

  const BlendModeSelectorDialog({
    super.key,
    required this.selectedMode,
    required this.onModeSelected,
  });

  static Future<AnnotationBlendMode?> show(
    BuildContext context, {
    required AnnotationBlendMode currentMode,
  }) {
    return showModalBottomSheet<AnnotationBlendMode>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return BlendModeSelectorDialog(
          selectedMode: currentMode,
          onModeSelected: (mode) => Navigator.pop(context, mode),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 18),
            const Row(
              children: [
                Icon(Icons.layers_rounded, color: Color(0xFF2979FF), size: 24),
                SizedBox(width: 10),
                Text(
                  'وضع مزج الطبقات (Blend Mode)',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'اختر كيفية تفاعل لون التظليل أو الشكل مع النصوص والعناصر التحتية في الـ PDF',
              style: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.6)),
            ),
            const SizedBox(height: 16),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: AnnotationBlendMode.values.length,
                separatorBuilder: (_, __) => const Divider(height: 1, color: Colors.white10),
                itemBuilder: (context, index) {
                  final mode = AnnotationBlendMode.values[index];
                  final isSelected = mode == selectedMode;

                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: isSelected ? const Color(0xFF2979FF).withOpacity(0.2) : Colors.white.withOpacity(0.05),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isSelected ? Icons.check_circle_rounded : Icons.circle_outlined,
                        color: isSelected ? const Color(0xFF2979FF) : Colors.white54,
                        size: 20,
                      ),
                    ),
                    title: Text(
                      mode.label,
                      style: TextStyle(
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                        color: isSelected ? Colors.white : Colors.white.withOpacity(0.85),
                      ),
                    ),
                    subtitle: Text(
                      mode.description,
                      style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.5)),
                    ),
                    trailing: mode == AnnotationBlendMode.multiply
                        ? Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.amber.withOpacity(0.2),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'موصى به',
                              style: TextStyle(color: Colors.amber, fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          )
                        : null,
                    onTap: () => onModeSelected(mode),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
