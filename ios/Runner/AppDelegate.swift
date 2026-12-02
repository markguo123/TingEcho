import AVFoundation
import Flutter
import UIKit
import workmanager_apple // iOS 上 workmanager 包名为 workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate {
  private let noteAudioRecorder = NoteAudioRecorder()
  
  /// Registers all pubspec-referenced Flutter plugins in the given registry.
  static func registerPlugins(with registry: FlutterPluginRegistry) {
    GeneratedPluginRegistrant.register(with: registry)
  }
  
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Register the app's plugins in the context of a normal run
    AppDelegate.registerPlugins(with: self)
    
    // Register plugin callback for Workmanager background tasks
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      AppDelegate.registerPlugins(with: registry)
    }
    
    // 注册 WorkManager 后台任务
    // 注册一次性后台处理任务
    WorkmanagerPlugin.registerBGProcessingTask(withIdentifier: "com.shangjin.thoughtecho.backgroundPush")
    
    // 注册周期性任务 (每20分钟，这是最小间隔)
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "com.shangjin.thoughtecho.periodicCheck",
      frequency: NSNumber(value: 20 * 60)
    )
    
    // iOS 后台任务需要显式设置 minimumBackgroundFetchInterval
    // 设置为 minimum 以尽可能频繁地检查（实际由系统控制）
    UIApplication.shared.setMinimumBackgroundFetchInterval(UIApplication.backgroundFetchIntervalMinimum)

    if let registrar = self.registrar(forPlugin: "TingEchoFileAttributes") {
      let channel = FlutterMethodChannel(
        name: "com.shangjin.thoughtecho/file_attributes",
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { call, result in
        guard call.method == "excludeFromBackup",
              let args = call.arguments as? [String: Any],
              let path = args["path"] as? String else {
          result(FlutterMethodNotImplemented)
          return
        }
        var url = URL(fileURLWithPath: path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
          try url.setResourceValues(values)
          result(true)
        } catch {
          result(
            FlutterError(
              code: "BACKUP_EXCLUDE_FAILED",
              message: error.localizedDescription,
              details: nil
            )
          )
        }
      }
    }

    if let registrar = registrar(forPlugin: "TingEchoNoteAudio") {
      let channel = FlutterMethodChannel(
        name: "tingecho/note_audio",
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { [noteAudioRecorder] call, result in
        noteAudioRecorder.handle(call, result: result)
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

private final class NoteAudioRecorder: NSObject {
  private let session = AVAudioSession.sharedInstance()
  private var recorder: AVAudioRecorder?
  private var output: URL?
  private var activatedSession = false
  private var previousSession: (
    category: AVAudioSession.Category,
    mode: AVAudioSession.Mode,
    options: AVAudioSession.CategoryOptions
  )?

  override init() {
    super.init()
    NotificationCenter.default.addObserver(
      self, selector: #selector(didEnterBackground(_:)),
      name: UIApplication.didEnterBackgroundNotification, object: nil
    )
    NotificationCenter.default.addObserver(
      self, selector: #selector(sessionInterrupted(_:)),
      name: AVAudioSession.interruptionNotification, object: session
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  func handle(_ call: FlutterMethodCall, result: FlutterResult) {
    do {
      switch call.method {
      case "start":
        try start()
        result(nil)
      case "stop":
        result(try stop())
      case "cancel":
        cancel()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      cancel()
      result(FlutterError(code: "NOTE_AUDIO_FAILED", message: nil, details: nil))
    }
  }

  private func start() throws {
    guard recorder == nil, UIApplication.shared.applicationState != .background else {
      throw RecordingError.unavailable
    }
    previousSession = (session.category, session.mode, session.categoryOptions)
    try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
    try session.setActive(true)
    activatedSession = true

    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("recording_\(UUID().uuidString).m4a")
    output = url
    let audioRecorder = try AVAudioRecorder(url: url, settings: [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: 44_100,
      AVNumberOfChannelsKey: 1,
    ])
    recorder = audioRecorder
    guard audioRecorder.record() else { throw RecordingError.unavailable }
  }

  private func stop() throws -> String {
    guard let recorder = recorder, let output = output,
          recorder.isRecording, recorder.currentTime > 0 else {
      throw RecordingError.unavailable
    }
    recorder.stop()
    let bytes = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    guard bytes > 0 else { throw RecordingError.unavailable }
    self.recorder = nil
    self.output = nil
    restoreSession()
    return output.path
  }

  private func cancel() {
    recorder?.stop()
    recorder = nil
    if let output = output {
      try? FileManager.default.removeItem(at: output)
    }
    output = nil
    restoreSession()
  }

  private func restoreSession() {
    guard let previous = previousSession else { return }
    previousSession = nil
    if activatedSession {
      activatedSession = false
      try? session.setActive(false, options: [.notifyOthersOnDeactivation])
    }
    try? session.setCategory(previous.category, mode: previous.mode, options: previous.options)
  }

  @objc private func didEnterBackground(_ notification: Notification) {
    cancel()
  }

  @objc private func sessionInterrupted(_ notification: Notification) {
    guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          type == AVAudioSession.InterruptionType.began.rawValue else { return }
    cancel()
  }

  private enum RecordingError: Error {
    case unavailable
  }
}
