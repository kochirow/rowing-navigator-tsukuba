# 桜川・土浦橋での1×と4+のすれ違い

本体の一人称ナビは艇首を下に固定し、1×と4+の透過画像を測位点に重ねる。艇の向きに合わせて岸と橋を投影する。画像の大きさは表示専用で、衝突判定には艇種ごとの登録寸法を使う。

`preview` はFlutter WebとThermion 0.8.0でFilamentを動かす独立した造形ビューア。画面下で「すれ違い」「1×」「4+」「俯瞰」「水面」「土浦橋」を選び、横ドラッグで回転、＋と－で拡大・縮小、中央のボタンで初期位置に戻せる。自艇の1×は北緯36.078895度、東経140.189709度に固定した。模擬艇の4+は漕手から見て右に21 m、艇尾側に8 mの位置で逆方向を向く。2艇間の距離は約22 m。すれ違い・俯瞰・水面の各視点で、白い破線が往復境界を、色の帯が各艇の進行軸を、艇首の矢印が進行方向を示す。案内板は往路と復路の方向に合わせて回転する。単艇の拡大では艇首の矢印とレーン名が残る。実際の測位、進路矢印、警告は本体で扱う。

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

- 1×の全長は約8.2 m。4+は全長約13.4 mで、艇首側に舵手、約1.4 m間隔で漕手4人を配置し、各人のオールを左右交互に振り分けた。Blenderでは艇首が −Y、艇尾が +Y、水面が Z = 0。船体、リガー、オール、人物の形状はこの試作用に作成した。船体と人物は無彩色で、航行画面では動的な照明計算を省いた。
- 土浦橋と銭亀橋の桁と橋脚、桜川の護岸は `assets/data/sakuragawa_obstacles.json` の平面位置を使用。橋面の高さ5 m、高欄、樹木、屋根、建物の高さは描画用に設定した。クリアランスの判定には現地の情報を使う。
- 建物は [Microsoft Global ML Building Footprints](https://github.com/microsoft/GlobalMLBuildingFootprints) を加工した本体の `river_buildings.bin` から橋周辺を抽出した。配布条件は [CDLA-Permissive-2.0](preview/assets/CDLA-Permissive-2.0.txt)。本体の表示範囲と処理は[一人称ナビ](../../docs/FIRST_PERSON_NAVIGATION.md)に記載した。

## 造形データの再生成

リポジトリのルートで Blender 5.3.1 と Python 3 を使用。最初の2コマンドは同じ艇モデルと `rower.py` の漕手を使う。画像を更新したら位置、色、両舷のブレードをテストする。

```sh
blender -b --factory-startup --python-exit-code 1 -P tool/river_scene/single_scull.py
blender -b --factory-startup --python-exit-code 1 -P tool/river_scene/render_marker.py
blender -b --factory-startup --python-exit-code 1 -P tool/river_scene/coxed_four.py
blender -b --factory-startup --python-exit-code 1 -P tool/river_scene/tsuchiura.py -- tool/river_scene/preview/assets/tsuchiura.glb
python tool/river_scene/sky.py tool/river_scene/preview/assets/studio.ktx
flutter test test/river_traffic_test.dart test/river_3d_shell_test.dart test/river_structures_test.dart test/widgets/river_view_test.dart
```
