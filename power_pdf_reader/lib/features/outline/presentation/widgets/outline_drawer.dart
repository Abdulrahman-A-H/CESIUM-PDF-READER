import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import '../../../../core/theme/app_theme.dart';

/// لوحة الفهرس التفاعلي (Outline / Bookmarks) مع بحث سريع داخل العناوين
class OutlineDrawer extends StatefulWidget {
  final List<PdfOutlineNode> outline;
  final bool isLoading;
  final int currentPage;
  final ValueChanged<PdfDest> onSelectDest;

  const OutlineDrawer({
    super.key,
    required this.outline,
    required this.isLoading,
    required this.currentPage,
    required this.onSelectDest,
  });

  @override
  State<OutlineDrawer> createState() => _OutlineDrawerState();
}

class _OutlineSearchHit {
  final PdfOutlineNode node;
  final String breadcrumb;

  const _OutlineSearchHit({
    required this.node,
    required this.breadcrumb,
  });
}

class _OutlineDrawerState extends State<OutlineDrawer> {
  final TextEditingController _searchController = TextEditingController();
  final Set<PdfOutlineNode> _expandedNodes = <PdfOutlineNode>{};
  String _query = '';
  int _totalCount = 0;

  @override
  void initState() {
    super.initState();
    _totalCount = _countNodes(widget.outline);
    _expandFirstLevelIfSmall();
  }

