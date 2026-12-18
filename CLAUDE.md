# CLAUDE.md

このファイルは、Claude(および他のAIアシスタント)がこのリポジトリで作業する際のガイドです。

## main へのマージ後は必ず本体フォルダを同期する

**毎回、完了報告の前に、Xcode と Android のビルド元である本体フォルダを最新の `origin/main` に同期する。**
別の worktree からマージした場合や文書だけの変更も対象。作業ブランチの更新だけで完了にしない。

1. 本体は `$HOME/dev/sakuragawa/rowing-navigator-tsukuba`。別の場所で作業中でも
   `git worktree list` で本体を確認し、以下の操作は本体で行う。
2. `git status --short --branch` で現在のブランチが `main` であることとローカル変更を確認する。
   `git fetch origin main` の後、`git merge --ff-only origin/main` で更新する。
3. `git rev-parse HEAD origin/main` の2行が一致し、今回のマージコミットが
   `git merge-base --is-ancestor <マージSHA> HEAD` で確認できたら、同期済みの本体の SHA を報告する。
4. 別ブランチでの作業、変更の競合、履歴の分岐などで安全に同期できない場合は、
   強制切替・reset・無断の stash や削除を行わず、同期未完了の理由と本体・リモートの SHA を報告する。
   同期のためにアプリのビルドや配布は行わない。

## プロジェクト概要

Rowing Navigator は、ローイング(ボート競技)の安全航行を支援する Flutter 製アプリ(iOS/Android)。
茨城県土浦市の**桜川**でのボート練習向けに調整されている。

運用前提(詳細と根拠は [docs/DESIGN_PRINCIPLES.md](docs/DESIGN_PRINCIPLES.md) 第1章):
川幅40〜50m・狭所35m、**右側通行の片側1レーンですれ違う**、カーブ間隔は最短200m・最長700m、
同時に出る艇は2〜12、**コーチ艇はいない**、休憩は橋の下または航路の端。

**水域によって前提が違う。** 上は桜川本流の前提であり、**霞ヶ浦(開水面)では成立しない**
(DESIGN_PRINCIPLES 1.2b)。霞ヶ浦では対岸が数百m先で、レーンは「推奨経路」であって
「越えない取り決め」ではないため、レーンの被覆が落ちる(航跡の17〜44%がレーン外)。
ただしそれは**警告漏れであって誤発報ではない**ので、逆走判定は有効のまま残す。
岸も北岸しか定義していない。
**新しい水域を足すときは、先に 1.2c へ前提を書いてから設定値を決めること。**

- 自艇・他艇の位置/針路/速度を Realtime Database 経由でリアルタイム共有
- 静的危険区域(橋脚・浅瀬・岸など)と艇を Google Maps 上に表示
- 衝突リスクを段階評価(lv0〜lv3)し、音声+画面バナーで警告

## 設計原則(最上位の規範)

**安全・航行・共有・警告に関わる設計や設定を変更するときは、
[docs/DESIGN_PRINCIPLES.md](docs/DESIGN_PRINCIPLES.md) の運用前提と関連節を読む。**
誤字・文書・影響の限定された表示修正では、無関係な全章の再読は不要。
運用前提(川幅・右側通行・片側1レーン・カーブ間隔・艇数・休憩場所)と、
そこから導かれる設計原則・設定値の根拠がそこにある。判断はすべてそこから導く。

このファイル(CLAUDE.md)は AI 作業ガイドであり、設計原則の要約と実装の地図である。

**何が何より優先するか(2026-10-27 利用者決定):**

1. **最上位の規範** = DESIGN_PRINCIPLES.md の第1章(運用前提)・第2章(設計原則)と、
   このファイルの「重要な不変条件」13項目。両者は同格で、照合して食い違いは無い。
   変える・緩めるときは利用者の判断を仰ぐ。
2. **いまの値・挙動** = コード(`lib/config/` の設定値、実装)。
   **ドキュメントと既存のコードが食い違うときはコードの書き方に従い、見つけた食い違いを
   最後の返答ですべて挙げること**(2026-10-26 利用者)。食い違った文書は、コードで確かめてから直す
   (DESIGN_PRINCIPLES 第3章の表やこのファイルの説明を含む)。
   ただし、コードのほうが1の規範に反している場合は、コードに従わずに食い違いとして挙げ、利用者の判断を仰ぐ。
3. **運用**(Git・PR・マージ・Rules 反映・ストア) = [AGENTS.md](AGENTS.md)。
4. それ以外の説明(このファイルの残りの部分、README、DESIGN.md)は、上の3つに合わせて直す。

どの文書がいま有効で、どれが過去の記録かは [docs/README.md](docs/README.md) にまとめてある。

要約:

1. **機能を止めない。** 欠けているときは縮退運転 + 明示的な警告で継続する。
2. **使い方は使い手が決める。** 「正しい使い方」を強制しない。
3. **その時々で出せる最大限の価値を出す。**
4. **過剰警告は安全機能の破壊である。** 正常な運用で鳴る警告は不具合として扱う。
5. **「どれだけまずいか」と「どれだけ切迫しているか」を混ぜない。**
6. (削除。2026-11-07 利用者決定。DESIGN_PRINCIPLES 第2章)
7. **設定値には前提を書く。**

## 安全方針(最重要)

- **本アプリは衝突回避を保証しない。安全確認の補助である。**
- 警告漏れ(false negative)を避けることを優先しつつ、過剰警告で使われなくなることも避ける。
  **形骸化した警告は警告漏れと同じ**であり、どちらも安全機能の喪失として扱う。
- **機能を止めないこと。** 危険な状況を防ぐ目的であっても、航行開始をブロックしたり
  警告経路を無効化したりしてはいけない。能力が欠けているときは「縮退運転 + 明示的な警告」で
  継続する(`SafetyRunMode.runningDegraded` / `unavailable` と system fault 警告)。
- **正常な運用で鳴る警告は、安全側に倒した設計ではなく不具合である。**
  何が「正常な運用」かは DESIGN_PRINCIPLES.md 第1章が定義する
  (岸から数mを走る・橋の下で休む・対向艇と十数mですれ違う、はいずれも正常)。
- **画面の常時点灯(Wakelock)は「航行中だけ」である。**
  漕手は航行中に端末を触れない(両手がオールで塞がり、端末は艇に固定されている)ので、
  画面が消えたら復帰させる手段がない。**監視者は陸上で端末を操作できる**ため、
  監視中は常時点灯しない(電池を使うだけで得るものがない)。
  DESIGN_PRINCIPLES.md 1.3・1.4 が根拠。
  **`WakelockPlus` を呼ぶのは `lib/hooks/use_screen_wakelock.dart` だけにすること。**
  持ち主を分けると、片方の後片付けがもう片方の点灯を打ち消す。
- 警告ロジックを変更する場合は、変更した挙動を関連テストで検証する。既存テストで十分なら、形式的なテスト追加・書換えは不要。
  特に**実データ(`assets/data/sakuragawa_obstacles.json`)を使う統合テスト**は、
  設定値の意図と実効値の乖離を検出する唯一の手段なので必ず維持する。

## ビルド・テスト

```bash
flutter pub get
dart analyze lib test tool   # ← flutter analyze は使わない(下記)
flutter test
flutter run
```

> **`flutter analyze` はこの作業パスでは必ずクラッシュする。**
> Dart analysis server の LSP チャネルが、URLエンコードされた日本語パス
> (`漕艇部` / `桜川プロジェクト`)でヘッダのバイト長とUTF-16長を取り違えるため。
> ローカルでは `dart analyze lib test tool` を使い、`flutter analyze` は
> ASCIIパスで動く GitHub Actions(`.github/workflows/ci.yml`)で担保する。

