// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/emoji_popover.dart';
import 'package:fluffychat/utils/klipy/klipy_client.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' show Logs;

import 'chat.dart';

/// What the GIF picker keeps while the chat is open: the search field's
/// one [controller] and [focus], so its text, caret and focus outlast the
/// panel expanding, going back and switching to the photos and back, and
/// the GIFs shown for it.
///
/// With the field empty it shows KLIPY's Trending GIFs, with its
/// categories as chips; with text, 250 ms after the last keystroke, the
/// GIFs KLIPY finds for it, with searches like it as chips. Pages come in
/// as the grid nears its end ([loadMore]).
class KlipyGifSession extends ChangeNotifier {
  final KlipyClient client;

  KlipyGifSession(this.client) {
    controller.addListener(_onText);
  }

  final controller = TextEditingController();
  final focus = FocusNode(debugLabel: 'klipy search');

  /// How long the field waits after a keystroke before it searches.
  static const debounce = Duration(milliseconds: 250);

  /// What the shown GIFs are for: empty for Trending.
  String get query => _query;
  String _query = '';

  final List<KlipyGif> gifs = [];
  List<KlipyCategory> categories = const [];

  /// Searches like [query], for its chips.
  List<String> suggestions = const [];

  bool get loading => _loading;
  bool _loading = false;

  /// Whether KLIPY has more GIFs for [query] than [gifs].
  bool get hasMore => _hasMore;
  bool _hasMore = true;

  /// The last request's failure, until a request succeeds.
  KlipyException? get error => _error;
  KlipyException? _error;

  int _page = 0;

  /// Bumped for every new [query]: an answer for an older one is dropped.
  int _generation = 0;

  Timer? _debounce;
  bool _started = false;
  bool _disposed = false;

  /// Loads Trending and the categories, the first time the picker shows.
  void start() {
    if (_started) return;
    _started = true;
    unawaited(_loadCategories());
    unawaited(loadMore());
  }

  Future<void> _loadCategories() async {
    try {
      final loaded = await client.categories();
      if (_disposed) return;
      categories = loaded;
      notifyListeners();
    } on KlipyException catch (e) {
      Logs().w('Unable to load the KLIPY categories', e);
    }
  }

  void _onText() {
    final text = controller.text.trim();
    _debounce?.cancel();
    if (text == _query) return;
    _debounce = Timer(debounce, () => _search(text));
  }

  /// Shows [text]'s GIFs at once, typed into the field, as a chip does.
  void searchFor(String text) {
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _debounce?.cancel();
    _search(text.trim());
  }

  /// Back to Trending, the field emptied.
  void clear() => searchFor('');

  void _search(String text) {
    if (_disposed || text == _query) return;
    _query = text;
    _generation++;
    gifs.clear();
    suggestions = const [];
    _page = 0;
    _hasMore = true;
    _loading = false;
    _error = null;
    notifyListeners();
    unawaited(loadMore());
    if (text.isNotEmpty) unawaited(_loadSuggestions(text, _generation));
  }

  Future<void> _loadSuggestions(String text, int generation) async {
    try {
      final loaded = await client.suggestions(text);
      if (_disposed || generation != _generation) return;
      suggestions = loaded;
      notifyListeners();
    } on KlipyException catch (e) {
      Logs().w('Unable to load KLIPY search suggestions', e);
    }
  }

  /// Loads the next page for [query], unless one is loading or there is
  /// none. After a failure it tries again.
  Future<void> loadMore() async {
    if (_disposed || _loading || !_hasMore) return;
    final generation = _generation;
    final page = _page + 1;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final result = _query.isEmpty
          ? await client.trending(page: page)
          : await client.search(_query, page: page);
      if (_disposed || generation != _generation) return;
      gifs.addAll(result.gifs);
      _page = page;
      _hasMore = result.hasNext && result.gifs.isNotEmpty;
    } on KlipyException catch (e) {
      if (_disposed || generation != _generation) return;
      Logs().w('Unable to load GIFs from KLIPY', e);
      _error = e;
    } finally {
      if (!_disposed && generation == _generation) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    controller.removeListener(_onText);
    controller.dispose();
    focus.dispose();
    super.dispose();
  }
}

