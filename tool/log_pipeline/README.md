# 練習ログの差分取り込み・集計・再生

ドライブの `rowing_navigator_logs` に届いた診断ログの zip を、手元に無い分だけ取ってきて、
記録ごとのフォルダへ展開し、台帳に1行ずつ残す。そのうえで記録ごとに決まった集計を出し、
練習日ごとの速報を作る。古いビルドの航行記録は最新のコードで再生し、鳴り方を実機と並べる。設計は
`~/dev/sakuragawa/ログ自動分析_設計_2026-12-05.md`(リポジトリの外。航跡を含むデータの置き場所の話があるため)。

段階4まで入っている。火・水・木・土・日の 11:00 に Claude のデスクトップアプリの予約タスク(`rn-log-daily`)が
`run_daily.sh` を回し、新しい記録があった練習日だけ報告書の下書きを書く。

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
  records/<日付>/<zip名>/replay.json   最新のコードでの再生(古いビルドの航行だけ)
  速報/<日付>_速報.md              練習日ごとの速報(解釈は含まない)
  _pipeline/records.csv            台帳(1記録1行)
  _pipeline/quarantine.csv         展開しなかった zip と理由
  _pipeline/runs.log               実行ごとの1行
  _pipeline/last_ingest.json       直近の実行で増えた記録
  _pipeline/drafted.json           報告書の下書きに入れた記録(記録キーと zip の SHA)
  _pipeline/last_replay.json       直近の再生の結果と、再生しなかった理由
  _pipeline/replay.log             再生のときの git・flutter の出力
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

## 最新のコードでの再生(replay.py)

再生専用の作業ツリー `~/dev/sakuragawa/rn-wt-pipeline`(`RN_REPLAY_WORKTREE` で変更)を、初回に自動で作る。
毎回 `origin/main` の最新に合わせてから `tool/replay_field_log.dart` を1記録ずつ実行する(1件2分ほど)。
この作業ツリーでは作業しないこと。変更があると、更新も再生もしない(速報に理由が出る)。

- 対象は、作業ツリーの `pubspec.yaml` のビルド番号より古いビルドの航行記録。既定では直近の取り込みで
  増えた・変わった練習日だけ。過去の分は `python3 -I tool/log_pipeline/replay.py --all` か `--day 2026-12-01`。
- zip・コードのビルド番号が同じなら再生し直さない。新しいビルドが出たら、次に対象になった日から再生し直す。
- 再生には他艇が入らないので、他艇の音は再生では鳴らない。
- 実機の数と並べるのは、警告の音を切り替えた回数(`warning_presentation_requested` と同じ数え方)と鳴り直し。
  再生ツールの `OUT` の `audioRequests` から数える。

## 自動実行と報告書の下書き(段階4)

予約タスク `rn-log-daily`(火・水・木・土・日の 11:00。指示文は `~/.claude/scheduled-tasks/rn-log-daily/SKILL.md`)が次を行う。

1. 再生用の作業ツリー `rn-wt-pipeline` を `origin/main` に合わせ、その中の `run_daily.sh` を実行する。
2. `drafts.py pending` で、まだ下書きに入っていない記録がある練習日を調べる。無ければ終わる。
3. ある日ごとに、速報・集計・再生・前回の報告書を読み、`実機テストログデータ/<YYYY_MM>/<日付>_実機ログ分析と示唆_下書き.md`
   を書き、`drafts.py mark --day <日付>` で印を付ける。

予約タスクは、アプリが開いていて Mac が起きているときに動く。11:00 にアプリが閉じていたら、次に開いたときに動く。
印は記録と zip の SHA の組なので、11:00 より後に届いた記録や送り直しは、次の回で「追加」の下書きになる。
手で分析した分を下書きの対象から外すときは `drafts.py mark --day <日付>`(全部なら `drafts.py init`)。

## テスト

```sh
python3 -I -m unittest discover -s tool/log_pipeline/tests
```
