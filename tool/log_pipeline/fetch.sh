#!/bin/bash
# ドライブの rowing_navigator_logs から、手元に無い zip だけを持ってくる(段階1・①)。
#
# - rclone の remote は読み取り専用(scope=drive.readonly)で、root_folder_id を
#   rowing_navigator_logs に絞って作ってある前提(README の「初回の準備」)。
# - copy だけを使う。sync は手元のファイルを消すので使わない。
# - 送り直しで同じ名前の zip の中身が変わったときは、上書きされる前の版を
#   drive_mirror_replaced/<実行時刻>/ へ退避する(--backup-dir)。
set -euo pipefail

DATA_ROOT="${RN_LOG_DATA_ROOT:-$HOME/dev/sakuragawa/実機テストログデータ}"
REMOTE="${RN_LOG_REMOTE:-rn_logs:}"
STAMP="$(date +%Y%m%d-%H%M%S)"

mkdir -p "$DATA_ROOT/drive_mirror" "$DATA_ROOT/_pipeline"

rclone copy "$REMOTE" "$DATA_ROOT/drive_mirror" \
  --include "/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/*.zip" \
  --backup-dir "$DATA_ROOT/drive_mirror_replaced/$STAMP" \
  --drive-skip-gdocs \
  --log-level NOTICE \
  --log-file "$DATA_ROOT/_pipeline/rclone.log" \
  --stats-one-line --stats 0
