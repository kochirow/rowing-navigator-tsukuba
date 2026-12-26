#if DEBUG || PROFILE
import AVFoundation
import Flutter
import WebRTC
import flutter_webrtc

/// 過去の通話の再生。受信した声を発話ごとに端末へ書き、あとから再生する。
/// 音声セッションの設定には触れない(通話と警告音が決めた設定のまま鳴らす)。
final class VoiceReplay: NSObject, AVAudioPlayerDelegate {
  private final class Tap: NSObject, RTCAudioRenderer {
    let track: RTCAudioTrack
    let take: VoiceTake
    init(_ track: RTCAudioTrack, _ queue: DispatchQueue) {
      self.track = track
      take = VoiceTake(queue: queue)
      super.init()
      track.add(self)
    }

    func render(pcmBuffer: AVAudioPCMBuffer) {
      guard let data = pcmBuffer.int16ChannelData else { return }
      take.add(
        data[0], count: Int(pcmBuffer.frameLength), stride: pcmBuffer.stride,
        rate: Int(pcmBuffer.format.sampleRate))
    }
  }

  private let channel: FlutterMethodChannel
  private let queue = DispatchQueue(label: "rowing.voice-replay", qos: .utility)
  private var taps: [String: Tap] = [:]
  private var player: AVAudioPlayer?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "rowing/voice-replay", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [self] call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      let text = { (name: String) in args[name] as? String ?? "" }
      switch call.method {
      case "prepare":
        result(prepare(URL(fileURLWithPath: text("path"), isDirectory: true)))
      case "attach":
        attach(text("pc"), args["mids"] as? [String] ?? [])
        result(nil)
      case "detach":
        detach(text("pc"))
        result(nil)
      case "start":
        let url = URL(fileURLWithPath: text("path"))
        guard let tap = taps[text("tap")], hasRoom(url) else { return result(false) }
        tap.take.start(url)
        result(true)
      case "stop":
        guard let tap = taps[text("tap")] else { return result(nil) }
        tap.take.stop { r in
          DispatchQueue.main.async {
            result(r.map { ["ok": $0.ok, "seconds": $0.seconds, "heard": $0.heard] })
          }
        }
      case "play":
        result(play(text("path"), (args["volume"] as? NSNumber)?.floatValue ?? 1))
      case "pause":
        player?.pause()
        result(nil)
      case "unload":
        player?.stop()
        player = nil
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// ロック中も書けて、再起動後に一度も解除していない間は読めない保護にする。
  private func prepare(_ url: URL) -> Bool {
    do {
      let protection: [FileAttributeKey: Any] = [
        .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
      ]
      try FileManager.default.createDirectory(
        at: url, withIntermediateDirectories: true, attributes: protection)
      try FileManager.default.setAttributes(protection, ofItemAtPath: url.path)
      var target = url
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try target.setResourceValues(values)
      return try target.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        == true
    } catch {
      return false
    }
  }

  private func hasRoom(_ url: URL) -> Bool {
    let values = try? url.deletingLastPathComponent().resourceValues(
      forKeys: [.volumeAvailableCapacityKey])
    return (values?.volumeAvailableCapacity ?? 0) > 200_000_000
  }

  private func attach(_ pc: String, _ mids: [String]) {
    let all = FlutterWebRTCPlugin.sharedSingleton()?.peerConnections
    guard let connection = all?[pc] as? RTCPeerConnection else { return }
    for t in connection.transceivers where mids.contains(t.mid) {
      guard let track = t.receiver.track as? RTCAudioTrack else { continue }
      let id = "\(pc):\(t.mid)"
      if let old = taps[id] {
        if old.track.isEqual(track) { continue }
        remove(id)
      }
      taps[id] = Tap(track, queue)
    }
  }

  private func detach(_ pc: String) {
    for id in taps.keys where id.hasPrefix(pc + ":") { remove(id) }
  }

  private func remove(_ id: String) {
    guard let tap = taps.removeValue(forKey: id) else { return }
    tap.track.remove(tap)
    tap.take.stop { _ in }
  }

  private func play(_ path: String, _ volume: Float) -> Bool {
    let url = URL(fileURLWithPath: path)
    if player?.url != url {
      player?.stop()
      player = try? AVAudioPlayer(contentsOf: url)
      player?.delegate = self
    }
    player?.volume = volume
    return player?.play() ?? false
  }

  func audioPlayerDidFinishPlaying(_ ended: AVAudioPlayer, successfully flag: Bool) {
    DispatchQueue.main.async { [self] in
      guard ended === player else { return }
      player = nil
      channel.invokeMethod("ended", arguments: nil)
    }
  }
}
#endif