/// KLIPY's search field: an M3 search bar (md.comp.search-bar.container.
/// height 56, full corners, body-large input) holding the session's one
/// text field, with the placeholder "Search KLIPY" that KLIPY's
/// attribution guide requires and its "Powered by KLIPY" mark at the
/// trailing end, as the guide's search bar shows it.
class KlipySearchBar extends StatelessWidget {
  final KlipyGifSession session;
  final Color fill;

  /// A tap in the field, which the panel answers by expanding.
  final VoidCallback? onTap;

  const KlipySearchBar({
    required this.session,
    required this.fill,
    this.onTap,
    super.key,
  });

  static const fieldKey = ValueKey('klipy-search-field');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = L10n.of(context);
    final dark = theme.brightness == Brightness.dark;
    return ListenableBuilder(
      listenable: session.controller,
      builder: (context, field) {
        final typed = session.controller.text.isNotEmpty;
        return Container(
          height: 56,
          decoration: ShapeDecoration(
            color: fill,
            shape: const StadiumBorder(),
          ),
          padding: EdgeInsetsDirectional.only(start: 16, end: typed ? 4 : 20),
          child: Row(
            children: [
              Icon(Icons.search, size: 24, color: scheme.onSurfaceVariant),
              const SizedBox(width: 16),
              Expanded(child: field!),
              const SizedBox(width: 12),
              Semantics(
                label: l10n.poweredByKlipy,
                image: true,
                excludeSemantics: true,
                child: Image.asset(
                  dark
                      ? 'assets/klipy/powered_by_klipy_white.png'
                      : 'assets/klipy/powered_by_klipy_gray.png',
                  height: 16,
                  filterQuality: FilterQuality.medium,
                ),
              ),
              if (typed)
                IconButton(
                  key: const ValueKey('klipy-search-clear'),
                  onPressed: session.clear,
                  tooltip: l10n.clear,
                  icon: Icon(Icons.close, color: scheme.onSurfaceVariant),
                ),
            ],
          ),
        );
      },
      child: TextField(
        key: fieldKey,
        controller: session.controller,
        focusNode: session.focus,
        onTap: onTap,
        textInputAction: TextInputAction.search,
        onSubmitted: session.searchFor,
        cursorColor: scheme.primary,
        style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurface),
        decoration: InputDecoration.collapsed(
          hintText: l10n.searchKlipy,
          hintStyle: theme.textTheme.bodyLarge?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Trending and KLIPY's categories, or with a search typed, searches like
/// it: filter chips in a row that scrolls sideways.
class KlipyChips extends StatelessWidget {
  final KlipyGifSession session;

  const KlipyChips({required this.session, super.key});

  static const rowKey = ValueKey('klipy-chips');

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final searching = session.query.isNotEmpty;
    final chips = <(String, String, bool)>[
      if (!searching) ...[
        (l10n.gifsTrending, '', true),
        for (final category in session.categories)
          (category.name, category.query, false),
      ] else
        for (final term in session.suggestions) (term, term, false),
    ];
    Widget chip(String label, String query, bool selected) => FilterChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onSelected: (_) => session.searchFor(query),
    );
    return SingleChildScrollView(
      key: rowKey,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          for (final (i, (label, query, selected)) in chips.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            chip(_display(label), query, selected),
          ],
          // With no chips yet (suggestions still loading) the row keeps a
          // chip's height, so the grid under it does not jump.
          if (chips.isEmpty)
            Visibility.maintain(visible: false, child: chip(' ', '', false)),
        ],
      ),
    );
  }

  /// KLIPY names its categories in lower case; a chip starts with a
  /// capital, as the app's other labels do.
  static String _display(String label) => label.isEmpty
      ? label
      : label.substring(0, 1).toUpperCase() + label.substring(1);
}

/// The session's GIFs in [columns] columns, each going under the shortest
/// column so far, in KLIPY's order: a masonry grid, as the GIFs keep their
/// shapes. A tap stages a GIF in the composer, or takes it out again.
class KlipyGifGrid extends StatefulWidget {
  final KlipyGifSession session;
  final ChatController controller;
  final int columns;

  /// Whether the grid scrolls; when it does not, it shows its top rows.
  final bool scrolls;

