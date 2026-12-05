# 練習ログの差分取り込み

ドライブの `rowing_navigator_logs` に届いた診断ログの zip を、手元に無い分だけ取ってきて、
記録ごとのフォルダへ展開し、台帳に1行ずつ残す。設計は
`~/dev/sakuragawa/ログ自動分析_設計_2026-12-05.md`(リポジトリの外。航跡を含むデータの置き場所の話があるため)。

いまは段階1(取得・展開・台帳)だけ。集計・最新コードでの再生・速報・予約タスクは段階2以降。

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
  _pipeline/records.csv            台帳(1記録1行)
  _pipeline/quarantine.csv         展開しなかった zip と理由
  _pipeline/runs.log               実行ごとの1行
  _pipeline/last_ingest.json       直近の実行で増えた記録
```

- 同じ zip(SHA-256 が同じ)は二度展開しない。
- 同じ記録(種類＋記録ID)で中身が違えば送り直しとして版を1つ増やし、古い展開を `_versions` へ移す。
- 壊れた zip、絶対パスや `..`・リンクを含む zip、展開後100MBまたは500ファイルを超える zip は展開しない。

## テスト

```sh
python3 -I -m unittest discover -s tool/log_pipeline/tests
```