> **`tool` を必ず入れること。** `tool/replay_alerts.dart` /
> `tool/replay_field_log.dart` は `lib/` のモデルを直接呼ぶため、安全経路の
> クラスから引数を1つ削るだけで壊れる。`lib test` だけで解析すると
> ローカルは緑のまま CI の `flutter analyze`(プロジェクト全体)だけが落ちる。
> 実際にこれで2回落ちている(`1724d33`、および 2026-08-03 の
> `insideSupportedCoverage` 削除)。

起動には Firebase 設定と Google Maps API キーが必要(README参照)。

> **版(`pubspec.yaml` の `version:` の `+` の前)は利用者の指示なしに上げない。**
> 配布のたびに上げるのは `+` の後ろのビルド番号だけ(Android・iOS 共通)。版を上げると
> iOS は審査の出し直しになるため、なるべく同じ版を使う(2026-10-24 利用者決定。
> 経緯は [docs/ios_build.md](docs/ios_build.md) 6章末)。

> **配布ビルドには必ず Git SHA を入れる。** 実機ログの `gitCommitSha` が
> `unknown` だと、どのコードの挙動か確定できない(2026-09-26 に実際に起きた)。
> - Android: `zsh tool/flutter_with_provenance.sh build apk --release`(appbundle も同様)。
>   **Android も本体フォルダで作る**(本体は英数字パスにある。日本語パスでは `app.dill` のコピーで失敗する。
>   旧複製は 2026-12-18 に廃止。[docs/ios_build.md](docs/ios_build.md) 4章)。
>   `flutter build` を直接呼ぶと release は Gradle が止める。
> - iOS: Xcode の Archive でもよい。Runner の Run Script が
>   `tool/xcode_provenance_env.sh` で SHA を自動で足す。
>
> **iOS は Firebase を Swift Package Manager で取り込む**(2026-10-20 から。
> Firebase iOS SDK は CocoaPods での配布を 12.19.0 で終えた)。Google Maps だけ
> CocoaPods に残る混在構成。`LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8` を付けないと
> `pod install` が固まる。Xcode では `ios/Runner.xcworkspace` を開く。
> iOS の配布ビルドは**本体フォルダの main で作る**(2026-10-20 に通ることを確認。
> 2026-10-24 に iOS 用の複製を廃止)。Archive の前に `flutter build ios --config-only --release --no-codesign`
> を一度実行し、ビルド番号を Xcode へ渡す。手順は [docs/ios_build.md](docs/ios_build.md)。
>
> Firebase Rules の Emulator テスト(`firebase_rules_test/`)は CI の
> `firebase-rules` ジョブで毎回走る。