  /// Wraps the grid's contents inside its scroll view, given whether the
  /// grid is scrolled to its top, as the panel does to take a drag down
  /// from there. A gesture detector here sees a drag before the scroll
  /// view does, and the contents fill at least the grid's room, so a drag
  /// anywhere on the grid reaches it.
  final Widget Function(Widget contents, bool Function() atTop)? pullWrapper;

  const KlipyGifGrid({
    required this.session,
    required this.controller,
    this.columns = 3,
    this.scrolls = true,
    this.pullWrapper,
    super.key,
  });

  static const double gap = 4;
  static const EdgeInsets padding = EdgeInsets.fromLTRB(8, 0, 8, 8);

  /// How near its end the grid asks for the next page.
  static const double loadAhead = 600;

  static ValueKey<String> tileKey(KlipyGif gif) =>
      ValueKey('klipy-tile-${gif.slug}');

  @override
  State<KlipyGifGrid> createState() => _KlipyGifGridState();
}

class _KlipyGifGridState extends State<KlipyGifGrid> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _atTop() =>
      !_scroll.hasClients ||
      _scroll.position.pixels <= _scroll.position.minScrollExtent;

  void _maybeLoadMore() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.extentAfter < KlipyGifGrid.loadAhead) {
      unawaited(widget.session.loadMore());
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    // A grid that does not fill its room asks for more after layout.
    if (widget.scrolls) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeLoadMore();
      });
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = widget.columns;
        final width =
            (constraints.maxWidth -
                KlipyGifGrid.padding.horizontal -
                KlipyGifGrid.gap * (columns - 1)) /
            columns;
        final heights = List.filled(columns, 0.0);
        final cols = List.generate(columns, (_) => <Widget>[]);
        if (width > 0) {
          for (final gif in session.gifs) {
            var shortest = 0;
            for (var c = 1; c < columns; c++) {
              if (heights[c] < heights[shortest]) shortest = c;
            }
            final h = width / gif.aspectRatio;
            heights[shortest] += h + KlipyGifGrid.gap;
            cols[shortest].add(
              Padding(
                key: KlipyGifGrid.tileKey(gif),
                padding: const EdgeInsets.only(bottom: KlipyGifGrid.gap),
                child: _KlipyTile(
                  gif: gif,
                  controller: widget.controller,
                  width: width,
                  height: h,
                ),
              ),
            );
          }
        }
        Widget? status;
        if (session.error != null) {
          status = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.couldntLoadGifs,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              TextButton(
                onPressed: session.loadMore,
                child: Text(l10n.tryAgain),
              ),
            ],
          );
        } else if (session.loading) {
          status = const SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator.adaptive(strokeWidth: 2),
          );
        } else if (session.gifs.isEmpty && session.query.isNotEmpty) {
          status = Text(
            l10n.noGifsFound,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          );
        }
        final contents = Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < columns; c++) ...[
                  if (c > 0) const SizedBox(width: KlipyGifGrid.gap),
                  SizedBox(
                    width: math.max(0, width),
                    child: Column(children: cols[c]),
                  ),
                ],
              ],
            ),
            if (status != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(child: status),
              ),
          ],
        );
        final pullWrapper = widget.pullWrapper;
        return SingleChildScrollView(
          key: const ValueKey('klipy-grid'),
          controller: _scroll,
          physics: widget.scrolls
              ? const AlwaysScrollableScrollPhysics()
              : const NeverScrollableScrollPhysics(),
          padding: KlipyGifGrid.padding,
          child: pullWrapper == null
              ? contents
              : pullWrapper(
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: math.max(
                        0,
                        constraints.maxHeight - KlipyGifGrid.padding.vertical,
                      ),
                    ),
                    child: contents,
                  ),
                  _atTop,
                ),
        );
      },
    );
  }
}

/// One GIF of the grid, loaded from KLIPY's own URL over its blurred
/// stand-in. Staged in the composer, it is drawn inset with a primary
/// outline and a check, as a picked photo is in the photo picker; while it
/// downloads, with a spinner.
class _KlipyTile extends StatelessWidget {
  final KlipyGif gif;
  final ChatController controller;
  final double width;
  final double height;

