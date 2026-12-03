import 'package:flutter/material.dart';

import '../../../config/risk_evaluator_config.dart';
import '../../../models/danger_zone_settings.dart';
import '../../../models/fixed_obstacle_calibration.dart';
import '../../../models/fixed_obstacle_warning_settings.dart';
import '../../../services/danger_zone_settings_service.dart';
import '../../../services/fixed_obstacle_warning_settings_service.dart';
import '../../../services/preset_obstacle_service.dart';
import '../../../services/risk_evaluator_settings_service.dart';
import '../../../services/shared_safety_calibration_service.dart';
import '../../../widgets/effect_scope_badge.dart';

/// 航行を覆い隠さずに、警告に効く設定だけを変更する下半分のシート。
///
/// 艇種・表示名・座席は航行の識別子でもあるためここには置かない。危険区域は
/// 保存前に必ず確認し、生成に失敗した場合はフック側が旧形状を保持する。
class NavigationSafetySettingsSheet extends StatefulWidget {
  final String safetySettingsLabel;
  final bool usesSharedSafetySettings;
  final int? appliedSharedSafetyRevision;
  final Future<void> Function(
    WarningLeadTimes previous,
    int? sharedRevision,
  ) onApplyWarningLeadTimes;
  final Future<bool> Function({
    required String key,
    required Object? from,
    required Object? to,
    int? sharedRevision,
  }) onApplyObstacles;
  final bool reverseGuidanceAudioEnabled;
  final ValueChanged<bool> onReverseGuidanceAudioEnabledChanged;
  final bool sakuragawaReverseGuidanceAudioEnabled;
  final ValueChanged<bool> onSakuragawaReverseGuidanceAudioEnabledChanged;

  const NavigationSafetySettingsSheet({
    super.key,
    required this.safetySettingsLabel,
    required this.usesSharedSafetySettings,
    required this.appliedSharedSafetyRevision,
    required this.onApplyWarningLeadTimes,
    required this.onApplyObstacles,
    required this.reverseGuidanceAudioEnabled,
    required this.onReverseGuidanceAudioEnabledChanged,
    required this.sakuragawaReverseGuidanceAudioEnabled,
    required this.onSakuragawaReverseGuidanceAudioEnabledChanged,
  });

  @override
  State<NavigationSafetySettingsSheet> createState() =>
      _NavigationSafetySettingsSheetState();
}

