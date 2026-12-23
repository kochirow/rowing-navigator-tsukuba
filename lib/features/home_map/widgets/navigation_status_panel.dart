import 'dart:async';

import 'package:flutter/material.dart';

import '../../../models/workout_plan.dart';
import '../../../services/workout_engine.dart';
import 'nav_lower_drums.dart';
import 'nav_status_card.dart';

/// 「元に戻す」付きの通知(RESET・ワークアウトの停止)を出しておく時間。
const undoSnackBarDuration = Duration(seconds: 5);

/// 時刻による1秒更新を地図画面全体から切り離すためのパネル。
class NavigationStatusPanel extends StatefulWidget {
  final int paceSeconds;
  final int distanceMeters;
  final double? spm;
  final bool spmMeasurementEnabled;
  final bool compact;
  final bool spatial;
  final bool portraitCompact;
  final DateTime? sessionStartedAt;

  /// 下半分(ドラム)。null なら距離と経過時間から作る。
  final NavLowerValues? lowerValues;
  final int lowerLeftIndex;
  final int lowerRightIndex;
  final ValueChanged<int>? onLowerLeftChanged;
  final ValueChanged<int>? onLowerRightChanged;
  final VoidCallback? onLowerReset;

  /// 直前の RESET を取り消す。RESET のあとの通知に「元に戻す」として出す。
  final VoidCallback? onLowerUndo;

  /// ワークアウト中・待機中は下半分をワークアウトの表示に置き換える。
  /// [workoutStatus] が null なら待機中。
  final WorkoutPlan? workoutPlan;
  final WorkoutStatus? workoutStatus;
  final VoidCallback? onWorkoutStart;
  final VoidCallback? onWorkoutStop;

  /// 直前の ■ を取り消す。■ のあとの通知に「元に戻す」として出す。
  final VoidCallback? onWorkoutUndoStop;
  final VoidCallback? onWorkoutDismiss;

  final DateTime Function()? clock;

  const NavigationStatusPanel({
    super.key,
    required this.paceSeconds,
    required this.distanceMeters,
    required this.sessionStartedAt,
    this.spm,
    this.spmMeasurementEnabled = false,
    this.compact = false,
    this.spatial = false,
    this.portraitCompact = false,
    this.lowerValues,
    this.lowerLeftIndex = 0,
    this.lowerRightIndex = 1,
    this.onLowerLeftChanged,
    this.onLowerRightChanged,
    this.onLowerReset,
    this.onLowerUndo,
    this.workoutPlan,
    this.workoutStatus,
    this.onWorkoutStart,
    this.onWorkoutStop,
    this.onWorkoutUndoStop,
    this.onWorkoutDismiss,
    this.clock,
  });

  @override
  State<NavigationStatusPanel> createState() => _NavigationStatusPanelState();
}

class _NavigationStatusPanelState extends State<NavigationStatusPanel> {
  late DateTime _now;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _now = _readNow();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = _readNow());
    });
  }

  @override
  void didUpdateWidget(covariant NavigationStatusPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 親がGPS更新で再buildされた場合も、表示時刻を即時合わせる。
    _now = _readNow();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  int _ageSeconds(DateTime? timestamp) {
    if (timestamp == null) return 0;
    return _now.difference(timestamp).inSeconds.clamp(0, 9999).toInt();
  }

  DateTime _readNow() => widget.clock?.call() ?? DateTime.now();

  /// RESET。押し間違いに備えて、通知に「元に戻す」を付ける。
  void _reset() {
    widget.onLowerReset?.call();
    final undo = widget.onLowerUndo;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: const Text('下の計器を0にしました'),
      action:
          undo == null ? null : SnackBarAction(label: '元に戻す', onPressed: undo),
      // 「元に戻す」付きの通知は、Flutter の既定では押すまで消えない
      // (persist)。漕手は航行中に画面を触れないので、自動で閉じる。
      persist: false,
      duration: undoSnackBarDuration,
    ));
  }

  /// ■。水しぶきや手の当たりで押しうるので、RESET と同じく「元に戻す」を付ける。
  void _stopWorkout() {
    widget.onWorkoutStop?.call();
    final undo = widget.onWorkoutUndoStop;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: const Text('ワークアウトを止めました'),
      action:
          undo == null ? null : SnackBarAction(label: '元に戻す', onPressed: undo),
      // 「元に戻す」付きの通知は、Flutter の既定では押すまで消えない
      // (persist)。漕手は航行中に画面を触れないので、自動で閉じる。
      persist: false,
      duration: undoSnackBarDuration,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return NavStatusCard(
      paceSeconds: widget.paceSeconds,
      distanceMeters: widget.distanceMeters,
      elapsedTimeSeconds: _ageSeconds(widget.sessionStartedAt),
      spm: widget.spm,
      spmMeasurementEnabled: widget.spmMeasurementEnabled,
      compact: widget.compact,
      spatial: widget.spatial,
      portraitCompact: widget.portraitCompact,
      lowerValues: widget.lowerValues,
      lowerLeftIndex: widget.lowerLeftIndex,
      lowerRightIndex: widget.lowerRightIndex,
      onLowerLeftChanged: widget.onLowerLeftChanged,
      onLowerRightChanged: widget.onLowerRightChanged,
      onLowerReset: widget.onLowerReset == null ? null : _reset,
      workoutPlan: widget.workoutPlan,
      workoutStatus: widget.workoutStatus,
      onWorkoutStart: widget.onWorkoutStart,
      onWorkoutStop: widget.onWorkoutStop == null ? null : _stopWorkout,
      onWorkoutDismiss: widget.onWorkoutDismiss,
    );
  }
}
