import 'dart:ui';
import 'package:flutter/material.dart';

/// شريط التمرير السريع الذكي مع نافذة القفز للصفحات (Smart Fast-Scroller & Jump-to-Page)
class FastScrollerThumb extends StatefulWidget {
  final int currentPage;
  final int totalPages;
  final ValueChanged<int> onJumpToPage;

  const FastScrollerThumb({
    super.key,
    required this.currentPage,
    required this.totalPages,
    required this.onJumpToPage,
  });

  @override
  State<FastScrollerThumb> createState() => _FastScrollerThumbState();
}

class _FastScrollerThumbState extends State<FastScrollerThumb> {
  bool _isDragging = false;
  double _thumbPositionRatio = 0.0;

  @override
  void didUpdateWidget(covariant FastScrollerThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isDragging && widget.totalPages > 0) {
      _thumbPositionRatio = (widget.currentPage - 1) / (widget.totalPages > 1 ? widget.totalPages - 1 : 1);
    }
  }

  /// فتح نافذة القفز الزجاجية الفخمة (Glassmorphic Jump to Page Dialog)
  void _openJumpDialog(BuildContext context) {
    final textController = TextEditingController(text: widget.currentPage.toString());
    double sliderValue = widget.currentPage.toDouble();

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: Dialog(
                backgroundColor: const Color(0xFF1E1E1E).withOpacity(0.92),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                  side: BorderSide(color: Colors.white.withOpacity(0.12)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.amber.withOpacity(0.15),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.flight_takeoff_rounded, color: Colors.amber, size: 28),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'القفز إلى صفحة',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'المستند يحتوي على ${widget.totalPages} صفحة',
                        style: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.6)),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 100,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.3),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.white24),
                            ),
                            child: TextField(
                              controller: textController,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                              decoration: const InputDecoration(border: InputBorder.none),
                              onChanged: (val) {
                                final parsed = int.tryParse(val);
                                if (parsed != null && parsed >= 1 && parsed <= widget.totalPages) {
                                  setDialogState(() {
                                    sliderValue = parsed.toDouble();
                                  });
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '/ ${widget.totalPages}',
                            style: TextStyle(fontSize: 16, color: Colors.white.withOpacity(0.5)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      if (widget.totalPages > 1)
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            activeTrackColor: Colors.amber,
                            thumbColor: Colors.amber,
                          ),
                          child: Slider(
                            value: sliderValue.clamp(1.0, widget.totalPages.toDouble()),
                            min: 1.0,
                            max: widget.totalPages.toDouble(),
                            divisions: widget.totalPages > 1 ? widget.totalPages - 1 : 1,
                            onChanged: (val) {
                              setDialogState(() {
                                sliderValue = val;
                                textController.text = val.round().toString();
                              });
                            },
                          ),
                        ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: Text('إلغاء', style: TextStyle(color: Colors.white.withOpacity(0.7))),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.amber,
                                foregroundColor: Colors.black,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              onPressed: () {
                                final target = int.tryParse(textController.text);
                                if (target != null && target >= 1 && target <= widget.totalPages) {
                                  widget.onJumpToPage(target);
                                }
                                Navigator.pop(ctx);
                              },
                              child: const Text('انتقال', style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.totalPages <= 1) return const SizedBox.shrink();

    final screenHeight = MediaQuery.of(context).size.height;
    final topPadding = 100.0;
    final bottomPadding = 120.0;
    final availableTrackHeight = screenHeight - topPadding - bottomPadding;
    final thumbTop = topPadding + (_thumbPositionRatio * availableTrackHeight).clamp(0.0, availableTrackHeight);

    return Positioned(
      right: 4,
      top: thumbTop,
      child: GestureDetector(
        onVerticalDragStart: (_) => setState(() => _isDragging = true),
        onVerticalDragUpdate: (details) {
          setState(() {
            final newTop = (thumbTop - topPadding + details.delta.dy).clamp(0.0, availableTrackHeight);
            _thumbPositionRatio = newTop / availableTrackHeight;
            final targetPage = (1 + (_thumbPositionRatio * (widget.totalPages - 1))).round();
            widget.onJumpToPage(targetPage);
          });
        },
        onVerticalDragEnd: (_) => setState(() => _isDragging = false),
        onTap: () => _openJumpDialog(context),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // مؤشر رقم الصفحة المنبثق أثناء السحب
            if (_isDragging)
              Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.amber,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withOpacity(0.3), blurRadius: 8),
                  ],
                ),
                child: Text(
                  'ص ${widget.currentPage}',
                  style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),

            // المقبض الجانبي الأنيق
            Container(
              width: 22,
              height: 48,
              decoration: BoxDecoration(
                color: const Color(0xFF393939).withOpacity(0.9),
                borderRadius: const BorderRadius.horizontal(left: Radius.circular(12)),
                border: Border.all(color: Colors.white.withOpacity(0.18)),
                boxShadow: [
                  BoxShadow(color: Colors.black.withOpacity(0.35), blurRadius: 6),
                ],
              ),
              child: const Icon(Icons.unfold_more_rounded, size: 16, color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }
}
