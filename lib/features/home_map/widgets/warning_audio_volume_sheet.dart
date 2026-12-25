import 'dart:async';

import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';
import '../../../services/warning_audio_volume_settings_service.dart';
import 'warning_audio_volume_control.dart';

/// 警告音と通話の声を別々に調節する画面。どちらも100%で近い大きさになる。
Future<void> showVolumeSheet(
  BuildContext context, {
  required WarningAudioVolume warning,
  required Future<void> Function(double volume) onWarningChanged,
  required WarningAudioVolume voice,
  required Future<void> Function(double volume) onVoiceChanged,
}) {
  Widget title(IconData icon, String text) => Row(children: [
        Icon(icon, size: 20),
        const SizedBox(width: 8),
        Text(text,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      ]);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.colors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('音量',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text('実際の大きさは「本体の音量 × この設定」です。',
                style: TextStyle(
                    fontSize: 14, color: context.colors.textSecondary)),
            const SizedBox(height: 16),
            title(Icons.warning_amber, '警告音'),
            WarningAudioVolumeControl(
                volume: warning, onChanged: onWarningChanged),
            const SizedBox(height: 12),
            title(Icons.people_outline, '通話の声'),
            WarningAudioVolumeControl(
                volume: voice, onChanged: onVoiceChanged, name: '通話の声'),
          ],
        ),
      ),
    ),
  );
}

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
  });

  final WarningAudioVolume volume;
  final Future<void> Function(double volume) onChanged;
  final bool onLeft;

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
    return Center(
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: left ? Alignment.topRight : Alignment.topLeft,
        followerAnchor: left ? Alignment.topLeft : Alignment.topRight,
        offset: Offset(left ? 8 : -8, 0),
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
                  final foreground =
                      muted ? Colors.black : context.colors.primary;
                  return Material(
                    elevation: context.dimens.elevationMd,
                    color: muted
                        ? Colors.orange.shade300
                        : context.colors.mapControlSurface,
                    borderRadius: BorderRadius.circular(28),
                    clipBehavior: Clip.antiAlias,
                    child: SizedBox(
                      width: 60,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          tooltip: muted ? '消音を解除' : '警告音を消音',
                          icon: Icon(muted ? Icons.volume_off : Icons.volume_up,
                              size: 28),
                          color: foreground,
                          onPressed: () {
                            widget.onChanged(widget.volume.toggled);
                            if (_portal.isShowing) _scheduleClose();
                          },
                        ),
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
                              width: 60,
                              child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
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
                                                    fontSize: 13,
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
