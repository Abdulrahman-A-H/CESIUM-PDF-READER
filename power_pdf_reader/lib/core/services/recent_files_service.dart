import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/pdf_file_info.dart';

/// خدمة إدارة وتخزين قائمة الملفات المفتوحة مؤخراً (Recently Opened Files)
class RecentFilesService {
  static const String _keyRecentFiles = 'recent_pdf_files';
  static const int _maxRecentCount = 30;

  /// استرجاع قائمة الملفات المفتوحة مؤخراً مرتبة من الأحدث إلى الأقدم
  static Future<List<PdfFileInfo>> getRecentFiles() async {
    final prefs = await SharedPreferences.getInstance();
    final List<String> rawList = prefs.getStringList(_keyRecentFiles) ?? [];

    List<PdfFileInfo> list = [];
    for (final raw in rawList) {
      try {
        final info = PdfFileInfo.fromJson(raw);
        // التحقق من أن الملف ما زال موجوداً في الجهاز
        if (File(info.path).existsSync()) {
          list.add(info);
        }
      } catch (e) {
        // تجاهل أي مدخلات تالفة
      }
    }

    // ترتيب بحسب تاريخ آخر فتح (الأحدث أولاً)
    list.sort((a, b) => b.lastOpened.compareTo(a.lastOpened));
    return list;
  }

  /// إضافة أو تحديث ملف في قائمة الملفات المفتوحة مؤخراً
  static Future<void> recordFileOpened({
    required String filePath,
    required String fileName,
    int? sizeInBytes,
    int? pageNumber,
    int? totalPages,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    List<PdfFileInfo> currentList = await getRecentFiles();

    // حساب حجم الملف إذا لم يتم تمريره
    int actualSize = sizeInBytes ?? 0;
    if (actualSize == 0 && File(filePath).existsSync()) {
      actualSize = File(filePath).lengthSync();
    }

    // إزالة السجل القديم للملف إن وجد
    currentList.removeWhere((item) => item.path == filePath);

    // إضافة السجل المحدث في البداية
    final newEntry = PdfFileInfo(
      path: filePath,
      name: fileName,
      sizeInBytes: actualSize,
      lastOpened: DateTime.now(),
      lastPageNumber: pageNumber ?? 1,
      totalPages: totalPages ?? 0,
    );

    currentList.insert(0, newEntry);

    // الاحتفاظ بالحد الأقصى فقط
    if (currentList.length > _maxRecentCount) {
      currentList = currentList.sublist(0, _maxRecentCount);
    }

    // حفظ القائمة
    final List<String> rawList = currentList.map((e) => e.toJson()).toList();
    await prefs.setStringList(_keyRecentFiles, rawList);
  }

  /// حذف ملف مفرد من قائمة الملفات الأخيرة
  static Future<void> removeRecent(String path) async {
    final prefs = await SharedPreferences.getInstance();
    List<PdfFileInfo> currentList = await getRecentFiles();
    currentList.removeWhere((item) => item.path == path);

    final List<String> rawList = currentList.map((e) => e.toJson()).toList();
    await prefs.setStringList(_keyRecentFiles, rawList);
  }

  /// مسح سجل الملفات بالكامل
  static Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyRecentFiles);
  }
}
