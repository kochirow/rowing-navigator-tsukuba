import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';
import '../../../theme/river_hud.dart';
import '../../../utils/rowing_navigation.dart';
import '../../../theme/nav_palette.dart';
import '../../../models/workout_plan.dart';
import '../../../services/workout_engine.dart';
import 'nav_lower_drums.dart';
import 'workout_panel.dart';

/// 航行中に画面上部へ常時表示する計器カード。
///
/// 計器と補助値だけを表示し、GPS・通信・安全設定などのシステム状態は
/// 上部の警告や専用画面へ集約する。
///   1. 主計器: ペース。SPM計測がONの時はレートを併記。
///   2. 副計器: 経過時間・距離。主計器と同じ「面」で、行いっぱいに置く。
///
/// **1ストロークの艇速変化グラフは航行中には出さない(2026-08-13)。**
/// 漕ぎながら波形を読む場面が実際には無く、上部の一等地を主計器と
/// 取り合っていた。空いた高さは副計器(経過時間・距離)へ回し、
/// 14〜15pxの添え物だったものを面のある計器に戻してある。
/// 波形そのものは監視端末側(`stroke_trace_sheet.dart`)に残っており、
/// 艇側は従来どおり計測・共有する(陸上で見るぶんには有用なため)。
/// **戻すときは「漕ぎながら読むのか」を先に確かめること。**
///
/// **小型表示の主計器は、与えられた幅を必ず使い切る。**
/// 行の幅をペース7:レート3で先に分け、その幅から文字サイズを逆算する
/// (`_valueFontSizeFor`)。逆算には表示中の値ではなく**桁数の型**
/// (`_paceSlot` = `0:00`)を使うので、`2:05` でも `9:59` でも大きさは同じ。
/// 地図との両立は文字を縮めることではなく、**縦向きは横幅96%の中央寄せ・
/// 横向きは左上寄せで幅を絞ること**と、**カード面を半透明にすること**で取る。
///
/// 以前は2枚の面を1つの [FittedBox] に入れて縮小していた。これは
///   - [BoxFit.scaleDown] が縮小専用なので、幅が余っても拡大しない
///   - 縮尺が「いま表示している文字列」の幅で決まるので、桁が増えると縮む
/// という2つの理由で数字を小さいままにしていた(実機 iPhone 14 で、
/// 停止中 `24:48` 表示時に約70pt)。**幅を先に決めて逆算すれば両方消える。**
///
/// **主計器の大きさは状況で変えない(`deemphasized` を廃止した記録)。**
///
/// 元の実装には「連続音が鳴っている間は主計器を縮めて(ペース52→32px、
/// SPMは非表示)、警告バナーへ視線の一等地を譲る」という意図があった。
/// これを外したのは、**計器の大きさが状況で変わること自体が読み取りを
/// 遅らせる**という利用者判断による。漕手が常時見たいのはペースとSPMの
/// 2つだけで、その2つが警告のたびに動く・消えることのほうが害が大きい。
///
/// 警告バナーの表示・音・優先順位は一切変えていないので、警告が伝わらなく
/// なることはない。**この判断を戻すときは、その理由もここへ書くこと。**
class NavStatusCard extends StatelessWidget {
  final int paceSeconds;
  final int distanceMeters;
  final int elapsedTimeSeconds;
  final double? spm; // ストロークレート(計測不能時はnull)
  final bool spmMeasurementEnabled; // ユーザーがSPM計測をONにしているか
  final bool spatial;
  final bool compact; // 横向き用。左上へ寄せ、幅だけを絞る
  final bool portraitCompact; // 縦向き用。横幅9割を中央寄せで使う

  /// 小型表示の下半分(ドラム)に出す値。null なら [distanceMeters] と
  /// [elapsedTimeSeconds] から作る(単体で使うとき用)。
  final NavLowerValues? lowerValues;
  final int lowerLeftIndex;
  final int lowerRightIndex;
  final ValueChanged<int>? onLowerLeftChanged;
  final ValueChanged<int>? onLowerRightChanged;

  /// 下半分の RESET。null なら出さない。
  final VoidCallback? onLowerReset;

  /// ワークアウト中・待機中は、下半分をワークアウトの表示に置き換える。
  /// [workoutStatus] が null なら待機中([WorkoutPanel] 参照)。
  final WorkoutPlan? workoutPlan;
  final WorkoutStatus? workoutStatus;
  final VoidCallback? onWorkoutStart;
  final VoidCallback? onWorkoutStop;
  final VoidCallback? onWorkoutDismiss;

