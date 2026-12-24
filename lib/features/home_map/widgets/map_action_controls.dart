import 'package:flutter/material.dart';

import '../../../theme/river_hud.dart';
import '../../../widgets/map_control_button.dart';

/// 航行中は自艇の追従と練習操作、監視中は艇一覧と全艇表示を使う。
/// 立体表示では終了と音量を左下に分け、艇首の前を空ける。
class MapActionControls extends StatelessWidget {
  const MapActionControls({
    super.key,
    required this.navigating,
    required this.watching,
    required this.split,
    this.spatial = false,
    required this.following,
    required this.showingBoats,
    required this.workoutRunning,
    required this.toggleBoatList,
    required this.fitAll,
    required this.toggleTracking,
    required this.locate,
    required this.openWorkout,
    required this.openMenu,
    this.volume,
    this.end,
  });

  final bool navigating,
      watching,
      split,
      following,
      showingBoats,
      workoutRunning;
  final VoidCallback toggleBoatList,
      toggleTracking,
      locate,
      openWorkout,
      openMenu;
  final VoidCallback? fitAll;
  final Widget? volume, end;
  final bool spatial;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (_, constraints) =>
          _controls(tight: spatial && constraints.maxWidth < 370));

  Widget _controls({required bool tight}) {
    final controls = [
      if (!split && volume != null) volume!,
      if (!navigating && watching) ...[
        MapControlButton(
            icon: Icons.groups,
            label: '艇一覧',
            active: showingBoats,
            onPressed: toggleBoatList),
        MapControlButton(
            icon: Icons.fit_screen, label: '全艇', onPressed: fitAll),
      ],
      if (navigating) ...[
        MapControlButton(
            icon: Icons.navigation,
            angle: 45,
            label: following ? '追従中' : '現在位置',
            active: following,
            onPressed: toggleTracking),
        MapControlButton(
            icon: Icons.timer_outlined,
            label: 'ワークアウト',
            active: workoutRunning,
            onPressed: openWorkout),
      ] else
        MapControlButton(
            icon: Icons.gps_fixed, label: '現在地', onPressed: locate),
      MapControlButton(icon: Icons.menu, label: 'メニュー', onPressed: openMenu),
      if (!split && end != null) end!,
    ];
    final axis = split ? Axis.horizontal : Axis.vertical;
    return Padding(
      padding: EdgeInsets.symmetric(
          vertical: spatial
              ? 8
              : split
                  ? 4
                  : 48,
          horizontal: tight
              ? 4
              : spatial
                  ? 10
                  : 17),
      child: Stack(fit: StackFit.expand, children: [
        Align(
          alignment: navigating && !split
              ? Alignment.bottomLeft
              : Alignment.bottomRight,
          child: spatial && split && navigating
              ? Material(
                  key: const ValueKey('riverControls'),
                  color: RiverHud.surface,
                  shape: RiverHud.capsule,
                  elevation: 3,
                  shadowColor: RiverHud.ink,
                  child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        for (final (icon, title, active, action) in [
                          (
                            Icons.my_location_rounded,
                            following ? '追従中' : '現在位置',
                            following,
                            toggleTracking
                          ),
                          (
                            Icons.timer_outlined,
                            'ワークアウト',
                            workoutRunning,
                            openWorkout
                          ),
                          (Icons.menu_rounded, 'メニュー', false, openMenu),
                        ])
                          IconButton(
                              tooltip: title,
                              onPressed: action,
                              color: active ? RiverHud.ink : Colors.white,
                              style: IconButton.styleFrom(
                                  backgroundColor:
                                      active ? RiverHud.accent : null,
                                  minimumSize: const Size.square(48)),
                              icon: Icon(icon)),
                      ])),
                )
              : SingleChildScrollView(
                  reverse: true,
                  scrollDirection: axis,
                  child: Flex(
                      direction: axis,
                      mainAxisSize: MainAxisSize.min,
                      spacing: split ? 10 : 12,
                      children: controls),
                ),
        ),
        if (split)
          Align(
            alignment: Alignment.bottomLeft,
            child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: spatial
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.center,
                spacing: tight
                    ? 4
                    : spatial
                        ? 8
                        : 12,
                children: [
                  if (end != null)
                    SizedBox(
                        width: spatial ? (tight ? 48 : 80) : null, child: end),
                  if (volume != null) volume!,
                ]),
          ),
      ]),
    );
  }
}
