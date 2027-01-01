import MediaPlayer
import Dispatch
import Cocoa
import FlutterMacOS
import Security

class MainFlutterWindow: NSWindow {
  private var foxtrotMediaBridge: FoxtrotMediaBridge?
  private var foxtrotPressureSource: DispatchSourceMemoryPressure?
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()

    // Foxtrot: native Dock icon and restore the last saved window frame.
    if let icon = NSImage(named: NSImage.Name("FoxtrotDock")) {
      NSApplication.shared.applicationIconImage = icon
    }
    let autosaveName = NSWindow.FrameAutosaveName("FoxtrotMainWindow")
    _ = self.setFrameUsingName(autosaveName)
    _ = self.setFrameAutosaveName(autosaveName)
    self.title = "Foxtrot"
    // Keep login secrets in the macOS Keychain, not UserDefaults or files.
    if let controller = self.contentViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(name: "antorslab.foxtrot/keychain",
                                         binaryMessenger: controller.engine.binaryMessenger)
      foxtrotMediaBridge = FoxtrotMediaBridge(messenger: controller.engine.binaryMessenger)
      // Adapt artwork memory to macOS memory pressure, not just installed RAM.
      let pressure = DispatchSource.makeMemoryPressureSource(
        eventMask: [.normal, .warning, .critical], queue: .main)
      foxtrotPressureSource = pressure
      pressure.setEventHandler { [weak self] in
        guard let data = self?.foxtrotPressureSource?.data else { return }
        let state = data.contains(.critical) ? "critical" : (data.contains(.warning) ? "warning" : "normal")
        channel.invokeMethod("memoryPressure", arguments: state)
      }
      pressure.resume()
      channel.setMethodCallHandler { call, result in
        let query: [String: Any] = [
          kSecClass as String: kSecClassGenericPassword,
          kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "com.antorslab.foxtrot") + ".navidrome",
          kSecAttrAccount as String: "saved-login"
        ]
        func fail(_ status: OSStatus) {
          result(FlutterError(code: "KEYCHAIN", message: "Portachiavi: \(status)", details: nil))
        }
        switch call.method {
        case "physicalMemory":
          result(Int64(ProcessInfo.processInfo.physicalMemory))
        case "openSoundSettings":
          if let url = URL(string: "x-apple.systempreferences:com.apple.preference.sound") {
            result(NSWorkspace.shared.open(url))
          } else { result(false) }
        case "read":
          var read = query
          read[kSecReturnData as String] = true
          read[kSecMatchLimit as String] = kSecMatchLimitOne
          var item: CFTypeRef?
          let status = SecItemCopyMatching(read as CFDictionary, &item)
          if status == errSecItemNotFound { result(nil) }
          else if status == errSecSuccess, let bytes = item as? Data,
                  let string = String(data: bytes, encoding: .utf8) { result(string) }
          else { fail(status) }
        case "save":
          guard let value = call.arguments as? String,
                let bytes = value.data(using: .utf8) else {
            result(FlutterError(code: "INVALID", message: "Credenziali non valide", details: nil))
            return
          }
          let update = [kSecValueData as String: bytes]
          var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
          if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = bytes
            status = SecItemAdd(add as CFDictionary, nil)
          }
          if status == errSecSuccess { result(nil) } else { fail(status) }
        case "forget":
          let status = SecItemDelete(query as CFDictionary)
          if status == errSecSuccess || status == errSecItemNotFound { result(nil) }
          else { fail(status) }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }

  }
}


// Foxtrot system media transport. No global keyboard event taps or extra permissions.
private final class FoxtrotMediaBridge {
  private let channel: FlutterMethodChannel
  private var targets: [(MPRemoteCommand, Any)] = []
  private var active = false

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "antorslab.foxtrot/media", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "update":
        guard let data = call.arguments as? [String: Any] else {
          result(FlutterError(code: "BAD_MEDIA_STATE", message: nil, details: nil)); return
        }
        self.update(data)
        result(nil)
      case "clear":
        self.clear()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func register(_ command: MPRemoteCommand, action: String) {
    let target = command.addTarget { [weak self] event in
      guard let self = self else { return .commandFailed }
      var payload: [String: Any] = ["action": action]
      if let skip = event as? MPSkipIntervalCommandEvent {
        payload["value"] = skip.interval
      } else if let seek = event as? MPChangePlaybackPositionCommandEvent {
        payload["value"] = seek.positionTime
      } else if let seek = event as? MPSeekCommandEvent {
        // One 15-second jump per seek onset; the release must not jump again.
        if seek.type == .endSeeking { return .success }
        payload["value"] = 15.0
      }
      let request = payload
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.active else { return }
        self.channel.invokeMethod("command", arguments: request)
      }
      return .success
    }
    targets.append((command, target))
  }

  private func install() {
    guard !active else { return }
    active = true
    let center = MPRemoteCommandCenter.shared()
    register(center.playCommand, action: "play")
    register(center.pauseCommand, action: "pause")
    register(center.togglePlayPauseCommand, action: "toggle")
    register(center.stopCommand, action: "stop")
    register(center.nextTrackCommand, action: "next")
    register(center.previousTrackCommand, action: "previous")
    center.skipForwardCommand.preferredIntervals = [NSNumber(value: 15)]
    center.skipBackwardCommand.preferredIntervals = [NSNumber(value: 15)]
    register(center.skipForwardCommand, action: "forward")
    register(center.skipBackwardCommand, action: "rewind")
    register(center.seekForwardCommand, action: "forward")
    register(center.seekBackwardCommand, action: "rewind")
    register(center.changePlaybackPositionCommand, action: "seek")
  }

  private func update(_ data: [String: Any]) {
    install()
    let center = MPRemoteCommandCenter.shared()
    center.playCommand.isEnabled = true
    center.pauseCommand.isEnabled = true
    center.togglePlayPauseCommand.isEnabled = true
    center.stopCommand.isEnabled = true
    center.previousTrackCommand.isEnabled = data["previous"] as? Bool ?? false
    center.nextTrackCommand.isEnabled = data["next"] as? Bool ?? false
    let seekable = data["seekable"] as? Bool ?? false
    center.skipForwardCommand.isEnabled = seekable
    center.skipBackwardCommand.isEnabled = seekable
    center.seekForwardCommand.isEnabled = seekable
    center.seekBackwardCommand.isEnabled = seekable
    center.changePlaybackPositionCommand.isEnabled = seekable
    let state = data["state"] as? String ?? "paused"
    let playing = state == "playing"
    let info: [String: Any] = [
      MPMediaItemPropertyTitle: data["title"] as? String ?? "",
      MPMediaItemPropertyArtist: data["artist"] as? String ?? "",
      MPMediaItemPropertyAlbumTitle: data["album"] as? String ?? "",
      MPMediaItemPropertyPlaybackDuration: data["duration"] as? Double ?? 0,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: data["position"] as? Double ?? 0,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0
    ]
    let now = MPNowPlayingInfoCenter.default()
    now.nowPlayingInfo = info
    now.playbackState = playing ? .playing : (state == "stopped" ? .stopped : .paused)
  }

  private func clear() {
    guard active else { return }
    active = false
    for (command, target) in targets {
      command.removeTarget(target)
      command.isEnabled = false
    }
    targets.removeAll()
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    MPNowPlayingInfoCenter.default().playbackState = .stopped
  }

  deinit {
    channel.setMethodCallHandler(nil)
    clear()
  }
}
