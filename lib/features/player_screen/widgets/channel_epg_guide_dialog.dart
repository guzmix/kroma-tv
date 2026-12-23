import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/channel.dart';
import '../../../data/models/epg_program.dart';
import '../../../player/iptv_player_controller.dart';
import '../../../core/utils/app_log.dart';

/// Compact vertical EPG guide dialog for a single Live TV channel,
/// opened when tapping/selecting the channel title in the playback OSD.
class ChannelEpgGuideDialog extends ConsumerStatefulWidget {
  final Channel channel;
  final VoidCallback? onOpenFullGuide;
  final Future<List<EpgProgram>> Function(Channel channel)? programsLoader;

  const ChannelEpgGuideDialog({
    super.key,
    required this.channel,
    this.onOpenFullGuide,
    this.programsLoader,
  });

  @override
  ConsumerState<ChannelEpgGuideDialog> createState() =>
      _ChannelEpgGuideDialogState();
}

class _ChannelEpgGuideDialogState extends ConsumerState<ChannelEpgGuideDialog> {
  final ScrollController _scrollCtrl = ScrollController();
  final FocusNode _listFocusNode = FocusNode(debugLabel: 'ChannelEpgList');
  List<EpgProgram> _programs = const [];
  bool _loading = true;
  int _selectedIdx = 0;

