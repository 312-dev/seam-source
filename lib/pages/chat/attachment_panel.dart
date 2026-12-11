// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/klipy_gif_browser.dart';
import 'package:fluffychat/utils/embedded_photo_picker.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// One action of the composer's add button, shown in the [AttachmentPanel]
/// on phones and in the [AttachmentMenu] on desktop.
class AttachmentAction {
  final IconData icon;
  final String label;

  /// A shorter [label] for the panel's narrow cells, when [label] is long.
  final String? shortLabel;
  final VoidCallback onTap;

  /// Why the action cannot be used right now, or null when it can. An
  /// unavailable action is drawn dimmed and still answers a tap, with this
  /// reason in a snackbar (see [ChatController.scheduleFromAttach]).
  final String? unavailableReason;

  /// Whether the action is the one showing below the row: Gallery while
  /// the panel shows the embedded photo picker, GIF while it shows GIFs in
  /// the photos' place. Drawn in the secondary container colour, as a
  /// navigation bar's active indicator.
  final bool selected;

  const AttachmentAction({
    required this.icon,
    required this.label,
    this.shortLabel,
    required this.onTap,
    this.unavailableReason,
    this.selected = false,
  });
}

/// The add button's actions: gallery, GIF, camera, files, location, poll
/// and Schedule message. GIF shows where the build can reach KLIPY
/// ([ChatController.klipySession]): in the panel it shows the GIF picker
/// in place of the photos, and Gallery brings the photos back where the
/// panel has them; in the menu it opens the GIF popover. In the panel,
/// whichever of the two shows below is marked as selected. Camera, for a
/// photo or a video ([ChatController.openCameraChooserAction]), and
/// location show only on phones. Location and poll show only where the composer's room takes
/// them: in a bridged chat, where its `com.beeper.room_features` supports
/// them (see [RoomFeatures]), read on every build. Schedule message shows
/// only where the homeserver can hold a message
/// ([ChatController.canSchedule]); it schedules the typed text, so it is
/// unavailable while the composer is empty or holds staged files.
List<AttachmentAction> attachmentActions(
  BuildContext context,
  ChatController controller,
) {
  final l10n = L10n.of(context);
  final features = RoomFeatures.of(controller.composerRoom);
  final menu = controller.usesAttachMenu(context);
  final gifs = controller.klipySession != null;
  final panelGifs = !menu && controller.attachmentPanelShowsGifs;
  // The panel shows the embedded photo picker: Gallery is the one showing.
  final panelPhotos =
      !menu &&
      controller.showAttachmentPanel &&
      controller.embeddedPickerSupported &&
      !(panelGifs && gifs);
  return [
    AttachmentAction(
      icon: Icons.photo_outlined,
      label: l10n.gallery,
      selected: panelPhotos,
      onTap: panelGifs && controller.embeddedPickerSupported
          ? () => controller.showPanelGifs(false)
          : () => controller.attachFromPanel(
              controller.openGalleryAction,
              media: true,
            ),
    ),
    if (gifs)
      AttachmentAction(
        icon: Icons.gif_box_outlined,
        label: l10n.gif,
        selected: panelGifs,
        onTap: menu
            ? controller.openKlipyPopover
            : () => controller.showPanelGifs(!panelGifs),
      ),
    if (PlatformInfos.isMobile)
      AttachmentAction(
        icon: Icons.photo_camera_outlined,
        label: l10n.camera,
        onTap: () => controller.attachFromPanel(
          controller.openCameraChooserAction,
          media: true,
        ),
      ),
    AttachmentAction(
      icon: Icons.attach_file,
      label: l10n.files,
      onTap: () => controller.attachFromPanel(
        controller.pickFilesToComposer,
        media: true,
      ),
    ),
    if (PlatformInfos.isMobile && features.allowsLocation)
      AttachmentAction(
        icon: Icons.location_on_outlined,
        label: l10n.location,
        onTap: () => controller.attachFromPanel(controller.sendLocationAction),
      ),
    if (features.allowsPolls)
      AttachmentAction(
        icon: Icons.poll_outlined,
        label: l10n.poll,
        onTap: () => controller.attachFromPanel(controller.startPollAction),
      ),
    if (controller.canSchedule)
      AttachmentAction(
        icon: Icons.schedule_send_outlined,
        label: l10n.scheduleMessage,
        shortLabel: l10n.schedule,
        unavailableReason: controller.scheduleUnavailableReason(l10n),
        onTap: () => controller.attachFromPanel(controller.scheduleFromAttach),
      ),
  ];
}

