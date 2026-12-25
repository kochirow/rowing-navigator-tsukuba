# 桜川・銭亀橋下流での1×と4+のすれ違い

本体の一人称ナビは自艇の艇首を下に固定し、1×と4+のBlenderメッシュを頂点ごとに透視投影する。緑の六角形が他艇の現在の船体を囲み、左右の破線が13秒先の到達領域まで伸びる。真横の場面では艇間21 m、往路1×から見た復路4+の予測距離は57.2 m、復路4+から見た往路1×の予測距離は52.0 m。自艇・他艇・岸線は一つのカメラで同じ倍率を適用し、衝突判定には艇種ごとの登録寸法を使う。

## 縦横と表示倍率の再現

[7橋の寸法と資料](BRIDGES.md)をもとにした橋モデル、地理院の湿地・護岸と建物を次の順に再生成できる。アプリは端末内の生成済みデータを読む。Blender 5.3.1で7橋のメッシュを合わせて49,572バイトに変換した。橋脚は現在の登録位置で描画するため、Blender上では参照部材として保存する。

```powershell
uv run --script tool/river_scene/build_river_landscape.py --cache-dir build/gsi-tiles
uv run --script tool/river_scene/build_river_elevation.py
uv run --script tool/river_scene/build_river_streets.py --cache-dir build/gsi-tiles
uv run --script tool/river_scene/build_river_footprints.py --cache-dir build/gsi-tiles
blender --background --factory-startup --python-exit-code 1 --python tool/river_scene/build_bridges.py -- --blend-dir build/bridges
$env:FLUTTER_ROOT = Split-Path -Parent (Split-Path -Parent (Get-Command flutter).Source)
flutter test --no-pub --dart-define=RIVER_CAPTURE=build/bridge-shots tool/river_scene/capture_bridges_test.dart
flutter test --no-pub --reporter expanded tool/river_scene/benchmark_paint_test.dart
```

