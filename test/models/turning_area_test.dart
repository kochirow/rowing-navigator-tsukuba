import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/models/turning_area.dart';

void main() {
  Map<String, dynamic> area({
    Object? id = 'turningarea_se_bay',
    Object? name = '南東の入り江（転回）',
    Object? kind = 'turningArea',
    Object? points,
  }) =>
      {
        'id': id,
        'name': name,
        'kind': kind,
        'points': points ??
            [
              {'lat': 36.08058, 'lng': 140.2143},
              {'lat': 36.08063, 'lng': 140.21505},
              {'lat': 36.0798, 'lng': 140.21487},
            ],
      };

  test('正しい転回エリアを読める', () {
    final parsed = TurningArea.fromJson(area());
    expect(parsed.id, 'turningarea_se_bay');
    expect(parsed.points, hasLength(3));
    expect(
        () => parsed.points.add(parsed.points.first), throwsUnsupportedError);
  });

  test('kind が違うものは転回エリアとして読まない', () {
    // 港の中・桟橋エリアとは中での鳴り方が違う。
    for (final kind in ['harborArea', 'mooringArea', null]) {
      expect(
          () => TurningArea.fromJson(area(kind: kind)), throwsFormatException,
          reason: '$kind');
    }
  });

  test('壊れた入力は例外にする(呼び出し側が1件だけスキップする)', () {
    final invalid = <Map<String, dynamic>>[
      area(id: ''),
      area(name: null),
      area(points: [
        {'lat': 36.0810, 'lng': 140.2130},
        {'lat': 36.0830, 'lng': 140.2130},
      ]),
      area(points: [
        {'lat': 91.0, 'lng': 140.2130},
        {'lat': 36.0830, 'lng': 140.2130},
        {'lat': 36.0830, 'lng': 140.2180},
      ]),
      area(points: 'not a list'),
    ];
    for (final raw in invalid) {
      expect(() => TurningArea.fromJson(raw), throwsFormatException,
          reason: '$raw');
    }
  });
}
