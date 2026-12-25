# 桜川下流の7橋の寸法と出典

一人称ナビの道路橋6橋には国土交通省の橋長と幅員を採用した。JR常磐線の橋長は地図から推定した。7橋とも桁下面の標高と水面からの高さは未取得で、描画上の水面を 0 m、橋面を 5 m に設定した。

## 道路橋の寸法

[道路メンテナンス年報](https://www.mlit.go.jp/road/sisaku/yobohozen/yobohozen_maint_index.html)の各年度の `01-3.xlsx`、第1シート「橋梁点検結果（地方公共団体）」から、I列が土浦市の対象6橋を下流から順に掲載した。

| 橋梁名（A） | 路線名（C） | 架設年度（D） | 橋長 m（E） | 幅員 m（F） | 点検年度・行番号 |
| --- | --- | ---: | ---: | ---: | --- |
| 桜川3号橋（水郷橋） | 幹線Ⅰ-22号線 | 1964 | 138 | 23.8 | [令和5年度][r5] 12664行 |
| 桜川橋 | 国道125号 | 1963 | 111.5 | 16.8 | [令和4年度][r4] 20517行 |
| 桜川2号橋（匂橋） | 下高津一丁目13号線 | 1962 | 117 | 6.3 | [令和5年度][r5] 12667行 |
| 桜川1号橋（銭亀橋） | 下高津二丁目3号線 | 1973 | 107 | 9.8 | [令和5年度][r5] 12668行 |
| 土浦橋 | 国道354号 | 1991 | 105 | 16.8 | [令和6年度][r6] 16552行 |
| 学園大橋 | 県道土浦境線 | 1969 | 160.0 | 18.8 | [令和4年度][r4] 20526行 |

[r4]: https://www.mlit.go.jp/road/sisaku/yobohozen/xls/r04/01-3.xlsx
[r5]: https://www.mlit.go.jp/road/sisaku/yobohozen/xls/r05/01-3.xlsx
[r6]: https://www.mlit.go.jp/road/sisaku/yobohozen/xls/r06/01-3.xlsx

## 配置と外観

- [国土地理院ベクトルタイル提供実験](https://maps.gsi.go.jp/development/vt.html)のズームレベル16のデータを加工した。各橋の基準点は[障害物データ](../../assets/data/sakuragawa_obstacles.json)にある橋の四隅の座標の平均とした。中心線の両端は基準点からの相対座標に変換し、数値を丸めて記録した。水郷橋と桜川橋の間にあるJR常磐線の桜川橋梁は、地図上の3本の中心線から橋長を約119 mと見積もった。
- [桜川橋の補強工事記事](https://www.nikoukei.co.jp/news/detail/510305)は単純鋼鈑桁と鉄筋コンクリート床版、[橋梁一覧の土浦橋（R0493）](https://www.nakanihon.co.jp/gijyutsu/Shimada/RiverAndBridge/FR08IB.pdf#page=7)は連続鈑桁と記載している。桜川橋の幅員は工事記事で13.1 m、国の点検表で16.8 mと異なるため、道路橋6橋の幅員は点検表に統一した。
- [匂橋の欄干の張り出し](https://www.ibarakiguide.jp/ibaraki-fc/location.php?code=607&display_order=0&mode=detail&page=18)、[鉄道橋の現地写真](https://ameblo.jp/akubins1/entry-12863685873.html)、[土浦橋・銭亀橋・学園大橋周辺の空撮](https://www.vr-ibaraki.jp/sightseeing-spots/ibaraki-tsuchiura-360vr-tour.html)を外観の参考とした。桁の断面、厚み、高欄などの細部は描画用に簡略化した。
- [霞ヶ浦水域の桁下高調査](https://hal7.net/databridgehight.html)では水郷橋から土浦橋までの6橋が「計測予定」で、学園大橋は掲載外。橋面と桁の高さは表示専用で、既存の航路・障害物・警告判定は従来の平面データを使う。
