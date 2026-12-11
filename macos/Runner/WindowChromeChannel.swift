// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import Cocoa
import FlutterMacOS

/// The main window without a title bar strip of its own: the app's content
/// fills the window, and the close, minimize and zoom buttons float over its
/// top left corner (lib/utils/mac_window_chrome.dart keeps the app's content
/// clear of them). An empty unified toolbar makes the band a toolbar's
/// height, with the buttons centred in it, as in Mail and Messages: the chat
/// list draws its own toolbar row there. In full screen the toolbar is
/// hidden, so the band slides away with the buttons as a title bar does.
///
/// The band the buttons float in still moves the window when dragged, which
/// AppKit does for any title bar. A double-click there reaches the content
/// view instead of the title bar, so this does what the title bar would:
/// the action chosen in System Settings, Desktop & Dock ("Double-click a
/// window's title bar to"), unless Dart answers `isControlAt` (the point,
/// in points from the window's top left) with true.
///
/// `titleBarHeight` answers how much of the window's top the title bar's
/// buttons take, in points: the height of the row they are centred in, and
/// 0 in full screen, where it slides away. `windowButtonsEnd` answers how
/// far the buttons reach from the window's leading edge, 0 in full screen.
/// The runner calls `changed` (the height) on Dart whenever the window has
/// entered or left full screen.
enum WindowChromeChannel {
  static let name = "dev.threeonetwo.seam/window_chrome"
  private static var observers: [NSObjectProtocol] = []
  private static var doubleClickMonitor: Any?

  static func attach(to messenger: FlutterBinaryMessenger, window: NSWindow) {
    window.styleMask.insert(.fullSizeContentView)
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.toolbar = NSToolbar(identifier: "main")
    window.toolbarStyle = .unified

    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak window] call, result in
      switch call.method {
      case "titleBarHeight":
        result(window.map(titleBarHeight) ?? 0)
      case "windowButtonsEnd":
        result(window.map(windowButtonsEnd) ?? 0)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    doubleClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) {
      [weak window] event in
      if let window = window, event.window === window, event.clickCount == 2,
        !window.styleMask.contains(.fullScreen)
      {
        let fromTop = window.frame.height - event.locationInWindow.y
        if fromTop < titleBarHeight(of: window),
          clickReachedContent(of: window, at: event.locationInWindow)
        {
          // The chat list's toolbar row shares the band: a double-click on
          // one of its controls is the control's, not the title bar's.
          channel.invokeMethod(
            "isControlAt", arguments: [Double(event.locationInWindow.x), Double(fromTop)]
          ) { [weak window] isControl in
            if let window = window, (isControl as? Bool) != true {
              titleBarDoubleClicked(window)
            }
          }
        }
      }
      return event
    }

    let center = NotificationCenter.default
    observers.append(
      center.addObserver(
        forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main
      ) { [weak window] _ in window?.toolbar?.isVisible = false })
    observers.append(
      center.addObserver(
        forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main
      ) { [weak window] _ in window?.toolbar?.isVisible = true })
    for notification in [
      NSWindow.didEnterFullScreenNotification,
      NSWindow.didExitFullScreenNotification,
    ] {
      observers.append(
        center.addObserver(forName: notification, object: window, queue: .main) {
          [weak window] _ in
          channel.invokeMethod("changed", arguments: window.map(titleBarHeight) ?? 0)
        })
    }
  }

  /// Whether a click at that point of the window lands in its content view
  /// and not in a title bar view that would act on it itself.
  private static func clickReachedContent(of window: NSWindow, at point: NSPoint) -> Bool {
    guard let content = window.contentView, let frame = content.superview,
      let hit = frame.hitTest(point)
    else { return false }
    return hit.isDescendant(of: content)
  }

  private static func titleBarDoubleClicked(_ window: NSWindow) {
    // The setting's values; macOS zooms when it has never been set.
    switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
    case "Minimize": window.performMiniaturize(nil)
    case "None": break
    default: window.performZoom(nil)
    }
  }

  private static func titleBarHeight(of window: NSWindow) -> Double {
    if window.styleMask.contains(.fullScreen) { return 0 }
    // The row the buttons are centred in. A unified toolbar's frame reaches
    // further down than that row (its layout rect leaves 66 free for a 52
    // row on macOS 27), and the content beside the buttons lines up with
    // them, not with the bottom of that frame.
    if let button = window.standardWindowButton(.closeButton), let parent = button.superview {
      let frame = parent.convert(button.frame, to: nil)
      return Double(2 * (window.frame.height - frame.midY))
    }
    // With a full size content view the frame is all content; the layout
    // rect is the part of it the title bar leaves free.
    return Double(window.frame.height - window.contentLayoutRect.height)
  }

  private static func windowButtonsEnd(of window: NSWindow) -> Double {
    if window.styleMask.contains(.fullScreen) { return 0 }
    guard let button = window.standardWindowButton(.zoomButton), let parent = button.superview
    else { return 0 }
    return Double(parent.convert(button.frame, to: nil).maxX)
  }
}