> **iOS シミュレーター向けは必ず Debug でビルドする。** 共有スキーム `Runner` の
> Run は Release になっている(実機へ入れてケーブルを抜いても起動させるため。変えない)。
> Flutter は Release をシミュレーター向けに作れないので、Xcode でシミュレーターを選んで
> そのまま ▶ を押すと、長いビルドの最後に「release/profile builds are only supported
> for physical devices」で必ず止まる(2026-10-22 に判明)。
> - Xcode: Product → Scheme → Edit Scheme → Run → Build Configuration を Debug にする。
> - コマンド: `xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Debug -destination 'id=<シミュレーターのUDID>' build`
> - `flutter build ios --simulator` は Flutter 3.44.5 + Xcode 27 では別の理由で失敗する
>   (lipo の仕様変更。flutter/flutter#188461、Flutter 3.47 系で修正)。

## アーキテクチャ

レイヤー: Presentation(screens/features) → Hooks(hooks/) → Services(services/) → API(api/) → Models(models/)

### 中核(安全経路)

| 場所 | 役割 |
| ---- | ---- |
| `lib/hooks/use_navigator.dart` | 全体の中核。GPSストリーム→品質選別→Kalman推定→リスク評価→提示→記録→適応送信 |
| `lib/services/gps_position_filter.dart` | 測位の妥当性選別(座標・精度・時刻・速度飛び) |
| `lib/services/gps_health_monitor.dart` | 単発ノイズと本当の途絶を分ける good/degraded/unusable 判定 |
| `lib/services/conservative_position_estimator.dart` | **安全判定に使う解(S2)。** 代表点は生fix、速度・方位だけ平滑化。精度の悪いGNSS速度・方位は位置の変化から求め直し、方位が3秒更新できなければ `headingReliable` を落とす |
| `lib/services/gnss_motion_validity.dart` | 測位ごとにGNSSの速度・方位を「使える/使えない」と判定(純Dart)。速度精度3.0m/s以上・方位精度179°以上・負の方位は使わない。精度0以下(不明)は従来どおり使う。位置の品質 `gnss_quality` とは別物 |
| `lib/services/robust_position_estimator.dart` | 4状態ロバストKalman(比較用の解S1)。**surge/sway非等方プロセスノイズ**・soft/hard gate・再捕捉 |
| `lib/services/estimator_clock.dart` | KalmanのdtをGNSS測位時刻基準にする単調時計(純Dart) |
| `lib/services/channel_centerline.dart` | 航路中心線と曲線座標(along/cross)の相互変換(純Dart) |
| `lib/services/channel_path_predictor.dart` | 予測経路を直線または川なりの折れ線として生成(純Dart) |
| `lib/services/continuous_collision_service.dart` | 等速直線掃引の連続SAT + ear-clipping三角分割(純Dart) |
| `lib/services/collision_risk_evaluator_service.dart` | リスク評価の本体。静的区域・他艇・近接・区域進入を統合 |
| `lib/services/static_obstacle_index.dart` | 固定危険区域の空間索引(グリッドハッシュ・純Dart) |
| `lib/services/ship_domain_service.dart` | 船体領域/排他領域の生成。低速時は横方向を有界に拡張 |
| `lib/services/same_direction_detector.dart` | 同じ向き(向きの差30°以内)の他艇と、追いつく側の安全網を見る(純Dart)。受け取った位置と、同じ時刻の自艇の位置から前後・横を(航路中心線があれば中心線に沿って)求める。相手の速さは使わない |
| `lib/services/safety_orchestrator.dart` | 全detectorの候補を1つのFSMへ集約する単一writer。提示ポリシー |
| `lib/services/alert_state_machine.dart` | 警告のライフサイクル(candidate→alerting→clearing→safe) |
| `lib/hooks/use_alert.dart` | 警告音の再生と、OS割込みからの自動復旧。**再生要求は直列キューで1本ずつ実行する**(並行実行すると、段階が上がる瞬間に古い要求が新しい音を止める)。2本目のプレイヤー(`playCue`)は現在未使用(読み上げを重ねると両方聞き取れないため) |
| `lib/services/ashore_detector.dart` | 陸上判定(純Dart)。岸の基準線の陸側にいるかで判定し、**音だけ**を止める |
| `lib/services/receive_fault_debouncer.dart` | 他艇の受信劣化を system fault へ昇格させるヒステリシス(純Dart)。確定・解除とも15秒(`dynamicReceiveFaultConfirmSec` / `ClearSec`)。GPS途絶は `gps_health_monitor.dart`(10秒で unusable、復帰は3観測かつ2秒)、評価停止は `safety_evaluation_liveness.dart`(`safetyEvaluationStallSeconds` = 3秒)が受け持つ |

### 周辺

| 場所 | 役割 |
| ---- | ---- |
| `lib/hooks/use_coach_watch.dart` | コーチ(監視)機能。航跡・艇一覧・異常検知。異常は初検知時刻を保持し、地図上の件数の印(`ObserverStatusIcon`)と艇一覧で示す。**音は既定で出さない**(`coachAudibleAnomalyKindNames` が空。DESIGN_PRINCIPLES 3.5-3)。音を鳴らすのは、そこへ入れた種類の新規と `anomalyReannounceSec` 経過時だけ。**監視中はWakelockを保持しない**(下記) |
| `lib/hooks/use_stroke_rate.dart` | 加速度センサからのSPM計測。Kalmanのノイズ設計にも渡す。基準速度はGNSSが使えなければ位置由来の値で、その間は融合の信頼度を0.6までに抑える(`imuFusionNonGnssBaseConfidenceCap`) |
| `lib/hooks/use_observer_warning_alerts.dart` | 監視端末で、航行中の艇の漕手に警告の音(band 1・2)が鳴ったら、画面表示中だけバイブで1回知らせる。地図の札(赤)と艇一覧に種類・鳴り方・継続時間を出す。判定は `observer_warning_notifier.dart`(純Dart。種類が変わるまで繰り返さない・10秒の無音で再武装・2秒に1回へまとめる)。オン・オフは艇一覧の上(既定オン)。通知は監視ログに `observer_warning_notified` で残る。**音は鳴らさない**(DESIGN_PRINCIPLES 3.5-3) |
| `lib/hooks/use_observer_background_alerts.dart` | 監視端末が**背面にある間**、漕手の警告・更新途絶(90秒)・長時間停止(通知用は5分、`observerBackgroundStoppedNotifySec`)を通知で出す(2026-11-04、要件定義 11/03 R3)。判定は `observer_background_alert_policy.dart`(純Dart)。**受信を直接購読し、タイマーで判定する**(画面の描画に頼ると背面で動かない)。前面の間・切った種類は通知せず消化する。係留区域・港の中・転回エリア(2026-12-03 利用者決定で追加。背面で使うことが多く、港の中と差をつけない)・陸上判定中の艇は途絶・停止を出さない(`loadObserverQuietAreas`)。音なし(iOS は Time Sensitive の指定、Android は音なし・バイブありの専用チャンネル)。艇ごとに1つのIDで上書き。種類ごとのオン・オフは艇一覧の上。監視ログに `observer_background_notified` で残る |
| `lib/services/stroke_speed_trace.dart` | 艇速変化グラフ用の連続波形(純Dart)。**表示専用**。1サンプルO(1)のリング。**航行中の画面には出さない**(2026-08-13に廃止。監視端末専用) |
| `lib/services/stroke_trace_history.dart` | 監視端末が受けた1ストロークずつを連結する(純Dart) |
| `lib/hooks/use_stroke_trace_sharing.dart` | 1ストロークの波形を監視端末へ共有。安全経路の外側。**波形を見る口はここ(監視端末の `stroke_trace_sheet.dart`)だけ**で、艇側は送るだけ |
| `lib/features/home_map/widgets/nav_status_card.dart` | 航行中の計器カード(ペース・レート・経過時間・距離)。**艇速変化グラフは置かない**(2026-08-13に廃止。漕ぎながら波形を読む場面が無く、上部の一等地を主計器と取り合っていた)。理由と寸法の根拠は同ファイル冒頭 |
| `lib/services/message_service.dart` | 位置共有。RTDB(既定)/Firestoreをフラグで切替。onDisconnect対応 |
| `lib/services/other_boat_track_store.dart` | 受信メッセージの検証・順序付け・鮮度管理(純Dart) |
| `lib/services/send_policy.dart` | 適応送信の間隔決定 |
| `lib/services/session_analyzer_service.dart` | 練習ログ解析(距離・スプリット・ピース検出)。純Dart |
| `lib/services/session_store_service.dart` | セッションの端末内JSON保存 |
| `lib/services/gpx_export_service.dart` | GPX/CSV/診断ZIP出力 |
| `lib/features/home_map/feature_reel/` | 出艇前のホームで機能を短いアニメーションで紹介する枠(2026-12-04)。**表示専用で安全経路の外**(GPS・警告・共有・記録に触らない。音も鳴らさない)。絵はコードで描き、1秒30回まで・止まっている間はタイマーも止める。動きは利用者とモックアップで決めたもの。設計は [docs/design_notes/2026-12-04_ホームの機能紹介.md](docs/design_notes/2026-12-04_ホームの機能紹介.md) |
| `lib/features/home_map/map_menu_layout.dart` | 地図のメニューの並び(純Dart)。姿勢ごとに、何をどの順・どの見出しで出すかをここだけで決める。見出しは中身を名詞で言う(練習・警告と危険区域・チーム・使い方と情報)。**航行中の6項目の順番は変えない**(漕ぎながら覚えた位置)。導線はこのメニュー1本で、出艇前のタブは戻さない(`bba5711`) |
| `lib/services/diagnostic_bundle_service.dart` | 未送信の診断ログ(練習記録は15分・2km以上)と監視ログ(完了済みで10分以上、その間に1艇以上が航行したもの)を記録ごとのフォルダに分けて1つのZIPにまとめ、共有シートへ渡す。送信済みは `Session.diagnosticsSharedAt` / `PracticeLog.diagnosticsSharedAt` に端末内でだけ記録する(記録中・未完了の監視ログは対象外)。送った時に自動で付くほか、練習記録・監視ログの一覧の札(押す・右へスワイプ)と長押しの選択で手でも切り替えられる(`lib/widgets/log_sent_status.dart`。対象はまとめて送る条件を満たす記録だけ)。自動送信は下の auto_log_upload_service が行う。条件は `lib/config/log_export_config.dart` |
| `lib/services/auto_log_upload_service.dart` | 5分以上の航行・監視を終えたら、記録ごとの診断ZIPを Google Apps Script の受け口(`tool/gas/log_upload/Code.gs`)へ送り、開発者の Google ドライブに保存する。送れたら `diagnosticsSharedAt` を付ける。送れない分は端末内の列に残して再送。受け口は Firebase ID トークンで Firestore のメンバーを確かめ。監視ログは記録したチームと今のチームが同じときだけ送る。設定は `lib/config/log_upload_config.dart`(URL が空なら動かない)。起動は `main.dart`、設計は `docs/実装計画_2026-11-10_ログの自動回収.md` |
| `review_web/` | 練習の振り返り(Webページ、Firebase Hosting)。自動回収したログから、全艇の動きの再生・競技の数字・安全の出来事を見せ、出来事に判定(衝突・ニアミス・問題なし)を履歴つきで残す。データはログの受け口と同じ Apps Script(`tool/gas/log_upload/Replay.gs`)が、受け取った ZIP から作る `replay.json` を返す。直近365日分は同じ Apps Script(`Publish.gs`)が Hosting のデータ用サイト(rn-review-data.web.app)へ置き、ページはまずそこから読む(速い。2026-12-08)。**誰でも開ける**(2026-12-05 利用者決定)。アプリはメニューの「部内全員の記録」と、練習記録の詳細の見出しの「自分/部内全員」の切り替え(その日のページ)で URL を開くだけ(`lib/config/practice_review_config.dart`)。**表示専用で安全経路の外**。置く手順は `docs/実装計画_2026-12-06_練習の振り返り.md` |
| `lib/services/preset_obstacle_service.dart` | 同梱プリセットの読み込み・検証・中心線導出 |
| `lib/theme/map_layer_spec.dart` | 地図の層(中央線＝白い破線／危険区域＝塗り／予測＝線)の配色と `zIndex` を集約。**実線＝実在するもの、破線＝越えない取り決め。** 航路は中央線1本だけを描き、レーンの外側の辺は描かない(往路・復路の帯を廃止した経緯も同ファイル) |
| `lib/theme/boat_palette.dart` | 艇の表示色。航行中は自艇＝赤・他艇＝濃い青みグレーで**艇ごとに色分けしない**(色の暗記を要求しない・赤の特別扱いを守る)。監視中だけ `assignBoatTrackColors` が艇IDから識別色を決め、航跡・艇印・艇一覧で同じ色を使う。**表示専用**(純Dartに近い割当ロジック) |
| `lib/services/swept_outline_service.dart` | 予測掃引の外形(凸包)を1枚にまとめる(純Dart)。**表示専用で判定には使わない** |
| `lib/services/static_obstacle_service.dart` | 臨時危険区域の CRUD(Firestore)。**削除は `deletedAt` の印を付け、外周(`points`)を空にするだけ**で、7日間は誰でも元に戻せる(中心と半径から外周を作り直す)。外周を空にするのは、削除の印を知らない旧版アプリにも読み飛ばさせるため。印の付いた区域は警告にも地図にも出さない |
| `lib/services/account_display_name_service.dart` | アカウントの名前(同名可)。**端末内が正**で、メンバー情報(Firestore `members/{uid}.displayName`)へは写しを送るだけ。未登録なら `AccountNameGate`(`app_entry_gate.dart`)が地図の前に登録画面を出すが、判定は端末内だけで**通信を待たない**。送れなければ次の起動で送り直す。航行開始画面の名前欄は毎回この名前から始まり、書き換えはその航行だけ |
| `lib/types/boat_type.dart` | 艇種(1x/2-/2x/2+/4-/4x/4+/8+)。**寸法・停止距離は `sizeClass`(人数)で共有**し、2+/4+ は cox がバウ側(シートだけ違う)。位置共有の `boatType` には区分を、本当の艇種は `boatClass` で送る(旧版は知らない名前を1xとして読むため)。ラベル「4+ 後藤」は `boatNameLabel` |
| `lib/config/` | 全設定値(コメント付き)。調整はここ |

**リアルタイムTTSは実装されていない。** 警告は事前生成の音声アセットのみ。
障害物の読み上げはVOICEVOX / ずんだもん。測位不能と復旧の2音はOpen JTalkで生成した。
「他艇に注意」「橋に注意」のように**何に当たりそうかを言葉で告げる**。
種類ごとに別の音声を割り当てること(同じ音を使い回すと振り向く先を選べない)。

音声アセットを追加・差し替える手順:

1. WAV マスターを `tool/audio_src/` へ置く(`assets/audio/` を直接編集しない)
2. `./tool/normalize_warning_audio.sh` で `assets/audio/*.mp3` を生成する
3. `./tool/check_warning_audio.sh` で音圧が揃っていることを確認する(CIでも検証)

**音圧を揃えるのは音質ではなく安全の問題である。** 端末のボリュームは1つしか
ないので、ファイル間で音圧が違うと「読み上げが聞こえる音量にするとアラート音が
耳をつんざく」状態になり、どちらかが必ず犠牲になる。実測(2026-07-27)では
最大 23.3 LU の差があった。目標は -10 LUFS、ファイル間の差は 2.5 LU 以内。

**アプリ内の警告音量は 0〜100%(既定100%)で、端末の音量に掛け算で効く**(2026-12-15)。
トランシーバーの音量は変えない。0% は今回の航行・監視だけの消音。解除時と終了時には
最後の正の音量に戻す。開始前のスライダーは常時表示し、地図ではスピーカーで消音を切り替え、
数値または「消音中」を押して調整する。消音中も画面表示・判定・記録・共有は続ける。

警告音は1本の再生経路で扱う。開始成功を `NavigationAudio.started` に戻し、
選択・要求・音源設定だけで消費しない。間隔の起点は直前の開始成功。
個別の再生条件は下記と設計原則3.3.1を参照。

## Androidの背面測位（2026-12-18）

定期受信の8秒監視と採用位置の鮮度は別に扱う。最後の有効位置から2秒で
単発取得を要求する（最短1秒間隔、3秒上限、同時1件）。単発取得も同じ入力検証を通す。
Androidの自艇航行は独立サービスが既定。前面で起動し、権限・位置機能・当該航行の前面実行・WakeLockの確認後だけ購読から通知設定を外す。
開始取消や前面化の拒否に備え、画面が前面のときに `startService` で開始し、有効な航行だけ `onStartCommand` 内で直ちに `startForeground` を呼ぶ。
起動失敗・時間切れ時は独立側の起動を取り消し、その航行は従来のgeolocator方式に固定する。
従来方式または独立保持が未確認の場合は背面で最後の購読を解除しない。前面復帰時に未復旧の購読だけを再接続する。
緊急時は次回ビルドで `--dart-define=NAVIGATION_INDEPENDENT_FGS=false` を指定する。見守りは変更しない。
Android・iOSの測位採用数と最長空白は既存のdiagnostic_heartbeatとnavigation_lease終了時に集計。単発取得の詳細は種類ごとに毎分最大1件。

## 衝突警告の仕組み

1. GPSストリームから測位を受け、`GpsPositionFilter` で明らかに使えないものを落とす。
   iOS の位置取得の用途指定は、2026-11-04 から既定 `maritime`(iOS 27 未満は `otherNavigation`)。
   **評価中**で、悪ければ既定を `fitness` に戻す。端末ごとに戻す開発者用の切り替えがある。
   指定と実際に効いた種類は `navigation_started`・`gps_environment_snapshot` に残る
   (`lib/config/location_activity_config.dart`、要件定義 11/03 R7)
2. `ConservativePositionEstimator`(保守側の推定。`PrimarySolution.conservative`)が
   安全判定・表示・共有に使う位置・速度・方位を出す。代表点は生の測位そのもので、
   速度・方位だけを平滑化する。**GNSSの速度・方位は `GnssMotionValidity` で
   「使える」と判定したときだけ使い**、使えない間(iOSの方位精度±180°・速度精度±3.75m/s)は
   位置の変化から求め直す。`RobustPositionEstimator`(Kalman、dtはGNSS測位時刻基準)は
   並行して動く比較用の解(S1)で、解の食い違いの監視に使う
3. **適応送信**: 停止中10秒/他艇なし5秒/近傍・リスク時2秒でRTDBへ送信。
   受信側は推測航法(`extrapolateToNow`)で最大6秒まで現在位置を外挿。
   **他艇を受信できない間は2秒を維持する**(`receiveUnavailable`)。
   「近傍に他艇がいる」は自艇が受信できた艇からしか作れないため、受信だけが
   落ちた艇が10秒送信を続けると予測TTL(6秒)を超え、他艇の評価から
   10秒周期のうち4秒間消える
4. **予測経路の生成**: 航路中心線があれば「川沿いに進む成分」と「岸へ寄る成分」を
   曲線座標で分けて積分し、川なりの折れ線を作る。中心線が無ければ等速直線1区間
5. **連続掃引(SAT)**: 予測経路の各区間で、自艇の排他領域を掃引して
   他艇の船体領域/危険区域と重なる時刻区間を求める(点サンプリングではない)
6. 他艇は**相対速度**で掃引する。同期時刻で重なるかを見るため、
   航跡が地理的に交差しても到達時刻が違えば衝突としない
7. 内部レベル判定(**表示色・優先順位・ログ専用**。音の鳴り方には使わない):
   - 自艇の停止距離内で確実な衝突 → lv3 / 不確実(GPS帯込みでのみ重なる) → lv2
   - 警告距離内で確実 → lv2 / 不確実 → lv1
   - 相手側の停止距離内 → lv2
   - すれ違い間隔(DCPA)が `nearMissSeparationMeters` 以下 → lv1
   - 危険区域への近接(接近中・極近・方位不明のいずれか) → lv1
   - カーブ/逆走の区域進入 → lv1(区域進入イベント)
   - 橋は通過する区域なので lv2 が上限
8. `SafetyOrchestrator` が提示を決め、`AlertStateMachine` が確定/解除を管理
9. `SafetySnapshot` を単一writerとして UI と音声へ配る

## 提示ポリシー(音の鳴り方)

**2つの軸を分離している。混ぜないこと。**

- **内部レベル lv0〜3** = どれだけまずいか(停止距離内か・確度)。
  表示色・優先順位・ログにだけ使う。
- **鳴り始め** = どれだけ切迫しているか(到達までの時間)と、当たり判定の確度。音を決める。

**衝突警告の音は1種類である(2026-10-23 利用者決定)。** 鳴ったら読み上げを繰り返す。
漕手が区別するのは「鳴っている/鳴っていない」だけにする。
以前は10秒以内=連続音、10〜13秒=3秒間隔の断続音の2段階だったが、
(1) 段階が変わっても漕手のすること(振り返って確認する)が変わらない、
(2) 断続音の帯は3秒しかなく実質1回しか鳴らない、ため廃止した。
確度の違いは鳴り方ではなく**鳴り始めの早さ**で表す。

| 当たり方(TTE = 到達までの秒数) | 鳴り始め |
| --- | --- |
| 誤差なしでも当たる | TTE ≤ 13秒(`advanceWarningLeadSeconds`、予測地平と一致) |
| 他艇に誤差込みで当たる(`gps_guard_entry`) | 同上。艇間の相対誤差は小さく、下げると実機で他艇警告が無音になった |
| 固定の危険区域に誤差込みでのみ当たる(`gps_guard_entry`) | TTE ≤ 10秒(`primaryWarningLeadSeconds`) |
| 回頭中の方位のブレで広げた領域でのみ当たる(`heading_uncertainty_entry`) | TTE ≤ 10秒 |
| 到達予測なし(近接注意・DCPA) | 表示のみ(例外は下記の近接注意) |

- 13秒は予測地平と一致させている。「予測が届かない先では音が鳴らない」が不変条件。
- 10秒は8+の停止時間8.15秒を上回る。確度が低くても、止まりきれる時点では必ず鳴る。
- 設定画面の2つの値(共有設定の `primaryWarningLeadSeconds` / `advanceWarningLeadSeconds`)は
  この2つの鳴り始めである。保存形式・名前は旧版との互換のため変えていない。
- **橋も橋脚も、当たる予測なら同じく鳴らす**(`bandCappedCategories` は空)。
  橋は標準15秒・低確度12秒前、1通過最大3回で約2秒間隔。対応する橋脚の開始後は残りを終了。
  橋脚は艇種別停止時間まで余裕があれば3秒間隔。毎秒0.4m超で離れる場合は追加音を保留。
  切迫・重なり・比較不能時は連続。岸は1.5秒間隔。同じ危険の連続音開始後は降格単発を省く。
- 近接注意で鳴らすのは流木・中州・杭・橋脚だけ(`audibleProximityCategories`)。
  岸は川幅40mでは常に近く、鳴らすと確実に形骸化する。
  鳴らす場合も接近エピソードごとに1回で、最接近点から3m離れるまで鳴り直さない。
- カーブは区域内で初回と実際の開始から15秒後の最大2回。競合中の初回は退出まで保留。
- 逆走は `entryEvent`。区域内にいる間は読み上げ直す。
  `guidanceRepeatInterval`(5秒)あけて2回(`guidanceBurstCount`)を1組とし、
  組と組の間は15秒から倍々に伸ばして60秒で頭打ちにする
  (`guidanceBurstIdleInterval` / `guidanceBurstMaxIdleInterval`)。回数の上限は設けない
  (逆走は是正されるまで続く状態なので、黙ると警告漏れになる)。
  逆走は6秒続いてから鳴らす(`reverseGuidanceConfirmSeconds`)。退出後5秒で再武装、逆走は60秒。
  **桜川の逆走注意は既定で鳴らさない**(2026-12-03 利用者決定。表示・記録は残す)。航行中の警告設定の
  「桜川でも鳴らす」でその航行だけ鳴らせる。霞ヶ浦は今までどおり鳴らす
  (`sakuragawaReverseGuidanceAudioEnabledByDefault`、DESIGN_PRINCIPLES 3.3)。
  衝突警告(band 0/1)に対して band 3 なので、**衝突警告が鳴っている間は無音**になり、
  消えれば次の周期から戻る。2本目のプレイヤーへは回さない
  (重ねると「他艇に注意」と「カーブに注意」が混ざって両方聞き取れない)。
- 橋も同じ理由で2本目のプレイヤーへ回さない。持続音チャンネルで競う。
  **岸・橋(桁)に重なっている間は、重なっていない候補(近づいてくる他艇・前方の橋脚など)に
  音声を譲る**(下記)。
- system fault は候補の寿命管理に `persistentSystemFault` を使うが、
  **カテゴリによらずすべて表示のみで、音声チャンネルには入れない。**
  測位不能・復旧だけは独立した単発通知を出す（設計原則3.4.2）。
  GPS途絶・評価停止も、バナー・能力バッジ・`runMode` で明示する。
  橋の下・木立での数秒のGPS欠測や、漕ぎながら対処できない通信情報を
  読み上げると、本当に鳴るべき物理的な衝突警告を覆い隠すためである。
  `AlertDataQuality.unusable` で古い物理警告を3秒で終える場合も、対応する
  system faultの表示は残す(不変条件3)。
  **候補・表示・バナー・`runMode` は残す**(原則1)。
  `NavigationWarningService` で `?? genericWarningAudioAsset` のような
  既定音フォールバックを書かないこと。音の有無は提示ポリシーが決める。

**自艇が1.67m/s(分速100m、500mを5分)より遅い状態が3秒続いたら、すべての警告の音を止める**
(2026-11-07 利用者決定。`lowSpeedAudioMuteSpeedMetersPerSecond`・`SuppressionRules.lowSpeed`)。
他艇・カーブ・逆走も止め、相手の速度は問わない。検知・表示・記録・位置共有は続ける。
前提は「この速さより遅ければ漕手は周りを見て自分で避けられる」(DESIGN_PRINCIPLES 1.3・1.4)。
**相手が速く近づくときに警告を受けるのは相手(速い側)だけである。** 速い側の端末では
この規則が働かないので鳴る。自艇の速度が取れないときは低速とみなさず鳴らす。
低速のまま岸へ2m近づいても、別の障害物が現れても、静音は巻き戻さない。
きっかけは 2026-11-07 の実機ログ(止まって並んだ他艇に2分鳴り続け、漕手が端末の音量を0にした)。

**同じ向き(向きの差30°以内)に漕ぐ相手への他艇警告は、並走でも縦列でも表示だけにする**
(2026-11-09 利用者決定。`SameDirectionDetector`・`SuppressionRules.sameDirection`)。最初の受信から
決まり、距離の変化は見ない。少なくとも片方が相手を見ているので、オールが当たる距離でも鳴らさない。
相手が送ってきた速さは使わず、受け取った位置と向きで判定する。自艇・相手のどちらかの向きが
信頼できない(0.5m/s未満)ときは対象にしない。3艇目の他艇・岸・橋・カーブは変えない。
同じ向きの艇が30m以内にいる間は逆走注意を読み上げず、離れたら6秒の確認をやり直す。
安全網として、後ろの速い艇には、前の艇が横8m以内(直近6秒の平均)にいて、位置から求めた
近づく速さ(0.5m/s以上)で4秒以内に艇首が前の艇の艇尾に届くときだけ鳴らし、横に並んだら終える
(`overtakingSafetyNetDeadline` ほか。測位誤差の分2m短めに見る)。前後・横は航路中心線に沿って測る
(`processAssessment` の `centerlineFor`)。横を船体の幅(2m)で絞らないのは、2台の端末の相対誤差
(約2.5m・ゆっくり変わる)で同じレーンの追突の35〜60%を逃したため(2026-11-09 練習日シミュレーション)。
根拠は DESIGN_PRINCIPLES 1.4・3.4.3。

自艇が安定停止(0.4m/s未満が5秒継続)している間、**固定障害物**の反復音は抑える。
この規則と下の重なり・桟橋エリア・港の中の規則は、低速が確定する前の3秒間と、
分速100m以上のときに働く。
**回頭そのものでは音を止めない。** 回頭中に止まるのは、方位のブレで広げた領域でのみ
当たる候補の鳴り始めが10秒へ遅れることだけである。

**`currentOverlap` は無条件に連続音にしない。** 岸との並走・桟橋への係留は
「重なっている」が切迫していない。静的区域は距離が 0.3m/s 以上で
縮まっていなければ1回だけ読み上げ、5秒の猶予後は表示のみへ落とす。
**距離が取れないときは接近中として扱う**。他艇は対象外。

**音声チャンネルは表示 primary と独立している。**
持続音(`SafetySnapshot.audioDirective`)は「音声アセットを持つ候補」から選ぶ。
無音の system fault が表示 primary になっても鳴っている音は止まらない。
**読み上げは同時に2本鳴らさない。** 2本目のプレイヤー
(`SafetySnapshot.oneShotAudioCues` / `alert.playCue`)は、いま誰も使っていない。
持続音がビープ音だった頃は、その上に短い読み上げを重ねても両方聞き取れたが、
全アセットが読み上げになったいまは、重ねると2つの音声が同時に流れて
どちらも聞き取れない。1本を確実に伝えるほうが2本を潰すより良い。
カーブ・逆走(band 3)も橋(band 1)も持続音チャンネルで対等に競い、
負けた側は無音になる。相手はより切迫した衝突警告なので、これが正しい。
仕組みは残してあるので、読み上げと重ねても潰し合わない音
(短いチャイムなど)を将来足すなら `_isCueEligible` が受け皿になる。

**音声の対象は `AlertCandidateComparator.compareForAudio` で選ぶ(2026-10-23)。**
表示primaryの順序(`compare`)は「いま重なっている」を到達時間より先に見るが、
音声では **岸・橋(桁)への重なりだけ、重なっていない候補の後ろに回す**。
以前は橋の下・岸際を通る間、岸・橋の読み上げが音声を取り続け、近づいてくる
他艇の「他艇に注意」が危険地点まで入れなかった(シミュレーションで桜川上流の
危ない場面の2〜6%。警告そのものは間に合って立っていた)。
橋脚・杭・流木・中州・他艇への重なりは今までどおり最優先。
「他艇だけが岸・橋に割り込める」という一対の規則にしないこと。
橋(重なり) > 橋脚(5秒) > 他艇(12秒) > 橋 と循環し、並べ替えが入力順で変わる。
画面の縁の点滅は音声の対象に従うので、点滅も他艇の方角になる。
表示primary(`compare`)も、重なっている候補の中では岸・橋を後ろへ回す(橋脚＞橋の特例はこれに含まれる)。
**揺れ止めの2秒ロックは同じ段の中だけで効く。** 岸・橋の重なりが鳴っている最中に
重なった他艇が現れたら、ロックを待たずに切り替える(2026-10-29 監査 F05・F16)。

**静的警告は `sourceId` 単位に集約する。** 岸・橋は基準線の各辺が
独立した危険区域になるため、集約しないと岸沿いで音が連鎖し、
橋は手前の面と奥の面で2回鳴る。
代表の辺は辺ごとの距離(`ThreatInfo.distanceMeters`)で最も近いものを選び、
接近の判定に使う距離は、同じ種類・同じまとまりで最も近い辺までの符号付き距離
(`ThreatInfo.aggregatedDistanceMeters`、`StaticObstacle.alertAggregationKey`)にそろえる。
代表の辺が1秒ごとに入れ替わったとき距離が跳ぶと、重なり中の「2m近づいたら連続音」が
誤って成立し、連続音と1回の音が入れ替わって鳴り直す(2026-12-03 実機ログ)。
橋脚の `bridgeId` は橋(桁)の `sourceId` と同じ値なので、種類を含めてまとめる。

**陸上判定中は持続音・単発合図を止める。** 検知・表示・記録・位置共有は続く。
陸上確定は30秒、水上復帰は水面側の測位1点で即座(非対称)。

**港の中(`harborAreas`)では岸・他艇を控えめに鳴らす(2026-11-03 利用者承認)。**
発着場所から航路の入口までの水面を地図データに描き、自艇がその中にいる間だけ:
岸は到達が「艇種の停止時間＋1秒」(`harborShoreAudioStartDeadlineFor`)以内のときだけ
1回読み上げ、自艇の測位の誤差の円だけで重なる候補は表示のみ。他艇は自艇・相手とも
分速100m(低速の定義と同じ)未満なら1回だけ(相手が速い・速度不明なら今までどおり)。逆走注意は読み上げない。
自艇が分速100mより遅い状態が3秒続けば、港の中でも低速静音がすべての音を止める。
杭・流木・橋脚・中州・橋は変えない。検知・表示・記録は変えない。規則は
`SuppressionRules.harbor*`、港の中の鳴り始めは航行開始時に艇種から求めて
`SafetyOrchestrator` へ渡す(航行中の設定変更で作り直す `AlertPresentationConfig` には入れない)。
**港の中を航路へ広げると巡航中の警告まで控えめになる。** プロットツールの検証
(レーンと重ならない・中心線を跨がない・6万m²以下)が安全弁。根拠は DESIGN_PRINCIPLES 1.2b-4・3.4.2。

**転回エリア(`turningAreas`)では、休憩・徐行で音を止め、他艇は直前だけ鳴らす(2026-12-03 利用者決定)。**
艇が向きを変え・休む水面(霞ヶ浦の南東の入り江)を地図データに描き、自艇がその中にいる間だけ:
分速100m未満は3秒の確定を待たずにすべての音を止める(`SuppressionRules.turningRest`)。
**分速150m未満(`turningAreaSlowSpeedMetersPerSecond`)を徐行とし、岸などの危険区域には鳴らさない**
(`turningSlowStatic`。徐行なら停止距離も短く、漕手が自分で避けられる)。それより速ければ、岸は
港の中と同じく「停止時間＋1秒」以内のときだけ1回読み上げ、測位の誤差の円だけで重なる候補は表示のみ。
他艇は、誤差の帯(`gps_guard_entry`)を除いても当たり、当たるまで5秒以内
(`turningAreaOtherBoatAudioStartDeadline`)か重なっているときだけ鳴らす。逆走注意は読み上げない。
速さ・座標が取れないときは徐行・エリア内とみなさず鳴らす。検知・表示・記録(`TrackPoint.inTurningArea`、
track.csv の `in_turning_area`)は変えない。プロットツールの検証(レーン・港・桟橋と重ならない、
1万5千m²以下)が安全弁。監視端末の背面通知の「静かな場所」には入れていない(転覆した艇の長時間停止を隠すため)。

**区域ごとに鳴り始めを早められる(`warningLeadSeconds`、2026-12-03)。** 地図データの危険区域に
14〜25秒を書くと、その区域だけ予測地平と鳴り始めをその秒数まで延ばす(予測が届かない先では鳴らさない
不変条件は区域ごとに保つ)。誤差込みでのみ当たる候補は既定と同じ差(3秒)だけ遅らせる。他艇には使わない。
いまは港の東の構造物(`shore_harbor_east`)と常磐線鉄橋の先の中州が20秒。経路は
`StaticObstacle.warningLeadSeconds` → 評価器の区域ごとの地平 → `ThreatInfo.warningLeadSeconds`
→ `AlertCandidate.earlyAudioStartDeadline` → `SafetyOrchestrator._audioStartDeadlineFor`。

**この提示ポリシーは航路中心線予測(上記4)が前提。** 直線予測のままだと、
5m/sで7〜10秒先(35〜50m)はカーブで外岸へ5m以上膨らみ、蛇行区間のたびに
音が鳴ってしまう。中心線予測を無効化するなら、鳴り始めも見直すこと。

## 重要な不変条件

変更時に壊していないか必ず確認すること。

> **出自と承認。** この13項目は `d2b32cb`(2026-07-30)で12項目が一括して文書化され、
> 13項目目が後から足されたものである。**2026-09-02 に利用者が全項目を読み、
> 自身の判断と整合することを確認した。** したがってこれは
> 「エージェントが書いた覚書」ではなく、**利用者が承認した規範**として扱ってよい。
> 変更を提案する場合は利用者の判断を仰ぐこと。勝手に緩めない。

1. **リスク評価は送信間隔と独立に毎秒実行される。** 適応送信の変更が警告の応答性を落とさないこと
2. **鮮度の階層**: `OtherBoatTrackStore.freshUntil`(3s) < `boatPredictionTimeoutSeconds`(6s)
   < `boatStaleTimeoutSeconds`(30s)。かつ `sendIntervalStoppedSec`(10s) < 30s
3. **受信途絶・GPS断を、警告を消す根拠にしない。**
   `AlertDataQuality.unusable` は3秒の上限で古い物理警告を終わらせるが、
   対応する system fault が必ず同時に立つ
4. **中心線・空間索引・Kalmanは、いずれも判定結果を安全側で変えないか、
   使えない場合に従来経路へ縮退する。** これらの機能で警告が止まってはならない
5. **航行開始をブロックしない。** 音声・危険区域データ・通信のいずれが欠けても開始できる。
   位置情報権限だけは例外(原理的に全機能が成立しない)
6. **地図描画は安全判定用の拡張を反映しない。** `getShipDomains(headingReliable: true)` を使う
7. **`ThreatInfo.distanceMeters` は符号付き**(危険区域の内部で負)。自艇の
   `BoundedPositionSet` を使う判定では、集合の最近点から同じ符号付き距離を
   求める。0へ潰すと停止中の再接近検出が単調でなくなる
8. **`ShipDomainService.boundingRadius` は領域の実寸を下回ってはならない。**
   broad-phase の到達半径と円フォールバックの両方に使うため、過小評価すると
   触れる障害物を評価前に捨てる。位置集合を足す場合は船体領域とのMinkowski和の
   外接半径を使う(`effectiveExclusiveRadius(positionSetBoundingRadiusMeters: ...)`)。
   低速時の横方向拡張も含め、生パラメータから再計算しない
9. **船体領域の六角形は凸に保つ**(`s <= h`)。低速時の方位不確かさで広げるのは
   横方向 `w` だけ。`s`(前後方向)まで広げると凹になり、実効的な全長が伸びる
10. **警告の方向・残り秒数は表示専用。** `ThreatInfo.relativeBearingDegrees` は
   自艇の方位が信頼できるとき(`headingIsReliable`)だけ入る。回頭中は保持方位が
   実際の艇の向きと最大90度ずれるため、誤った側へ振り向かせるより出さない
11. **近接注意距離を0にして警告を止めてはいけない。** 種類ごとの既定値は
   `StaticObstacleKind.defaultProximityCautionMeters`。特定の区域を対象外に
   するのは `FixedObstacleWarningSettings`(`isWarningEnabled`)の役割
12. **受信した他艇の警告状態(`w`/`m`/`a`)は、記録と、監視端末での通知(バイブ)・表示に
   だけ使う。** 航行中の端末の地図描画・衝突評価には渡さない。`Boat` には持たせず、
   `RemoteBoatMessage` / `Message` で止めて、`PracticeLogRecorder` と
   監視端末の `useObserverWarningAlerts` だけが読む。他艇の警告は自艇の判断材料にならず、
   航行中に表示すれば画面が混み(原則4)、安全経路へ入れれば他艇のアプリの不具合が
   自艇の警告を汚染する。監視端末は衝突評価をしないので、この理由に当たらない
   (2026-10-30 利用者決定)
13. **1ストロークの艇速波形は表示専用で、位置payloadへ混ぜない。** 衝突評価にも
   地図描画にも渡さない(不変条件12と同じ理由)。共有の書込を位置の atomic update へ
   入れると、波形側の validation 失敗で位置の書込ごと拒否され安全経路が巻き添えになる。
   `onDisconnect` も位置とは独立に登録する

## 監視モードの艇速とレート

アプリ内の艇速は常に500mあたりのタイムで表示する。現在値は航行計器と同じ秒未満切り捨てで、停止・欠測・10分超は `--:-- /500m` とする。内部計算、通信、ログの速度単位は変えない。
地図と艇一覧は同じ位置更新のペース（分:秒 /500m）とレート（spm）を表示する。
`live_positions` の任意キー `r` は艇側の計器と同じレートを整数にした表示専用値。
波形の追加購読は行わない。欠測・範囲外・旧版のときはレートだけを「—」にし、位置を棄却しない。
更新から12秒を超えたらペースとレートを欠測表示にする。異常検知や航行中の警告判定には使わない。

## 監視ログ(監視端末。旧称: 練習一括ログ)

- 監視中だけ `usePracticeLogRecording` が全艇+監視者を端末内へJSONL追記で記録し、
  ZIPで共有する。サーバー送信はしない。**記録はOFFにできない**(監視機能の一部)
- **記録される提示状態は「実際にどう鳴っていたか」である。** `PresentationStateCodec`
  は `AlertBehavior` ではなく `SafetySnapshot.audioDirective` の対象と `mode` から
  バンドを作る。音声対象がなければ表示primaryをband 0として記録するため、
  system faultは実際の提示どおり「表示のみ」で残る
- **欠測は必ず書く。** 艇側の途絶(`seq` の飛び = `gap`)と監視端末側の中断
  (`recorder_gap`)は別イベントにする。空白を「そこに艇がいなかった」と読ませない
- **背面へ回っただけでは中断と書かない**(2026-11-04)。受信した位置は
  `receivedPracticeLogMessages` を直接購読して記録する(画面の再描画に頼ると背面で止まる)。
  背面の間に記録の処理が動いた印(保存の刻み・監視者の測位・受信)を数え、印が
  `practiceLogBackgroundSilenceGapSec`(25秒)を超えて途切れた区間だけを `recorder_gap` にする。
  背面の様子は `recorder_background` に残る
- **記録の失敗が監視表示・安全経路を止めてはならない。** 保存失敗は表示のみで継続する
- 監視者トラックの位置ストリームは記録専用。**バックグラウンド継続の資格もここから来る**
  (Wakelockとは無関係)。設定値は `lib/config/practice_log_config.dart`

## 通信バックエンド

- 位置共有・シグナル: Realtime Database(転送量課金・無料枠内で運用可能)
- **1ストロークの艇速波形は `stroke_traces` という別ノードへ置く。**
  `live_positions` は全12艇が全12艇ぶんを購読するため、そこへ足したバイト数は
  144倍で効く。波形は監視端末が開いた1艇だけが購読し、艇側は購読しない(送信のみ)。
  詳細は [docs/design_notes/2026-08-03_艇速変化グラフと監視共有_設計.md](docs/design_notes/2026-08-03_艇速変化グラフと監視共有_設計.md)
- 固定危険区域: アプリ内JSON。臨時危険区域だけFirestore(低頻度)
- `useRealtimeDatabaseForPositions = false` でFirestoreに切り戻せる(コスト大・検証用)
- RTDBのURLが `firebase_options.dart` にない場合は `realtimeDatabaseUrl` で指定

## 危険区域データの管理

- 固定危険区域: `assets/data/sakuragawa_obstacles.json` を編集 → ビルド。Firestoreには保存しない
- **編集したら必ず `tool/update_hazard_profile_hash.sh` を実行する。**
  ハッシュが古いままでも航行機能は止まらない(同梱形状をそのまま使う)が、
  「検証済み」状態が外れ、診断ログに `hazard_profile_unverified` が残る
- **座標の意味が変わる変更をしたら `currentHazardProfileDataVersion` を上げる。**
  version不一致のときだけ座標校正値(現地で合わせたオフセット)を適用しない
- 岸の基準線は各辺が長方形の危険区域へ展開されるため、release でも約310枚になる。
  評価は `StaticObstacleIndex` で周辺の数枚へ絞られる
- 航路中心線は、`channelCenterline.points` があればそれを、無ければ左右の岸基準線から
  自動導出する。導出できなければ直線予測へ縮退する
- 現地で見つけた流木などの臨時危険区域だけ、アプリの描画機能からFirestoreへ保存する
- **画面の用語は1つに揃える**(2026-11-04、要件定義 11/03 R6 段1)。総称は「危険区域」。
  「同梱の危険区域」(アプリに入っている区域)・「チームで追加した危険区域」(臨時の区域・流木)、
  「区域の幅」(当たり判定・危険範囲とは書かない)、「鳴り始め」(警告開始時間とは書かない)、
  「位置調整」(ボタンは「位置を調整する」。位置合わせ・位置補正とは書かない。2026-11-07 利用者決定。「位置合わせ」は野暮ったい)、「チームに公開」、航行中は「自艇に反映」。
  変更が誰に反映されるかは `EffectScopeBadge`(すぐチーム全員に反映/公開するとチーム全員に反映/
  この端末だけ/この航行だけ)で見出しに示す。画面の文言に「効く」は使わない(2026-11-05 利用者指摘。
  AIっぽく読める。「反映」「当たる見込み」など、何が起きるかを言う語にする)
- **同梱の危険区域の位置調整は「危険区域の追加・編集」の中にある**(2026-11-05 利用者決定で、
  別のメニュー項目だった専用画面をまとめた)。地図上の同梱の区域を押すとカードが出て、
  「位置を調整する」で同じ地図の上が位置調整になる。状態と処理は
  `lib/features/hazard_calibration/`。**出艇前・航行中・監視中のどれでも始められる**
  (2026-11-06 利用者決定。現地を見ながら合わせられるのが練習中しかないこともある。原則2)。
  **チームに公開した共有設定(位置調整・区域の幅・警告の対象・鳴り始め)は、航行中の端末にもすぐ反映する**
  (2026-11-06 利用者決定。以前は「確認して反映」まで保留していたが、保留すると同じ水面の艇どうしで
  危険区域の形がずれる)。差し替えは全区域を作り終えてから一度に行い、陸上判定は初期化しない
  (`scheduleSharedCalibrationApply`)。反映は診断ログに `shared_safety_calibration_applied` で残る
- **桟橋エリア(`mooringAreas`)・港の中(`harborAreas`)・転回エリア(`turningAreas`)は危険区域ではない**(音を控えめにする場所の宣言)。
  プロットツールで描き、`StaticObstacle` へ変換しない。地図には塗らない破線の輪郭で描く
  (`lib/features/home_map/area_outline_lines.dart`)

## 練習ログ

- ナビ終了時に `SessionStoreService` が端末内にJSON保存(サーバー送信なし)
- **終了したら出艇前の地図に「今日の記録」シートを出す**(2026-11-04、要件定義 11/03 R1)。
  警告のタイミング・量の5段階(真ん中＝ちょうどよい、−2〜+2)と「ひとこと」を
  `Session.userFeedback` に保存し、診断ZIPの `manifest.json`・`feedback.txt`・`bundle_manifest.json`
  に入れる。出す条件は `session_end_prompt_policy.dart`、表示は `features/home_map/session_end_prompt.dart`。
  航行中・監視中には出さない。一度出した記録には二度と出さない(`endPromptShownAt`)。
  監視ログにはひとことだけ
- **途切れた記録は次回起動で、最後の記録の時刻で完了に直す**(`recoverIncompleteSessions`)。
  `endReason: recoveredAfterTermination` と `session_recovery_detected` で通常の終了と区別できる。
  監視ログも同じ(`recoverIncompleteLogs`)
- 途中チェックポイントは60秒ごと。解析(`SessionAnalyzerService`)は5分ごとにだけ作り直す
- 解析ロジック変更時は `test/services/session_analyzer_test.dart` で検証し、新しい挙動や未保護の回帰がある場合に更新
- GPXはStrava互換。形式変更時は `test/services/gpx_export_test.dart` で検証

## してはいけないこと

- **航行開始・警告経路を条件付きで無効化すること**(安全方針に反する)
- **「安全のため」を理由に、使い方の自由度を削ること**(設計原則2に反する)
- **正常な運用で鳴る警告を「安全側だから」と放置すること**(設計原則4に反する)
- Firebase プロジェクト設定・認証方式・課金設定の変更
- API キーや秘密情報のコード直書き(`android/secret.properties` / `ios/Runner/Environment.swift` を使用)
- 既存機能の理由なき削除、大規模リファクタリング
- `git reset` / `rm -rf` などの破壊的コマンド
- ストア申請・外部公開に関わる操作

## コード規約

- 既存のスタイル(flutter_lints)に従う。Dartファイル名は現行の snake_case を踏襲する（例：`use_navigator.dart`）。
- コメント・UI文言は日本語
- 警告関連の設定値はハードコードせず `lib/config/` に置く
- 安全判定に関わる純粋ロジックは `services/` の純Dartクラスへ切り出し、単体テストを付ける

## レビュー

対象範囲・修正権限・検証の入口は `AGENTS.md`「レビューを依頼されたとき」を正本とする。差分・限定レビューに全体監査を自動適用しない。動作確認・総合監査だけ `docs/review_guide/README.md` へ進む。

## GitHub運用

コミット、作業ブランチへのpush、PR作成に関する共通規約は
[`AGENTS.md`](AGENTS.md) を必ず読むこと。実装が検証可能な区切りまで完了したら、
同規約に従って対象ファイルだけを自律的にコミットする。既存の未コミット変更を
まとめてステージしてはいけない。必要な検証とPRの必須チェックが成功し、競合や未解決の
安全上の問題がなければ、利用者の追加確認を待たずにPRをmainへマージする。チェック失敗、
競合、必須レビュー不足、外部設定変更などがある場合は、マージせず理由を報告する。
