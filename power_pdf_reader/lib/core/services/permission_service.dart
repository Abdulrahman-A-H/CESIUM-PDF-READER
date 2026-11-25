import 'dart:io';
import 'package:permission_handler/permission_handler.dart';

/// خدمة إدارة أذونات الذاكرة والتخزين بنمط هجين متطور (Hybrid Dual-Path)
class PermissionService {
  /// التحقق من صلاحية الوصول الشامل لجميع الملفات
  static Future<bool> hasStoragePermission() async {
    if (!Platform.isAndroid) return true;

    // لأندرويد 11 فما فوق (API 30+)
    if (await Permission.manageExternalStorage.isGranted) {
      return true;
    }

    // لأندرويد 10 فما دون
    if (await Permission.storage.isGranted) {
      return true;
    }

    return false;
  }

  /// طلب صلاحية التخزين مع مراعاة متطلبات أندرويد الحديث
  static Future<bool> requestStoragePermission() async {
    if (!Platform.isAndroid) return true;

    // 1. محاولة طلب إذن إدارة الملفات الشامل لأندرويد 11 فما فوق
    final manageStatus = await Permission.manageExternalStorage.request();
    if (manageStatus.isGranted) {
      return true;
    }

    // 2. إذا رفض المستخدم أو كان الإصدار قديماً، طلب إذن التخزين العادي (Storage)
    final storageStatus = await Permission.storage.request();
    if (storageStatus.isGranted) {
      return true;
    }

    // 3. في حال الرفض الدائم، يمكن توجيه المستخدم لصفحة إعدادات التطبيق
    return false;
  }

  /// فتح إعدادات التطبيق في أندرويد لتمكين الإذن يدوياً
  static Future<void> openSettings() async {
    await openAppSettings();
  }
}
