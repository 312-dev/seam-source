// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// A time the Send later sheet offers with one tap.
enum ScheduleSuggestion { laterToday, tomorrowMorning, mondayMorning }

/// The hour the morning suggestions send at.
const _morningHour = 8;

/// The latest hour Later today suggests: past it, the suggestion is left out
/// rather than reaching into the night.
const _laterTodayLatestHour = 21;

/// How far past now Later today goes, before rounding up to the hour.
const _laterTodayOffset = Duration(hours: 3);

/// The times the Send later sheet offers, from [now]: Later today (three
/// hours on, rounded up to the hour, while that is still today and no
/// later than 9 PM), Tomorrow morning (8 AM) and Monday morning (8 AM next
/// Monday, left out on a Sunday, where it is tomorrow). A time past
/// [maxDelay] from now is left out.
List<(ScheduleSuggestion, DateTime)> scheduleSuggestions(
  DateTime now, {
  Duration? maxDelay,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final later = now.add(_laterTodayOffset);
  final laterHour = DateTime(
    later.year,
    later.month,
    later.day,
    later.hour,
  ).add(later.minute == 0 && later.second == 0 ? Duration.zero : _hour);
  final tomorrow = DateTime(today.year, today.month, today.day + 1);
  final daysToMonday = (DateTime.monday - today.weekday) % 7;
  final monday = DateTime(
    today.year,
    today.month,
    today.day + (daysToMonday == 0 ? 7 : daysToMonday),
    _morningHour,
  );
  return [
    if (DateUtils.isSameDay(laterHour, now) &&
        (laterHour.hour < _laterTodayLatestHour ||
            (laterHour.hour == _laterTodayLatestHour && laterHour.minute == 0)))
      (ScheduleSuggestion.laterToday, laterHour),
    (
      ScheduleSuggestion.tomorrowMorning,
      tomorrow.add(const Duration(hours: _morningHour)),
    ),
    if (!DateUtils.isSameDay(monday, tomorrow))
      (ScheduleSuggestion.mondayMorning, monday),
  ].where((s) => maxDelay == null || !s.$2.isAfter(now.add(maxDelay))).toList();
}

const _hour = Duration(hours: 1);

/// When a scheduled message goes out, as the chat says it: "Today 9:00 AM",
/// "Tomorrow 8:00 AM", else the weekday and date, as "Mon, Dec 14 8:00 AM",
/// with the year where it is not this year's. Rounded to the minute: the
/// homeserver counts the time from when its own clock got the message, a
/// little off the time picked.
String formatScheduledTime(BuildContext context, DateTime exact, DateTime now) {
  const minute = Duration.millisecondsPerMinute;
  final time = DateTime.fromMillisecondsSinceEpoch(
    (exact.millisecondsSinceEpoch + minute ~/ 2) ~/ minute * minute,
  );
  final l10n = L10n.of(context);
  final locale = Localizations.localeOf(context).toLanguageTag();
  final clock = DateFormat.jm(locale).format(time);
  if (DateUtils.isSameDay(time, now)) return l10n.scheduledToday(clock);
  if (DateUtils.isSameDay(time, DateTime(now.year, now.month, now.day + 1))) {
    return l10n.scheduledTomorrow(clock);
  }
  final date = time.year == now.year
      ? DateFormat.MMMEd(locale).format(time)
      : DateFormat.yMMMEd(locale).format(time);
  return '$date $clock';
}

/// Opens Send later for [text]: a modal bottom sheet on a phone, a dialog
/// where the app shows columns (Material 3 adapts the sheet to a dialog on
/// larger windows). Completes with the time picked, or null when it was
/// dismissed. [maxDelay] is the longest the homeserver holds a message,
/// where it says; [initial], when given, is picked to begin with, as when
/// a scheduled message's time is edited.
Future<DateTime?> showScheduleMessagePicker(
  BuildContext context, {
  required String? text,
  Duration? maxDelay,
  DateTime? initial,
  DateTime Function() clock = DateTime.now,
}) {
  final picker = ScheduleMessagePicker(
    text: text,
    maxDelay: maxDelay,
    initial: initial,
    clock: clock,
  );
  if (FluffyThemes.isColumnMode(context)) {
    return showDialog<DateTime>(context: context, builder: (_) => picker);
  }
  return showModalBottomSheet<DateTime>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => picker,
  );
}

/// The content of Send later: the message, the suggested times, a row that
/// picks any date and time with Material's date and time pickers, and the
/// Schedule button, which stays off while the time picked has passed or is
/// further out than the homeserver holds a message.
class ScheduleMessagePicker extends StatefulWidget {
  final String? text;
  final Duration? maxDelay;
  final DateTime? initial;
  final DateTime Function() clock;

  const ScheduleMessagePicker({
    required this.text,
    this.maxDelay,
    this.initial,
    this.clock = DateTime.now,
    super.key,
  });

  @override
  State<ScheduleMessagePicker> createState() => _ScheduleMessagePickerState();
}

