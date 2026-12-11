import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // What the Share menu's Seam extension hands the app (ShareIntake.swift).
    ShareIntake.register(
      with: flutterViewController.registrar(forPlugin: "ShareIntake"), window: self)

    // Voice message transcripts with the Speech framework, on the device
    // (ios/Runner/VoiceTranscription.swift).
    VoiceTranscriptionChannel.attach(to: flutterViewController.engine.binaryMessenger)

    // The message input's spell checking with NSSpellChecker
    // (SpellCheckChannel.swift).
    SpellCheckChannel.attach(to: flutterViewController.engine.binaryMessenger)

    // Video posters and the thumbnails of videos being sent, with
    // AVFoundation (VideoPosterChannel.swift).
    VideoPosterChannel.attach(to: flutterViewController.engine.binaryMessenger)

    // The media viewer's full screen (FullScreenChannel.swift).
    FullScreenChannel.attach(to: flutterViewController.engine.binaryMessenger, window: self)

    // Element full screen in the link cards' web view players
    // (WebViewFullScreenChannel.swift).
    WebViewFullScreenChannel.attach(to: flutterViewController)

    // Updates of the build downloaded from the site, with Sparkle
    // (SelfUpdateChannel.swift).
    SelfUpdateChannel.attach(to: flutterViewController.engine.binaryMessenger)

    // No title bar strip: the content fills the window under the window
    // buttons (WindowChromeChannel.swift).
    WindowChromeChannel.attach(to: flutterViewController.engine.binaryMessenger, window: self)

    // Seam's menu bar extra (MenuBarChannel.swift).
    MenuBarChannel.attach(to: flutterViewController.engine.binaryMessenger, window: self)

    // Whether Touch ID is out of reach with the lid closed, for the app
    // lock's screen (DeviceLockChannel.swift).
    DeviceLockChannel.attach(to: flutterViewController.engine.binaryMessenger)

    // The Secure Enclave key that wraps the at-rest data key
    // (HardwareKeyChannel.swift).
    HardwareKeyChannel.attach(to: flutterViewController.engine.binaryMessenger)

    // Chat windows of their own, drawn by this engine
    // (ChatWindowsChannel.swift).
    ChatWindowsChannel.attach(to: flutterViewController.engine)

    super.awakeFromNib()
  }
}
