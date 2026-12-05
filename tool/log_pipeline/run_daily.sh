#!/bin/bash
# 毎日の取り込みと集計(①取得 → ②展開と台帳 → ④最新コードでの再生 → ③集計と⑤速報)。
# 再生を集計の前に回すのは、速報に再生の結果を載せるため。
#
#   bash tool/log_pipeline/run_daily.sh
#
# 何度実行しても、新しい zip が無ければ何も増えない。
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
DATA_ROOT="${RN_LOG_DATA_ROOT:-$HOME/dev/sakuragawa/実機テストログデータ}"
export RN_LOG_DATA_ROOT="$DATA_ROOT"
mkdir -p "$DATA_ROOT/_pipeline"

if ! bash "$HERE/fetch.sh"; then
  echo "$(date '+%Y-%m-%dT%H:%M:%S%z') fetch failed (see _pipeline/rclone.log)" >> "$DATA_ROOT/_pipeline/runs.log"
  echo "取得に失敗しました。ネットワークか、rclone の承認(rclone config reconnect rn_logs:)を確かめてください。" >&2
  # 取得できなくても、手元にある分の展開は続ける。
fi

cd "$DATA_ROOT" || exit 1
python3 -I "$HERE/ingest.py" --data-root "$DATA_ROOT"
ingest_status=$?
# 再生が失敗しても集計と速報は作る(理由は速報と runs.log に残る)。
python3 -I "$HERE/replay.py" --data-root "$DATA_ROOT" || echo "再生でエラー(_pipeline/replay.log)" >&2
python3 -I "$HERE/summarize.py" --data-root "$DATA_ROOT" || exit $?
exit $ingest_status