水郷橋・匂橋・銭亀橋・土浦橋・学園大橋の5地点は選択した模擬測位を経路計算に渡し、135％の画面を記録する。常磐線鉄橋・桜川橋の近接位置は案内区間外なので、同じ `RiverPainter` で外観だけを表示する。学園大橋下流の `gakuen.png` は登録復路と地図上の陸地が重なる地点の単独描画、`gakuen-water.png` は水面上からの外観。本体では `CourseTracker` が陸面にかかる矢印を止め、「復路・地形要確認」を表示する。転回前後の再生条件は[一人称ナビの仕様](../../docs/FIRST_PERSON_NAVIGATION.md#転回とレーンの切替)にまとめた。

計測は銭亀橋付近の往復各7位置、844×390の論理画素、倍率100％。各方向で70回予熱し、350回の描画命令記録から中央値と95パーセンタイルを求める。計測区間は `RiverPainter.paint` から `PictureRecorder.endRecording` まで。

### 表示倍率と針路補正

自艇の付近で上下にスワイプ、またはピンチで75〜350％に調整する。ダブルタップで100％に戻る。次のコマンドで縦横・往復・針路良好／針路注意／進路修正の各場面を75、100、135、200、275、350％の6段階で撮影し、計72枚を書き出す。注意は自艇の対地進路を往路で右へ19度、復路で左へ5度、修正は各方向へ55度ずらし、本体が判定した状態を検証してから撮影する。`frames.json` に実倍率、矢尻の表示位置、目標の投影位置、矢印を短縮したかどうかを残す。小型画面は `--dart-define=RIVER_SHORT=320 --dart-define=RIVER_LONG=568` を追加する。

```powershell
$env:FLUTTER_ROOT = Split-Path -Parent (Split-Path -Parent (Get-Command flutter).Source)
flutter test --no-pub --dart-define=RIVER_CAPTURE=build/river-zoom --dart-define=RIVER_ZOOM=true tool/river_scene/capture_navigation_test.dart
```

### バウサイド優勢で往復境界へ近づく場面

銭亀橋下流の往路で1×を4 m/sで16秒間進める。2秒後から毎秒1.8度ずつ左に針路を変え、13秒後からはその針路を保つ。模擬測位ごとに本体の案内と描画を実行し、針路良好、針路注意、進路修正の順に切り替わることを検証する。倍率135％。白い破線までの横距離と補正角を `frames.json` に記録する。30 fpsで、6.17秒に針路注意、8.37秒に進路修正に切り替わる。

```powershell
$env:FLUTTER_ROOT = Split-Path -Parent (Split-Path -Parent (Get-Command flutter).Source)
flutter test --no-pub --dart-define=RIVER_CAPTURE=build/bow-drift --dart-define=RIVER_FPS=30 tool/river_scene/capture_bow_drift_test.dart
ffmpeg -framerate 30 -i build/bow-drift/frame-%04d.png -frames:v 480 -an -c:v libx264 -crf 16 -pix_fmt yuv420p -movflags +faststart build/bow-drift.mp4
```

## 一人称画面を再生する

`capture_navigation_test.dart` は本体の `RiverView` に模擬測位を入力し、画面の PNG と測位・目標点・補正角・判定・他艇の予測秒数と到達位置の `frames.json` を同じフォルダーに保存する。1×と4+の往復両視点を同時刻で再生する。通常のすれ違いは27地点、進路修正はそれぞれ自艇の針路を55度ずらした別ケース。補正角は本体が計算した目標方位と対地進路の差になる。

Windows の PowerShell で次をリポジトリ直下から実行する。Flutter 3.44.5 と Noto Sans JP を使う。

```powershell
$env:FLUTTER_ROOT = Split-Path -Parent (Split-Path -Parent (Get-Command flutter).Source)
flutter test --no-pub --dart-define=RIVER_CAPTURE=build/river-navigation --dart-define=RIVER_SERIES=true tool/river_scene/capture_navigation_test.dart
dart tool/river_scene/package_replay.dart build/river-navigation
```

`build/river-navigation/rowing-navigation.html` に、すれ違いの往復各27枚と進路修正の往復各1枚を原寸のPNGで収録する。往復の切替は同じ時刻を保つ。「原寸PNG」で表示中の画像、「測位・計算値」で全時点のJSONを取得できる。

`RIVER_JP_FONT` で日本語フォントのファイルを指定できる。既定は `C:/Windows/Fonts/NotoSansJP-VF.ttf`。計器は模擬の艇速、レート20、開始時の経過時間20分5秒を使う。描画範囲は横844×縦390のFlutterウィジェット。実機のGPS、チーム間の通信、OSの描画差は実機試験の対象。

## 造形見本・固定位置

`preview` はFlutter WebとThermion 0.8.0でFilamentを動かす独立した造形ビューア。画面下で「すれ違い」「1×」「4+」「俯瞰」「水面」「土浦橋」を選び、横ドラッグで回転、＋と－で拡大・縮小、中央のボタンで初期位置に戻せる。自艇の1×は北緯36.078895度、東経140.189709度に固定した。模擬艇の4+は漕手から見て右に21 m、艇尾側に8 mの位置で逆方向を向く。2艇間の距離は約22 m。すれ違いでは白い破線が往復境界を示し、緑の六角形が4+を囲む。実際の測位、進路矢印、警告は本体で扱う。

## ビューアの起動

Flutter 3.44.5、Python 3を使う。リポジトリのルートで以下を実行し、[ローカル表示](http://127.0.0.1:51729/) を開く。WebAssemblyのワーカー用のヘッダーは `serve.py` が設定する。

```sh
cd tool/river_scene/preview
flutter pub get
dart analyze lib
flutter build web --release --no-web-resources-cdn
python serve.py
```

## 形状と位置の根拠

- 1×の全長は約8.2 m。4+は全長約13.4 mで、艇首側に舵手、約1.4 m間隔で漕手4人を配置し、各人のオールを左右交互に振り分けた。Blenderでは艇首が −Y、艇尾が +Y、水面が Z = 0。船体、リガー、オール、人物の形状はこの試作用に作成した。航行画面では頂点の法線と艇の向きから無彩色の陰影を付ける。
- 土浦橋と銭亀橋の桁と橋脚、桜川の護岸は `assets/data/sakuragawa_obstacles.json` の平面位置を使用。橋面の高さ5 m、高欄、樹木、屋根、建物の高さは描画用に設定した。クリアランスの判定には現地の情報を使う。
- 建物は [Microsoft Global ML Building Footprints](https://github.com/microsoft/GlobalMLBuildingFootprints) を加工した本体の `river_buildings.bin` から橋周辺を抽出した。配布条件は [CDLA-Permissive-2.0](preview/assets/CDLA-Permissive-2.0.txt)。本体の表示範囲と処理は[一人称ナビ](../../docs/FIRST_PERSON_NAVIGATION.md)に記載した。

## 造形データの再生成

リポジトリのルートで Blender 5.3.1 と Python 3 を使用。`export_navigation_mesh.py` は艇と漕手の形状を軽量化し、Blender座標を漕手の右・上・艇首方向に変換して `assets/data/` に書き出す。`render_marker.py` は旧版の正投影画像を更新する。

```sh
blender -b --factory-startup --python-exit-code 1 -P tool/river_scene/export_navigation_mesh.py
blender -b --factory-startup --python-exit-code 1 -P tool/river_scene/single_scull.py
blender -b --factory-startup --python-exit-code 1 -P tool/river_scene/render_marker.py
blender -b --factory-startup --python-exit-code 1 -P tool/river_scene/coxed_four.py
blender -b --factory-startup --python-exit-code 1 -P tool/river_scene/tsuchiura.py -- tool/river_scene/preview/assets/tsuchiura.glb
python tool/river_scene/sky.py tool/river_scene/preview/assets/studio.ktx
flutter test test/river_shell_mesh_test.dart test/river_traffic_test.dart test/river_3d_shell_test.dart test/river_structures_test.dart test/widgets/river_view_test.dart
```
