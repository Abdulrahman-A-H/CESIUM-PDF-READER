import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../../stamps/presentation/stamp_manager_screen.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as p;
import '../../../core/models/pdf_file_info.dart';
import '../../../core/services/backup_service.dart';
import '../../../core/services/intent_handler.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/services/recent_files_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../pdf_viewer/presentation/pdf_viewer_screen.dart';

/// شاشة الدخول الرئيسية (Landing Dashboard): اختيار الملفات + قائمة الملفات الأخيرة
class LandingScreen extends StatefulWidget {
  const LandingScreen({super.key});

  @override
  State<LandingScreen> createState() => _LandingScreenState();
}

class _LandingScreenState extends State<LandingScreen> {
  List<PdfFileInfo> _recentFiles = [];
  List<PdfFileInfo> _deviceFiles = [];
  bool _isLoading = true;
  bool _hasStoragePermission = true;

  @override
  void initState() {
    super.initState();
    _checkPermissionsAndLoad();
  }

  Future<void> _checkPermissionsAndLoad() async {
    setState(() => _isLoading = true);
    final hasPermission = await PermissionService.hasStoragePermission();
    final recents = await RecentFilesService.getRecentFiles();
    final devicePdfs = hasPermission ? await _scanDevicePdfs() : <PdfFileInfo>[];

    if (mounted) {
      setState(() {
        _hasStoragePermission = hasPermission;
        _recentFiles = recents;
        _deviceFiles = devicePdfs;
        _isLoading = false;
      });
    }
  }