  @override
  void didUpdateWidget(covariant OutlineDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.outline != widget.outline) {
      _expandedNodes.clear();
      _totalCount = _countNodes(widget.outline);
      _expandFirstLevelIfSmall();
    }
  }

  void _expandFirstLevelIfSmall() {
    // فتح المستوى الأول تلقائياً إذا كان عدد الفصول الرئيسية صغيراً ليسهل التصفح
    if (widget.outline.length <= 8) {
      for (final node in widget.outline) {
        if (node.children.isNotEmpty) {
          _expandedNodes.add(node);
        }
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  int _countNodes(List<PdfOutlineNode> nodes) {
    int total = 0;
    for (final node in nodes) {
      total += 1 + _countNodes(node.children);
    }
    return total;
  }

  static final RegExp _arabicDiacritics = RegExp(r'[\u064B-\u065F\u0670\u0640]');
  static final RegExp _multiSpace = RegExp(r'\s+');

  /// توحيد النص للبحث السريع (يدعم تجاهل التشكيل وتوحيد الهمزات/الألف في العربية)
  String _normalize(String input) {
    return input
        .toLowerCase()
        .replaceAll(_arabicDiacritics, '')
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ى', 'ي')
        .replaceAll('ة', 'ه')
        .replaceAll(_multiSpace, ' ')
        .trim();
  }

  List<_OutlineSearchHit> _collectSearchHits(
    List<PdfOutlineNode> nodes,
    String normalizedQuery, {
    List<String> ancestors = const [],
  }) {
    final hits = <_OutlineSearchHit>[];
    for (final node in nodes) {
      final cleanTitle = node.title.trim();
      final normTitle = _normalize(cleanTitle);
      final pageStr = node.dest?.pageNumber.toString() ?? '';
      if (normTitle.contains(normalizedQuery) ||
          (pageStr.isNotEmpty && pageStr == normalizedQuery)) {
        hits.add(
          _OutlineSearchHit(
            node: node,
            breadcrumb: ancestors.join(' › '),
          ),
        );
      }
      if (node.children.isNotEmpty) {
        final nextAncestors = cleanTitle.isEmpty
            ? ancestors
            : [...ancestors, cleanTitle];
        hits.addAll(
          _collectSearchHits(
            node.children,
            normalizedQuery,
            ancestors: nextAncestors,
          ),
        );
      }
    }
    return hits;
  }

  void _navigateToNode(PdfOutlineNode node) {
    final dest = node.dest;
    if (dest == null) {
      if (node.children.isNotEmpty) {
        setState(() {
          if (!_expandedNodes.add(node)) {
            _expandedNodes.remove(node);
          }
        });
      }
      return;
    }
    final onSelectDest = widget.onSelectDest;
    Navigator.of(context).pop();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      onSelectDest(dest);
    });
  }

  @override
  Widget build(BuildContext context) {
    final drawerWidth = math.min(340.0, MediaQuery.of(context).size.width * 0.86);
    final totalCount = _totalCount;
    final normalizedQuery = _normalize(_query);

    return Drawer(
      width: drawerWidth,
      backgroundColor: AppTheme.darkSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadiusDirectional.horizontal(
          start: Radius.circular(20),
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            // رأس اللوحة
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.accentAmber.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.toc_rounded,
                      color: AppTheme.accentAmber,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'الفهرس التفاعلي',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (totalCount > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppTheme.paletteGray,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '$totalCount',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    tooltip: 'إغلاق',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // شريط البحث السريع داخل الفهرس
            if (widget.outline.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: TextField(
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(fontSize: 14, color: Colors.white),
                  onChanged: (value) => setState(() => _query = value),
                  decoration: InputDecoration(
                    hintText: 'ابحث في الفهرس أو برقم الصفحة...',
                    hintStyle: TextStyle(
                      fontSize: 13,
                      color: Colors.white.withOpacity(0.45),
                    ),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 20,
                      color: Colors.white.withOpacity(0.6),
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            color: Colors.white60,
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: AppTheme.darkBackground,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: Colors.white.withOpacity(0.1)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: Colors.white.withOpacity(0.1)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppTheme.accentAmber, width: 1.2),
                    ),
                  ),
                ),
              ),

            Divider(height: 1, color: Colors.white.withOpacity(0.08)),

            // محتوى الفهرس أو نتائج البحث
            Expanded(
              child: _buildBody(normalizedQuery),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(String normalizedQuery) {
    if (widget.isLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(strokeWidth: 2.5, color: AppTheme.accentAmber),
            SizedBox(height: 12),
            Text(
              'جاري تحميل الفهرس...',
              style: TextStyle(fontSize: 13, color: Colors.white70),
            ),
          ],
        ),
      );
    }

    if (widget.outline.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.menu_book_outlined,
                size: 52,
                color: Colors.white.withOpacity(0.28),
              ),
              const SizedBox(height: 14),
              const Text(
                'لا يحتوي هذا الملف على فهرس مدمج',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'يمكنك استخدام الكبسولة الجانبية للانتقال المباشر لأي صفحة.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withOpacity(0.45),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (normalizedQuery.isNotEmpty) {
      final hits = _collectSearchHits(widget.outline, normalizedQuery);
      if (hits.isEmpty) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.search_off_rounded,
                  size: 44,
                  color: Colors.white.withOpacity(0.3),
                ),
                const SizedBox(height: 10),
                Text(
                  'لا توجد نتائج مطابقة لـ "${_query.trim()}"',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: Colors.white60),
                ),
              ],
            ),
          ),
        );
      }

      return ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: hits.length,
        separatorBuilder: (_, __) => Divider(
          height: 1,
          indent: 16,
          endIndent: 16,
          color: Colors.white.withOpacity(0.05),
        ),
        itemBuilder: (context, index) {
          final hit = hits[index];
          final pageNum = hit.node.dest?.pageNumber;
          final isCurrent = pageNum != null && pageNum == widget.currentPage;
          final displayTitle = hit.node.title.trim().isEmpty
              ? '(بدون عنوان)'
              : hit.node.title.trim();

          return InkWell(
            onTap: () => _navigateToNode(hit.node),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: isCurrent ? AppTheme.accentAmber.withOpacity(0.09) : null,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          displayTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                            color: isCurrent ? AppTheme.accentAmber : Colors.white,
                          ),
                        ),
                        if (hit.breadcrumb.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            hit.breadcrumb,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.white.withOpacity(0.45),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (pageNum != null) ...[
                    const SizedBox(width: 8),
                    _PageNumberBadge(pageNumber: pageNum, isCurrent: isCurrent),
                  ],
                ],
              ),
            ),
          );
        },
      );
    }

    // العرض الشجري الهرمي الكامل ببناء كسول (ListView.builder) لتجنب تهنيج الكتب الكبيرة
    final entries = <({PdfOutlineNode node, int depth})>[];
    void appendNodes(List<PdfOutlineNode> nodes, int depth) {
      for (final node in nodes) {
        entries.add((node: node, depth: depth));
        if (node.children.isNotEmpty && _expandedNodes.contains(node)) {
          appendNodes(node.children, depth + 1);
        }
      }
    }

    appendNodes(widget.outline, 0);

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final node = entry.node;
        final depth = entry.depth;
        final hasChildren = node.children.isNotEmpty;
        final isExpanded = _expandedNodes.contains(node);
        final pageNum = node.dest?.pageNumber;
        final isCurrent = pageNum != null && pageNum == widget.currentPage;
        final displayTitle = node.title.trim().isEmpty
            ? '(بدون عنوان)'
            : node.title.trim();

        return InkWell(
          onTap: () => _navigateToNode(node),
          child: Container(
            color: isCurrent ? AppTheme.accentAmber.withOpacity(0.09) : null,
            padding: EdgeInsetsDirectional.only(
              start: 10.0 + (depth.clamp(0, 6) * 16.0),
              end: 12,
              top: 9,
              bottom: 9,
            ),
            child: Row(
              children: [
                if (hasChildren)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      setState(() {
                        if (!_expandedNodes.add(node)) {
                          _expandedNodes.remove(node);
                        }
                      });
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        isExpanded
                            ? Icons.keyboard_arrow_down_rounded
                            : Icons.chevron_right_rounded,
                        size: 20,
                        color: Colors.white60,
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isCurrent
                            ? AppTheme.accentAmber
                            : Colors.white.withOpacity(0.28),
                      ),
                    ),
                  ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: depth == 0 ? 14 : 13,
                      fontWeight: isCurrent
                          ? FontWeight.bold
                          : (depth == 0 ? FontWeight.w600 : FontWeight.normal),
                      color: isCurrent
                          ? AppTheme.accentAmber
                          : (node.dest != null ? Colors.white : Colors.white60),
                    ),
                  ),
                ),
                if (pageNum != null) ...[
                  const SizedBox(width: 8),
                  _PageNumberBadge(pageNumber: pageNum, isCurrent: isCurrent),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PageNumberBadge extends StatelessWidget {
  final int pageNumber;
  final bool isCurrent;

  const _PageNumberBadge({
    required this.pageNumber,
    required this.isCurrent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: isCurrent
            ? AppTheme.accentAmber.withOpacity(0.22)
            : AppTheme.paletteGray.withOpacity(0.8),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '$pageNumber',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: isCurrent ? AppTheme.accentAmber : Colors.white70,
        ),
      ),
    );
  }
}
