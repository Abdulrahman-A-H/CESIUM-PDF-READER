import 'package:flutter/material.dart';

/// عنصر أداة تفاعلي بحركة بروز فيزيائية واقعية (The Skeuomorphic Pop)
/// يرتفع للأعلى بمقدار (-14px) ويكبر عند تحديده وكأنه سُحب من المقلمة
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
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutBack, // منحنى نابض فيزيائي فخم
          transform: Matrix4.translationValues(0, isSelected ? -12.0 : 0.0, 0.0),
          child: AnimatedScale(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            scale: isSelected ? 1.15 : 0.95,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isSelected
                    ? (activeColor ?? Colors.amber).withOpacity(0.2)
                    : Colors.white.withOpacity(0.04),
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected
                      ? (activeColor ?? Colors.amber).withOpacity(0.8)
                      : Colors.transparent,
                  width: 1.5,
                ),
                boxShadow: isSelected
                    ? [
                        BoxShadow(
                          color: (activeColor ?? Colors.amber).withOpacity(0.35),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              child: Icon(
                icon,
                size: 20,
                color: isSelected ? (activeColor ?? Colors.amber) : Colors.white.withOpacity(0.75),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