  /// فحص مجلدات الجهاز الشائعة لعرض ملفات الـ PDF بمسارها الحقيقي المباشر (بدون نسخ Cache)
  Future<List<PdfFileInfo>> _scanDevicePdfs() async {
    if (!Platform.isAndroid) return [];
    final dirsToScan = [
      '/storage/emulated/0/Download',
      '/storage/emulated/0/Documents',
      '/storage/emulated/0/Books',
    ];
    final List<PdfFileInfo> found = [];

    for (final dirPath in dirsToScan) {
      try {
        final dir = Directory(dirPath);
        if (!dir.existsSync()) continue;
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is File && entity.path.toLowerCase().endsWith('.pdf')) {
            try {
              final stat = entity.statSync();
              found.add(PdfFileInfo(
                path: entity.path,
                name: p.basename(entity.path),
                sizeInBytes: stat.size,
                lastOpened: stat.modified,
              ));
              if (found.length >= 40) break;
            } catch (_) {}
          }
        }
      } catch (_) {}
    }

    found.sort((a, b) => b.lastOpened.compareTo(a.lastOpened));
    return found;
  }

  /// طلب أذونات التخزين
  Future<void> _requestPermissions() async {
    final granted = await PermissionService.requestStoragePermission();
    if (granted) {
      _checkPermissionsAndLoad();
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'يتطلب التطبيق صلاحية الذاكرة للوصول إلى مستنداتك وتعديلها',
              style: TextStyle(fontFamily: 'sans-serif'),
            ),
            action: SnackBarAction(
              label: 'الإعدادات',
              onPressed: PermissionService.openSettings,
            ),
          ),
        );
      }
    }
  }

  /// فتح نافذة تعديل اسم المؤلف (Author) المحفوظ داخل تعليقات الـ PDF
  Future<void> _editAnnotationAuthor() async {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getString(BackupService.keyAnnotationAuthor) ?? '';
    if (!mounted) return;

    final controller = TextEditingController(text: current);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اسم المؤلف (Author)'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            hintText: 'مثال: Abdulrahman',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (saved == null) return;
    if (saved.isEmpty) {
      await prefs.remove(BackupService.keyAnnotationAuthor);
    } else {
      await prefs.setString(BackupService.keyAnnotationAuthor, saved);
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved.isEmpty
              ? 'تم مسح اسم المؤلف الافتراضي'
              : 'تم حفظ اسم المؤلف: $saved',
        ),
      ),
    );
  }

  /// تصدير أهم بيانات وإعدادات التطبيق إلى ملف JSON
  Future<void> _exportBackup() async {
    final result = await BackupService.exportToJsonFile();
    if (!mounted || result.cancelled) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.success
              ? 'تم تصدير الإعدادات والألوان بصيغة JSON بنجاح'
              : 'تعذر التصدير: ${result.error ?? "خطأ غير معروف"}',
        ),
      ),
    );
  }

  /// استيراد بيانات وإعدادات التطبيق من ملف JSON محفوظ مسبقاً
  Future<void> _importBackup() async {
    final result = await BackupService.importFromJsonFile();
    if (!mounted || result.cancelled) return;

    if (result.success) {
      await _checkPermissionsAndLoad();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم استيراد الإعدادات والألوان بنجاح (أعد فتح التطبيق لتحديث شريط الأدوات)'),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تعذر الاستيراد: ${result.error ?? "خطأ غير معروف"}'),
        ),
      );
    }
  }

  /// اختيار ملف PDF من ذاكرة الهاتف عبر مستعرض النظام (SAF) بدون نسخ Cache منفصلة
  Future<void> _pickFile() async {
    try {
      if (Platform.isAndroid) {
        final doc = await IntentHandler.pickPdfDocument();
        if (doc != null) {
          _openPdf(
            filePath: doc.path,
            fileName: doc.name,
            sourceUri: doc.sourceUri,
            isWritable: doc.isWritable,
          );
        }
        return;
      }

      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        allowMultiple: false,
      );

      if (result != null && result.files.single.path != null) {
        final filePath = result.files.single.path!;
        final fileName = result.files.single.name;
        final fileSize = result.files.single.size;

        _openPdf(filePath: filePath, fileName: fileName, fileSize: fileSize);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر فتح الملف: $e')),
        );
      }
    }
  }

  /// فتح شاشة القراءة وتسجيل الملف في القائمة الأخيرة
  Future<void> _openPdf({
    required String filePath,
    required String fileName,
    String? sourceUri,
    bool isWritable = true,
    int? fileSize,
    int initialPage = 1,
  }) async {
    String resolvedPath = filePath;
    String resolvedName = fileName;
    String? resolvedSourceUri = sourceUri;
    bool resolvedWritable = isWritable;

    // إذا كان الملف من السجل ومرتبطاً بـ Content URI، نحدّث نسخة العمل من الملف الأصلي
    if (Platform.isAndroid && sourceUri != null && sourceUri.isNotEmpty) {
      final refreshed = await IntentHandler.resolveContentUri(sourceUri);
      if (refreshed != null) {
        resolvedPath = refreshed.path;
        resolvedName = refreshed.name;
        resolvedSourceUri = refreshed.sourceUri;
        resolvedWritable = refreshed.isWritable;
      } else if (!File(resolvedPath).existsSync()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('تعذر الوصول إلى الملف الأصلي؛ ربما تم نقله أو حذفه.'),
            ),
          );
        }
        return;
      }
    }

    if (!mounted) return;

    // تسجيل الملف في السجل
    RecentFilesService.recordFileOpened(
      filePath: resolvedPath,
      fileName: resolvedName,
      sourceUri: resolvedSourceUri,
      sizeInBytes: fileSize,
      pageNumber: initialPage,
    );

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PdfViewerScreen(
          filePath: resolvedPath,
          fileName: resolvedName,
          sourceUri: resolvedSourceUri,
          isWritable: resolvedWritable,
          initialPage: initialPage,
        ),
      ),
    ).then((_) {
      // تحديث قائمة الملفات الأخيرة فور العودة من شاشة القراءة
      _checkPermissionsAndLoad();
    });
  }

  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat('yyyy/MM/dd - hh:mm a');

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppTheme.accentBlue.withOpacity(0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.picture_as_pdf, color: AppTheme.accentBlue, size: 22),
            ),
            const SizedBox(width: 12),
            const Text(
              'CAESIUM PDF Reader',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            tooltip: 'الإعدادات والنسخ الاحتياطي',
            onSelected: (value) {
              if (value == 'author') {
                _editAnnotationAuthor();
              } else if (value == 'stamps') {
                StampManagerScreen.open(context);
              } else if (value == 'export') {
                _exportBackup();
              } else if (value == 'import') {
                _importBackup();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'author',
                child: Row(
                  children: [
                    Icon(Icons.person_outline_rounded, size: 20),
                    SizedBox(width: 10),
                    Text('اسم المؤلف (Author)'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'stamps',
                child: Row(
                  children: [
                    Icon(Icons.approval_outlined, size: 20),
                    SizedBox(width: 10),
                    Text('مدير الأختام (Stamps)'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'export',
                child: Row(
                  children: [
                    Icon(Icons.file_upload_outlined, size: 20),
                    SizedBox(width: 10),
                    Text('تصدير البيانات (JSON)'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'import',
                child: Row(
                  children: [
                    Icon(Icons.file_download_outlined, size: 20),
                    SizedBox(width: 10),
                    Text('استيراد البيانات (JSON)'),
                  ],
                ),
              ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'تحديث',
            onPressed: _checkPermissionsAndLoad,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _checkPermissionsAndLoad,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  // بطاقة تنبيه الصلاحيات إذا لم تكن ممنوحة
                  if (!_hasStoragePermission) ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.amber.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.amber.withOpacity(0.3)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 32),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'صلاحية التخزين مطلوبة',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'يحتاج التطبيق للوصول للذاكرة لفتح وتعديل ملفاتك وحفظها تلقائياً',
                                  style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.7)),
                                ),
                              ],
                            ),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.amber,
                              foregroundColor: Colors.black,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            ),
                            onPressed: _requestPermissions,
                            child: const Text('منح الإذن', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],

                  // بطاقة اختيار ملف جديد (Hero Action Card)
                  InkWell(
                    onTap: _pickFile,
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            AppTheme.paletteGray,
                            AppTheme.paletteGray.withOpacity(0.7),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.3),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                        border: Border.all(color: Colors.white.withOpacity(0.08)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: AppTheme.accentBlue.withOpacity(0.2),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.folder_open_rounded, color: AppTheme.accentBlue, size: 34),
                          ),
                          const SizedBox(width: 18),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'فتح ملف PDF',
                                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'اختر مستنداً من ذاكرة الجهاز للتصفح والتعديل المباشر',
                                  style: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.65)),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.arrow_forward_ios_rounded, size: 18, color: Colors.white54),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 32),

                  // عنوان قسم الملفات الأخيرة
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'الملفات المفتوحة مؤخراً',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                      if (_recentFiles.isNotEmpty)
                        TextButton(
                          onPressed: () async {
                            await RecentFilesService.clearAll();
                            _checkPermissionsAndLoad();
                          },
                          child: const Text('مسح السجل', style: TextStyle(color: Colors.redAccent, fontSize: 13)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // قائمة الملفات الأخيرة
                  if (_recentFiles.isEmpty) ...[
                    Container(
                      padding: const EdgeInsets.all(40),
                      alignment: Alignment.center,
                      child: Column(
                        children: [
                          Icon(Icons.history_toggle_off, size: 54, color: Colors.white.withOpacity(0.2)),
                          const SizedBox(height: 12),
                          Text(
                            'لا توجد ملفات مفتوحة مؤخراً',
                            style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 14),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    ...List.generate(_recentFiles.length, (index) {
                      final item = _recentFiles[index];
                      return Dismissible(
                        key: Key(item.path),
                        direction: DismissDirection.endToStart,
                        background: Container(
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          decoration: BoxDecoration(
                            color: Colors.red.withOpacity(0.8),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(Icons.delete, color: Colors.white),
                        ),
                        onDismissed: (_) {
                          RecentFilesService.removeRecent(item.path);
                          setState(() => _recentFiles.removeAt(index));
                        },
                        child: Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            leading: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Colors.redAccent.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.picture_as_pdf, color: Colors.redAccent, size: 26),
                            ),
                            title: Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                '${item.formattedSize}  •  ${dateFormat.format(item.lastOpened)}',
                                style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.5)),
                              ),
                            ),
                            trailing: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.06),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                'ص ${item.lastPageNumber}',
                                style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.8)),
                              ),
                            ),
                            onTap: () {
                              _openPdf(
                                filePath: item.path,
                                fileName: item.name,
                                sourceUri: item.sourceUri,
                                isWritable: _hasStoragePermission || item.sourceUri != null,
                                fileSize: item.sizeInBytes,
                                initialPage: item.lastPageNumber,
                              );
                            },
                          ),
                        ),
                      );
                    }),
                  ],

                  if (_deviceFiles.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    const Text(
                      'ملفات الجهاز المباشرة (Download / Documents)',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),
                    ..._deviceFiles.map((item) => Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            leading: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppTheme.accentBlue.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.description_rounded, color: AppTheme.accentBlue, size: 24),
                            ),
                            title: Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                            ),
                            subtitle: Text(
                              '${item.formattedSize}  •  ${p.dirname(item.path).replaceFirst('/storage/emulated/0', '')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.5)),
                            ),
                            onTap: () {
                              _openPdf(
                                filePath: item.path,
                                fileName: item.name,
                                isWritable: _hasStoragePermission,
                                fileSize: item.sizeInBytes,
                              );
                            },
                          ),
                        )),
                  ],
                ],
              ),
            ),
    );
  }
}