  const _KlipyTile({
    required this.gif,
    required this.controller,
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final picked = controller.klipyStaged(gif);
    final downloading = controller.klipyDownloading(gif);
    final blur = gif.blurPreview?.data?.contentAsBytes();
    final placeholder = blur == null
        ? ColoredBox(color: scheme.surfaceContainerHighest)
        : Image.memory(
            blur,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) =>
                ColoredBox(color: scheme.surfaceContainerHighest),
          );
    return Semantics(
      button: true,
      selected: picked,
      label: gif.title.isEmpty ? L10n.of(context).gif : gif.title,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => controller.toggleKlipyGif(gif),
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: EdgeInsets.all(picked ? 6 : 0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(
                    gif.preview.url.toString(),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    frameBuilder: (context, child, frame, sync) =>
                        frame == null && !sync ? placeholder : child,
                    errorBuilder: (_, _, _) => placeholder,
                  ),
                ),
              ),
              if (downloading)
                Center(
                  child: SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: scheme.primary,
                      backgroundColor: scheme.surfaceContainerHighest,
                    ),
                  ),
                ),
              if (picked) ...[
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: scheme.primary, width: 3),
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: scheme.onPrimary, width: 2),
                    ),
                    child: Icon(Icons.check, size: 16, color: scheme.onPrimary),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The GIF picker: KLIPY's search field, the chips and the grid, on
/// whatever surface it is put on, with [fill] for the search field.
class KlipyGifBrowser extends StatefulWidget {
  final ChatController controller;
  final KlipyGifSession session;
  final Color fill;

  /// Whether the grid scrolls (see [KlipyGifGrid.scrolls]).
  final bool scrolls;

  /// A tap in the search field.
  final VoidCallback? onFieldTap;

  /// Wraps the search field and chips, and the grid, as the panel does to
  /// take drags on them.
  final Widget Function(Widget header)? headerWrapper;
  final Widget Function(Widget grid)? gridWrapper;

  /// Wraps the grid's contents inside its scroll view (see
  /// [KlipyGifGrid.pullWrapper]).
  final Widget Function(Widget contents, bool Function() atTop)? pullWrapper;

  const KlipyGifBrowser({
    required this.controller,
    required this.session,
    required this.fill,
    this.scrolls = true,
    this.onFieldTap,
    this.headerWrapper,
    this.gridWrapper,
    this.pullWrapper,
    super.key,
  });

  /// The grid's room, below the chips.
  static const gridKey = ValueKey('klipy-grid-viewport');

  /// Between the chips and the grid.
  static const double chipsGap = 12;

  @override
  State<KlipyGifBrowser> createState() => _KlipyGifBrowserState();
}

class _KlipyGifBrowserState extends State<KlipyGifBrowser> {
  @override
  void initState() {
    super.initState();
    widget.session.start();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, search) {
      final grid = KlipyGifGrid(
        session: widget.session,
        controller: widget.controller,
        scrolls: widget.scrolls,
        pullWrapper: widget.pullWrapper,
      );
      final header = Column(
        children: [
          search!,
          KlipyChips(session: widget.session),
          const SizedBox(height: KlipyGifBrowser.chipsGap),
        ],
      );
      return Column(
        children: [
          widget.headerWrapper?.call(header) ?? header,
          Expanded(
            key: KlipyGifBrowser.gridKey,
            child: widget.gridWrapper?.call(grid) ?? grid,
          ),
        ],
      );
    },
    // Built once, outside the session's rebuilds: the field stays the
    // same element whatever the results do.
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: KlipySearchBar(
        session: widget.session,
        fill: widget.fill,
        onTap: widget.onFieldTap,
      ),
    ),
  );
}

/// Where the GIF popover goes: the emoji popover's size, corners and gap
/// ([EmojiPopoverGeometry]), its left edge on the add button's glyph, as
/// the add button sits at the composer's start.
abstract final class KlipyPopoverGeometry {
  /// The popover for the add [button] and the composer's [pill], both in
  /// window coordinates, in a [window] of that size, moved and cut down to
  /// stay [EmojiPopoverGeometry.inset] inside it.
  static Rect rectFor({
    required Rect button,
    required Rect pill,
    required Size window,
  }) {
    const inset = EmojiPopoverGeometry.inset;
    final glyphLeft = button.center.dx - EmojiPopoverGeometry.glyph / 2;
    final w = math.max(
      0.0,
      math.min(EmojiPopoverGeometry.width, window.width - 2 * inset),
    );
    final left = glyphLeft
        .clamp(inset, math.max(inset, window.width - inset - w))
        .toDouble();
    final bottom = pill.top - EmojiPopoverGeometry.gap;
    final h = math.max(
      0.0,
      math.min(EmojiPopoverGeometry.height, bottom - inset),
    );
    return Rect.fromLTWH(left, bottom - h, w, h);
  }
}

