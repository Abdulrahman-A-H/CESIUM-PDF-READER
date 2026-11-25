import 'package:flutter/material.dart';
import '../../annotations/domain/models/pdf_annotation.dart';

/// خريطة الألوان المخصصة لكل نوع أداة تلقائياً (Smart Tool Color Presets)
class ToolColorPresets {
  /// ألوان أقلام الحبر والرصاص (داكنة واحترافية)
  static const List<Color> penPresets = [
    Color(0xFF1E88E5), // أزرق حبري ملكي
    Color(0xFF212121), // أسود أونيكس
    Color(0xFFE53935), // أحمر تصحيح
    Color(0xFF43A047), // أخضر غامق
  ];

  /// ألوان أقلام التظليل الهايلايتر (نيون فاقعة ونصف شفافة)
  static const List<Color> highlighterPresets = [
    Color(0xFFFFEB3B), // أصفر نيون كلاسيكي
    Color(0xFF00E676), // أخضر فوسفوري
    Color(0xFF00E5FF), // سماوي ساطع
    Color(0xFFFF4081), // وردي نيون
  ];

  /// الحصول على قائمة الألوان الأربعة الأنسب للأداة النشطة حالياً
  static List<Color> getPresetsForTool(AnnotationType? tool) {
    if (tool == AnnotationType.highlightRect || tool == AnnotationType.chiselHighlighter) {
      return highlighterPresets;
    }
    return penPresets;
  }
}
