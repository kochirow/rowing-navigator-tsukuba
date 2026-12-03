import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/models/alert_candidate.dart';
import 'package:rowing_navigator/services/suppression_rule.dart';

/// Stage 3 S3-07: 静音規則の権限を、全カテゴリ×全規則の組み合わせで固定する。
///
/// 2026-08-06 の他艇無音化は「不変条件がコメントと補助関数として存在したのに、
/// 新しい規則を足した箇所で強制されなかった」ために起きた。
/// ここが赤くなったら、規則の権限を変えたということである。
/// **意図した変更なら期待表を更新し、意図していなければ規則を直す。**
void main() {
  const categories = <String>[
    'other_boat',
    'shore',
    'bridge',
    'bridgePier',
    'island',
    'driftwood',
    'pile',
    'curve',
    'reverse',
  ];

  AlertCandidate candidateOf(String category) => AlertCandidate.stable(
        detectorId: 'test',
        category: category,
        targetId: category == 'other_boat' ? 'other-1' : null,
        behavior: AlertBehavior.continuousAction,
        evaluatedAt: DateTime.utc(2026, 8, 6),
        observationId: 'obs-$category',
        actionDeadline: const Duration(seconds: 3),
      );

  const allInputs = {
    SuppressionInput.ownSpeed,
    SuppressionInput.ownPosition,
    SuppressionInput.otherBoatSpeed,
  };

  group('カテゴリ × 規則の権限表', () {
    // 期待表。true = その規則がそのカテゴリを静音してよい。
    // 入力はすべて既知、切迫度は continuous(連続音が鳴る段階)とする。
    const expected = <String, Map<String, bool>>{
      'low_speed': {
        // 自艇が分速100mより遅ければ他艇も止める(2026-11-07 利用者決定)。
        // 相手が速く近づくなら、相手の端末で鳴る。
        'other_boat': true,
        'shore': true,
        'bridge': true,
        'bridgePier': true,
        'island': true,
        'driftwood': true,
        'pile': true,
        'curve': true,
        'reverse': true,
      },
      'same_direction': {
        // 向きの差30°以内の相手だけ。対象の艇と安全網は SameDirectionDetector が決める。
        'other_boat': true,
        'shore': false,
        'bridge': false,
        'bridgePier': false,
        'island': false,
        'driftwood': false,
        'pile': false,
        'curve': false,
        'reverse': false,
      },
      'uncertainty_only': {
        // 他艇にも適用し得るが、相手の速度が取れていることが条件
        // (下の「入力欠損」グループで検査する)。
        'other_boat': true,
        'shore': true,
        'bridge': true,
        'bridgePier': true,
        'island': true,
        'driftwood': true,
        'pile': true,
        'curve': true,
        'reverse': true,
      },
      'mooring_area': {
        'other_boat': true,
        'shore': true,
        'bridge': true,
        'bridgePier': true,
        'island': true,
        'driftwood': true,
        'pile': true,
        'curve': true,
        'reverse': true,
      },
      'stable_stop': {
        'other_boat': false, // 停止中こそ避けられない側である
        'shore': true,
        'bridge': true,
        'bridgePier': true,
        'island': true,
        'driftwood': true,
        'pile': true,
        'curve': true,
        'reverse': true,
      },
      // 港の中(2026-11-03)。岸だけ・他艇だけ・逆走だけに効き、杭・流木・橋脚には効かない。
      'harbor_shore_lead': {
        'other_boat': false,
        'shore': true,
        'bridge': false,
        'bridgePier': false,
        'island': false,
        'driftwood': false,
        'pile': false,
        'curve': false,
        'reverse': false,
      },
      'harbor_shore_uncertainty': {
        'other_boat': false,
        'shore': true,
        'bridge': false,
        'bridgePier': false,
        'island': false,
        'driftwood': false,
        'pile': false,
        'curve': false,
        'reverse': false,
      },
      'harbor_shore_single': {
        'other_boat': false,
        'shore': true,
        'bridge': false,
        'bridgePier': false,
        'island': false,
        'driftwood': false,
        'pile': false,
        'curve': false,
        'reverse': false,
      },
      // 他艇は相手の速度が取れていることが条件(下の「入力欠損」グループ)。
      'harbor_maneuver': {
        'other_boat': true,
        'shore': false,
        'bridge': false,
        'bridgePier': false,
        'island': false,
        'driftwood': false,
        'pile': false,
        'curve': false,
        'reverse': false,
      },
      'harbor_guidance': {
        'other_boat': false,
        'shore': false,
        'bridge': false,
        'bridgePier': false,
        'island': false,
        'driftwood': false,
        'pile': false,
        'curve': false,
        'reverse': true,
      },
      // 転回エリア(2026-12-03)。休憩は低速静音と同じく全部(確定待ちだけ外す)。
      'turning_rest': {
        'other_boat': true,
        'shore': true,
        'bridge': true,
        'bridgePier': true,
        'island': true,
        'driftwood': true,
        'pile': true,
        'curve': true,
        'reverse': true,
      },
      // 徐行は他艇以外。他艇は turning_other_boat が受け持つ。
      'turning_slow_static': {
        'other_boat': false,
        'shore': true,
        'bridge': true,
        'bridgePier': true,
        'island': true,
        'driftwood': true,
        'pile': true,
        'curve': true,
        'reverse': true,
      },
      'turning_shore_lead': {
        'other_boat': false,
        'shore': true,
        'bridge': false,
        'bridgePier': false,
        'island': false,
        'driftwood': false,
        'pile': false,
        'curve': false,
        'reverse': false,
      },
      'turning_shore_uncertainty': {
        'other_boat': false,
        'shore': true,
        'bridge': false,
        'bridgePier': false,
        'island': false,
        'driftwood': false,
        'pile': false,
        'curve': false,
        'reverse': false,
      },
      'turning_shore_single': {
        'other_boat': false,
        'shore': true,
        'bridge': false,
        'bridgePier': false,
        'island': false,
        'driftwood': false,
        'pile': false,
        'curve': false,
        'reverse': false,
      },
      'turning_other_boat': {
        'other_boat': true,
        'shore': false,
        'bridge': false,
        'bridgePier': false,
        'island': false,
        'driftwood': false,
        'pile': false,
        'curve': false,
        'reverse': false,
      },
      'turning_guidance': {
        'other_boat': false,
        'shore': false,
        'bridge': false,
        'bridgePier': false,
        'island': false,
        'driftwood': false,
        'pile': false,
        'curve': false,
        'reverse': true,
      },
    };

    for (final rule in SuppressionRules.all) {
      for (final category in categories) {
        test('${rule.id} × $category', () {
          final want = expected[rule.id]?[category];
          expect(
            want,
            isNotNull,
            reason: '期待表に ${rule.id} × $category がない。規則かカテゴリを足したら表も更新すること。',
          );
          expect(
            rule.permits(
              candidateOf(category),
              knownInputs: allInputs,
              currentUrgency: SuppressibleUrgency.continuous,
            ),
            want,
          );
        });
      }
    }
  });

  group('入力欠損では静音しない', () {
    test('相手の速度が取れない他艇は、自艇の低速以外の規則では静音できない', () {
      final withoutOtherSpeed = {
        SuppressionInput.ownSpeed,
        SuppressionInput.ownPosition,
      };
      for (final rule in SuppressionRules.all) {
        if (rule.forbiddenCategories.contains('other_boat')) continue;
        // 自艇の低速だけは、相手の速度によらず止める(2026-11-07 利用者決定)。
        if (identical(rule, SuppressionRules.lowSpeed)) continue;
        // 同じ向きは相手の速さを使わず、受け取った位置と向きで判定する。
        if (identical(rule, SuppressionRules.sameDirection)) continue;
        // 転回エリアの休憩は、低速静音の確定待ちを外しただけ(2026-12-03 利用者決定)。
        if (identical(rule, SuppressionRules.turningRest)) continue;
        // 転回エリアの他艇は、相手の速さではなく当たるまでの時間(5秒)で決める
        // (2026-12-03 利用者決定)。止める条件に相手の速さを使わない。
        if (identical(rule, SuppressionRules.turningOtherBoat)) continue;
        // 他艇へ適用し得る規則は、相手速度を必須入力にしていること。
        expect(
          rule.requiredInputs.contains(SuppressionInput.otherBoatSpeed) ||
              !rule.permits(
                candidateOf('other_boat'),
                knownInputs: withoutOtherSpeed,
                currentUrgency: SuppressibleUrgency.continuous,
              ),
          isTrue,
          reason: '${rule.id} は他艇へ適用し得るのに、相手速度の欠損で止まらない',
        );
      }
    });

    test('自艇の低速は、相手の速度が取れなくても他艇を静音できる', () {
      expect(
        SuppressionRules.lowSpeed.permits(
          candidateOf('other_boat'),
          knownInputs: const {SuppressionInput.ownSpeed},
          currentUrgency: SuppressibleUrgency.continuous,
        ),
        isTrue,
      );
    });

    test('自艇の速度が取れなければ、速度を要求する規則は適用されない', () {
      for (final rule in SuppressionRules.all) {
        if (!rule.requiredInputs.contains(SuppressionInput.ownSpeed)) continue;
        expect(
          rule.permits(
            candidateOf('shore'),
            knownInputs: const {SuppressionInput.ownPosition},
            currentUrgency: SuppressibleUrgency.continuous,
          ),
          isFalse,
        );
      }
    });

    test('自艇の座標が取れなければ、桟橋規則は適用されない', () {
      expect(
        SuppressionRules.mooringArea.permits(
          candidateOf('shore'),
          knownInputs: const {SuppressionInput.ownSpeed},
          currentUrgency: SuppressibleUrgency.continuous,
        ),
        isFalse,
      );
    });
  });

  group('切迫度の上限', () {
    test('上限を超える切迫度は、権限のある規則でも消せない', () {
      const limited = SuppressionRule(
        id: 'limited',
        reasonCode: 'X',
        maximumSuppressibleUrgency: SuppressibleUrgency.intermittent,
      );
      expect(
        limited.permits(
          candidateOf('shore'),
          knownInputs: allInputs,
          currentUrgency: SuppressibleUrgency.intermittent,
        ),
        isTrue,
      );
      expect(
        limited.permits(
          candidateOf('shore'),
          knownInputs: allInputs,
          currentUrgency: SuppressibleUrgency.continuous,
        ),
        isFalse,
      );
    });
  });
}