  @override
  void initState() {
    super.initState();
    _loadPrograms();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _listFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadPrograms() async {
    try {
      final list = widget.programsLoader != null
          ? await widget.programsLoader!(widget.channel)
          : await ref
              .read(iptvRepositoryProvider)
              .getVerticalEpgForChannel(widget.channel);
      if (!mounted) return;
      final now = DateTime.now();
      final liveIdx = list.indexWhere((p) => p.isLiveAt(now));
      setState(() {
        _programs = list;
        _selectedIdx = liveIdx >= 0 ? liveIdx : 0;
        _loading = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _listFocusNode.requestFocus();
        if (liveIdx > 0 && _scrollCtrl.hasClients) {
          final target = (liveIdx * 84.0)
              .clamp(0.0, _scrollCtrl.position.maxScrollExtent);
          _scrollCtrl.jumpTo(target);
        }
      });
    } catch (e, st) {
      AppLog.swallowed('lib/features/player_screen/widgets/channel_epg_guide_dialog.dart: swallowed error', e, st);
      if (!mounted) return;
      setState(() {
        _programs = const [];
        _loading = false;
      });
    }
  }

  void _moveSelection(int delta) {
    if (_programs.isEmpty) return;
    final next = (_selectedIdx + delta).clamp(0, _programs.length - 1);
    if (next == _selectedIdx) return;
    setState(() => _selectedIdx = next);
    if (_scrollCtrl.hasClients) {
      const approxRowH = 84.0;
      final top = next * approxRowH;
      final viewport = _scrollCtrl.position.viewportDimension;
      final maxScroll = _scrollCtrl.position.maxScrollExtent;
      if (top < _scrollCtrl.offset) {
        _scrollCtrl.animateTo(
          top.clamp(0.0, maxScroll),
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
        );
      } else if (top + approxRowH > _scrollCtrl.offset + viewport) {
        _scrollCtrl.animateTo(
          (top + approxRowH - viewport).clamp(0.0, maxScroll),
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  String _dayLabel(DateTime localStart, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final progDay = DateTime(localStart.year, localStart.month, localStart.day);
    final diff = progDay.difference(today).inDays;
    if (diff == 0) return 'Hoy';
    if (diff == 1) return 'Mañana';
    if (diff == -1) return 'Ayer';
    final d = localStart.day.toString().padLeft(2, '0');
    final m = localStart.month.toString().padLeft(2, '0');
    return '$d/$m';
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final dialogW = (screen.width - 48).clamp(360.0, 680.0);
    final dialogH = (screen.height - 64).clamp(320.0, 620.0);
    final badge = ChannelNameNormalizer.extractBadgeFromName(widget.channel.name);
    final now = DateTime.now();

    return Center(
      child: Material(
        color: Colors.transparent,
        child: Focus(
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            if (event.logicalKey == LogicalKeyboardKey.escape ||
                event.logicalKey == LogicalKeyboardKey.goBack) {
              Navigator.of(context).pop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Container(
            width: dialogW,
            height: dialogH,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.hairlineStrong),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.72),
                  blurRadius: 32,
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 14, 14),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 44,
                        height: 30,
                        child: (widget.channel.logoUrl != null &&
                                widget.channel.logoUrl!.startsWith('http'))
                            ? CachedNetworkImage(
                                imageUrl: widget.channel.logoUrl!,
                                fit: BoxFit.contain,
                                memCacheWidth: 96,
                                errorWidget: (_, _, _) => const Icon(
                                  Icons.tv_rounded,
                                  color: AppColors.inkMuted,
                                ),
                              )
                            : const Icon(
                                Icons.tv_rounded,
                                color: AppColors.inkMuted,
                              ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    widget.channel.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                ),
                                if (badge != null) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.signalAmber
                                          .withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      badge,
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.signalAmber,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Guía de televisión · ${widget.channel.groupName}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (widget.onOpenFullGuide != null) ...[
                        const SizedBox(width: 8),
                        TvFocusable(
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onOpenFullGuide!();
                          },
                          builder: (_, highlighted, focused) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: focused
                                  ? AppColors.surfaceLift
                                  : (highlighted
                                      ? AppColors.ink.withValues(alpha: 0.08)
                                      : AppColors.surfaceElevated),
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: focused
                                    ? AppColors.focusRing
                                    : AppColors.hairline,
                              ),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.view_timeline_rounded,
                                  size: 15,
                                  color: AppColors.inkSecondary,
                                ),
                                SizedBox(width: 6),
                                Text(
                                  'Guía completa',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.ink,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Cerrar (Esc)',
                        icon: const Icon(Icons.close_rounded, size: 20),
                        color: AppColors.inkMuted,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: AppColors.hairline),

                // Schedule body
                Expanded(
                  child: _loading
                      ? const Center(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: AppColors.ink,
                            ),
                          ),
                        )
                      : _programs.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(28),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.event_busy_rounded,
                                      size: 36,
                                      color: AppColors.inkMuted,
                                    ),
                                    const SizedBox(height: 12),
                                    const Text(
                                      'No hay programación EPG disponible para este canal.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: AppColors.inkSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      widget.channel.name,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppColors.inkMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : Focus(
                              focusNode: _listFocusNode,
                              onKeyEvent: (_, event) {
                                if (event is! KeyDownEvent &&
                                    event is! KeyRepeatEvent) {
                                  return KeyEventResult.ignored;
                                }
                                if (event.logicalKey ==
                                    LogicalKeyboardKey.arrowDown) {
                                  _moveSelection(1);
                                  return KeyEventResult.handled;
                                }
                                if (event.logicalKey ==
                                    LogicalKeyboardKey.arrowUp) {
                                  _moveSelection(-1);
                                  return KeyEventResult.handled;
                                }
                                return KeyEventResult.ignored;
                              },
                              child: ListView.separated(
                                controller: _scrollCtrl,
                                padding: const EdgeInsets.all(14),
                                itemCount: _programs.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (context, idx) {
                                  final prog = _programs[idx];
                                  final isLive = prog.isLiveAt(now);
                                  final selected = idx == _selectedIdx;
                                  final dayTag = _dayLabel(prog.startLocal, now);
                                  return GestureDetector(
                                    onTap: () =>
                                        setState(() => _selectedIdx = idx),
                                    child: Container(
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: isLive
                                            ? AppColors.surfaceElevated
                                            : (selected
                                                ? AppColors.surfaceLift
                                                : AppColors.canvas
                                                    .withValues(alpha: 0.45)),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: selected
                                              ? AppColors.focusRing
                                              : (isLive
                                                  ? AppColors.signalAmber
                                                      .withValues(alpha: 0.5)
                                                  : AppColors.hairline),
                                          width: selected ? 1.5 : 1,
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              if (isLive) ...[
                                                Container(
                                                  width: 7,
                                                  height: 7,
                                                  margin: const EdgeInsets.only(
                                                    right: 6,
                                                  ),
                                                  decoration:
                                                      const BoxDecoration(
                                                    color: AppColors.onAirRed,
                                                    shape: BoxShape.circle,
                                                  ),
                                                ),
                                                const Text(
                                                  'EN DIRECTO',
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w700,
                                                    letterSpacing: 0.4,
                                                    color: AppColors.onAirRed,
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                              ] else ...[
                                                Text(
                                                  dayTag,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: AppColors.inkMuted,
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                              ],
                                              Text(
                                                prog.timeRangeLabel,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                  color: isLive
                                                      ? AppColors.signalAmber
                                                      : AppColors.inkSecondary,
                                                ),
                                              ),
                                              if (prog.category != null &&
                                                  prog.category!.isNotEmpty) ...[
                                                const Spacer(),
                                                Text(
                                                  prog.category!,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    color: AppColors.inkMuted,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 5),
                                          Text(
                                            prog.title,
                                            style: const TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.ink,
                                            ),
                                          ),
                                          if (prog.description != null &&
                                              prog.description!
                                                  .trim()
                                                  .isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              prog.description!.trim(),
                                              maxLines: selected || isLive
                                                  ? 5
                                                  : 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 12.2,
                                                height: 1.35,
                                                color: AppColors.inkSecondary,
                                              ),
                                            ),
                                          ],
                                          if (isLive) ...[
                                            const SizedBox(height: 8),
                                            ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                              child: LinearProgressIndicator(
                                                value: prog.progressAt(now),
                                                minHeight: 3,
                                                backgroundColor:
                                                    AppColors.hairline,
                                                valueColor:
                                                    const AlwaysStoppedAnimation<
                                                        Color>(
                                                  AppColors.signalAmber,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
