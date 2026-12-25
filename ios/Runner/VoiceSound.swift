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
          let on = call.arguments as? Bool ?? false
          if capture.talk(on) { render.tone.play(on ? 880 : 587) }
        case "called":
          render.tone.play(1320)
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
    capture.reset()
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

/// 話し始めと終わりの短い合図。通話の再生に混ぜるので、警告音の再生には触れず、
/// マイクに回り込んだ分は通話のエコー除去の対象になる。
private final class VoiceTone {
  private static let seconds: Float = 0.07
  private var wanted: Float = 0
  private var hz: Float = 0
  private var at = 0

  func play(_ hz: Float) { wanted = hz }

  func mix(_ data: UnsafeMutablePointer<Float>, count: Int, gain: Float) {
    if wanted > 0 {
      hz = wanted
      wanted = 0
      at = 0
    }
    guard hz > 0 else { return }
    let rate = Float(count * 100)
    let length = Int(rate * Self.seconds)
    for i in 0..<count where at < length {
      let t = Float(at) / Float(length)
      let sound = sin(2 * .pi * hz * Float(at) / rate) * sin(.pi * t) * gain
      data[i] = min(max(data[i] + sound, -1), 1)
      at += 1
    }
    if at >= length { hz = 0 }
  }
}

// WebRTC の音声バッファは10msごとで、値は16bit整数の範囲の float。
private let scale: Float = 32768

private final class VoiceRender: NSObject, ExternalAudioProcessingDelegate {
  let loudness = VoiceLoudness()
  let tone = VoiceTone()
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
    tone.mix(data, count: frames, gain: 0.2 * min(max(loudness.volume, 0), 1))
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
  // 音声スレッドを待たせないため、受け渡しは tryLock だけで行う。
  private var lock = os_unfair_lock()
  private var ready: VoiceIsolation?
  private var talking = false
  private var building = 0
  private var skip = 0
  private var slow = 0
  private var blocks = 0
  private var worstMs = 0.0
  private var totalMs = 0.0
  private var disabled = false
  private var failed = false

  func audioProcessingInitialize(withSampleRate sampleRateHz: Int, channels: Int) {}
  func audioProcessingRelease() {}

  /// 前の通話で止めていても、次の通話ではもう一度使う。
  func reset() {
    os_unfair_lock_lock(&lock)
    disabled = false
    failed = false
    slow = 0
    blocks = 0
    totalMs = 0
    worstMs = 0
    if ready == nil { building = 0 }
    os_unfair_lock_unlock(&lock)
  }

  /// 状態が変わったときだけ true。
  @discardableResult func talk(_ on: Bool) -> Bool {
    os_unfair_lock_lock(&lock)
    let changed = on != talking
    if on && !talking { skip = ready?.lag ?? 0 }
    talking = on
    os_unfair_lock_unlock(&lock)
    return changed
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
    let start = CACurrentMediaTime()
    for i in 0..<frames { data[i] /= scale }
    let done = unit.process(data)
    for i in 0..<frames { data[i] *= scale }
    let ms = (CACurrentMediaTime() - start) * 1000
    blocks += 1
    totalMs += ms
    worstMs = max(worstMs, ms)
    // 10msの持ち時間に近い状態が続くなら、声が途切れる前にやめる。
    slow = ms > 7 ? slow + 1 : max(0, slow - 1)
    if !done || slow > 5 {
      failed = !done
      disabled = true
      return
    }
    for i in 0..<min(skip, frames) { data[i] = 0 }
    skip = max(0, skip - frames)
    for c in 1..<max(1, buffer.channels) {
      buffer.rawBuffer(forChannel: c).update(from: data, count: frames)
    }
  }

  private func build(_ frames: Int) {
    building = frames
    ready = nil
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      let made = try? VoiceIsolation(frames: frames)
      os_unfair_lock_lock(&lock)
      if building == frames {
        ready = made
        failed = made == nil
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
      "isolationFailed": failed,
      "isolationBlocks": blocks,
      "isolationAverageMs": blocks == 0 ? 0 : totalMs / Double(blocks),
      "isolationWorstMs": worstMs,
    ]
  }
}
#endif
