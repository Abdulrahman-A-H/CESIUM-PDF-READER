import 'dart:ui';
import 'package:flutter/material.dart';

/// شريط التمرير السريع الذكي مع نافذة القفز للصفحات (Smart Fast-Scroller & Jump-to-Page)
class FastScrollerThumb extends StatefulWidget {
  final int currentPage;
  final int totalPages;
  final void Function(int page, {bool animate}) onJumpToPage;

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
  int? _lastDraggedPage;

  @override
  void initState() {
    super.initState();
    _syncThumbRatio();
  }

  void _syncThumbRatio() {
    if (widget.totalPages > 0) {
      _thumbPositionRatio =
          ((widget.currentPage - 1) / (widget.totalPages > 1 ? widget.totalPages - 1 : 1))
              .clamp(0.0, 1.0);
    }
  }

  @override
  void didUpdateWidget(covariant FastScrollerThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isDragging && widget.totalPages > 0) {
      _syncThumbRatio();
    }
  }

  /// تحويل الأرقام العربية/الفارسية إلى أرقام إنجليزية قياسية قبل التحليل
  int? _parsePageNumber(String raw) {
    const arabicIndic = '٠١٢٣٤٥٦٧٨٩';
    const persianIndic = '۰۱۲۳۴۵۶۷۸۹';
    final buffer = StringBuffer();
    for (final rune in raw.trim().runes) {
      final ch = String.fromCharCode(rune);
      final arabicIdx = arabicIndic.indexOf(ch);
      if (arabicIdx != -1) {
        buffer.write(arabicIdx);
        continue;
      }
      final persianIdx = persianIndic.indexOf(ch);
      if (persianIdx != -1) {
        buffer.write(persianIdx);
        continue;
      }
      buffer.write(ch);
    }
    return int.tryParse(buffer.toString());
  }

  /// فتح نافذة القفز الزجاجية الفخمة (Glassmorphic Jump to Page Dialog)
  void _openJumpDialog(BuildContext context) {
    final initialText = widget.currentPage.toString();
    final textController = TextEditingController(text: initialText)
      ..selection = TextSelection(baseOffset: 0, extentOffset: initialText.length);
    double sliderValue = widget.currentPage.toDouble().clamp(1.0, widget.totalPages.toDouble());
    String? errorText;

    showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void submitJump() {
              final target = _parsePageNumber(textController.text);
              if (target == null || target < 1 || target > widget.totalPages) {
                setDialogState(() {
                  errorText = 'أدخل رقماً بين 1 و ${widget.totalPages}';
                });
                return;
              }
              final onJumpToPage = widget.onJumpToPage;
              FocusManager.instance.primaryFocus?.unfocus();
              Navigator.pop(ctx);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                onJumpToPage(target, animate: false);
              });
            }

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
                              border: Border.all(
                                color: errorText != null ? Colors.redAccent : Colors.white24,
                              ),
                            ),
                            child: TextField(
                              controller: textController,
                              autofocus: true,
                              keyboardType: TextInputType.number,
                              textInputAction: TextInputAction.go,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                              decoration: const InputDecoration(border: InputBorder.none),
                              onChanged: (val) {
                                final parsed = _parsePageNumber(val);
                                setDialogState(() {
                                  errorText = null;
                                  if (parsed != null && parsed >= 1 && parsed <= widget.totalPages) {
                                    sliderValue = parsed.toDouble();
                                  }
                                });
                              },
                              onSubmitted: (_) => submitJump(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '/ ${widget.totalPages}',
                            style: TextStyle(fontSize: 16, color: Colors.white.withOpacity(0.5)),
                          ),
                        ],
                      ),
                      if (errorText != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          errorText!,
                          style: const TextStyle(fontSize: 12, color: Colors.redAccent),
                        ),
                      ],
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
                            divisions: widget.totalPages <= 200 ? widget.totalPages - 1 : null,
                            onChanged: (val) {
                              final rounded = val.round().toString();
                              setDialogState(() {
                                errorText = null;
                                sliderValue = val;
                                textController.value = TextEditingValue(
                                  text: rounded,
                                  selection: TextSelection.collapsed(offset: rounded.length),
                                );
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
                              onPressed: submitJump,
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
    ).whenComplete(textController.dispose);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.totalPages <= 1) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        const topPadding = 100.0;
        const bottomPadding = 120.0;
        final availableTrackHeight =
            (constraints.maxHeight - topPadding - bottomPadding).clamp(1.0, double.infinity);
        final thumbTop =
            topPadding + (_thumbPositionRatio * availableTrackHeight).clamp(0.0, availableTrackHeight);

        return Stack(
          children: [
            Positioned(
              right: 4,
              top: thumbTop,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragStart: (_) {
                  _lastDraggedPage = widget.currentPage;
                  setState(() => _isDragging = true);
                },
                onVerticalDragUpdate: (details) {
                  setState(() {
                    final newTop =
                        (thumbTop - topPadding + details.delta.dy).clamp(0.0, availableTrackHeight);
                    _thumbPositionRatio = newTop / availableTrackHeight;
                  });
                  final targetPage = (1 + (_thumbPositionRatio * (widget.totalPages - 1))).round();
                  if (targetPage != _lastDraggedPage) {
                    _lastDraggedPage = targetPage;
                    widget.onJumpToPage(targetPage, animate: false);
                  }
                },
                onVerticalDragEnd: (_) {
                  _lastDraggedPage = null;
                  setState(() => _isDragging = false);
                },
                onVerticalDragCancel: () {
                  _lastDraggedPage = null;
                  setState(() => _isDragging = false);
                },
                onTap: () => _openJumpDialog(context),
                child: Padding(
                  padding: const EdgeInsets.only(left: 12, top: 10, bottom: 10),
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
                            'ص ${_lastDraggedPage ?? widget.currentPage}',
                            style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ),

                      // المقبض الجانبي الأنيق
                      Container(
                        width: 24,
                        height: 52,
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
              ),
            ),
          ],
        );
      },
    );
  }
}
