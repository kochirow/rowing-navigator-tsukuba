import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/hooks/use_nav_map.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/types/marker_type.dart';
import 'package:rowing_navigator/utils/image2icon.dart';

void main() {
  test('位置が変わらずレートだけ変わっても札を描き直す', () {
    BoatMarkerRenderSpec spec(String? metrics) => BoatMarkerRenderSpec(
        markerId: 'a',
        type: MarkerType.otherBoat,
        boatType: BoatType.r_1x,
        lat: 36,
        lng: 140,
        heading: 0,
        title: '1x',
        snippet: '',
        nameLabel: '1x',
        metricsLabel: metrics);
    expect(spec('2:36 /500m  29 spm'), isNot(spec('2:36 /500m  28 spm')));
    expect(spec('2:36 /500m  29 spm'), isNot(spec(null)));
    expect(spec(null), spec(null));
  });
  testWidgets('警告と長い艇名でも数値用の幅を追加し、艇との縦位置を保つ', (tester) async {
    await tester.runAsync(() async {
      Future<ByteData> png(String? metrics) async {
        final icon = await getNameLabelBitmapDescriptor('他艇｜4+ 長い艇名の表示テスト',
            warning: true, metrics: metrics);
        return ByteData.sublistView((icon as BytesMapBitmap).byteData);
      }

      final before = await png(null);
      final after = await png('2:36 /500m  28 spm');
      // PNG IHDR の幅と高さ。
      expect(after.getUint32(16), greaterThan(before.getUint32(16)));
      expect(after.getUint32(20), before.getUint32(20));
    });
  });
}
