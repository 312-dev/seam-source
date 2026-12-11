// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';

import 'package:matrix/matrix.dart';

/// The subject of an email, on a message in a chat bridged to email
/// (docs/email-subject.md).
///
/// Sent, it is a top-level string under this key in the message's content:
/// the bridge starts a new email thread with it as its subject. Received,
/// the bridge puts it there on the first message of each email thread.
const String emailSubjectKey = 'net.graysons.email.subject';

/// The room state, with an empty state key, in which the email bridge
/// declares what a chat takes. Its `subject` value is 1 or more where a
/// message can carry a subject.
const String emailCapabilitiesType = 'net.graysons.email.capabilities';

/// Whether a message in [room] can carry an email subject, from the email
/// bridge's [emailCapabilitiesType] state.
bool roomTakesEmailSubject(Room room) {
  final subject = room
      .getState(emailCapabilitiesType, '')
      ?.content
      .tryGet<Object>('subject');
  return subject is num && subject >= 1;
}

/// The subject [content] carries, or null when it has none or a blank one.
String? emailSubjectOf(Map<String, Object?> content) {
  final subject = content[emailSubjectKey];
  return subject is String && subject.trim().isNotEmpty ? subject : null;
}

/// [html], the HTML of a received message's own text, with [subject] ahead
/// of it as its bold first line; the subject alone where the message has
/// no other text.
String withEmailSubjectLine(String html, String subject) {
  final line = '<b>${const HtmlEscape().convert(subject)}</b>';
  return html.trim().isEmpty ? line : '$line<br>$html';
}

/// [text], a received message's own text, without the copy of [subject]
/// the bridge starts it with for clients that do not read
/// [emailSubjectKey]: `<strong>subject</strong><br>` in its formatted body
/// ([rich]) and `**subject**` and a line break in its body, or the copy
/// alone in an email with nothing but a subject. With the subject shown as
/// the message's first line ([withEmailSubjectLine]), it then shows once.
/// A text that does not start with that copy is returned as it is.
String withoutEmailSubject(String text, String subject, {required bool rich}) {
  if (rich) {
    final match = _richSubject.firstMatch(text);
    if (match == null || _unescape(match[1]!) != subject) return text;
    return text.substring(match.end);
  }
  final copy = '**$subject**';
  if (text == copy) return '';
  return text.startsWith('$copy\n') ? text.substring(copy.length + 1) : text;
}

/// The formatted copy of the subject: the whole text, or the start of it
/// before a line break.
final _richSubject = RegExp(r'^<strong>(.*?)</strong>(?:<br\s*/?>|$)');

/// [text], a one-line or plain-text rendering of a message with [content]
/// (a chat list preview, the pinned message bar, a quoted reply, copied or
/// indexed text), with the bridge's Markdown copy of its email subject
/// written plainly: `**subject**` at its start becomes `subject`, its line
/// break kept for the rendering to treat as it treats any other. Without a
/// subject in [content], or when [text] does not start with that copy,
/// [text] is returned as it is.
String plainEmailSubject(String text, Map<String, Object?> content) {
  final subject = emailSubjectOf(content);
  if (subject == null) return text;
  final copy = '**$subject**';
  if (text == copy) return subject;
  return text.startsWith('$copy\n')
      ? subject + text.substring(copy.length)
      : text;
}

/// Reverses the escaping a bridge may give the subject in its formatted
/// copy: Go's html.EscapeString and Dart's HtmlEscape differ in how they
/// write quotes.
String _unescape(String html) => html
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#34;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&#x27;', "'")
    .replaceAll('&amp;', '&');