class _NavigationSafetySettingsSheetState
    extends State<NavigationSafetySettingsSheet> {
  final _riskSettings = RiskEvaluatorSettingsService();
  final _zoneSettings = DangerZoneSettingsService();
  final _fixedWarningSettings = FixedObstacleWarningSettingsService();
  final _presetObstacles = PresetObstacleService();
  final _sharedSafety = SharedSafetyCalibrationService();

  WarningLeadTimes? _leadTimes;
  DangerZoneSettings? _zones;
  FixedObstacleWarningSettings? _fixedWarnings;
  List<FixedObstacleCalibrationTarget>? _targets;
  int? _sharedRevision;
  late bool _reverseGuidanceAudioEnabled;
  late bool _sakuragawaReverseGuidanceAudioEnabled;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sharedRevision = widget.appliedSharedSafetyRevision;
    _reverseGuidanceAudioEnabled = widget.reverseGuidanceAudioEnabled;
    _sakuragawaReverseGuidanceAudioEnabled =
        widget.sakuragawaReverseGuidanceAudioEnabled;
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait<Object>([
        _riskSettings.loadWarningLeadTimes(),
        _zoneSettings.load(),
        _fixedWarningSettings.load(),
        _presetObstacles.loadCalibrationTargets(),
      ]);
      var zones = results[1] as DangerZoneSettings;
      var warnings = results[2] as FixedObstacleWarningSettings;
      if (widget.usesSharedSafetySettings) {
        // 航行中に実際に使っている共有cacheを編集の出発点にする。端末内の
        // 下書きを見せると、確認ダイアログと実際に差し替える形状がずれる。
        final shared = await _sharedSafety.loadCached();
        if (shared != null) {
          _leadTimes = WarningLeadTimes(
            primaryWarningLeadSeconds: shared.primaryWarningLeadSeconds,
            advanceWarningLeadSeconds: shared.advanceWarningLeadSeconds,
          );
          zones = shared.dangerZoneSettings;
          warnings = FixedObstacleWarningSettings(
            disabledSourceIds: shared.disabledWarningSourceIds,
          );
          _sharedRevision = shared.revision;
        }
      }
      if (!mounted) return;
      setState(() {
        _leadTimes ??= results[0] as WarningLeadTimes;
        _zones = zones;
        _fixedWarnings = warnings;
        _targets = results[3] as List<FixedObstacleCalibrationTarget>;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    }
  }

  Future<bool> _confirm({
    required String title,
    String? message,
    required String applyLabel,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(title),
            // 本文は、押す前に知っておくべきこと(チームへの公開)があるときだけ。
            content: message == null ? null : Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('キャンセル'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(applyLabel),
              ),
            ],
          ),
        ) ??
        false;
  }

  Map<String, Map<String, double>> _zoneSnapshot(DangerZoneSettings value) => {
        for (final kind in DangerZoneKind.values)
          kind.name: {
            'waterSideMeters': value[kind].waterSideMeters,
            'landSideMeters': value[kind].landSideMeters,
          },
      };

  Future<int?> _saveSharedZones(DangerZoneSettings zones) async {
    if (!widget.usesSharedSafetySettings) return null;
    final saved = await _sharedSafety.publishDangerZones(
      dangerZoneSettings: zones,
      expectedRevision: _sharedRevision ?? 0,
    );
    _sharedRevision = saved.revision;
    return saved.revision;
  }

  Future<int?> _saveSharedWarnings(
      FixedObstacleWarningSettings warnings) async {
    if (!widget.usesSharedSafetySettings) return null;
    final saved = await _sharedSafety.publishWarningSettings(
      warningSettings: warnings,
      expectedRevision: _sharedRevision ?? 0,
    );
    _sharedRevision = saved.revision;
    return saved.revision;
  }

  Future<int?> _saveSharedLeadTimes(WarningLeadTimes leadTimes) async {
    if (!widget.usesSharedSafetySettings) return null;
    final saved = await _sharedSafety.publishWarningLeadTimes(
      warningLeadTimes: leadTimes,
      expectedRevision: _sharedRevision ?? 0,
    );
    _sharedRevision = saved.revision;
    return saved.revision;
  }

  void _showResult(bool applied) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(
          applied ? '自艇に反映しました' : '形状を作り直せなかったため、航行中の設定は変更せず従来の警告を続けています。'),
    ));
  }

  Future<void> _saveLeadTimes() async {
    final next = _leadTimes;
    if (_busy || next == null) return;
    final previous = await _riskSettings.loadWarningLeadTimes();
    setState(() => _busy = true);
    try {
      await _riskSettings.saveWarningLeadTimes(next);
      final revision = await _saveSharedLeadTimes(next);
      await widget.onApplyWarningLeadTimes(previous, revision);
      _showResult(true);
    } catch (error) {
      if (mounted) setState(() => _error = '警告時間を保存できませんでした: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveZones() async {
    final next = _zones;
    if (_busy || next == null) return;
    final confirmed = await _confirm(
      title: '区域の幅を自艇に反映しますか？',
      message: widget.usesSharedSafetySettings ? 'チームの共有設定にも公開されます。' : null,
      applyLabel: '自艇に反映',
    );
    if (!confirmed || !mounted) return;
    final previous = await _zoneSettings.load();
    setState(() => _busy = true);
    try {
      await _zoneSettings.save(next);
      final revision = await _saveSharedZones(next);
      final applied = await widget.onApplyObstacles(
        key: 'dangerZoneOffsets',
        from: _zoneSnapshot(previous),
        to: _zoneSnapshot(next),
        sharedRevision: revision,
      );
      _showResult(applied);
    } catch (error) {
      if (mounted) setState(() => _error = '区域の幅を自艇に反映できませんでした: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveFixedWarnings() async {
    final next = _fixedWarnings;
    if (_busy || next == null) return;
    final confirmed = await _confirm(
      title: '同梱の危険区域の警告を自艇に反映しますか？',
      message: widget.usesSharedSafetySettings ? 'チームの共有設定にも公開されます。' : null,
      applyLabel: '自艇に反映',
    );
    if (!confirmed || !mounted) return;
    final previous = await _fixedWarningSettings.load();
    setState(() => _busy = true);
    try {
      await _fixedWarningSettings.save(next);
      final revision = await _saveSharedWarnings(next);
      final applied = await widget.onApplyObstacles(
        key: 'fixedObstacleWarningSettings',
        from: previous.disabledSourceIds.toList()..sort(),
        to: next.disabledSourceIds.toList()..sort(),
        sharedRevision: revision,
      );
      _showResult(applied);
    } catch (error) {
      if (mounted) setState(() => _error = '同梱の危険区域の警告を自艇に反映できませんでした: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _kindLabel(DangerZoneKind kind) => switch (kind) {
        DangerZoneKind.shore => '岸',
        DangerZoneKind.bridge => '橋',
        DangerZoneKind.island => '中州',
        DangerZoneKind.driftwood => '固定流木',
        DangerZoneKind.testZone => 'テスト区域',
      };

  void _setZone(DangerZoneKind kind, double water, double land) {
    setState(() {
      _zones = _zones!.withOffsets(
        kind,
        DangerZoneOffsets(waterSideMeters: water, landSideMeters: land),
      );
    });
  }

  Widget _offsetSlider({
    required String label,
    required double value,
    required ValueChanged<double> onChanged,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label: ${value.toStringAsFixed(1)} m'),
          Slider(
            value: value,
            min: minDangerZoneOffsetMeters,
            max: maxDangerZoneOffsetMeters,
            divisions: 60,
            label: '${value.toStringAsFixed(1)} m',
            onChanged: _busy ? null : onChanged,
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final leadTimes = _leadTimes;
    final zones = _zones;
    final warnings = _fixedWarnings;
    final targets = _targets;
    final orderedTargets = targets == null
        ? const <FixedObstacleCalibrationTarget>[]
        : [
            ...targets.where((target) =>
                !FixedObstacleWarningSettings.isSettingsLastSourceId(
                    target.sourceId)),
            ...targets.where((target) =>
                FixedObstacleWarningSettings.isSettingsLastSourceId(
                    target.sourceId)),
          ];
    final primaryMax = leadTimes == null
        ? primaryWarningLeadSeconds + primaryWarningLeadStepSeconds
        : leadTimes.advanceWarningLeadSeconds - primaryWarningLeadStepSeconds;
    final advanceMin = leadTimes == null
        ? minWarningTimeSeconds
        : (leadTimes.primaryWarningLeadSeconds + primaryWarningLeadStepSeconds)
            .clamp(minWarningTimeSeconds, maxWarningTimeSeconds)
            .toDouble();

    return Material(
      clipBehavior: Clip.antiAlias,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 8),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.shield_outlined),
              title: const Row(children: [
                Flexible(child: Text('航行中の警告設定')),
                SizedBox(width: 8),
                EffectScopeBadge(EffectScope.thisNavigation),
              ]),
              subtitle: Text(widget.safetySettingsLabel),
              trailing: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            Expanded(
              child: leadTimes == null ||
                      zones == null ||
                      warnings == null ||
                      targets == null
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                      children: [
                        Card(
                          child: Column(
                            children: [
                              SwitchListTile.adaptive(
                                secondary: const Icon(Icons.directions_boat),
                                title: const Text('逆走注意の音声'),
                                subtitle: const Text('この航行だけ'),
                                value: _reverseGuidanceAudioEnabled,
                                onChanged: (enabled) {
                                  setState(
                                    () =>
                                        _reverseGuidanceAudioEnabled = enabled,
                                  );
                                  widget.onReverseGuidanceAudioEnabledChanged(
                                    enabled,
                                  );
                                },
                              ),
                              // 桜川だけの切り替え。既定はオフ(霞ヶ浦は上に従う)。
                              SwitchListTile.adaptive(
                                key: const ValueKey(
                                  'sakuragawa-reverse-guidance-audio',
                                ),
                                secondary: const SizedBox(width: 24),
                                title: const Text('桜川でも鳴らす'),
                                subtitle: const Text('この航行だけ・霞ヶ浦は上の設定のとおり'),
                                value: _reverseGuidanceAudioEnabled &&
                                    _sakuragawaReverseGuidanceAudioEnabled,
                                onChanged: !_reverseGuidanceAudioEnabled
                                    ? null
                                    : (enabled) {
                                        setState(
                                          () =>
                                              _sakuragawaReverseGuidanceAudioEnabled =
                                                  enabled,
                                        );
                                        widget
                                            .onSakuragawaReverseGuidanceAudioEnabledChanged(
                                          enabled,
                                        );
                                      },
                              ),
                            ],
                          ),
                        ),
                        ExpansionTile(
                          initiallyExpanded: true,
                          leading: const Icon(Icons.timer_outlined),
                          title: const Text('鳴り始め'),
                          childrenPadding:
                              const EdgeInsets.symmetric(horizontal: 12),
                          children: [
                            // 2本のスライダーに同じ形の見出しを付ける(以前は
                            // 片方だけ見出しが無く、どちらが何か分からなかった)。
                            // 警告音は1種類で、2つの値はどちらも鳴り始め
                            // (確実な当たり予測/確度の低い当たり予測)。
                            Text(
                              '鳴り始め  '
                              '${leadTimes.advanceWarningLeadSeconds.toStringAsFixed(0)}秒前',
                            ),
                            Slider(
                              value: leadTimes.advanceWarningLeadSeconds,
                              min: advanceMin,
                              max: maxWarningTimeSeconds,
                              divisions: ((maxWarningTimeSeconds - advanceMin) /
                                      warningTimeStepSeconds)
                                  .round(),
                              label:
                                  '${leadTimes.advanceWarningLeadSeconds.toStringAsFixed(0)}秒前',
                              onChanged: _busy
                                  ? null
                                  : (value) => setState(
                                      () => _leadTimes = WarningLeadTimes(
                                            primaryWarningLeadSeconds: leadTimes
                                                .primaryWarningLeadSeconds,
                                            advanceWarningLeadSeconds: value,
                                          )),
                            ),
                            Text(
                              '不確かなとき  '
                              '${leadTimes.primaryWarningLeadSeconds.toStringAsFixed(1)}秒前',
                            ),
                            Slider(
                              value: leadTimes.primaryWarningLeadSeconds,
                              min: minPrimaryWarningLeadSeconds,
                              max: primaryMax,
                              divisions:
                                  ((primaryMax - minPrimaryWarningLeadSeconds) /
                                          primaryWarningLeadStepSeconds)
                                      .round(),
                              label:
                                  '${leadTimes.primaryWarningLeadSeconds.toStringAsFixed(1)}秒前',
                              onChanged: _busy
                                  ? null
                                  : (value) => setState(
                                        () => _leadTimes = WarningLeadTimes(
                                          primaryWarningLeadSeconds: value,
                                          advanceWarningLeadSeconds: leadTimes
                                              .advanceWarningLeadSeconds,
                                        ),
                                      ),
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton(
                                onPressed: _busy ? null : _saveLeadTimes,
                                child: const Text('保存して反映'),
                              ),
                            ),
                          ],
                        ),
                        ExpansionTile(
                          leading: const Icon(Icons.straighten_outlined),
                          title: const Text('区域の幅'),
                          childrenPadding:
                              const EdgeInsets.symmetric(horizontal: 12),
                          children: [
                            for (final kind in DangerZoneKind.values)
                              Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(_kindLabel(kind),
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall),
                                      _offsetSlider(
                                        label: kind == DangerZoneKind.shore
                                            ? '水上側'
                                            : '片側A',
                                        value: zones[kind].waterSideMeters,
                                        onChanged: (value) => _setZone(kind,
                                            value, zones[kind].landSideMeters),
                                      ),
                                      _offsetSlider(
                                        label: kind == DangerZoneKind.shore
                                            ? '陸側'
                                            : '片側B',
                                        value: zones[kind].landSideMeters,
                                        onChanged: (value) => _setZone(kind,
                                            zones[kind].waterSideMeters, value),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton(
                                onPressed: _busy ? null : _saveZones,
                                child: const Text('確認して反映'),
                              ),
                            ),
                          ],
                        ),
                        ExpansionTile(
                          leading: const Icon(Icons.notifications_off_outlined),
                          title: const Text('同梱の危険区域の警告'),
                          childrenPadding:
                              const EdgeInsets.symmetric(horizontal: 12),
                          children: [
                            for (final target in orderedTargets)
                              SwitchListTile.adaptive(
                                title: Text(target.name),
                                subtitle: Text(
                                  FixedObstacleWarningSettings
                                          .isSettingsLastSourceId(
                                              target.sourceId)
                                      ? '${target.kind.displayLabel}・未使用(オフの間は地図にも出ない)'
                                      : target.kind.displayLabel,
                                ),
                                value: warnings.isEnabled(target.sourceId),
                                onChanged: _busy
                                    ? null
                                    : (enabled) => setState(() =>
                                        _fixedWarnings = warnings.withEnabled(
                                            target.sourceId, enabled)),
                              ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton(
                                onPressed: _busy ? null : _saveFixedWarnings,
                                child: const Text('確認して反映'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
