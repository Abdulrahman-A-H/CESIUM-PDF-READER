import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/pdf_file_info.dart';

/// خدمة تصدير واستيراد أهم بيانات وإعدادات التطبيق بصيغة JSON
/// (الألوان المخصصة للوصول السريع، الألوان الأخيرة، وسجل الملفات المفتوحة مؤخراً)
class BackupService {
  static const String _keyRecentFiles = 'recent_pdf_files';
  static const String _keyQuickPenColors = 'quick_access_pen_colors_v1';
  static const String _keyQuickHighlighterColors =
      'quick_access_highlighter_colors_v1';
  static const String _keyRecentColors = 'cesium_recent_colors_v1';
  static const String keyAnnotationAuthor = 'annotation_author_v1';
  static const String _keyDarkModePreset = 'cesium_dark_mode_preset_v1';

  static const String _toolPrefix = 'cesium_tool_settings_v1_';
  static const List<String> _toolStringKeys = [
    'active_tool',
    'last_stylus_tool',
    'pen_line_style',
    'line_snap_mode',
    'line_style',
    'blend_mode',
    'eraser_mode',
  ];
  static const List<String> _toolIntKeys = [
    'pen_color',
    'line_color',
    'highlighter_color',
  ];
  static const List<String> _toolDoubleKeys = [
    'pen_thickness',
    'pen_dash_length',
    'pen_dash_gap',
    'line_thickness',
    'line_dash_length',
    'line_dash_gap',
    'highlighter_opacity',
    'stroke_size_multiplier',
    'eraser_size',
  ];
  static const List<String> _toolBoolKeys = [
    'line_arrow_start',
    'line_arrow_end',
    'draw_with_finger',
  ];

  static const int _backupVersion = 2;
  static const String _appIdentifier = 'CAESIUM PDF Reader';

  /// تجميع جميع البيانات المهمة في خريطة JSON منظمة
  static Future<Map<String, dynamic>> buildBackupMap() async {
    final prefs = await SharedPreferences.getInstance();

    final penColors = prefs.getStringList(_keyQuickPenColors);
    final highlighterColors = prefs.getStringList(_keyQuickHighlighterColors);
    final recentColors = prefs.getStringList(_keyRecentColors);
    final annotationAuthor = prefs.getString(keyAnnotationAuthor);
    final darkModePreset = prefs.getString(_keyDarkModePreset);
    final rawRecentFiles = prefs.getStringList(_keyRecentFiles) ?? const [];

    final toolSettings = <String, dynamic>{};
    for (final k in _toolStringKeys) {
      final v = prefs.getString('$_toolPrefix$k');
      if (v != null) toolSettings[k] = v;
    }
    for (final k in _toolIntKeys) {
      final v = prefs.getInt('$_toolPrefix$k');
      if (v != null) toolSettings[k] = v;
    }
    for (final k in _toolDoubleKeys) {
      final v = prefs.getDouble('$_toolPrefix$k');
      if (v != null) toolSettings[k] = v;
    }
    for (final k in _toolBoolKeys) {
      final v = prefs.getBool('$_toolPrefix$k');
      if (v != null) toolSettings[k] = v;
    }

    final recentFiles = <Map<String, dynamic>>[];
    for (final raw in rawRecentFiles) {
      try {
        final decoded = json.decode(raw);
        if (decoded is Map<String, dynamic>) {
          recentFiles.add(decoded);
        }
      } catch (_) {}
    }

    final quickAccessColors = <String, dynamic>{};
    if (penColors != null) {
      quickAccessColors['pen'] = penColors;
    }
    if (highlighterColors != null) {
      quickAccessColors['highlighter'] = highlighterColors;
    }

    return {
      'app': _appIdentifier,
      'version': _backupVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      if (quickAccessColors.isNotEmpty) 'quickAccessColors': quickAccessColors,
      if (recentColors != null) 'recentColors': recentColors,
      if (annotationAuthor != null && annotationAuthor.isNotEmpty)
        'annotationAuthor': annotationAuthor,
      if (darkModePreset != null && darkModePreset.isNotEmpty)
        'darkModePreset': darkModePreset,
      if (toolSettings.isNotEmpty) 'toolSettings': toolSettings,
      'recentFiles': recentFiles,
    };
  }