/// The panel the composer's add button opens on phones, in place of the
/// keyboard: the [attachmentActions] as an [AttachmentActionRow], and the
/// panel only as tall as that row.
///
/// Every action here opens a full-screen route, a sheet or a system picker
/// that covers the panel, so the panel stays open underneath. That keeps the
/// composer layout steady while attaching files, which then show up as chips
/// above the input.
///
/// Where the device has the embedded system photo picker
/// ([ChatController.embeddedPickerSupported]) the panel shows it as well:
/// the same row over the newest photos and videos, which are staged as they
/// are picked while the panel stays open for more.
///
/// The GIF action ([ChatController.attachmentPanelShowsGifs]) shows the GIF
/// picker ([KlipyGifBrowser]) in the photos' place, in the same panel, on
/// any phone: where there is no embedded picker the panel takes that form
/// while the GIFs show.
///
/// Where the add button opens the [AttachmentMenu] instead
/// ([ChatController.usesAttachMenu]) the panel stays closed.
class AttachmentPanel extends StatefulWidget {
  final ChatController controller;

  const AttachmentPanel(this.controller, {super.key});

  @override
  State<AttachmentPanel> createState() => _AttachmentPanelState();
}

class _AttachmentPanelState extends State<AttachmentPanel> {
  /// Whether the picker panel is up: open, or still closing.
  bool _pickerUp = false;

  ChatController get controller => widget.controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isOpen =
        controller.showAttachmentPanel && !controller.usesAttachMenu(context);