/// The composer's add button where it opens the attachment menu, with the
/// GIF picker over the chat as a popover anchored to it while
/// [ChatController.showKlipyPopover] says so. A click on the button does
/// not count as one outside the popover.
class KlipyPopoverAnchor extends StatefulWidget {
  final ChatController controller;

  /// The add button.
  final Widget child;

  const KlipyPopoverAnchor({
    required this.controller,
    required this.child,
    super.key,
  });

  /// The tap region of the popover and its button.
  static const tapRegion = KlipyPopoverAnchor;

  @override
  State<KlipyPopoverAnchor> createState() => _KlipyPopoverAnchorState();
}

class _KlipyPopoverAnchorState extends State<KlipyPopoverAnchor> {
  final _portal = OverlayPortalController()..show();

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final session = controller.klipySession;
    final open = controller.showKlipyPopover && session != null;
    return OverlayPortal(
      controller: _portal,
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: (_) => open
          ? KlipyGifPopover(controller, session: session, button: context)
          : const SizedBox.shrink(),
      child: TapRegion(
        groupId: KlipyPopoverAnchor.tapRegion,
        child: widget.child,
      ),
    );
  }
}

/// The GIF picker over the chat, in the emoji popover's menu surface
/// (FluffyThemes.menuColor, menu elevation, 16 dp corners). Its search
/// field takes focus as it opens; Escape and a click outside it close it
/// and give the composer focus back.
class KlipyGifPopover extends StatefulWidget {
  final ChatController controller;
  final KlipyGifSession session;

  /// Where the add button is.
  final BuildContext button;

  const KlipyGifPopover(
    this.controller, {
    required this.session,
    required this.button,
    super.key,
  });

  @override
  State<KlipyGifPopover> createState() => _KlipyGifPopoverState();
}

class _KlipyGifPopoverState extends State<KlipyGifPopover> {
  @override
  void initState() {
    super.initState();
    widget.controller.sendController.addListener(_composerChanged);
    widget.controller.composerHeight.addListener(_composerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.session.focus.requestFocus();
    });
  }

  @override
  void dispose() {
    widget.controller.sendController.removeListener(_composerChanged);
    widget.controller.composerHeight.removeListener(_composerChanged);
    super.dispose();
  }

  // A composer that grows (a line, or a staged GIF) moves the popover up.
  void _composerChanged() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) setState(() {});
  });

  static Rect? _rectOf(BuildContext? context) {
    final box = context?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    final button = _rectOf(widget.button);
    final pill = _rectOf(widget.controller.composerPillKey.currentContext);
    if (button == null || pill == null) return const SizedBox.shrink();
    final rect = KlipyPopoverGeometry.rectFor(
      button: button,
      pill: pill,
      window: window,
    );
    final scheme = Theme.of(context).colorScheme;
    final surface = FluffyThemes.menuColor(scheme);
    return Stack(
      children: [
        Positioned.fromRect(
          rect: rect,
          child: TapRegion(
            groupId: KlipyPopoverAnchor.tapRegion,
            onTapOutside: (_) => widget.controller.closeKlipyPopover(),
            child: Focus(
              onKeyEvent: (_, event) {
                if (event is! KeyDownEvent ||
                    event.logicalKey != LogicalKeyboardKey.escape) {
                  return KeyEventResult.ignored;
                }
                widget.controller.closeKlipyPopover();
                return KeyEventResult.handled;
              },
              child: Material(
                key: const ValueKey('klipy-popover'),
                color: surface,
                surfaceTintColor: Colors.transparent,
                elevation: FluffyThemes.menuElevation,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    EmojiPopoverGeometry.radius,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: KlipyGifBrowser(
                    controller: widget.controller,
                    session: widget.session,
                    // The search field stands off the menu's surface: the
                    // dark menu is already surfaceContainerHighest.
                    fill: scheme.brightness == Brightness.dark
                        ? scheme.surfaceContainerLow
                        : scheme.surfaceContainerHighest,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
