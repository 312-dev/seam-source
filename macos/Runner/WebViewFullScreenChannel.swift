// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import Cocoa
import FlutterMacOS
import WebKit
import webview_flutter_wkwebview

/// Element full screen for the web views of lib/widgets/inline_embed_player.dart.
///
/// WebKit ships with `WKPreferences.isElementFullscreenEnabled` off, and
/// webview_flutter_wkwebview has no setting for it. While it is off a page
/// has no Fullscreen API at all (`Element.requestFullscreen` is undefined),
/// so YouTube's full-screen button falls back to the video's
/// `webkitEnterFullscreen`, which WebKit refuses with an InvalidStateError,
/// and the click does nothing. With it on, the player calls
/// `requestFullscreen` and WebKit takes the player into a full-screen window
/// of its own until Escape or the player's button.
///
/// `enable` (the web view's identifier from `WebKitWebViewController
/// .webViewIdentifier`) turns it on for that web view and answers whether it
/// could: false on macOS before 12.3, or for an identifier the plugin does
/// not know, and the player then loads without its full-screen button.
enum WebViewFullScreenChannel {
  static let name = "chat.fluffy.fluffychat/web_view_full_screen"
  private static var channel: FlutterMethodChannel?

  static func attach(to controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: name, binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak controller] call, result in
      guard call.method == "enable" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let identifier = (call.arguments as? NSNumber)?.int64Value else {
        result(FlutterError(code: "bad_args", message: "Expected an int.", details: nil))
        return
      }
      guard #available(macOS 12.3, *), let controller = controller,
        let webView = FWFWebViewFlutterWKWebViewExternalAPI.webView(
          forIdentifier: identifier, withPluginRegistry: controller)
      else {
        result(false)
        return
      }
      webView.configuration.preferences.isElementFullscreenEnabled = true
      result(true)
    }
    self.channel = channel
  }
}
