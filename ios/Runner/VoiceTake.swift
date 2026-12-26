#if DEBUG || PROFILE
import AVFoundation
import AudioToolbox

/// 1つの音声経路の録音。発話の知らせは声より少し遅れて届くことがあるので、
/// 直前の音を常に少しだけ持っておき、録音の先頭へ付ける。
final class VoiceTake {
  private static let before = 0.8
  /// 送信は120秒で止まる。知らせが途切れて終わりが分からないときの歯止め。
  private static let longest = 130.0

  private let queue: DispatchQueue
  // 音の処理スレッドから呼ばれる。中では写すだけにし、書き込みは queue で行う。
  private var lock = os_unfair_lock()
  private var recent: [Int16] = []
  private var at = 0
  private var count = 0
  private var rate = 0
  private var chunk: [Int16] = []
  private var file: VoiceFile?
  private var seconds = 0.0

  init(queue: DispatchQueue) { self.queue = queue }

  func add(_ data: UnsafePointer<Int16>, count n: Int, stride: Int, rate newRate: Int) {
    os_unfair_lock_lock(&lock)
    defer { os_unfair_lock_unlock(&lock) }
    if newRate != rate {
      flush()
      rate = newRate
      recent = [Int16](repeating: 0, count: Int(Double(rate) * Self.before))
      at = 0
      count = 0
    }
    guard rate > 0 else { return }
    guard file != nil else {
      for i in 0..<n {
        recent[at] = data[i * stride]
        at = at + 1 == recent.count ? 0 : at + 1
      }
      count = min(count + n, recent.count)
      return
    }
    guard seconds < Self.longest else { return }
    for i in 0..<n { chunk.append(data[i * stride]) }
    seconds += Double(n) / Double(rate)
    if chunk.count >= rate / 2 { flush() }
  }

  /// lock を持って呼ぶ。
  private func flush() {
    guard let file, !chunk.isEmpty else { return }
    let samples = chunk
    let rate = rate
    chunk = []
    chunk.reserveCapacity(rate)
    queue.async { file.write(samples, rate: rate) }
  }

  func start(_ url: URL) {
    os_unfair_lock_lock(&lock)
    defer { os_unfair_lock_unlock(&lock) }
    guard file == nil else { return }
    file = VoiceFile(url)
    chunk = []
    if count > 0 {
      let first = count < recent.count ? 0 : at
      for i in 0..<count { chunk.append(recent[(first + i) % recent.count]) }
    }
    seconds = rate == 0 ? 0 : Double(count) / Double(rate)
    count = 0
    at = 0
  }

  /// 録音していなければ nil。結果は queue で返す。
  func stop(_ done: @escaping (VoiceFile.Result?) -> Void) {
    os_unfair_lock_lock(&lock)
    flush()
    let ended = file
    file = nil
    os_unfair_lock_unlock(&lock)
    queue.async { done(ended?.close()) }
  }
}

/// 聞きやすい音量にそろえ、AAC 16kbps で書く。
/// CAF や M4A は短い発話にも約30KBの空きが付くため、付かない ADTS を使う。
final class VoiceFile {
  struct Result {
    let ok: Bool
    let seconds: Double
    /// 声が入っていたか。押しただけの発話や、使われなかった個別の経路では false。
    let heard: Bool
  }

  private let url: URL
  private let loudness = VoiceLoudness()
  private var file: ExtAudioFileRef?
  private var rate = 0
  private var failed = false
  private var seconds = 0.0
  private var peak: Int32 = 0

  init(_ url: URL) { self.url = url }

  func write(_ samples: [Int16], rate newRate: Int) {
    guard !failed else { return }
    if file == nil { create(newRate) }
    guard !failed, let file else { return }
    for s in samples { peak = max(peak, abs(Int32(s))) }
    var data = resample(samples, from: newRate)
    let total = data.count
    data.withUnsafeMutableBufferPointer { p in
      let step = rate / 100
      for i in stride(from: 0, to: total, by: step) {
        loudness.process(p.baseAddress! + i, count: min(step, total - i))
      }
      var list = AudioBufferList(
        mNumberBuffers: 1,
        mBuffers: AudioBuffer(
          mNumberChannels: 1, mDataByteSize: UInt32(total * 4), mData: p.baseAddress))
      check(ExtAudioFileWrite(file, UInt32(total), &list))
    }
    seconds += Double(total) / Double(rate)
  }

  func close() -> Result {
    if let file { check(ExtAudioFileDispose(file)) }
    file = nil
    return Result(ok: !failed, seconds: seconds, heard: peak > 100)
  }

  private func check(_ status: OSStatus) { if status != noErr { failed = true } }

  /// Bluetooth の抜き差しなどで、届く音の細かさは途中でも変わる。最初の細かさへそろえる。
  private func resample(_ samples: [Int16], from: Int) -> [Float] {
    if from == rate { return samples.map { Float($0) / 32768 } }
    let step = Double(from) / Double(rate)
    return (0..<Int(Double(samples.count) / step)).map { i in
      let at = Double(i) * step
      let left = Int(at)
      let right = min(left + 1, samples.count - 1)
      let part = Float(at - Double(left))
      return (Float(samples[left]) * (1 - part) + Float(samples[right]) * part) / 32768
    }
  }

  private func create(_ firstRate: Int) {
    rate = firstRate
    loudness.prepare(sampleRate: Float(rate))
    var format = AudioStreamBasicDescription()
    format.mSampleRate = 16000
    format.mFormatID = kAudioFormatMPEG4AAC
    format.mChannelsPerFrame = 1
    check(
      ExtAudioFileCreateWithURL(
        url as CFURL, kAudioFileAAC_ADTSType, &format, nil, AudioFileFlags.eraseFile.rawValue,
        &file))
    guard !failed, let file else { return }
    var pcm = AudioStreamBasicDescription(
      mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 4, mFramesPerPacket: 1,
      mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
    check(
      ExtAudioFileSetProperty(
        file, kExtAudioFileProperty_ClientDataFormat,
        UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &pcm))
    var converter: AudioConverterRef?
    var size = UInt32(MemoryLayout<AudioConverterRef?>.size)
    check(ExtAudioFileGetProperty(file, kExtAudioFileProperty_AudioConverter, &size, &converter))
    guard let converter else { return failed = true }
    var bits: UInt32 = 16000
    check(AudioConverterSetProperty(converter, kAudioConverterEncodeBitRate, 4, &bits))
    // 変換の設定を変えたことを、書き込み側へ伝える決まりの呼び出し。
    var changed: UnsafeRawPointer?
    check(
      ExtAudioFileSetProperty(
        file, kExtAudioFileProperty_ConverterConfig, UInt32(MemoryLayout<UnsafeRawPointer?>.size),
        &changed))
  }
}
#endif
