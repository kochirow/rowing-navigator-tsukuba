#if DEBUG || PROFILE
import AVFoundation
import Flutter
import WebRTC
import flutter_webrtc

/// 通話の音の加工。受信側で音圧を整え、送信側で風などから声を分ける。
/// どちらも準備できなければ、元の音をそのまま通す。
final class VoiceSound {
  private let render = VoiceRender()
  private let capture = VoiceCapture()
  private var attached = false

  init(messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "rowing/voice-sound", binaryMessenger: messenger)
      .setMethodCallHandler { [self] call, result in
        switch call.method {
        case "open":
          attach()
        case "volume":
          render.loudness.volume = (call.arguments as? NSNumber)?.floatValue ?? 1
        case "talk":
          capture.talk(call.arguments as? Bool ?? false)
        case "stats":
          return result(render.stats().merging(capture.stats()) { a, _ in a })
        case "close":
          detach()
        default:
          return result(FlutterMethodNotImplemented)
        }
        result(nil)
      }
  }

  private func attach() {
    guard !attached else { return }
    attached = true
    AudioManager.sharedInstance().renderPreProcessingAdapter.addProcessing(render)
    AudioManager.sharedInstance().capturePostProcessingAdapter.addProcessing(capture)
  }

  private func detach() {
    guard attached else { return }
    attached = false
    capture.talk(false)
    AudioManager.sharedInstance().renderPreProcessingAdapter.removeProcessing(render)
    AudioManager.sharedInstance().capturePostProcessingAdapter.removeProcessing(capture)
  }
}

// WebRTC の音声バッファは10msごとで、値は16bit整数の範囲の float。
private let scale: Float = 32768

private final class VoiceRender: NSObject, ExternalAudioProcessingDelegate {
  let loudness = VoiceLoudness()
  private var frames = 0

  func audioProcessingInitialize(withSampleRate sampleRateHz: Int, channels: Int) {}
  func audioProcessingRelease() {}

  func audioProcessingProcess(_ buffer: RTCAudioBuffer) {
    if buffer.frames != frames {
      frames = buffer.frames
      loudness.prepare(sampleRate: Float(frames * 100))
    }
    let data = buffer.rawBuffer(forChannel: 0)
    for i in 0..<frames { data[i] /= scale }
    loudness.process(data, count: frames)
    for i in 0..<frames { data[i] *= scale }
    // 通話はモノラル。残りのチャンネルにも同じ音を入れる。
    for c in 1..<max(1, buffer.channels) {
      buffer.rawBuffer(forChannel: c).update(from: data, count: frames)
    }
  }

  func stats() -> [String: Any] {
    [
      "renderSeconds": frames == 0 ? 0 : loudness.samples / (frames * 100),
      "limitedPermille": loudness.samples == 0 ? 0 : loudness.limited * 1000 / loudness.samples,
    ]
  }
}

/// iOS 標準の「声の分離」(AUSoundIsolation)。送信中だけ動かす。約0.06秒遅れる。
private final class VoiceCapture: NSObject, ExternalAudioProcessingDelegate {
  private final class Isolation {
    let unit: AUAudioUnit
    let render: AURenderBlock
    let buffer: AVAudioPCMBuffer
    let rate: Double
    var time = AudioTimeStamp()
    /// 前回の送信の残りが混ざらないよう、開始直後に捨てる標本数。
    let lag: Int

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
      unit.maximumFramesToRender = AUAudioFrameCount(frames)
      try unit.allocateRenderResources()
      pcm.frameLength = AVAudioFrameCount(frames)
      buffer = pcm
      render = unit.renderBlock
      time.mFlags = .sampleTimeValid
      lag = Int(unit.latency * rate)
    }
  }

  // 音声スレッドを待たせないため、受け渡しは tryLock だけで行う。
  private var lock = os_unfair_lock()
  private var ready: Isolation?
  private var talking = false
  private var building = 0
  private var skip = 0
  private var slow = 0
  private var blocks = 0
  private var worstMs = 0.0
  private var totalMs = 0.0
  private var disabled = false

  func audioProcessingInitialize(withSampleRate sampleRateHz: Int, channels: Int) {}
  func audioProcessingRelease() {}

  func talk(_ on: Bool) {
    os_unfair_lock_lock(&lock)
    if on && !talking { skip = ready?.lag ?? 0 }
    talking = on
    os_unfair_lock_unlock(&lock)
  }

  func audioProcessingProcess(_ buffer: RTCAudioBuffer) {
    guard !disabled, os_unfair_lock_trylock(&lock) else { return }
    defer { os_unfair_lock_unlock(&lock) }
    let frames = buffer.frames
    guard let unit = ready, unit.rate == Double(frames * 100) else {
      if building != frames { build(frames) }
      return
    }
    guard talking else { return }
    let data = buffer.rawBuffer(forChannel: 0)
    let samples = unit.buffer.floatChannelData![0]
    let start = CACurrentMediaTime()
    var flags = AudioUnitRenderActionFlags()
    let status = unit.render(&flags, &unit.time, AUAudioFrameCount(frames), 0,
      unit.buffer.mutableAudioBufferList) { _, _, count, _, list in
      let input = UnsafeMutableAudioBufferListPointer(list)
      guard let target = input[0].mData?.assumingMemoryBound(to: Float.self) else {
        return kAudioUnitErr_InvalidParameter
      }
      for i in 0..<Int(count) { target[i] = data[i] / scale }
      return noErr
    }
    unit.time.mSampleTime += Double(frames)
    let ms = (CACurrentMediaTime() - start) * 1000
    blocks += 1
    totalMs += ms
    worstMs = max(worstMs, ms)
    // 10msの持ち時間に近い状態が続くなら、声が途切れる前にやめる。
    slow = ms > 7 ? slow + 1 : max(0, slow - 1)
    if status != noErr || slow > 5 {
      disabled = true
      return
    }
    for i in 0..<frames { data[i] = skip > i ? 0 : samples[i] * scale }
    skip = max(0, skip - frames)
    for c in 1..<max(1, buffer.channels) {
      buffer.rawBuffer(forChannel: c).update(from: data, count: frames)
    }
  }

  private func build(_ frames: Int) {
    building = frames
    ready = nil
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      let made = try? Isolation(frames: frames)
      os_unfair_lock_lock(&lock)
      if building == frames {
        ready = made
        skip = 0
      }
      os_unfair_lock_unlock(&lock)
    }
  }

  func stats() -> [String: Any] {
    os_unfair_lock_lock(&lock)
    defer { os_unfair_lock_unlock(&lock) }
    return [
      "isolationReady": ready != nil,
      "isolationStopped": disabled,
      "isolationBlocks": blocks,
      "isolationAverageMs": blocks == 0 ? 0 : totalMs / Double(blocks),
      "isolationWorstMs": worstMs,
    ]
  }
}
#endif
