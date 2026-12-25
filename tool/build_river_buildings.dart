import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

typedef XY = Point<double>;
typedef Shape = List<XY>;
typedef Json = Map<String, dynamic>;

const _meters = 111319.49079327358;
final _east = _meters * cos(36.08 * pi / 180);

XY _project(num lng, num lat) =>
    XY((lng - 140.2) * _east, (lat - 36.08) * _meters);

/// 閉じた水域は内部と岸際、開いた中心線は線分からの距離で判定する。
bool _within(XY p, Shape vertices, double radius, {bool closed = false}) {
  var inside = false;
  var a = closed ? vertices.last : vertices.first;
  for (final b in vertices) {
    final d = b - a;
    if (closed &&
        (a.y > p.y) != (b.y > p.y) &&
        p.x < a.x + d.x * (p.y - a.y) / d.y) {
      inside = !inside;
    }
    if (d.x != 0 || d.y != 0) {
      final v = p - a;
      final t =
          ((v.x * d.x + v.y * d.y) / (d.x * d.x + d.y * d.y)).clamp(0.0, 1.0);
      if (p.squaredDistanceTo(a + d * t) <= radius * radius) return true;
    }
    a = b;
  }
  return inside;
}

List<Shape> _water(Json data) {
  final shores = <String, Shape>{};
  final masks = <Shape>[];
  for (final key in [
    'navigableWaters',
    'mooringAreas',
    'harborAreas',
    'turningAreas',
    'dangerZoneBaselines',
    'obstacles'
  ]) {
    for (final item in (data[key] as List).cast<Json>()) {
      final points = _points(item);
      if (item['kind'] == 'shore') {
        shores[item['id']] = points;
      } else if (item['kind'] != 'testZone' && item['kind'] != 'curve') {
        masks.add(points);
      }
    }
  }
  // 湖の対岸から港、北岸、南岸の順につないで水面を閉じる。
  masks.add([
    ...shores['shore_bd39c863']!,
    ...shores['shore_harbor_east']!,
    ...shores['shore_north']!,
    ...shores['shore_south']!,
  ]);
  return masks;
}

Shape _points(Json item) => [
      for (final p in item['points']) _project(p['lng'], p['lat']),
    ];

/// 外周の最長辺を基準にした外接長方形。RBL1 の格納単位で返す。
List<int>? _rectangle(List ring, num? height) {
  if (ring.length < 4) return null;
  final points = [for (final p in ring) _project(p[0], p[1])];
  var edge = XY(0, 0);
  var previous = points.last;
  for (final p in points) {
    final delta = p - previous;
    if (delta.magnitude > edge.magnitude) {
      edge = delta;
    }
    previous = p;
  }
  var angle = (atan2(edge.y, edge.x) * 18000 / pi).round() % 18000;
  final c = cos(angle * pi / 18000);
  final s = sin(angle * pi / 18000);
  var loU = double.infinity, loV = double.infinity;
  var hiU = -loU, hiV = -loV;
  for (final p in points) {
    final u = p.x * c + p.y * s;
    final v = p.y * c - p.x * s;
    loU = min(loU, u);
    hiU = max(hiU, u);
    loV = min(loV, v);
    hiV = max(hiV, v);
  }
  var length = ((hiU - loU) * 10).round();
  var width = ((hiV - loV) * 10).round();
  if (width > length) {
    (length, width) = (width, length);
    angle = (angle + 9000) % 18000;
  }
  final area = length * width / 100;
  if (width < 25 ||
      length > 2000 ||
      length > width * 8 ||
      area < 18 ||
      area > 15000) {
    return null;
  }
  final u = (hiU + loU) / 2;
  final v = (hiV + loV) / 2;
  return [
    ((u * c - v * s) * 4).round(),
    ((u * s + v * c) * 4).round(),
    length,
    width,
    angle,
    height == null || height <= 0 ? 0 : (height * 10).round(),
  ];
}

/// Microsoft Global ML Building Footprints（quadkey 133002111）用。
/// `dart tool/build_river_buildings.dart 133002111.gz`
Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr
        .writeln('Usage: dart tool/build_river_buildings.dart <133002111.gz>');
    exitCode = 64;
    return;
  }
  final data = jsonDecode(
          await File('assets/data/sakuragawa_obstacles.json').readAsString())
      as Json;
  final lines =
      (data['channelCenterlines'] as List).cast<Json>().map(_points).toList();
  final water = _water(data);
  final records = <List<int>>[];
  final features = gzip.decoder
      .bind(File(args.single).openRead())
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  await for (final line in features) {
    if (line.isEmpty) continue;
    final feature = jsonDecode(line) as Json;
    final geometry = feature['geometry'];
    if (geometry['type'] != 'Polygon') continue;
    final ring = geometry['coordinates'][0] as List;
    if (ring.isEmpty) continue;
    // 入力タイルの大半は対象外。建物の半対角線より広く余白を取る。
    final anchor = _project(ring.first[0], ring.first[1]);
    if (anchor.x.abs() > 6500 || anchor.y.abs() > 4500) continue;
    final record = _rectangle(ring, feature['properties']['height']);
    if (record == null) continue;
    final center = XY(record[0] / 4, record[1] / 4);
    if (!lines.any((l) => _within(center, l, 3000))) continue;
    // 量子化後の外接円に2mを加え、四隅も岸や橋から離す。
    final radius = sqrt(record[2] * record[2] + record[3] * record[3]) / 20 + 2;
    if (water.any((w) => _within(center, w, radius, closed: true))) continue;
    records.add(record);
  }
  if (records.isEmpty) throw StateError('対象範囲の建物が0件です。');
  const le = Endian.little;
  final bytes = ByteData(8 + records.length * 12)
    ..setUint32(0, 0x52424c31, Endian.big) // RBL1
    ..setUint32(4, records.length, le);
  var offset = 8;
  for (final row in records) {
    bytes.setInt16(offset, row[0], le);
    bytes.setInt16(offset + 2, row[1], le);
    for (var i = 2; i < 6; i++) {
      bytes.setUint16(offset + i * 2, row[i], le);
    }
    offset += 12;
  }
  const output = 'assets/data/river_buildings.bin';
  await File(output).writeAsBytes(bytes.buffer.asUint8List());
  stdout.writeln(
      '$output: ${records.length}棟、うち高さあり ${records.where((r) => r[5] > 0).length}棟');
}
