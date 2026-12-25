import AVFoundation

/// iOS 標準の「声の分離」(AUSoundIsolation)を、10msずつ直接呼び出す。
///
/// 強い風では声まで消えることがある。低い風の音を削った元の声を混ぜ戻し、
/// 消された量が多いほど多く戻して、声の大きさを保つ。
final class VoiceIsolation {
  static let lowCutHz: Float = 200
  // 元の声を戻す量。風が弱いときと、声が消えそうなとき。
  static let backMinDb: Float = -14
  static let backMaxDb: Float = -2
  // 消された量がこの範囲にあるとき、戻す量を少しずつ増やす。
  static let removedDb: ClosedRange<Float> = 2...8

  let rate: Double
  /// 出力の遅れ(標本数)。前回の送信の残りを捨てる長さに使う。
  let lag: Int
  private let unit: AUAudioUnit
  private let render: AURenderBlock
  private let buffer: AVAudioPCMBuffer
  private var time = AudioTimeStamp()
  private var dryCut: [Biquad]
  private var wetCut: [Biquad]
  private var delay: [Float]
  private var at = 0
  private var dryPower: Float = 1e-7
  private var wetPower: Float = 1e-7
  private var back: Float = 0

  /// 使えなければ失敗する。モデルの読み込みも、音声スレッドの外でここで済ませる。
  init(frames: Int) throws {
    rate = Double(frames * 100)
    unit = try AUAudioUnit(
      componentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_AUSoundIsolation,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0))
    guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
      let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))
    else { throw NSError(domain: "voice", code: 1) }
    try unit.inputBusses[0].setFormat(format)
    try unit.outputBusses[0].setFormat(format)
    // 既定では入力が無効で、有効にしないと毎回 NoConnection(-10876)になる。
    unit.inputBusses[0].isEnabled = true
    unit.maximumFramesToRender = AUAudioFrameCount(frames)
    try unit.allocateRenderResources()
    pcm.frameLength = AVAudioFrameCount(frames)
    buffer = pcm
    render = unit.renderBlock
    time.mFlags = .sampleTimeValid
    lag = Int((unit.latency * rate).rounded())
    dryCut = Biquad.lowCut(Self.lowCutHz, Float(rate))
    wetCut = dryCut
    delay = [Float](repeating: 0, count: max(1, lag))
    var silence = [Float](repeating: 0, count: frames)
    for _ in 0..<20 where !process(&silence) {
      throw NSError(domain: "voice", code: 2)
    }
  }

  /// ±1 の音を10ms分書き換える。失敗したときは元の音を残す。
  func process(_ data: UnsafeMutablePointer<Float>) -> Bool {
    let frames = Int(buffer.frameLength)
    var flags = AudioUnitRenderActionFlags()
    let status = render(&flags, &time, AUAudioFrameCount(frames), 0,
      buffer.mutableAudioBufferList) { _, _, count, _, list in
      guard let target = UnsafeMutableAudioBufferListPointer(list)[0].mData else {
        return kAudioUnitErr_InvalidParameter
      }
      memcpy(target, data, Int(count) * MemoryLayout<Float>.size)
      return noErr
    }
    time.mSampleTime += Double(frames)
    guard status == noErr else { return false }
    mix(data, buffer.floatChannelData![0], frames)
    return true
  }

  /// [data] の元の声を分離の遅れに合わせて遅らせ、[wet] に混ぜて書き戻す。
  private func mix(
    _ data: UnsafeMutablePointer<Float>, _ wet: UnsafeMutablePointer<Float>, _ frames: Int
  ) {
    var dryNow: Float = 0
    var wetNow: Float = 0
    let from = back
    // 消された量は約0.5秒でならす。
    let removed = 10 * log10((dryPower + 1e-9) / (wetPower + 1e-9))
    let range = Self.removedDb
    let t = min(max((removed - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
    back = pow(10, (Self.backMinDb + (Self.backMaxDb - Self.backMinDb) * t) / 20)
    for i in 0..<frames {
      let dry = dryCut[1].run(dryCut[0].run(delay[at]))
      delay[at] = data[i]
      at = at + 1 == delay.count ? 0 : at + 1
      let cut = wetCut[1].run(wetCut[0].run(wet[i]))
      dryNow += dry * dry
      wetNow += cut * cut
      let gain = from + (back - from) * Float(i + 1) / Float(frames)
      data[i] = min(max(wet[i] + dry * gain, -1), 1)
    }
    dryPower += (dryNow / Float(frames) - dryPower) * 0.02
    wetPower += (wetNow / Float(frames) - wetPower) * 0.02
  }
}