    // The picker panel opens, moves and closes itself, as it follows the
    // finger frame by frame; the button panel opens and closes here.
    if ((controller.embeddedPickerSupported ||
            controller.attachmentPanelShowsGifs) &&
        !controller.usesAttachMenu(context) &&
        (isOpen || _pickerUp)) {
      _pickerUp = true;
      return _PickerPanel(
        controller,
        open: isOpen,
        onClosed: () {
          if (mounted) setState(() => _pickerUp = false);
        },
      );
    }
    _pickerUp = false;
    return AnimatedSize(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
      alignment: Alignment.topCenter,
      child: !isOpen
          ? const SizedBox(width: double.infinity)
          : Container(
              key: const ValueKey('attachment-panel'),
              clipBehavior: Clip.hardEdge,
              // Keeps the panel clear of the composer above it.
              margin: const EdgeInsets.only(top: 8),
              decoration: const BoxDecoration(
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              width: double.infinity,
              // A Material is needed so the buttons' ink ripples paint above
              // the panel's fill instead of underneath it.
              child: Material(
                color: theme.colorScheme.surfaceContainer,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: AttachmentActionRow(
                      actions: attachmentActions(context, controller),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// The [actions] in one row that scrolls sideways, as the plus panel of
/// Google Messages lays them out: a stadium button over a one-line label in
/// each cell. The cells share the row's width so that four and a half of
/// them show, leaving the fifth to peek past the edge as a sign that the row
/// scrolls, within [minCellWidth] and [maxCellWidth].
class AttachmentActionRow extends StatelessWidget {
  final List<AttachmentAction> actions;

  const AttachmentActionRow({required this.actions, super.key});

  /// The narrowest a cell gets, its label included.
  static const double minCellWidth = 80;

  /// The widest a cell gets, on a wide screen where they all fit.
  static const double maxCellWidth = 100;

  /// The cells that show across the row, the last one in part.
  static const double _cellsShown = 4.4;

  static const double _inset = 16;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final cellWidth = ((constraints.maxWidth - _inset) / _cellsShown).clamp(
        minCellWidth,
        maxCellWidth,
      );
      return SingleChildScrollView(
        key: const ValueKey('attachment-action-row'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(_inset, 0, _inset, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final action in actions)
              SizedBox(
                width: cellWidth,
                child: _AttachmentButton(action: action),
              ),
          ],
        ),
      );
    },
  );
}

/// One action of the [AttachmentActionRow]: a 72 by 56 tonal stadium
/// holding its icon, over its label on one line.
class _AttachmentButton extends StatelessWidget {
  final AttachmentAction action;

  const _AttachmentButton({required this.action});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final available = action.unavailableReason == null;
    // md.comp.*.disabled: content at 38% of on-surface.
    final dim = theme.colorScheme.onSurface.withAlpha(97);
    return Semantics(
      button: true,
      label: action.label,
      hint: action.unavailableReason,
      excludeSemantics: true,
      onTap: action.onTap,
      child: Tooltip(
        message: action.unavailableReason ?? action.label,
        child: InkWell(
          onTap: action.onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Ink(
                  width: 72,
                  height: 56,
                  decoration: ShapeDecoration(
                    color: action.selected
                        ? theme.colorScheme.secondaryContainer
                        : available
                        ? theme.colorScheme.surfaceContainerHighest
                        : theme.colorScheme.onSurface.withAlpha(20),
                    shape: const StadiumBorder(),
                  ),
                  child: Icon(
                    action.icon,
                    size: 24,
                    color: action.selected
                        ? theme.colorScheme.onSecondaryContainer
                        : available
                        ? theme.colorScheme.onSurface
                        : dim,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  action.shortLabel ?? action.label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: available ? theme.colorScheme.onSurfaceVariant : dim,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The add button where [ChatController.usesAttachMenu]: a menu of the
/// [attachmentActions] anchored to the button, in place of the panel, and
/// the GIF popover ([KlipyGifPopover]) its GIF item opens.
class AttachmentMenu extends StatelessWidget {
  final ChatController controller;

  /// Builds the add button, given what a press does.
  final Widget Function(BuildContext context, VoidCallback onPressed) button;

  const AttachmentMenu({
    required this.controller,
    required this.button,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dim = theme.colorScheme.onSurface.withAlpha(97);
    // The chat does not rebuild for typed text, and Schedule message is
    // available only with some: the actions are read again as it changes.
    return ListenableBuilder(
      listenable: controller.sendController,
      builder: (context, _) => _menu(context, dim),
    );
  }

  Widget _menu(BuildContext context, Color dim) {
    return MenuAnchor(
      menuChildren: [
        for (final action in attachmentActions(context, controller))
          Semantics(
            hint: action.unavailableReason,
            child: MenuItemButton(
              leadingIcon: Icon(action.icon),
              onPressed: action.onTap,
              style: action.unavailableReason == null
                  ? null
                  : MenuItemButton.styleFrom(
                      foregroundColor: dim,
                      iconColor: dim,
                    ),
              child: Text(action.label),
            ),
          ),
      ],
      // The GIF popover opens from the menu, anchored to the same button.
      builder: (context, menu, _) => KlipyPopoverAnchor(
        controller: controller,
        child: button(context, () => menu.isOpen ? menu.close() : menu.open()),
      ),
    );
  }
}

/// The Android photo picker's own header, as the attachment panel models
/// it to keep the photos in place while the header grows or shrinks.
abstract final class EmbeddedPickerHeader {
  /// The header the picker grows when told it is expanded and takes away
  /// when told it is not: a Search Google Photos bar over the Photos and
  /// Collections tabs, 151 dp (397 px) on a Pixel 10 Pro. A picker with
  /// another header (the API 36.1 emulator's has the tabs only, 80 dp)
  /// moves its photos by the difference on the way, and still ends where it
  /// would have.
  static const double height = 151;

  /// How far the header has grown, or shrunk, as a share of its height, per
  /// 1/60 s after the picker is told: the mean of a Pixel 10 Pro's tap
  /// expands and collapses, which run alike. The header reaches the screen
  /// one frame behind the panel (measured 6 to 20 ms, median 16, over six
  /// gestures), so the curve starts with that frame at 0.
  static const List<double> curve = [
    0,
    0,
    0.01,
    0.02,
    0.03,
    0.05,
    0.07,
    0.10,
    0.18,
    0.25,
    0.36,
    0.44,
    0.55,
    0.615,
    0.685,
    0.74,
    0.78,
    0.82,
    0.86,
    0.88,
    0.905,
    0.927,
    0.942,
    0.959,
    0.97,
    0.979,
    0.985,
    0.994,
    0.998,
    1,
    1,
  ];

  /// How long the header takes, by [curve].
  static Duration get duration => Duration(
    microseconds: (curve.length - 1) * Duration.microsecondsPerSecond ~/ 60,
  );

  /// The share of its change the header has made [elapsed] after the
  /// picker was told, between the points of [curve].
  static double shareAfter(Duration elapsed) {
    final x = (elapsed.inMicroseconds * 60 / Duration.microsecondsPerSecond)
        .clamp(0.0, curve.length - 1.0);
    final i = x.floor().clamp(0, curve.length - 2);
    return curve[i] + (curve[i + 1] - curve[i]) * (x - i);
  }
}

/// The panel with the embedded system photo picker or the GIF picker: a
/// drag handle, the [AttachmentActionRow], and the picker, the keyboard's
/// height, or when expanded up to the composer, which rides up to the
/// chat's header. The GIFs' search field and chips sit at the top of their
/// picker, so as the row folds they rise into its place and the grid under
/// them rides up with the panel, its top rows the ones shown at rest. A tap
/// in the search field expands the panel as its keyboard comes up; back
/// first puts that keyboard away, then brings the panel to rest, and the
/// typed text stays through both and through a switch to the photos.
/// Expanded, the row folds away and the photos take its room, with a back
/// button at the start of the handle row that brings the panel and the row
/// back; the row folds and unfolds in step with the panel's height between
/// the two.
///
/// The panel follows a vertical drag on the handle or the row while it
/// lasts, as a bottom sheet does, between closed and expanded. Let go, it
/// settles with a spring: on the height nearest where it was let go, or,
/// flung, expanded when flung up, and when flung down back to its height
/// from expanded or closed from its height. A tap on the handle expands it
/// or brings it back. On Android a drag on the picker does the same once
/// the picker hands it over: collapsed, it hands over every vertical drag,
/// as its grid scrolls only when expanded; expanded, a drag down from the
/// top of its grid. The GIF grid hands its drags over the same way, on any
/// phone.
class _PickerPanel extends StatefulWidget {
  final ChatController controller;

  /// Whether the panel is open; set false, it closes and calls [onClosed].
  final bool open;
  final VoidCallback onClosed;

  const _PickerPanel(
    this.controller, {
    required this.open,
    required this.onClosed,
  });

  /// The panel's height at rest, about the on-screen keyboard's.
  static const double height = 360;

  /// What the expanded panel leaves the composer under the chat's header
  /// before the composer has been laid out: one with a row of staged tiles
  /// over it.
  static const double composerRoom = 184;

  /// How long the photos and the GIFs take to cross-dissolve.
  static const crossDissolve = Duration(milliseconds: 200);

  /// How fast a drag must be moving when let go to count as a fling, in
  /// logical pixels a second.
  static const double flingVelocity = 300;

  /// The spring the panel settles with once let go: critically damped, so
  /// it comes to rest without overshooting, in about a quarter second.
  static final SpringDescription settleSpring =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 600);

  @override
  State<_PickerPanel> createState() => _PickerPanelState();
}

class _PickerPanelState extends State<_PickerPanel>
    with TickerProviderStateMixin {
  /// Opens and closes the panel: it is revealed from its top down, laid out
  /// at its full height all along so the picker opens at its size.
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: FluffyThemes.animationDuration,
  )..forward();

  late final Animation<double> _revealed = CurvedAnimation(
    parent: _reveal,
    curve: FluffyThemes.animationCurve,
  );

  /// The panel's height above the bottom inset while it is dragged or
  /// settling; at rest it is [_anchor] of [_expandedShown].
  late final AnimationController _height = AnimationController.unbounded(
    vsync: this,
  )..addListener(() => setState(() {}));

  bool _dragging = false;

  /// Whether the height comes from [_height]: from a drag until it has
  /// settled, and while a panel let go to close closes from there.
  bool _tracking = false;

  /// Whether the panel shows, or is settling on, its expanded height.
  late bool _expandedShown = controller.attachmentPanelExpanded;

  /// Whether the drag being followed started on the expanded height.
  bool _dragFromExpanded = false;

  double _rest = _PickerPanel.height;
  double _expanded = _PickerPanel.height;

  /// Whether the panel was expanded when last built.
  bool _wasExpanded = false;

  /// Whether the GIF picker has shown since the panel opened, which keeps
  /// it built from then on: set the frame after it is first built, at no
  /// opacity, so it fades in from there.
  bool _gifsBuilt = false;

  /// The back button: puts the GIF search's keyboard away first, keeping
  /// what was typed, then brings the panel back to rest.
  void _back() {
    final focus = controller.klipySession?.focus;
    if (focus != null && focus.hasFocus) {
      focus.unfocus();
      return;
    }
    controller.toggleAttachmentPanelExpanded();
  }

  ChatController get controller => widget.controller;

  double _anchor(bool expanded) => expanded ? _expanded : _rest;

  /// Time since the picker was last told it is expanded or collapsed.
  late final AnimationController _header = AnimationController(
    vsync: this,
    duration: EmbeddedPickerHeader.duration,
    value: 1,
  )..addListener(() => setState(() {}));

  /// The header height the model starts from and goes to.
  double _headerFrom = 0;
  double _headerTo = 0;

  /// The header height the picker is drawing now, by
  /// [EmbeddedPickerHeader.curve].
  double get _modelHeader =>
      _headerFrom +
      (_headerTo - _headerFrom) *
          EmbeddedPickerHeader.shareAfter(
            EmbeddedPickerHeader.duration * _header.value,
          );

  /// What the panel last told the picker: whether it is expanded.
  bool _pickerExpanded = false;

  /// Whether the drag being followed has picked its direction yet.
  bool _dragDirected = false;

  final GlobalKey _rowKey = GlobalKey();

  /// The action row's height as last laid out, before it first is: about
  /// its height at the default text size.
  double _rowHeight = 103;

  /// Tells the picker whether it is expanded the moment the panel starts
  /// that way, and starts the model of its header from where it is.
  void _tellPicker(bool expanded) {
    if (_pickerExpanded == expanded) return;
    _pickerExpanded = expanded;
    _headerFrom = _modelHeader;
    _headerTo = expanded ? EmbeddedPickerHeader.height : 0;
    unawaited(controller.embeddedPicker.setExpanded(expanded));
    _header.forward(from: 0);
  }

  /// The room between the handle and the photo picker. The photos sit
  /// where the row's room plus the full header would put them at this
  /// height, whatever the header is drawing, so they keep their place while
  /// the header grows or shrinks. A panel that rises slower than the
  /// header grows runs out of that room, and the header then takes the rest
  /// from the photos, up to its height less the row's.
  double _stillGap(double rowShown) => max(
    0.0,
    rowShown * _rowHeight +
        EmbeddedPickerHeader.height * (1 - rowShown) -
        _modelHeader,
  );

  @override
  void didUpdateWidget(_PickerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open == oldWidget.open) return;
    if (widget.open) {
      _reveal.forward();
    } else {
      _dragging = false;
      _height.stop();
      _reveal.reverse().then((_) => widget.onClosed());
    }
  }

  @override
  void initState() {
    super.initState();
    // A tile staged or let go changes the room the expanded panel has.
    controller.composerHeight.addListener(_onComposerResized);
    controller.embeddedPicker.onNewView = _onNewPicker;
  }

  /// A new picker, as the panel opens or the picker comes back after a
  /// dialog or the GIFs, starts collapsed with no header: the model of its
  /// header starts over from there, and an expanded panel tells it at once.
  void _onNewPicker() {
    void restart() {
      if (!mounted) return;
      _pickerExpanded = false;
      _headerFrom = 0;
      _headerTo = 0;
      _header.value = 1;
      if (_expandedShown) _tellPicker(true);
    }

    // A view connected while the tree builds waits for the frame's end.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => restart());
    } else {
      restart();
    }
  }

  void _onComposerResized() => setState(() {});

  @override
  void dispose() {
    controller.composerHeight.removeListener(_onComposerResized);
    if (controller.embeddedPicker.onNewView == _onNewPicker) {
      controller.embeddedPicker.onNewView = null;
    }
    _reveal.dispose();
    _height.dispose();
    _header.dispose();
    super.dispose();
  }

  void _onDragStart(DragStartDetails details) {
    if (!widget.open) return;
    if (!_tracking) _height.value = _anchor(_expandedShown);
    _height.stop();
    _tracking = true;
    _dragging = true;
    _dragDirected = false;
    _dragFromExpanded = _expandedShown;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    if (!_dragDirected && details.delta.dy != 0) {
      // Up from rest tells the picker it is expanded, down from expanded
      // that it is not, as soon as the drag shows its way.
      _dragDirected = true;
      if (details.delta.dy < 0 && !_expandedShown) _tellPicker(true);
      if (details.delta.dy > 0 && _expandedShown) _tellPicker(false);
    }
    _height.value = (_height.value - details.delta.dy).clamp(0.0, _expanded);
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    // Positive is down, the panel shrinking.
    final velocity = details.primaryVelocity ?? 0;
    final height = _height.value;
    // Where the panel goes: expanded, its height, or closed (null).
    final bool? expand;
    if (velocity.abs() >= _PickerPanel.flingVelocity) {
      expand = velocity < 0 ? true : (_dragFromExpanded ? false : null);
    } else {
      final toClosed = height;
      final toRest = (height - _rest).abs();
      final toExpanded = (height - _expanded).abs();
      expand = toClosed < toRest && toClosed < toExpanded
          ? null
          : toExpanded < toRest;
    }
    if (expand == null) {
      // Closes from where it was let go: the height stays on [_height].
      controller.closeAttachmentPanel();
      return;
    }
    _settle(expand, velocity: -velocity);
  }

  void _onDragCancel() {
    if (_dragging) _settle(_expandedShown);
  }

  /// Settles the panel on its expanded height or its height at rest, from
  /// where it is, moving at [velocity] (positive is up).
  void _settle(bool expand, {double velocity = 0}) {
    _dragging = false;
    if (!_tracking) _height.value = _anchor(_expandedShown);
    // A tap on the handle or its back button, back, or a drag let go the
    // other way from where it started; a drag that keeps its way told the
    // picker as it began.
    _tellPicker(expand);
    _expandedShown = expand;
    if (controller.attachmentPanelExpanded != expand) {
      controller.toggleAttachmentPanelExpanded();
    }
    _tracking = true;
    _height
        .animateWith(
          SpringSimulation(
            _PickerPanel.settleSpring,
            _height.value,
            _anchor(expand),
            velocity,
            tolerance: const Tolerance(distance: 0.5, velocity: 10),
          ),
        )
        .then((_) {
          if (mounted && !_dragging) setState(() => _tracking = false);
        });
  }

  Widget _swipeable(Widget child) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    // From where the finger went down, so the panel takes in the distance
    // the drag travels before it counts and stays under the finger.
    dragStartBehavior: DragStartBehavior.down,
    onVerticalDragStart: _onDragStart,
    onVerticalDragUpdate: _onDragUpdate,
    onVerticalDragEnd: _onDragEnd,
    onVerticalDragCancel: _onDragCancel,
    child: child,
  );

  /// The handle row's height: 24 at rest, and 48 once the action row has
  /// folded away, to hold the back button's target.
  static double _handleRow(double rowShown) => 24 + 24 * (1 - rowShown);

  /// Android's picker, laid out at the height its room has with the panel
  /// expanded however far the panel is, and clipped to the room it has now,
  /// from the top. Every size the picker's view is given makes the picker,
  /// in its own process, lay out its window and its photos again, which
  /// runs out its frames while it also animates its header. At one size,
  /// a moving panel only moves it. It shows, and takes touches, only in the
  /// room it has; the rest runs on below the panel's bottom edge.
  Widget _steadyPicker(Widget picker, double expandedRoom) {
    if (!PlatformInfos.isAndroid) return picker;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Laid out taller only for a room grown past the expanded one by a
        // whole pixel or more, so rounding never changes the size.
        final room = constraints.maxHeight;
        final height = room >= expandedRoom + 1 ? room : expandedRoom;
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topCenter,
            minHeight: height,
            maxHeight: height,
            child: picker,
          ),
        );
      },
    );
  }

  /// The drags the expanded GIF grid hands over, as the photo picker hands
  /// over its own on Android: one that sets off down from the top of the
  /// grid. It is wrapped around the grid's contents, inside its scroll view,
  /// so it sees the drag first and takes it before the grid scrolls; a drag
  /// that sets off up, or starts on a grid scrolled down, it leaves to the
  /// grid. Once taken, the drag moves the panel either way until let go.
  Widget _gridPulls(
    Widget contents,
    bool Function() atTop,
  ) => RawGestureDetector(
    behavior: HitTestBehavior.translucent,
    gestures: {
      _PullDownDragGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<_PullDownDragGestureRecognizer>(
            () => _PullDownDragGestureRecognizer(
              canStart: () => controller.attachmentPanelExpanded && atTop(),
            ),
            (recognizer) => recognizer
              ..dragStartBehavior = DragStartBehavior.down
              ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
              ..onStart = _onDragStart
              ..onUpdate = _onDragUpdate
              ..onEnd = _onDragEnd
              ..onCancel = _onDragCancel,
          ),
    },
    child: contents,
  );

  /// The swipes the picker hands over, on Android. iOS's inline picker
  /// scrolls with the drags the app passes it, so there the panel takes
  /// none from it.
  Widget _pickerSwipes(Widget picker) =>
      PlatformInfos.isAndroid ? _swipeable(picker) : picker;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final expanded = controller.attachmentPanelExpanded;
    // Expanded, the panel runs up to the composer, and the composer to the
    // header, as the system picker and Messages' gallery run up to the
    // status bar: the composer stays in view to show the picks staged in it.
    // The chat's body runs behind its header, so the top padding here is
    // where the header ends, pinned messages and banners under it included.
    // The margins are the composer's above it (the chat's
    // bottomSheetPadding) and the panel's own.
    // The keyboard the GIF search brings up takes its height off the
    // bottom: the chat's Scaffold shrinks its body for it, and hides it
    // from the body's MediaQuery, so it is read from the view.
    final media = MediaQuery.of(context);
    final keyboard = MediaQueryData.fromView(
      View.of(context),
    ).viewInsets.bottom;
    final inset = media.padding.bottom;
    final composerMargin = FluffyThemes.isColumnMode(context) ? 16.0 : 8.0;
    final expandedHeight =
        media.size.height -
        media.padding.top -
        keyboard -
        inset -
        composerMargin -
        (controller.composerHeight.value ?? _PickerPanel.composerRoom) -
        8;
    _rest = keyboard > 0
        ? max(0.0, min(_PickerPanel.height, expandedHeight))
        : _PickerPanel.height;
    _expanded = max(expandedHeight, _rest);
    final session = controller.klipySession;
    final gifs = controller.attachmentPanelShowsGifs && session != null;
    // Whether the panel shows Android's photo picker, which grows a header
    // of its own when expanded. iOS's picker draws none.
    final photos =
        PlatformInfos.isAndroid && controller.embeddedPickerSupported && !gifs;
    // Built at nothing first, then faded in, the first time the GIFs show.
    if (gifs && !_gifsBuilt) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _gifsBuilt = true);
      });
    }
    // Back to rest, by the handle, the back button or a drag, or away from
    // the GIFs: the search's keyboard goes, its text stays.
    if (((_wasExpanded && !expanded) || !gifs) &&
        (session?.focus.hasFocus ?? false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (session != null && session.focus.hasFocus) session.focus.unfocus();
      });
    }
    _wasExpanded = expanded;
    // Expanded or brought back from outside a drag (a tap on the handle):
    // the panel settles on the new height.
    if (widget.open && !_dragging && expanded != _expandedShown) {
      final target = expanded;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.open && !_dragging && _expandedShown != target) {
          _settle(target);
        }
      });
    }
    // Never past the expanded height: a fling up settles there instead of
    // passing it and coming back, which would bounce the panel's top.
    final body = min(
      _tracking ? _height.value : _anchor(_expandedShown),
      _expanded,
    );
    // How much of the action row shows: all of it at rest and below, none
    // expanded, and in between in step with the panel's height, so it
    // folds as a drag raises the panel and unfolds as one brings it back
    // down, a drag the photo or GIF grid hands over included.
    final rowShown = _expanded > _rest
        ? ((_expanded - body) / (_expanded - _rest)).clamp(0.0, 1.0)
        : 1.0;
    // The row's own height, read once it is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final rowSize = _rowKey.currentContext?.size;
      if (!mounted || rowSize == null || rowSize.height <= 0) return;
      if (rowSize.height != _rowHeight) {
        setState(() => _rowHeight = rowSize.height);
      }
    });
    // Laid out no shorter than at rest, so a panel dragged down slides
    // down whole, and shown from its top down to [body].
    final laidOut = max(body, _rest) + inset;
    final panel = Container(
      key: const ValueKey('attachment-picker-panel'),
      clipBehavior: Clip.hardEdge,
      margin: const EdgeInsets.only(top: 8),
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      width: double.infinity,
      // Runs on behind the gesture bar or navigation buttons, and the photos
      // with it, as under a keyboard: the system draws its handle or buttons
      // over them and keeps the swipe up for itself.
      height: laidOut,
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        child: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              _swipeable(
                Column(
                  children: [
                    // The handle row ([_handleRow]).
                    SizedBox(
                      height: _handleRow(rowShown),
                      child: Stack(
                        children: [
                          // md.comp.sheet.bottom.docked.drag-handle: 32 by
                          // 4. It takes a tap with no ink, which would light
                          // up the whole strip across the panel while
                          // pressed.
                          Positioned.fill(
                            child: Semantics(
                              button: true,
                              label: expanded ? l10n.showLess : l10n.showMore,
                              excludeSemantics: true,
                              onTap: controller.toggleAttachmentPanelExpanded,
                              child: GestureDetector(
                                key: const ValueKey('attachment-panel-handle'),
                                behavior: HitTestBehavior.opaque,
                                onTap: controller.toggleAttachmentPanelExpanded,
                                child: Center(
                                  child: Container(
                                    width: 32,
                                    height: 4,
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.onSurfaceVariant
                                          .withAlpha(102),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // Back, once the row has folded away: the panel
                          // back to rest, row and all, as a drag down does.
                          // As an app bar's leading button:
                          // md.comp.app-bar.leading-space (4) and
                          // leading-icon.color (on-surface), a standard
                          // md.comp.icon-button.small (40 container, 24
                          // icon) in a 48 target.
                          if (rowShown < 1)
                            PositionedDirectional(
                              start: 4,
                              top: 0,
                              bottom: 0,
                              child: IgnorePointer(
                                ignoring: rowShown > 0,
                                child: Opacity(
                                  opacity: 1 - rowShown,
                                  child: Center(
                                    child: IconButton(
                                      key: const ValueKey(
                                        'attachment-panel-back',
                                      ),
                                      tooltip: MaterialLocalizations.of(
                                        context,
                                      ).backButtonTooltip,
                                      color: theme.colorScheme.onSurface,
                                      iconSize: 24,
                                      style: IconButton.styleFrom(
                                        minimumSize: const Size.square(40),
                                        tapTargetSize:
                                            MaterialTapTargetSize.padded,
                                      ),
                                      icon: const Icon(Icons.arrow_back),
                                      onPressed: _back,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    // Folds away from its bottom edge as the panel rises to
                    // its expanded height, its height and opacity in step,
                    // and the photos take its room.
                    IgnorePointer(
                      ignoring: rowShown == 0,
                      child: ExcludeSemantics(
                        excluding: rowShown == 0,
                        child: ClipRect(
                          key: const ValueKey('attachment-panel-row'),
                          child: Align(
                            alignment: Alignment.topCenter,
                            // Over the photo picker, the room between the
                            // handle and the picker gives up what the
                            // picker's own header takes, and takes back what
                            // it lets go, so the photos keep their place both
                            // ways. Over the GIFs it is the row's share.
                            heightFactor: photos
                                ? _stillGap(rowShown) / _rowHeight
                                : rowShown,
                            child: Opacity(
                              opacity: rowShown,
                              child: AttachmentActionRow(
                                key: _rowKey,
                                actions: attachmentActions(context, controller),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // The picker draws, and takes touches, above the whole
                    // app window: under a dialog or sheet over the chat it
                    // would cover them. It is taken down meanwhile, and
                    // opens again with its picks once the chat is on top.
                    // It is taken down too while the panel closes, which
                    // leaves it empty, as the picker would draw over what
                    // the closing panel uncovers, and while the GIFs show,
                    // as it cannot be faded under them.
                    if (controller.embeddedPickerSupported &&
                        !gifs &&
                        widget.open &&
                        (ModalRoute.of(context)?.isCurrent ?? true))
                      _pickerSwipes(
                        _steadyPicker(
                          EmbeddedPhotoPickerView(
                            controller: controller.embeddedPicker,
                            preselected: controller.embeddedPickKeys,
                            dark: theme.brightness == Brightness.dark,
                            accent: theme.colorScheme.primary,
                          ),
                          // Expanded: the panel's whole height under the
                          // handle row, the action row folded away.
                          _expanded + inset - _handleRow(0),
                        ),
                      ),
                    // The GIF picker, kept built once shown so its search
                    // field stays one element, with its text, caret and
                    // focus, while the panel moves and the photos come and
                    // go; it fades in and out over them.
                    if (session != null && (gifs || _gifsBuilt))
                      IgnorePointer(
                        ignoring: !gifs,
                        child: ExcludeSemantics(
                          excluding: !gifs,
                          child: AnimatedOpacity(
                            key: const ValueKey('klipy-panel-layer'),
                            opacity: gifs && _gifsBuilt ? 1 : 0,
                            duration: _PickerPanel.crossDissolve,
                            curve: Curves.easeInOut,
                            child: KlipyGifBrowser(
                              controller: controller,
                              session: session,
                              fill: theme.colorScheme.surfaceContainerHighest,
                              // At rest the grid shows its top rows and a
                              // drag on it moves the panel, as the photo
                              // picker's does; expanded, it scrolls, and a
                              // drag down from its top moves the panel.
                              scrolls: expanded,
                              onFieldTap: () {
                                if (!controller.attachmentPanelExpanded) {
                                  controller.toggleAttachmentPanelExpanded();
                                }
                              },
                              headerWrapper: _swipeable,
                              gridWrapper: expanded ? null : _swipeable,
                              pullWrapper: _gridPulls,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return AnimatedBuilder(
      animation: _revealed,
      // The 8 above the panel is its margin, shown with it.
      builder: (context, child) => ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: ((body + inset + 8) * _revealed.value / (laidOut + 8))
              .clamp(0.0, 1.0),
          child: child,
        ),
      ),
      child: panel,
    );
  }
}

/// A vertical drag that counts only once it has gone the touch slop down,
/// and only from a pointer that went down while [canStart] held. One that
/// goes the slop up first is left to the scroll view under it.
class _PullDownDragGestureRecognizer extends VerticalDragGestureRecognizer {
  final bool Function() canStart;

  _PullDownDragGestureRecognizer({required this.canStart});

  @override
  bool isPointerAllowed(PointerEvent event) =>
      canStart() && super.isPointerAllowed(event);

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) => globalDistanceMoved > computeHitSlop(pointerDeviceKind, gestureSettings);
}
