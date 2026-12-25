import Foundation

/// 受信した通話の声を聞き取りやすくする。低い風の音を削り、声の大小の差を
/// 縮めて持ち上げ、割れる前に抑える。1ch・48kHz前後の float(±1)を直接書き換える。
///
/// 音声スレッドで動くので、処理中にメモリ確保・ロック・ログ出力をしない。
final class VoiceLoudness {
  // 風の音は300Hz以下に集まる。声の聞き取りに要る帯域は残す。
  static let lowCutHz: Float = 180
  // これより大きい声を ratio 分の1に縮め、全体を makeup だけ持ち上げる。
  static let thresholdDb: Float = -38
  static let ratio: Float = 3
  static let makeupDb: Float = 21
  // これより小さい音は声とみなさず、持ち上げる量を減らす。
  static let quietDb: Float = -48
  static let ceiling: Float = 0.89  // 警告音のピークと同じ

  /// 利用者が選ぶ音量 [0, 1]。
  var volume: Float = 1

  /// 割れ止めが働いた割合と、処理した量。上げすぎの確認に使う。
  private(set) var samples = 0
  private(set) var limited = 0

  private var filters = [Biquad(), Biquad()]
  private var power: Float = 0
  private var gain: Float = 1
  private var limit: Float = 1
  private var delay = [Float](repeating: 0, count: 1)
  private var at = 0
  private var attack: Float = 0
  private var release: Float = 0
  private var limitAttack: Float = 0
  private var limitRelease: Float = 0
  private var smoothVolume: Float = 1

  func prepare(sampleRate: Float) {
    filters = Biquad.lowCut(Self.lowCutHz, sampleRate)
    func pole(_ seconds: Float) -> Float { exp(-1 / (seconds * sampleRate)) }
    attack = pole(0.005)
    release = pole(0.15)
    limitAttack = pole(0.0006)
    limitRelease = pole(0.08)
    // 3ms先を見て、山が来る前に下げ終える。
    delay = [Float](repeating: 0, count: max(1, Int(sampleRate * 0.003)))
    at = 0
    power = 0
    gain = 1
    limit = 1
    smoothVolume = volume
  }

  static func gainDb(_ level: Float) -> Float {
    let up = makeupDb - max(0, level - thresholdDb) * (1 - 1 / ratio)
    return level >= quietDb ? up : max(0, up - (quietDb - level) * 1.5)
  }

  func process(_ data: UnsafeMutablePointer<Float>, count: Int) {
    let target = min(max(volume, 0), 1)
    for i in 0..<count {
      let x = filters[1].run(filters[0].run(data[i]))
      let energy = x * x
      let pole = energy > power ? attack : release
      power = energy + pole * (power - energy)
      // log/pow は16標本に1回で足りる。
      if i & 15 == 0 {
        gain = pow(10, Self.gainDb(10 * log10(power + 1e-10)) / 20)
      }
      let y = x * gain
      let old = delay[at]
      delay[at] = y
      at = at + 1 == delay.count ? 0 : at + 1
      let need = abs(y) > Self.ceiling ? Self.ceiling / abs(y) : 1
      hold = need < held ? delay.count : max(0, hold - 1)
      if need < held || hold == 0 { held = need }
      limit = held + (held < limit ? limitAttack : limitRelease) * (limit - held)
      if limit < 0.98 { limited += 1 }
      smoothVolume += (target - smoothVolume) * 0.002
      data[i] = min(max(old * limit, -Self.ceiling), Self.ceiling) * smoothVolume
    }
    samples += count
  }

  private var held: Float = 1
  private var hold = 0
}

struct Biquad {
  var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
  var z1: Float = 0, z2: Float = 0

  /// 4次バターワース。2つを続けて通す。
  static func lowCut(_ hz: Float, _ rate: Float) -> [Biquad] {
    [Float(0.5412), 1.3066].map { q in
      var f = Biquad()
      f.highPass(hz, q, rate)
      return f
    }
  }

  private mutating func highPass(_ hz: Float, _ q: Float, _ rate: Float) {
    let w = 2 * Float.pi * hz / rate
    let alpha = sin(w) / (2 * q)
    let a0 = 1 + alpha
    b0 = (1 + cos(w)) / 2 / a0
    b1 = -(1 + cos(w)) / a0
    b2 = b0
    a1 = -2 * cos(w) / a0
    a2 = (1 - alpha) / a0
    z1 = 0
    z2 = 0
  }

  @inline(__always) mutating func run(_ x: Float) -> Float {
    let y = b0 * x + z1
    z1 = b1 * x - a1 * y + z2
    z2 = b2 * x - a2 * y
    return y
  }
}
