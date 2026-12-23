import 'dart:convert';
import 'dart:io';

/// 撮影済みのPNGを原寸・無加工のまま単一のHTMLにまとめる。
Future<void> main(List<String> args) async {
  final root = args.single;
  final log = File('$root/frames.json').readAsStringSync();
  final meta = jsonDecode(log) as Map<String, dynamic>;
  final template = File('tool/river_scene/replay.html').readAsStringSync();
  final output = File('$root/rowing-navigation.html').openWrite();
  final parts = template.split('/*CAPTURES*/');
  String data(String path) => base64Encode(File(path).readAsBytesSync());
  output.write(parts.first.replaceFirst(
      'LICENSE_DATA', data('assets/data/CDLA-Permissive-2.0.txt')));
  output
      .writeln("const meta = ${jsonEncode(meta).replaceAll('<', r'\u003c')};");
  output.writeln('const png = {};');
  for (final direction in ['outbound', 'return']) {
    for (final suffix in [...List.generate(27, (i) => '$i'), 'alert']) {
      final key = '$direction-$suffix';
      if (!meta.containsKey(key)) throw StateError('撮影データ不足 $key');
      output.writeln(
          "png['$key']='data:image/png;base64,${data('$root/$key.png')}';");
    }
  }
  output.write(parts.last);
  await output.close();
}
