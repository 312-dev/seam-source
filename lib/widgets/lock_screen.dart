// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/device_lock.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/windows_shell.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import 'package:material_ui/material_ui.dart';

/// What covers the app while it is locked: the glyph, "Seam is locked", a
/// line saying what the device will ask for, and one button that asks the
/// device's own lock ([DeviceLock]), named for it ([DeviceLockStatus]).
///
/// The device is asked without a click as the screen shows and each time
/// the app comes back from being hidden, but only while a face or
/// fingerprint can be used ([DeviceLockStatus.autoPrompt]): a password or
/// PIN sheet that opens by itself is in the way. A cancelled prompt leaves
/// the button and a quiet line, with no wait before the next try. What the
/// device offers is read again on every resume, as closing a Mac's lid
/// takes Touch ID away.
///
/// Where the app draws its own title bar (Windows), the window's buttons
/// stay usable above the lock screen.
class LockScreen extends StatelessWidget {
  final DeviceLock deviceLock;

  /// What a passed device lock does: the app lock's [AppLock.unlock], or,
  /// before the app has loaded, the start's own gate (`hardware_key_gate.dart`).
  final VoidCallback? onUnlocked;

  const LockScreen({required this.deviceLock, this.onUnlocked, super.key});

  // The lock screen sits above the app's navigator, so it brings its own
  // overlay for the window buttons' tooltips. An overlay builds its first
  // entries once, so the state lives in the entry's own widget.
  @override
  Widget build(BuildContext context) => Overlay(
    initialEntries: [
      OverlayEntry(
        builder: (context) => _LockScreenBody(deviceLock, onUnlocked),
      ),
    ],
  );
}

enum _Line { none, cancelled, failed }

class _LockScreenBody extends StatefulWidget {
  final DeviceLock deviceLock;
  final VoidCallback? onUnlocked;

  const _LockScreenBody(this.deviceLock, this.onUnlocked);

  @override
  State<_LockScreenBody> createState() => _LockScreenBodyState();
}

class _LockScreenBodyState extends State<_LockScreenBody>
    with WidgetsBindingObserver {
  DeviceLockStatus? _status;
  bool _prompting = false;
  _Line _line = _Line.none;

  /// Whether the app has been hidden since the last prompt, so the next
  /// resume may ask the device. A prompt itself makes the app inactive, and
  /// on Android a PIN or pattern screen hides it, so neither counts.
  bool _wasHidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    final hidden =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    _wasHidden = hidden;
    _refresh(autoPrompt: !hidden);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        if (!_prompting) _wasHidden = true;
      case AppLifecycleState.resumed:
        final comingBack = _wasHidden;
        _wasHidden = false;
        _refresh(autoPrompt: comingBack);
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Reads what the device offers, then asks it if [autoPrompt] and a face
  /// or fingerprint is usable.
  Future<void> _refresh({bool autoPrompt = false}) async {
    final status = await widget.deviceLock.status();
    if (!mounted) return;
    if (status != _status) setState(() => _status = status);
    if (autoPrompt && status.autoPrompt && !_prompting) await _unlock();
  }

  Future<void> _unlock() async {
    if (_prompting) return;
    final l10n = L10n.of(context);
    setState(() {
      _prompting = true;
      _line = _Line.none;
    });
    final result = await widget.deviceLock.authenticate(
      PlatformInfos.isMacOS ? l10n.deviceLockReasonMac : l10n.deviceLockReason,
    );
    if (!mounted) return;
    if (result == DeviceLockResult.unlocked) {
      (widget.onUnlocked ?? AppLock.of(context).unlock)();
      return;
    }
    setState(() {
      _prompting = false;
      _line = result == DeviceLockResult.cancelled
          ? _Line.cancelled
          : _Line.failed;
    });
    unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = L10n.of(context);
    final status = _status;
    // Buttons: Small (40 high, 20 icon, 16 sides) on the desktop, Medium
    // (56 high, 24 icon, 24 sides) on a phone, md.comp.button.*.
    final medium = PlatformInfos.isMobile;
    final style = FilledButton.styleFrom(
      minimumSize: Size(0, medium ? 56 : 40),
      padding: EdgeInsets.symmetric(horizontal: medium ? 24 : 16),
      iconSize: medium ? 24 : 20,
      textStyle: medium ? theme.textTheme.titleMedium : null,
    );
    final lineStyle = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final line = switch (_line) {
      _Line.none => null,
      _Line.cancelled => l10n.unlockCancelled,
      _Line.failed => l10n.unlockFailed,
    };
    final content = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/seam/seam_glyph.png',
                width: 72,
                height: 72,
                color: scheme.primary,
                filterQuality: FilterQuality.medium,
              ),
              const SizedBox(height: 24),
              Text(
                l10n.seamIsLocked,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: scheme.onSurface,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                status?.body(l10n) ?? '',
                style: lineStyle,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: medium ? double.infinity : null,
                child: FilledButton.icon(
                  autofocus: true,
                  style: style,
                  onPressed: status == null || _prompting ? null : _unlock,
                  icon: _prompting
                      ? SizedBox.square(
                          dimension: medium ? 20 : 16,
                          child: const CircularProgressIndicator(
                            strokeWidth: 2,
                          ),
                        )
                      : Icon(status?.icon ?? Icons.lock_outlined),
                  label: Text(
                    status == null
                        ? l10n.unlock
                        : _prompting
                        ? status.waiting(l10n)
                        : status.button(l10n),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              // Keeps its height in every state, so the button does not
              // move when the line appears.
              SizedBox(
                height: 20,
                child: line == null
                    ? null
                    : Text(line, style: lineStyle, textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
      ),
    );
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: content),
          if (WindowsChrome.drawsTitleBar)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: WindowsChrome.height,
              child: Row(
                children: [
                  if (WindowsChrome.startButtonsWidth > 0)
                    const WindowButtons(atStart: true),
                  const Expanded(
                    child: WindowMoveArea(child: SizedBox.expand()),
                  ),
                  const WindowButtons(),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
