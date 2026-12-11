// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import Cocoa
import FlutterMacOS

/// Seam's menu bar extra (lib/utils/mac_status_item.dart): the glyph as a
/// template image, which the system tints for a light or dark menu bar and
/// while the menu is open, with a dot at its top right while chats are
/// unread. A click opens a menu: Open Seam, New chat, Settings and Quit Seam.
///
/// Dart calls `show` (`labels`: the menu's words, `unread`), `hide` and
/// `setUnread` (a bool). Open Seam and Quit Seam are done here; New chat
/// and Settings bring the window forward and call `action` on Dart with
/// `newChat` or `settings`.
enum MenuBarChannel {
  static let name = "dev.threeonetwo.seam/menu_bar"
  private static var channel: FlutterMethodChannel?
  private static weak var window: NSWindow?
  private static var item: NSStatusItem?
  private static var labels: [String: String] = [:]
  private static var unread = false
  private static let target = MenuTarget()

  static func attach(to messenger: FlutterBinaryMessenger, window: NSWindow) {
    self.window = window
    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "show":
        let arguments = call.arguments as? [String: Any] ?? [:]
        labels = arguments["labels"] as? [String: String] ?? [:]
        unread = arguments["unread"] as? Bool ?? false
        show()
        result(nil)
      case "hide":
        if let item = item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        result(nil)
      case "setUnread":
        unread = call.arguments as? Bool ?? false
        updateButton()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func show() {
    let item = self.item ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    self.item = item
    item.menu = menu()
    updateButton()
  }

  private static func updateButton() {
    guard let button = item?.button else { return }
    let image = NSImage(named: unread ? "MenuBarIconUnread" : "MenuBarIcon")
    image?.isTemplate = true
    button.image = image
    button.toolTip = labels["name"]
    button.setAccessibilityLabel(unread ? labels["unread"] : labels["name"])
  }

  private static func menu() -> NSMenu {
    let menu = NSMenu()
    func add(_ key: String, _ action: Selector) {
      let entry = NSMenuItem(title: labels[key] ?? key, action: action, keyEquivalent: "")
      entry.target = target
      menu.addItem(entry)
    }
    add("open", #selector(MenuTarget.open))
    add("newChat", #selector(MenuTarget.newChat))
    menu.addItem(.separator())
    add("settings", #selector(MenuTarget.settings))
    add("quit", #selector(MenuTarget.quit))
    return menu
  }

  /// Shows the main window, also when it was closed or minimized, and makes
  /// Seam the active app.
  fileprivate static func bringForward() {
    NSApp.activate(ignoringOtherApps: true)
    guard let window = window else { return }
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
  }

  fileprivate static func send(_ action: String) {
    bringForward()
    channel?.invokeMethod("action", arguments: action)
  }
}

private final class MenuTarget: NSObject {
  @objc func open() { MenuBarChannel.bringForward() }
  @objc func newChat() { MenuBarChannel.send("newChat") }
  @objc func settings() { MenuBarChannel.send("settings") }
  @objc func quit() { NSApp.terminate(nil) }
}
