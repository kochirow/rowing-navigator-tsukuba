import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/features/home_map/first_person_map.dart';
import 'package:rowing_navigator/hooks/use_nav_map.dart';
import 'package:rowing_navigator/theme/boat_palette.dart';
import 'package:rowing_navigator/theme/map_layer_spec.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/types/marker_type.dart';
import 'package:rowing_navigator/utils/image2icon.dart';

void main() {
  test('朝の地図は地名を省き、水面と橋の道路を別の色で残す', () {
    final style = (jsonDecode(firstPersonMapStyle) as List).cast<Map>();
    final labels = style.singleWhere((s) => s['elementType'] == 'labels');
    expect(labels['stylers'].single['visibility'], 'off');
    String color(String type) => style
        .singleWhere((s) => s['featureType'] == type)['stylers']
        .single['color'];
    expect(color('water'), '#17405a');
    expect(color('road'), isNot(color('water')));
    final buildings =
        style.where((s) => s['featureType'] == 'landscape.man_made');
    expect(buildings.map((s) => s['elementType']),
        containsAll(['geometry.fill', 'geometry.stroke']));
    expect(buildings.map((s) => s['stylers'].single['color']).toSet(),
        hasLength(2));
  });

  test('推奨経路の芯と縁は同じ点を結び、中央線と危険区域より後ろに敷く', () {
    const a = LatLng(36, 140);
    const b = LatLng(36.001, 140);
    const c = LatLng(36.002, 140.001);
    expect(firstPersonRouteLines([]), isEmpty);
    expect(firstPersonRouteLines([a]), isEmpty);
    final points = [a, b, c];
    final lines = firstPersonRouteLines(points);
    points.clear();
    expect(lines, hasLength(2));
    for (final line in lines) {
      expect(line.points, [a, b, c]);
      expect(line.zIndex, lessThan(channelDividerZIndex));
      expect(line.zIndex, lessThan(hazardPolygonZIndex));
      expect(line.consumeTapEvents, isFalse);
    }
    final ids = lines.map((line) => line.polylineId).toSet();
    expect(ids, hasLength(2));
    expect(firstPersonRouteLines([b, c]).map((line) => line.polylineId).toSet(),
        ids);
  });

  test('視点の切り替えで位置が同じ自艇だけを描き直す', () {
    BoatMarkerRenderSpec spec(MarkerType type, bool firstPerson) =>
        BoatMarkerRenderSpec(
          markerId: '1x',
          type: type,
          firstPerson: firstPerson,
          boatType: BoatType.r_1x,
          lat: 36,
          lng: 140,
          heading: 0,
          title: '1x',
          snippet: '',
        );
    for (final type in MarkerType.values) {
      final markers = {spec(type, false), spec(type, true)};
      expect(markers, hasLength(type == MarkerType.myBoat ? 2 : 1));
    }
  });

  testWidgets('オールを加えても艇長を保ち、ズームに応じて拡大する', (tester) async {
    await tester.runAsync(() async {
      Future<ByteData> png(bool firstPerson, double scale) async {
        final icon = await getBoatHomePlateBitmapDescriptor(
          lengthMeters: 8,
          widthMeters: 0.6,
          color: BoatPalette.myBoat,
          pixelsPerMeter: scale,
          minPixels: 36,
          maxPixels: 56,
          firstPerson: firstPerson,
        );
        return ByteData.sublistView((icon as BytesMapBitmap).byteData);
      }

      // PNG の IHDR に格納された横幅と高さ。
      final original = await png(false, 4);
      final shell = await png(true, 4);
      final enlarged = await png(true, 7);
      expect(shell.getUint32(16), greaterThan(original.getUint32(16)));
      expect(shell.getUint32(20), original.getUint32(20));
      expect(enlarged.getUint32(20), greaterThan(shell.getUint32(20)));
    });
  });
}
