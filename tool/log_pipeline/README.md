# 練習ログの差分取り込みと集計

ドライブの `rowing_navigator_logs` に届いた診断ログの zip を、手元に無い分だけ取ってきて、
記録ごとのフォルダへ展開し、台帳に1行ずつ残す。そのうえで記録ごとに決まった集計を出し、
練習日ごとの速報を作る。設計は
`~/dev/sakuragawa/ログ自動分析_設計_2026-12-05.md`(リポジトリの外。航跡を含むデータの置き場所の話があるため)。

いまは段階2(取得・展開・台帳・集計・速報)まで。最新コードでの再生と予約タスクは段階3以降。

## 初回の準備

```sh
brew install rclone
rclone config create rn_logs drive scope=drive.readonly root_folder_id=<rowing_navigator_logs のフォルダID>
```

2行目でブラウザが開くので、ログの受け口をデプロイしたアカウントでログインして許可する。

- `drive.readonly` なので、ドライブのファイルを消したり書き換えたりできない。
  この権限はドライブ全体を読めるので、`root_folder_id` で見に行く範囲をログのフォルダだけに絞る。
- 承認の鍵は `~/.config/rclone/rclone.conf`(本人だけ読める権限)に入る。リポジトリやドライブに置かない。
- 承認が切れたら `rclone config reconnect rn_logs:`。

## 実行

```sh
bash tool/log_pipeline/run_daily.sh
```

データの置き場所は既定で `~/dev/sakuragawa/実機テストログデータ`。`RN_LOG_DATA_ROOT` で変えられる。

```
実機テストログデータ/
  drive_mirror/<日付>/<zip>        ドライブの写し(rclone copy。手で触らない)
  drive_mirror_replaced/<時刻>/    送り直しで上書きされる前の zip
  records/<日付>/<zip名>/          展開した記録
  records/_versions/<日付>/        送り直し前の展開
  records/<日付>/<zip名>/summary.json  記録ごとの集計
  速報/<日付>_速報.md              練習日ごとの速報(解釈は含まない)
  _pipeline/records.csv            台帳(1記録1行)
  _pipeline/quarantine.csv         展開しなかった zip と理由
  _pipeline/runs.log               実行ごとの1行
  _pipeline/last_ingest.json       直近の実行で増えた記録
```

- 同じ zip(SHA-256 が同じ)は二度展開しない。
- 同じ記録(種類＋記録ID)で中身が違えば送り直しとして版を1つ増やし、古い展開を `_versions` へ移す。
- 壊れた zip、絶対パスや `..`・リンクを含む zip、展開後100MBまたは500ファイルを超える zip は展開しない。

## 集計の中身(summary.json)

航行：水域ごとの漕いでいた時間(1.67m/s 以上。水域は一番近い航路中心線で決める)、鳴った回数と種類、
港の中で鳴った回数、鳴り直し(同じ警告で連続音と1回の音が3秒・8秒以内に入れ替わった回数)、
他艇の音の時刻と場所、漕いでいる間に OS の方位が使えなかった割合、止まった場面(進んでいた後に
0.3m/s 未満が10秒以上)、終わり方と始まり・終わりの場所(桟橋・港の中・転回エリア・艇庫の前)、感想。

見守り：受信した艇と時間、背面の通知、正常に終えた艇への「更新途絶」の通知、最後の艇が途絶えてから
見守りを終えるまでの時間。

止まった場面は、衝突の判定には使えない。1秒ごとの GPS では、ぶつかって止まったのか漕ぎをやめたのか
区別できないため(位置の変化から急な減速を拾う方法を試し、普通に漕いでいる最中にも1記録20回以上出た)。

集計の数え方を変えたら `SUMMARY_VERSION` を上げる。次の実行で全記録を集計し直す。
手で集計し直すときは `python3 -I tool/log_pipeline/summarize.py --all --brief-day 2026-12-05`。

## テスト

```sh
python3 -I -m unittest discover -s tool/log_pipeline/tests
```
