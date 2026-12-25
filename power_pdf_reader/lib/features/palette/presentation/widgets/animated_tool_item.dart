import 'package:flutter/material.dart';

/// عنصر أداة نظيف وثابت بدون قصّ (Docked Toolbar Item)
class AnimatedToolItem extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool isSelected;
  final VoidCallback onTap;
  final Color? activeColor;

  const AnimatedToolItem({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.isSelected,
    required this.onTap,
    this.activeColor,
  });

  @override
  Widget build(BuildContext context) {
    final highlight = activeColor ?? Colors.amber;

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: isSelected
                ? highlight.withOpacity(0.2)
                : Colors.white.withOpacity(0.04),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? highlight.withOpacity(0.85) : Colors.white.withOpacity(0.06),
              width: 1.2,
            ),
          ),
          child: Icon(
            icon,
            size: 18,
            color: isSelected ? highlight : Colors.white.withOpacity(0.75),
          ),
        ),
      ),
    );
  }
}