  /// تحويل النسخة الاحتياطية إلى نص JSON منسق وقابل للقراءة
  static Future<String> buildBackupJson() async {
    final map = await buildBackupMap();
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  /// تصدير البيانات إلى ملف JSON يختار المستخدم مكان حفظه
  static Future<({bool success, bool cancelled, String? path, String? error})>
      exportToJsonFile() async {
    try {
      final jsonContent = await buildBackupJson();
      final bytes = Uint8List.fromList(utf8.encode(jsonContent));
      final timestamp = DateFormat('yyyy-MM-dd_HH-mm').format(DateTime.now());
      final fileName = 'caesium_backup_$timestamp.json';

      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'تصدير بيانات وإعدادات التطبيق',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: bytes,
      );

      if (savedPath == null || savedPath.isEmpty) {
        return (success: false, cancelled: true, path: null, error: null);
      }

      // على أنظمة سطح المكتب قد يعيد saveFile المسار فقط دون كتابة البايتات
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(savedPath).writeAsBytes(bytes, flush: true);
      }

      return (success: true, cancelled: false, path: savedPath, error: null);
    } catch (e) {
      return (success: false, cancelled: false, path: null, error: e.toString());
    }
  }

  /// استيراد البيانات من نص JSON وحفظها في SharedPreferences
  static Future<({bool success, int restoredSections, String? error})>
      importFromJsonString(String jsonContent) async {
    try {
      final decoded = json.decode(jsonContent);
      if (decoded is! Map<String, dynamic>) {
        return (
          success: false,
          restoredSections: 0,
          error: 'صيغة ملف النسخة الاحتياطية غير صالحة.',
        );
      }

      final prefs = await SharedPreferences.getInstance();
      int restoredSections = 0;

      final quickAccess = decoded['quickAccessColors'];
      if (quickAccess is Map<String, dynamic>) {
        final pen = _sanitizeHexList(quickAccess['pen']);
        if (pen != null) {
          await prefs.setStringList(_keyQuickPenColors, pen);
          restoredSections++;
        }

        final highlighter = _sanitizeHexList(quickAccess['highlighter']);
        if (highlighter != null) {
          await prefs.setStringList(_keyQuickHighlighterColors, highlighter);
          restoredSections++;
        }
      }

      final recentColors = _sanitizeHexList(decoded['recentColors']);
      if (recentColors != null) {
        await prefs.setStringList(_keyRecentColors, recentColors);
        restoredSections++;
      }

      final rawAuthor = decoded['annotationAuthor'];
      if (rawAuthor is String && rawAuthor.trim().isNotEmpty) {
        await prefs.setString(keyAnnotationAuthor, rawAuthor.trim());
        restoredSections++;
      }

      final rawDarkMode = decoded['darkModePreset'];
      if (rawDarkMode is String && rawDarkMode.trim().isNotEmpty) {
        await prefs.setString(_keyDarkModePreset, rawDarkMode.trim());
        restoredSections++;
      }

      final rawToolSettings = decoded['toolSettings'];
      if (rawToolSettings is Map<String, dynamic>) {
        int restoredToolKeys = 0;
        for (final k in _toolStringKeys) {
          final v = rawToolSettings[k];
          if (v is String) {
            await prefs.setString('$_toolPrefix$k', v);
            restoredToolKeys++;
          }
        }
        for (final k in _toolIntKeys) {
          final v = rawToolSettings[k];
          if (v is int) {
            await prefs.setInt('$_toolPrefix$k', v);
            restoredToolKeys++;
          }
        }
        for (final k in _toolDoubleKeys) {
          final v = rawToolSettings[k];
          if (v is num) {
            await prefs.setDouble('$_toolPrefix$k', v.toDouble());
            restoredToolKeys++;
          }
        }
        for (final k in _toolBoolKeys) {
          final v = rawToolSettings[k];
          if (v is bool) {
            await prefs.setBool('$_toolPrefix$k', v);
            restoredToolKeys++;
          }
        }
        if (restoredToolKeys > 0) {
          restoredSections++;
        }
      }

      final rawRecentFiles = decoded['recentFiles'];
      if (rawRecentFiles is List) {
        final encodedFiles = <String>[];
        for (final entry in rawRecentFiles) {
          try {
            if (entry is Map<String, dynamic>) {
              final info = PdfFileInfo.fromMap(entry);
              if (info.path.isNotEmpty) {
                encodedFiles.add(info.toJson());
              }
            } else if (entry is String) {
              final info = PdfFileInfo.fromJson(entry);
              if (info.path.isNotEmpty) {
                encodedFiles.add(info.toJson());
              }
            }
          } catch (_) {}
        }
        await prefs.setStringList(_keyRecentFiles, encodedFiles);
        restoredSections++;
      }

      if (restoredSections == 0) {
        return (
          success: false,
          restoredSections: 0,
          error: 'لم يتم العثور على إعدادات أو ألوان صالحة داخل الملف.',
        );
      }

      return (success: true, restoredSections: restoredSections, error: null);
    } on FormatException {
      return (
        success: false,
        restoredSections: 0,
        error: 'تعذر قراءة الملف: صيغة JSON غير صحيحة.',
      );
    } catch (e) {
      return (success: false, restoredSections: 0, error: e.toString());
    }
  }

  /// اختيار ملف JSON من الجهاز واستيراد بياناته
  static Future<
      ({bool success, bool cancelled, int restoredSections, String? error})>
      importFromJsonFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
        allowMultiple: false,
        withData: true,
      );

      if (result == null || result.files.isEmpty) {
        return (
          success: false,
          cancelled: true,
          restoredSections: 0,
          error: null,
        );
      }

      final file = result.files.single;
      String? content;
      if (file.bytes != null) {
        content = utf8.decode(file.bytes!);
      } else if (file.path != null && file.path!.isNotEmpty) {
        content = await File(file.path!).readAsString();
      }

      if (content == null || content.trim().isEmpty) {
        return (
          success: false,
          cancelled: false,
          restoredSections: 0,
          error: 'الملف المختار فارغ أو تعذرت قراءته.',
        );
      }

      final importResult = await importFromJsonString(content);
      return (
        success: importResult.success,
        cancelled: false,
        restoredSections: importResult.restoredSections,
        error: importResult.error,
      );
    } catch (e) {
      return (
        success: false,
        cancelled: false,
        restoredSections: 0,
        error: e.toString(),
      );
    }
  }

  /// التحقق من قائمة أكواد الألوان (HEX من 6 خانات) وتوحيد تنسيقها
  static List<String>? _sanitizeHexList(dynamic raw) {
    if (raw is! List) return null;
    final sanitized = <String>[];
    final hexPattern = RegExp(r'^[0-9A-Fa-f]{6}$');
    for (final item in raw) {
      if (item is! String) continue;
      final normalized = item.trim().replaceFirst('#', '').toUpperCase();
      if (hexPattern.hasMatch(normalized) && !sanitized.contains(normalized)) {
        sanitized.add(normalized);
      }
    }
    return sanitized;
  }
}