class _ScheduleMessagePickerState extends State<ScheduleMessagePicker> {
  late final DateTime _openedAt = widget.clock();
  late final _suggestions = scheduleSuggestions(
    _openedAt,
    maxDelay: widget.maxDelay,
  );

  /// The time picked with Pick date and time, or given as [initial].
  DateTime? _custom;

  /// The time picked.
  DateTime? _picked;

  @override
  void initState() {
    super.initState();
    _custom = widget.initial;
    _picked = widget.initial ?? _suggestions.firstOrNull?.$2;
  }

  /// Why [_picked] cannot be scheduled, or null when it can.
  String? _problem(L10n l10n) {
    final picked = _picked;
    if (picked == null) return null;
    final now = widget.clock();
    if (!picked.isAfter(now)) return l10n.scheduleInPast;
    final maxDelay = widget.maxDelay;
    if (maxDelay != null && picked.isAfter(now.add(maxDelay))) {
      return l10n.scheduleTooFar(maxDelay.inDays);
    }
    return null;
  }

  Future<void> _pickDateAndTime() async {
    final now = widget.clock();
    final last = now.add(widget.maxDelay ?? const Duration(days: 365));
    final from = _picked ?? now;
    final date = await showDatePicker(
      context: context,
      firstDate: DateUtils.dateOnly(now),
      lastDate: last,
      initialDate: from.isAfter(last) ? last : from,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(
        _picked ?? now.add(const Duration(hours: 1)),
      ),
    );
    if (time == null || !mounted) return;
    setState(() {
      _custom = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
      _picked = _custom;
    });
  }

  String _labelOf(L10n l10n, ScheduleSuggestion suggestion) =>
      switch (suggestion) {
        ScheduleSuggestion.laterToday => l10n.scheduleLaterToday,
        ScheduleSuggestion.tomorrowMorning => l10n.scheduleTomorrowMorning,
        ScheduleSuggestion.mondayMorning => l10n.scheduleMondayMorning,
      };

  IconData _iconOf(ScheduleSuggestion suggestion) => switch (suggestion) {
    ScheduleSuggestion.laterToday => Icons.schedule_outlined,
    ScheduleSuggestion.tomorrowMorning => Icons.wb_twilight_outlined,
    ScheduleSuggestion.mondayMorning => Icons.work_outline,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final dialog = FluffyThemes.isColumnMode(context);
    final problem = _problem(l10n);
    final text = widget.text;
    final custom = _custom;

    Widget option({
      required Key key,
      required IconData icon,
      required String label,
      required DateTime? time,
      required bool selected,
      required VoidCallback onTap,
      Widget? trailing,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: ListTile(
        key: key,
        shape: const StadiumBorder(),
        selected: selected,
        selectedTileColor: theme.colorScheme.secondaryContainer,
        selectedColor: theme.colorScheme.onSecondaryContainer,
        leading: Icon(icon),
        title: Text(label),
        subtitle: time == null
            ? null
            : Text(formatScheduledTime(context, time, _openedAt)),
        trailing: trailing,
        onTap: onTap,
      ),
    );

    final options = [
      for (final (suggestion, time) in _suggestions)
        option(
          key: ValueKey('schedule-${suggestion.name}'),
          icon: _iconOf(suggestion),
          label: _labelOf(l10n, suggestion),
          time: time,
          selected: _picked == time && custom != time,
          onTap: () => setState(() => _picked = time),
        ),
      option(
        key: const ValueKey('schedule-custom'),
        icon: Icons.edit_calendar_outlined,
        label: l10n.schedulePickDateAndTime,
        time: custom,
        selected: custom != null && _picked == custom,
        onTap: _pickDateAndTime,
        trailing: const Icon(Icons.chevron_right),
      ),
    ];

    final preview = text == null || text.trim().isEmpty
        ? null
        : Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          );

    final problemText = problem == null
        ? null
        : Text(
            problem,
            key: const ValueKey('schedule-problem'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          );

    final scheduleButton = FilledButton(
      key: const ValueKey('schedule-confirm'),
      onPressed: _picked == null || problem != null
          ? null
          : () => Navigator.of(context).pop(_picked),
      child: Text(l10n.schedule),
    );
    final cancelButton = TextButton(
      onPressed: () => Navigator.of(context).pop(),
      child: Text(l10n.cancel),
    );

    if (dialog) {
      // A basic dialog (Material 3): headline small, 24dp padding, actions
      // at the end; the theme gives its 28dp corners and container colour.
      return AlertDialog(
        icon: const Icon(Icons.schedule_send_outlined),
        title: Text(l10n.sendLater),
        contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (preview != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: preview,
                  ),
                ...options,
                if (problemText != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: problemText,
                  ),
              ],
            ),
          ),
        ),
        actions: [cancelButton, scheduleButton],
      );
    }

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
              child: Text(l10n.sendLater, style: theme.textTheme.titleLarge),
            ),
            if (preview != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: preview,
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(children: options),
            ),
            if (problemText != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 4, 28, 0),
                child: problemText,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [cancelButton, scheduleButton],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
