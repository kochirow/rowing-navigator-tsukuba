import 'dart:async';

import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';
import '../../../theme/river_hud.dart';
import '../../../services/warning_audio_volume_settings_service.dart';
import 'warning_audio_volume_control.dart';

/// メニューから開く、端末音量との関係も説明する設定画面。
Future<void> showWarningAudioVolumeSheet(
  BuildContext context, {
  required WarningAudioVolume volume,
  required Future<void> Function(double volume) onChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.colors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '警告音の音量',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            // 利用者の依頼で明記する(2026-10-24): 本体の音量とは別であること、
            // どんなときに下げるのか。
            Text(
              'スマホ本体の音量とは別の、このアプリだけの音量です。'
              '実際の音量は「本体の音量 × この設定」になります。\n'
              'このアプリの音が大きくてトランシーバーの声が聞き取りにくいときに下げてください。'
              'トランシーバーの音量は変わりません。',
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: context.colors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            WarningAudioVolumeControl(volume: volume, onChanged: onChanged),
          ],
        ),
      ),
    ),
  );
}

/// 上のスピーカーは消音切替、下の数値は音量調整。地図を操作しても閉じる。
class WarningAudioVolumeMapButton extends StatefulWidget {
  const WarningAudioVolumeMapButton({
    super.key,
    required this.volume,
    required this.onChanged,
    this.onLeft = true,
    this.bottomAligned = false,
    this.spatial = false,
  });

  final WarningAudioVolume volume;
  final Future<void> Function(double volume) onChanged;
  final bool onLeft;
  final bool bottomAligned;
  final bool spatial;

  @override
  State<WarningAudioVolumeMapButton> createState() => _MapVolumeState();
}

class _MapVolumeState extends State<WarningAudioVolumeMapButton> {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  Timer? _timer;

  void _close() {
    _timer?.cancel();
    _portal.hide();
  }

  void _scheduleClose() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 3), _close);
  }

  void _toggleSlider() {
    if (_portal.isShowing) return _close();
    _portal.show();
    _scheduleClose();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _slider(BuildContext context) {
    final left = widget.onLeft;
    // 縦画面では音量の真上に開き、隣の追従・タイマーを空ける。
    final above = widget.spatial &&
        MediaQuery.orientationOf(context) == Orientation.portrait;
    return Center(
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: above
            ? Alignment.topLeft
            : Alignment(left ? 1 : -1, widget.bottomAligned ? 1 : -1),
        followerAnchor: above
            ? Alignment.bottomLeft
            : Alignment(left ? -1 : 1, widget.bottomAligned ? 1 : -1),
        offset: above ? const Offset(0, -8) : Offset(left ? 8 : -8, 0),
        child: TapRegion(
          groupId: _link,
          child: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(28),
            color: context.colors.mapControlSurface,
            child: SizedBox(
              width: 56,
              height: 208,
              child: RotatedBox(
                quarterTurns: 3,
                child: ValueListenableBuilder<double>(
                  valueListenable: widget.volume,
                  builder: (_, value, __) => Slider(
                    value: value,
                    divisions: 10,
                    semanticFormatterCallback: (v) =>
                        '警告音の音量 ${(v * 100).round()}%',
                    onChangeStart: (_) => _timer?.cancel(),
                    onChanged: widget.onChanged,
                    onChangeEnd: (_) => _scheduleClose(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: _slider,
          child: CompositedTransformTarget(
            link: _link,
            child: TapRegion(
              groupId: _link,
              onTapOutside: (_) {
                if (_portal.isShowing) _close();
              },
              child: ValueListenableBuilder<double>(
                valueListenable: widget.volume,
                builder: (context, value, _) {
                  final muted = value == 0;
                  final foreground = muted
                      ? Colors.black
                      : widget.spatial
                          ? Colors.white
                          : context.colors.primary;
                  return Material(
                    elevation: widget.spatial ? 3 : context.dimens.elevationMd,
                    shadowColor: widget.spatial ? RiverHud.ink : null,
                    color: muted
                        ? Colors.orange.shade300
                        : widget.spatial
                            ? RiverHud.surface
                            : context.colors.mapControlSurface,
                    shape: widget.spatial ? RiverHud.capsule : null,
                    borderRadius:
                        widget.spatial ? null : BorderRadius.circular(28),
                    clipBehavior: Clip.antiAlias,
                    child: SizedBox(
                      width: widget.spatial ? 104 : 60,
                      height: widget.spatial ? 54 : null,
                      child: Flex(
                          direction:
                              widget.spatial ? Axis.horizontal : Axis.vertical,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: muted ? '消音を解除' : '警告音を消音',
                              icon: Icon(
                                  muted ? Icons.volume_off : Icons.volume_up,
                                  size: widget.spatial ? 25 : 28),
                              color: foreground,
                              onPressed: () {
                                widget.onChanged(widget.volume.toggled);
                                if (_portal.isShowing) _scheduleClose();
                              },
                            ),
                            if (widget.spatial)
                              const VerticalDivider(
                                  width: 1,
                                  indent: 10,
                                  endIndent: 10,
                                  color: RiverHud.rule)
                            else
                              Divider(
                                  height: 1,
                                  color: foreground.withValues(alpha: 0.25)),
                            Semantics(
                              button: true,
                              label: '警告音の音量を調整',
                              child: InkWell(
                                onTap: _toggleSlider,
                                child: SizedBox(
                                  height: 48,
                                  width: widget.spatial ? 55 : 60,
                                  child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Flexible(
                                            child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: Text(
                                                    muted
                                                        ? '消音中'
                                                        : '${(value * 100).round()}%',
                                                    style: TextStyle(
                                                        color: foreground,
                                                        fontSize: widget.spatial
                                                            ? 14
                                                            : 13,
                                                        fontWeight:
                                                            FontWeight.bold)))),
                                        Icon(Icons.tune,
                                            size: 16, color: foreground),
                                      ]),
                                ),
                              ),
                            ),
                          ]),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
}
