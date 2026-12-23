# 一人称ナビ

「メニュー」→「表示」→「一人称ナビ」をオンにし、「航行スタート」で自艇を追従する。設定の初期値はオフ。選択は端末に保存される。

## 漕手からの見え方

艇首は下、艇尾と通過した区間は上。横向きの自艇は左から60％、上から53％に置き、カメラを真上から20度傾ける。左上には既存の計器、右上には端末の現在時刻を表示する。通常地図は朝の川岸を明るく、水面を濃い青にする。航空写真と高コントラストの選択も維持する。

白い破線は往路と復路の境界、水色の帯は自艇側のレーン中央、矢印はその先の目標点を示す。右舷へ向けるときは画面の左下、左舷へ向けるときは右下を指す。

| 表示 | 条件 |
| --- | --- |
| 水色・針路良好 | 現在地も直進した場合の予測位置も中央帯に収まる |
| 黄・針路注意 | このまま進むと6秒先に中央帯を外れる見込み |
| 赤・進路修正 | 現在地が中央帯を外れた場合、またはレーンの規定方向と目標方位の両方から45度以上ずれた場合 |
| 方位待ち | 新しい測位や信頼できる方位を待っている |
| 案内休止 | レーンが特定できない、港・係留・転回区域にいる、目標までの線が障害物に触れるなど、案内できる区間が足りない |

中央帯は片側レーンの中央半分。GPSの精度半径が帯の半幅より大きいときは、その半径まで横ずれを許容する。精度半径がレーン半幅以上なら案内を休止する。判定は赤、黄、水色の順で優先する。衝突・逆走などの警告中、陸上、地図の追従解除中は矢印と案内線を消す。カーブの案内とは併用する。

## 実装

- `useNavigator` の測位結果・既存のレーン判定・検証済みの区域を使う。補間位置、前回の方位を保持した測位、3秒以上経過した測位は案内から外す。
- `RowingCourseGuidance` が航路中心線に直交する断面とレーン境界の交点から中点を求める。間隔は6mで、前方最大72m、後方最大42mを描く。中心線から横距離80mを超える部分は既存の投影範囲外として切る。
- 目標点は艇速×6秒を6m刻みに丸める。4m/sなら24m先。下限は12mで、幅の広い区間では横ずれと同じ距離以上を前方に取る。カーブの内側や細い障害物を横切る近道も除く。
- 進路はDartで端末内計算する。自艇と全候補点を囲む矩形に重なる境界だけを抽出し、各線分の交差判定に使い回す。地図・艇印は既存のGoogle Mapsと描画キャッシュを使う。警告音と画面端の点滅は従来の安全判定が制御する。

## 設計の参考

- [Tesla Model Y の走行画面](https://www.tesla.com/ownersmanual/modely/en_us/GUID-2CB60804-9CEA-4F4B-8B04-09B991368DC5.html) を参考に、自艇、航路、進路修正を同じ視野に置いた。
- [Waymo の乗客向け表示](https://waymo.com/blog/2019/08/driven-by-waymo-designed-with-trust/) を参考に、常時表示する地形を簡略化し、状態を短い語と記号で表示した。
- [ROS Nav2 の先読み距離の実装](https://github.com/ros-navigation/navigation2/blob/main/nav2_regulated_pure_pursuit_controller/src/regulated_pure_pursuit_controller.cpp) から、速度に応じて目標点までの距離を変える方法を採用した。6秒と45度はこのアプリの初期設定。
- [Mapbox Navigation iOS の経路線の例](https://github.com/mapbox/mapbox-navigation-ios/blob/39d89338adf66a6ef945abc4697e664042e11c57/Examples/AdditionalExamples/Examples/Route-Lines-Styling.swift#L156-L186) を参考に、経路の芯と幅の広い背景を分けた。

## 再現テスト

```sh
flutter test test/rowing_course_guidance_test.dart test/first_person_navigation_test.dart test/first_person_map_test.dart test/widgets/first_person_overlay_test.dart
flutter test --no-pub --dart-define=BENCHMARK_ROWING_COURSE=true test/services/rowing_course_profile_test.dart
```

計測対象は桜川上流・河口・霞ヶ浦の往復6レーンでの進路計算。300回の予備実行後に1,800回を計測し、中央値・95パーセンタイル・最大値を出力する。端末の地図描画時間と測位の遅延は別に測る。
