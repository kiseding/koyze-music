import 'package:flutter/cupertino.dart';

import '../theme/app_tokens.dart';
import 'koyze_icon.dart';

/// Shared summary for the desktop library pages. Values stay on one line
/// even when the user expands both side panels.
class DesktopSummaryBanner extends StatelessWidget {
  const DesktopSummaryBanner({super.key, required this.metrics, this.progress});
  final List<(IconData, String, String)> metrics;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: const LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: [Color(0xff103a36), Color(0xff115349), Color(0xff43786b)],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final wrap = box.maxWidth < 420 && metrics.length == 4;
          final pad = box.maxWidth < 540 ? 10.0 : 18.0;
          Widget row(Iterable<(IconData, String, String)> items) => Row(
            children: [
              for (final (index, item) in items.indexed) ...[
                if (index > 0)
                  Container(
                    color: const Color(0x33ffffff),
                    width: 1,
                    height: 46,
                  ),
                Expanded(
                  flex: index == 0 && metrics.length == 4 && !wrap ? 15 : 10,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            KoyzeIcon(
                              item.$1,
                              color: const Color(0xffcbece3),
                              size: 14,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                item.$2,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xffe2f5ec),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 7),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            item.$3,
                            style: TextStyle(
                              color: CupertinoColors.white,
                              fontSize: box.maxWidth < 540 ? 21 : 26,
                              fontFeatures: AppText.tabular,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: pad + 3),
              if (wrap) ...[
                row(metrics.take(2)),
                const SizedBox(height: 16),
                row(metrics.skip(2)),
              ] else
                row(metrics),
              SizedBox(height: pad + 3),
              if (progress != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: progress!.isFinite
                        ? progress!.clamp(0.0, 1.0)
                        : 0.0,
                    child: Container(height: 4, color: const Color(0xff24de93)),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