  const NavStatusCard({
    super.key,
    required this.paceSeconds,
    required this.distanceMeters,
    required this.elapsedTimeSeconds,
    this.spm,
    this.spmMeasurementEnabled = false,
    this.compact = false,
    this.spatial = false,
    this.portraitCompact = false,
    this.lowerValues,
    this.lowerLeftIndex = 0,
    this.lowerRightIndex = 1,
    this.onLowerLeftChanged,
    this.onLowerRightChanged,
    this.onLowerReset,
    this.workoutPlan,
    this.workoutStatus,
    this.onWorkoutStart,
    this.onWorkoutStop,
    this.onWorkoutDismiss,
  });

  // 数字が変わっても幅が揺れない等幅数字
  static const _tabularFigures = [FontFeature.tabularFigures()];

  String _formatTime(int seconds) {
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final remainingSeconds = seconds % 60;

    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${remainingSeconds.toString().padLeft(2, '0')}';
    } else {
      return '${minutes.toString()}:${remainingSeconds.toString().padLeft(2, '0')}';
    }
  }

  /// 停止中や極端な低速時は無意味な巨大ペースになるため '--:--' を表示。
  ///
  /// **上限は10分/500m(2026-08-13に30分から変更)。** これより遅いのは
  /// 漂流・係留・岸での待機であって「ペース」ではない。上限を30分に
  /// 置いていた頃は `24:48` のような5桁が表示され、**主計器の桁数の型が
  /// 4桁から5桁へ広がるぶん、数字そのものが小さくなっていた**。
  /// 値として意味のない表示のために、漕いでいる間の可読性を払っていた。
  ///
  /// 桁数の型は [_paceSlot] が持つ。ここを緩めるときは型も一緒に見ること。
  String _formatPace(int seconds) => livePaceClock(seconds);

  String _formatDistance(int meters) {
    if (meters >= 1000) {
      return '${(meters / 1000).toStringAsFixed(2)} km';
    }
    return '$meters m';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dimens = context.dimens;
    final onDark = colors.onDark;
    final onDarkSub = onDark.withValues(alpha: 0.7);

    // OFF時は値だけでなくSPM・艇速分析の表示領域ごと取り除く。
    final spmValueText = spm?.toStringAsFixed(0) ?? '--';

    if (compact || portraitCompact) {
      return _buildCompact(
        colors: colors,
        onDark: onDark,
        spmValueText: spmValueText,
        portrait: portraitCompact,
      );
    }

    return Container(
      margin: EdgeInsets.symmetric(
        vertical: dimens.space2,
        horizontal: dimens.space3,
      ),
      padding: EdgeInsets.fromLTRB(
        dimens.space5,
        dimens.space4,
        dimens.space5,
        dimens.space4,
      ),
      decoration: BoxDecoration(
        color: colors.mapPanelScrim,
        borderRadius: dimens.borderLg,
        boxShadow: [
          dimens.shadow(Colors.black.withValues(alpha: 0.25)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // ---- 第1階層(主計器): ペース / レート ----
          Row(
            children: [
              Expanded(
                flex: 3,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        _formatPace(paceSeconds),
                        style: TextStyle(
                          fontSize: 52,
                          height: 1.1,
                          fontWeight: FontWeight.bold,
                          color: onDark,
                          fontFeatures: _tabularFigures,
                        ),
                      ),
                      Text(
                        ' /500m',
                        style: TextStyle(fontSize: 18, color: onDarkSub),
                      ),
                    ],
                  ),
                ),
              ),
              if (spmMeasurementEnabled) ...[
                SizedBox(width: dimens.space3),
                Expanded(
                  flex: 2,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          spmValueText,
                          style: const TextStyle(
                            fontSize: 44,
                            height: 1.1,
                            fontWeight: FontWeight.bold,
                            color: _rateAccent,
                            fontFeatures: _tabularFigures,
                          ),
                        ),
                        Text(
                          ' spm',
                          style: TextStyle(
                            fontSize: 18,
                            color: _rateAccent.withValues(alpha: 0.8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          SizedBox(height: dimens.space3),
          Divider(height: 1, color: onDark.withValues(alpha: 0.2)),
          SizedBox(height: dimens.space3),
          // ---- 第2階層(副計器): 経過時間・距離 ----
          //
          // 艇速グラフを外したぶんの高さをここへ回している。横に2つ並べ、
          // 行いっぱいを使う。縦に積んで16pxで書いていた頃は、主計器の
          // 下に付いた添え物にしか見えず、揺れる艇の上では読めなかった。
          Row(
            children: [
              Expanded(
                child: _InlineMetric(
                  icon: Icons.timer_outlined,
                  value: _formatTime(elapsedTimeSeconds),
                ),
              ),
              SizedBox(width: dimens.space3),
              Expanded(
                child: _InlineMetric(
                  icon: Icons.straighten,
                  value: _formatDistance(distanceMeters),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 主計器の寸法は**幅から逆算する**。基準となる文字サイズは持たない。
  ///
  /// レートがペースの約9割になるのは [_paceWidthShare] の結果であって、
  /// 比を直接置いているのではない。(2026-09-26 利用者の求めで 0.7→0.65 に
  /// してレートを大きくした。ペース > レートの順は保つ。)レートは2桁固定で幅が出ないため、
  /// 同じ比でも小さく見える。かといって近づけすぎると「主計器が2つある」
  /// ように見えて、視線がどちらへ行くか決まらない。

  /// 主計器の**桁数の型**。実際の値ではなくこれを測って文字サイズを決める。
  ///
  /// 等幅数字([_tabularFigures])なので、`2:05` も `9:59` も `0:00` と
  /// 同じ幅になる。**値で測ると、桁が変わるたびに数字の大きさが跳ねる。**
  /// 型より長い表示(`--:--`)は面の中で縮めて収める(値ではなく代替表示
  /// なので、そこだけ小さくなってよい)。
  static const String _paceSlot = '0:00';
  static const String _spmSlot = '00';

  /// 主計器の行を、ペースとレートで分ける比。
  ///
  /// ペース4桁を6.5割へ、レート2桁を3.5割へ収めるとレートはペースの約9割
  /// になる。以前は7:3(約75%)だったが、レートをもう少し大きく読みたい
  /// という利用者の求めで広げた(2026-09-26)。
  /// **比を先に決めるので、どちらかの表示が変わっても他方は動かない。**
  static const double _paceWidthShare = 0.65;

  /// 面の中の単位(`/500m` `spm`)。**数字の下に置く。**
  ///
  /// 数字と同じ行に置くと、単位の幅ぶん数字の取り分が減る。縦は艇速グラフを
  /// 外して余っているので、単位は下へ逃がすほうが数字を大きくできる
  /// (実測で約20%ぶんの横幅が数字へ回る)。大きさは数字に連動させず固定に
  /// する。単位はラベルであって値ではなく、小さくなりすぎると読めない。
  static const double _plateUnitFontSize = 13;
  static const double _plateUnitLineFactor = 1.25;

  /// 面の上下の余白。
  static const double _plateVerticalPadding = 8;

  /// 逆算した文字サイズの上下限。
  ///
  /// 上限は、タブレットのような広い画面で数字だけが伸びて面が縦に
  /// 割れないようにするため。下限は、極端に狭い幅でも計器として
  /// 読める大きさを残すため(その場合は面からはみ出す前に縮む)。
  static const double _valueFontSizeMax = 160;
  static const double _valueFontSizeMin = 28;

  /// 計器の面どうしの間隔(基準寸法。[FittedBox] が一緒に縮小する)。
  static const double _plateGap = 6;

  /// 面の左右の余白(基準寸法)。数字の取り分を増やすため詰めてある。
  static const double _platePaddingHorizontal = 8;

  /// 幅から主計器の文字サイズを逆算する。
  ///
  /// **[FittedBox] をやめてここで計算する理由。** [BoxFit.scaleDown] は
  /// 縮小しかしないので、幅が余っても数字は基準値より大きくならなかった。
  /// また縮尺が「いま表示している文字列の自然幅」で決まるため、桁が増える
  /// たびに数字が縮んだ。幅を先に決めて逆算すれば、どちらも起きない。
  ///
  /// 端末の文字サイズ設定([MediaQuery.textScalerOf])を掛けた実寸で測るので、
  /// 文字を大きくする設定でも面からあふれない(そのぶん数字は小さくなる)。
  static double _valueFontSizeFor(
    BuildContext context, {
    required String slot,
    required double availableWidth,
  }) {
    if (availableWidth <= 0) return _valueFontSizeMin;
    final painter = TextPainter(
      text: TextSpan(
        text: slot,
        style: const TextStyle(
          fontSize: _baseMeasurementFontSize,
          height: 1,
          fontWeight: FontWeight.bold,
          fontFeatures: _tabularFigures,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final slotWidth = painter.width;
    painter.dispose();
    if (slotWidth <= 0) return _valueFontSizeMin;
    return (_baseMeasurementFontSize * availableWidth / slotWidth)
        .clamp(_valueFontSizeMin, _valueFontSizeMax);
  }

  /// 測定用の基準サイズ。文字幅はサイズに比例するので、どの値でも結果は
  /// 同じになる。実サイズと混同しないよう、あえて基準寸法と別に置く。
  static const double _baseMeasurementFontSize = 100;

  /// 面の角丸。
  static const double _plateRadius = 14;

  /// レート側の面の縁の太さ。[FittedBox] の縮小(実測で約0.75倍)を見込んで、
  /// 実寸で1.5px程度になる値を置く。
  static const double _plateBorderWidth = 2;

  // 下半分(旧 副計器)の寸法は nav_lower_drums.dart が持つ。
  // 「桁数で大きさを揺らさない」原則もそちらへ引き継いだ。

  /// 主計器のうち、レートだけに与える色。
  ///
  /// ペースとレートは同じ大きさ帯の数字が2つ並ぶので、白一色だと視線が
  /// どちらへ行くか決まらない。ペースは白のまま(いちばん明るい=主)にし、
  /// レートはアプリの寒色系の明るい方へ振る。**色は補助チャネルで、
  /// 位置と単位が主。** 色が読めなくても意味は失われない。
  ///
  /// danger/warning/caution/ok は状態を表す色として取ってあるので、
  /// 計器には使わない(赤い数字は「異常」に見える)。
  static const Color _rateAccent = Color(0xFF8FD0EA);

  /// レートの字面。ペースの白に対して、明度をできるだけ落とさずに色相で分ける。
  static const Color _rateValueColor = NavPalette.value;

  /// 計器の面。**ペースもレートも同じ暗い面を使う。**
  ///
  /// 初版はレート側を水色 alpha 0.14 で染めていたが、**明るい文字の下に
  /// 明るい面を敷いたことで対比を自分で削っていた**(実機で「レートが読み
  /// にくい」)。カードの面の上に重ねた実効色で概算すると、
  /// ペースの白が約15:1に対してレートは約7:1しかなかった。
  ///
  /// 面を暗いほうへ揃えると約12:1まで戻る。**色は面ではなく縁と字が持つ。**
  /// 屋外の定石(明るい対象を暗い下地へ)にも、これが正しい向きである。
  /// 面を染め直したくなったら、まず対比を計算すること。
  static const Color _plateColor = NavPalette.cell;

  /// レート側の面の縁。ここだけが背景と別の色系統を持つ。
  ///
  /// **枠の色分けは縁が担う。** 面を染めると字の対比を失うが、縁なら
  /// 字に触れずに「別の計器だ」と言える。
  static const Color _ratePlateBorderColor = NavPalette.line;

  /// 横向きカードの最大幅。縦向き(画面幅の9割)と同程度の文字寸法になる幅。
  static const double _landscapeMaxWidth = 360;

  /// 縦向きカードが使う画面幅の割合。
  ///
  /// **0.9 → 0.96(2026-08-13)。** 主計器の大きさはカード幅で決まるので、
  /// ここが数字の大きさに直接効く(6%広げると数字も6%大きくなる)。
  /// 左右には端末の縁と地図が数mm残る。全幅(1.0)にしないのは、カードが
  /// 画面に貼り付いて見え、下の地図と地続きに感じられなくなるため。
  static const double _portraitWidthFactor = 0.96;

  /// **文字の縁取り(輪郭影)はもう持たない(2026-08-05 / 2026-08-13)。**
  ///
  /// 半透明のカードに白文字を置いていた頃は、「明るいにじみ + 黒の
  /// キーライン」の二重縁取りで、明るい地図の上でも暗い水面の上でも
  /// 対比が残るようにしていた。その後
  ///   1. カードの面を alpha 0.86 まで濃くして下地を濃紺1種類に確定させ、
  ///   2. 計器をフィールドごとの面([_MetricPlate] / [_SecondaryPlate])で分けた
  /// ため、縁取りは対比を作らずに字画の内側を食うだけになった
  /// (ペース92pxで7.4px)。**対比は面の明度差で作る。**
  ///
  /// 最後まで残っていた補助情報(14px)の縁取りは、艇速グラフを外して
  /// 経過時間・距離を面に載せた時点で下地が確定したので落とした。
  /// 戻すときは「下地が本当に混在するのか」を先に確かめること。
  /// 実装は git 履歴(`_outlineShadows`)にある。

  Widget _buildCompact({
    required AppColors colors,
    required Color onDark,
    required String spmValueText,
    required bool portrait,
  }) {
    if (portrait) {
      // 縦向きは横幅を目一杯(9割)使い、中央へ寄せる。
      // 親の Align が左寄せでも中央に見えるよう、余白を左右へ等分する。
      return LayoutBuilder(
        builder: (context, constraints) {
          final available = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : MediaQuery.sizeOf(context).width;
          final cardWidth = available * _portraitWidthFactor;
          final side = ((available - cardWidth) / 2).clamp(0.0, available);
          return _compactCard(
            colors: colors,
            onDark: onDark,
            spmValueText: spmValueText,
            portrait: true,
            width: cardWidth,
            margin: EdgeInsets.fromLTRB(side, 8, side, 8),
          );
        },
      );
    }
    return _compactCard(
      colors: colors,
      onDark: onDark,
      spmValueText: spmValueText,
      portrait: false,
      margin: const EdgeInsets.all(8),
    );
  }

  Widget _compactCard({
    required AppColors colors,
    required Color onDark,
    required String spmValueText,
    required bool portrait,
    required EdgeInsets margin,
    double? width,
  }) {
    final inline = spatial && portrait;
    final pace = _RiverPace(
        pace: _formatPace(paceSeconds),
        rate: spmMeasurementEnabled ? spmValueText : null);
    final secondary = workoutPlan != null
        ? WorkoutPanel(
            inline: inline,
            plan: workoutPlan!,
            status: workoutStatus,
            onStart: onWorkoutStart,
            onStop: onWorkoutStop,
            onDismiss: onWorkoutDismiss,
          )
        : NavLowerDrums(
            spatial: spatial,
            values: lowerValues ??
                NavLowerValues(
                  distanceMeters: distanceMeters,
                  chronoSeconds: elapsedTimeSeconds,
                ),
            leftIndex: lowerLeftIndex,
            rightIndex: lowerRightIndex,
            onLeftChanged: onLowerLeftChanged,
            onRightChanged: onLowerRightChanged,
            onReset: inline ? null : onLowerReset,
          );
    // 縦持ちでは水面が見える高さを確保するため、主計器と副計器を一列に並べる。
    if (inline) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Container(
          key: const ValueKey('nav-status-card-portrait-compact'),
          decoration: RiverHud.panelDecoration,
          height: 80,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(children: [
            Expanded(flex: spmMeasurementEnabled ? 10 : 6, child: pace),
            const VerticalDivider(
                width: 7, indent: 11, endIndent: 11, color: RiverHud.rule),
            Expanded(flex: workoutPlan == null ? 10 : 13, child: secondary),
            if (workoutPlan == null && onLowerReset != null)
              IconButton(
                tooltip: '下の計器を0にする。記録は練習全体を残す',
                onPressed: onLowerReset,
                style: IconButton.styleFrom(minimumSize: const Size.square(48)),
                icon: const Icon(Icons.restart_alt_rounded,
                    color: RiverHud.label),
              ),
          ]),
        ),
      );
    }
    // 余白は Container の margin ではなく外側の Padding で持つ。
    // margin にすると key で取れる大きさに余白が混ざり、
    // 「カードの幅」を測るテストが実寸を見られなくなる。
    return Padding(
      padding: margin,
      child: Container(
        key: ValueKey(
          portrait
              ? 'nav-status-card-portrait-compact'
              : 'nav-status-card-compact',
        ),
        width: width,
        constraints: width == null
            ? const BoxConstraints(maxWidth: _landscapeMaxWidth)
            : null,
        padding: spatial
            ? EdgeInsets.fromLTRB(
                10, 7, 10, workoutPlan == null && onLowerReset != null ? 0 : 7)
            : const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: spatial
            ? RiverHud.panelDecoration
            : BoxDecoration(
                // 文字の輪郭影(`_outlineShadows`)だけでは、地図の明るい部分
                // (建物・砂地・白い橋)の上で数字が沈む。実機では日光下で読めない
                // 場面があったため、面をほぼ不透明まで濃くする。地図はカードの
                // 外側に十分残っており、ここを透かして得るものはない。
                // 航行中は夜の配色に固定する(NavPalette)。純黒の面に白い数字。
                // OLED で電池を抑え、直射日光でも数字の対比を最大にする。
                color: NavPalette.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: NavPalette.line, width: 1),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 主計器は**行の幅を7:3で分け、面ごとに独立して幅いっぱいまで
            // 拡大する**。1つの [FittedBox] に2枚まとめて入れていた頃は、
            // 行全体の自然幅で縮尺が決まるため、
            //   - 桁が増える(`2:05` → `24:48`)たびに両方が縮む
            //   - 余白が余っても拡大しない([BoxFit.scaleDown] は縮小専用)
            // という二重の縛りで数字が小さいままだった。
            //
            // いまは幅を先に決め、その幅から文字サイズを逆算する
            // ([_valueFontSizeFor])。**値そのものではなく桁数の型
            // ([_paceSlot] / [_spmSlot])で測る**ので、表示が変わっても
            // 大きさは動かない。7:3という配分は、ペース4桁・レート2桁を
            // それぞれの幅へ収めるとレートがペースの約75%になる比で、
            // 従来の「レートはペースの約77%」をそのまま引き継ぐ。
            if (spatial)
              pace
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final inner = constraints.maxWidth;
                  // **文字サイズはSPMの有無で変えない。** 面はSPMが無ければ
                  // 行いっぱいへ広がるが、数字は同じ7割の幅から逆算する。
                  // 計測をONにした日とOFFの日で計器の大きさが変わると、
                  // 「いつもの大きさ」で読めなくなる(原則: 主計器の大きさは
                  // 状況で変えない)。広がったぶんは面の余白になる。
                  final paceSlotWidth = (inner - _plateGap) * _paceWidthShare;
                  final paceFontSize = _valueFontSizeFor(
                    context,
                    slot: _paceSlot,
                    availableWidth: paceSlotWidth - _platePaddingHorizontal * 2,
                  );
                  final spmFontSize = _valueFontSizeFor(
                    context,
                    slot: _spmSlot,
                    availableWidth:
                        (inner - _plateGap) * (1 - _paceWidthShare) -
                            _platePaddingHorizontal * 2 -
                            _plateBorderWidth * 2,
                  );
                  // 面の高さは大きいほう(=ペース)で決めて2枚を揃える。
                  // 単位の行は端末の文字サイズ設定で伸びるので、その実寸で計る
                  // (計らないと、文字を大きくする設定で単位が面からはみ出す)。
                  final unitLineHeight = MediaQuery.textScalerOf(context)
                          .scale(_plateUnitFontSize) *
                      _plateUnitLineFactor;
                  final plateHeight =
                      paceFontSize + unitLineHeight + _plateVerticalPadding * 2;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        flex: spmMeasurementEnabled
                            ? (_paceWidthShare * 100).round()
                            : 1,
                        child: _MetricPlate(
                          plateColor: _plateColor,
                          borderColor: null,
                          value: _formatPace(paceSeconds),
                          valueColor: onDark,
                          valueFontSize: paceFontSize,
                          height: plateHeight,
                          unit: '/500m',
                          unitColor: NavPalette.label,
                        ),
                      ),
                      if (spmMeasurementEnabled) ...[
                        const SizedBox(width: _plateGap),
                        Expanded(
                          flex: ((1 - _paceWidthShare) * 100).round(),
                          child: _MetricPlate(
                            plateColor: _plateColor,
                            borderColor: _ratePlateBorderColor,
                            value: spmValueText,
                            valueKey: const ValueKey('compact-spm'),
                            valueColor: _rateValueColor,
                            valueFontSize: spmFontSize,
                            height: plateHeight,
                            unit: 'spm',
                            unitColor: NavPalette.label,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            // 下半分はドラム式(2026-09-26 利用者)。左右それぞれ縦に回すと
            // 距離(m)・chrono・DPS・count が順に出る。既定は 左=距離・右=chrono。
            // 値はリセットからのもので、記録は練習全体のまま残る。
            if (spatial)
              RiverHud.divider
            else
              const SizedBox(height: _plateGap),
            secondary,
          ],
        ),
      ),
    );
  }
}

/// 主計器1つぶんの「面」。数字と単位を1枚の面へ載せる。
///
/// **枠は文字の輪郭ではなく、計器の境界である。** 舶用計器や自転車用
/// サイクルコンピュータがデータフィールドを箱で区切るのと同じで、
/// 面が分かれていれば「計器が2つある」ことが色を読まなくても分かる。
/// 面の色はそのうえで**どちらの計器か**を補助的に伝える。
///
/// 単位は数字の右下へベースライン揃えで置く。位置と単位が主で色は従、
/// という [NavStatusCard._rateAccent] の方針をそのまま引き継ぐ。
class _MetricPlate extends StatelessWidget {
  final Color plateColor;
  final Color? borderColor;
  final String value;
  final Key? valueKey;
  final Color valueColor;
  final double valueFontSize;
  final double height;
  final String unit;
  final Color unitColor;

  const _MetricPlate({
    required this.plateColor,
    required this.borderColor,
    required this.value,
    required this.valueColor,
    required this.valueFontSize,
    required this.height,
    required this.unit,
    required this.unitColor,
    this.valueKey,
  });

  @override
  Widget build(BuildContext context) {
    final border = borderColor;
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(
        horizontal: NavStatusCard._platePaddingHorizontal,
        vertical: NavStatusCard._plateVerticalPadding,
      ),
      decoration: BoxDecoration(
        color: plateColor,
        borderRadius: BorderRadius.circular(NavStatusCard._plateRadius),
        border: border == null
            ? null
            : Border.all(
                color: border,
                width: NavStatusCard._plateBorderWidth,
              ),
      ),
      // 単位は数字の下。横に並べると単位の幅ぶん数字が小さくなる。
      // 単位は右下にそろえる(2026-09-26 利用者)。数字は左に寄せて幅を使う。
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 桁数の型より長い表示(`--:--`)だけをここで縮める。
          // 値そのものは型どおりなので縮まない。
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                key: valueKey,
                maxLines: 1,
                style: TextStyle(
                  color: valueColor,
                  fontSize: valueFontSize,
                  height: 1,
                  fontWeight: FontWeight.bold,
                  fontFeatures: NavStatusCard._tabularFigures,
                ),
              ),
            ),
          ),
          Text(
            unit,
            maxLines: 1,
            textAlign: TextAlign.right,
            style: TextStyle(
              color: unitColor,
              fontSize: NavStatusCard._plateUnitFontSize,
              height: NavStatusCard._plateUnitLineFactor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _InlineMetric extends StatelessWidget {
  final IconData icon;
  final String value;

  const _InlineMetric({required this.icon, required this.value});

  @override
  Widget build(BuildContext context) {
    final onDark = context.colors.onDark;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 22, color: onDark.withValues(alpha: 0.75)),
          SizedBox(width: context.dimens.space2),
          Text(
            value,
            style: TextStyle(
              // 副計器。主計器(ペース52px・SPM44px)との差は保ちつつ、
              // 艇速グラフを外して空いた高さのぶんだけ大きくする。
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: onDark,
              fontFeatures: NavStatusCard._tabularFigures,
            ),
          ),
        ],
      ),
    );
  }
}

class _RiverPace extends StatelessWidget {
  const _RiverPace({required this.pace, required this.rate});
  final String pace;
  final String? rate;

  @override
  Widget build(BuildContext context) {
    Widget metric(String value, String unit, {bool stroke = false}) => Expanded(
          flex: stroke ? 35 : 65,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                      height: 46,
                      child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(value,
                              key:
                                  stroke ? const ValueKey('compact-spm') : null,
                              maxLines: 1,
                              style: TextStyle(
                                  color:
                                      stroke ? RiverHud.accent : Colors.white,
                                  fontWeight: FontWeight.w700,
                                  height: 1.05,
                                  fontFeatures: RiverHud.figures,
                                  fontSize: stroke ? 36 : 43,
                                  letterSpacing: -1)))),
                  const SizedBox(height: 3),
                  Flexible(
                      child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child:
                              Text(unit, maxLines: 1, style: RiverHud.unit))),
                ]),
          ),
        );
    return SizedBox(
        height: 78,
        child: Row(children: [
          metric(pace, '/500m'),
          if (rate != null) ...[
            const VerticalDivider(
                width: 1,
                thickness: 1,
                indent: 11,
                endIndent: 11,
                color: RiverHud.rule),
            metric(rate!, 'spm', stroke: true)
          ],
        ]));
  }
}
