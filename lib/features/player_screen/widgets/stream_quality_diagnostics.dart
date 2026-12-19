import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/stream_metrics.dart';

/// Compact real-time stream diagnostics shown in the player OSD.
class StreamQualityDiagnostics extends StatelessWidget {
  final StreamMetrics metrics;
  final bool compact;

  const StreamQualityDiagnostics({
    super.key,
    required this.metrics,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final line = metrics.diagnosticsLine;
    if (line.isEmpty) return const SizedBox.shrink();
    return Text(
      line,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: compact ? 10.5 : 11.5,
        fontWeight: FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: AppColors.inkMuted,
      ),
    );
  }
}
