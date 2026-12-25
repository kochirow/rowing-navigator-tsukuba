import AVFoundation

/// iOS 標準の「声の分離」(AUSoundIsolation)を、10msずつ直接呼び出す。
final class VoiceIsolation {
  let rate: Double
  /// 出力の遅れ(標本数)。前回の送信の残りを捨てる長さに使う。
  let lag: Int
  private let unit: AUAudioUnit
  private let render: AURenderBlock
  private let buffer: AVAudioPCMBuffer
  private var time = AudioTimeStamp()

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
    lag = Int(unit.latency * rate)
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
    memcpy(data, buffer.floatChannelData![0], frames * MemoryLayout<Float>.size)
    return true
  }
}
