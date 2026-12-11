// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

// Checks CHANGELOG.md and writes every store's and update feed's release
// notes from it. The commands, arguments, exit codes and files are the
// contract the release workflow relies on, documented in
// docs/release-notes-style.md ("Tooling"). From the repository root:
//
//   scripts/release-notes check
//   scripts/release-notes build [--version X.Y.Z] [--since X.Y.Z] [--out DIR]
//
// (scripts/release-notes runs `dart run scripts/release_notes.dart`.)

import 'dart:io';
import 'dart:math';

import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/release_notes/release_notes_outputs.dart';

/// Exit codes.
const _ok = 0;
const _problems = 1;
const _usage = 2;

const _help = '''
Usage:
  scripts/release-notes check
      Checks every version in CHANGELOG.md against the grammar, the store
      rules and the length limits, and that every output renders.
  scripts/release-notes build [--version X.Y.Z] [--since X.Y.Z] [--out DIR]
      Checks, then writes one version's notes (the newest by default) to DIR
      (build/release-notes/<version> by default). The stores' and GitHub's
      notes cover every version after --since, the last public release:
      by default the newest tag vX.Y.Z older than the version.

  --check, and the options of build alone, are the same commands without
  their name.

Exit codes: 0 done, 1 CHANGELOG.md has problems (each printed to stderr),
2 bad arguments or a missing version or file.''';

final _pubspecVersion = RegExp(
  r'^version:\s*([0-9.]+)\+(\d+)',
  multiLine: true,
);

/// The build number of [version] from the pubspec text [pubspec], or null.
int? _buildIn(String pubspec, String version) {
  final match = _pubspecVersion.firstMatch(pubspec);
  if (match == null || match.group(1) != version) return null;
  return int.parse(match.group(2)!);
}

/// The build number of [version]: from pubspec.yaml when it has that
/// version, else from pubspec.yaml at the tag `v<version>`, else null.
Future<int?> _buildNumber(String version) async {
  final current = _buildIn(File('pubspec.yaml').readAsStringSync(), version);
  if (current != null) return current;
  final tagged = await Process.run('git', ['show', 'v$version:pubspec.yaml']);
  if (tagged.exitCode != 0) return null;
  return _buildIn(tagged.stdout as String, version);
}

final _versionTag = RegExp(r'^v(\d+\.\d+\.\d+)$');

/// The version of the newest tag `vX.Y.Z` older than [version], or null
/// when git lists none. A public release is what makes a tag, so this is
/// the last version every channel's users had.
Future<String?> _lastTaggedBefore(String version) async {
  final ProcessResult tags;
  try {
    tags = await Process.run('git', ['tag', '--list', 'v*']);
  } on ProcessException {
    return null;
  }
  if (tags.exitCode != 0) return null;
  String? newest;
  for (final tag in (tags.stdout as String).split('\n')) {
    final tagged = _versionTag.firstMatch(tag.trim())?.group(1);
    if (tagged == null || compareVersions(tagged, version) >= 0) continue;
    if (newest == null || compareVersions(tagged, newest) > 0) {
      newest = tagged;
    }
  }
  return newest;
}

/// Parses and checks CHANGELOG.md; prints the problems and returns null
/// when there are any.
List<ReleaseNote>? _checked() {
  final List<ReleaseNote> notes;
  try {
    notes = parseReleaseNotes(File('CHANGELOG.md').readAsStringSync());
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    return null;
  }
  if (notes.isEmpty) {
    stderr.writeln('CHANGELOG.md has no version');
    return null;
  }
  final problems = releaseNotesProblems(notes);
  for (final problem in problems) {
    stderr.writeln('CHANGELOG.md: $problem');
  }
  return problems.isEmpty ? notes : null;
}

Future<int> _build(List<ReleaseNote> notes, List<String> args) async {
  String? option(String name) {
    final index = args.indexOf(name);
    return index < 0 || index + 1 >= args.length ? null : args[index + 1];
  }

  final wanted = option('--version') ?? notes.first.version;
  final index = notes.indexWhere((note) => note.version == wanted);
  if (index < 0) {
    stderr.writeln('CHANGELOG.md has no version $wanted');
    return _usage;
  }
  final note = notes[index];
  final givenSince = option('--since');
  if (givenSince != null &&
      (_versionTag.firstMatch('v$givenSince') == null ||
          compareVersions(givenSince, wanted) >= 0)) {
    stderr.writeln('--since $givenSince is not a version older than $wanted');
    return _usage;
  }
  // The last public release: users of the stores and of the direct
  // downloads move from it to this version in one update, so their notes
  // cover every version in between. TestFlight's testers get every build
  // and read this version's notes alone.
  final since = givenSince ?? await _lastTaggedBefore(wanted);
  final earlier = since == null
      ? <ReleaseNote>[]
      : releaseNotesBetween(notes, after: since, upTo: wanted).skip(1).toList();
  stdout.writeln(
    since == null
        ? 'No --since and no older tag vX.Y.Z: the notes are $wanted alone.'
        : 'Since $since${givenSince == null ? ' (tag v$since)' : ''}: the '
              'notes cover ${[wanted, for (final e in earlier) e.version].join(', ')}.',
  );
  final out = Directory(option('--out') ?? 'build/release-notes/$wanted')
    ..createSync(recursive: true);
  void write(String name, String text) {
    final file = File('${out.path}/$name')..createSync(recursive: true);
    file.writeAsStringSync(text.endsWith('\n') ? text : '$text\n');
    stdout.writeln('${file.path} (${text.trimRight().runes.length} chars)');
  }

  final play = plainReleaseNotes(
    note,
    limit: ReleaseNotesLimits.play,
    earlier: earlier,
  )!;
  write('play-release-notes.txt', play);
  final build = await _buildNumber(wanted);
  write('fdroid/${build ?? 'default'}.txt', play);
  write(
    'app-store-whats-new.txt',
    plainReleaseNotes(
      note,
      limit: ReleaseNotesLimits.appStore,
      earlier: earlier,
    )!,
  );
  write(
    'testflight-what-to-test.txt',
    plainReleaseNotes(note, limit: ReleaseNotesLimits.appStore)!,
  );
  write(
    'microsoft-store-whats-new.txt',
    plainReleaseNotes(
      note,
      limit: ReleaseNotesLimits.microsoftStore,
      earlier: earlier,
    )!,
  );

  final postFile = File('docs/releases/$wanted.md');
  try {
    write(
      'github-release.md',
      githubReleaseNotes(
        note,
        earlier: earlier,
        previousTag: since == null ? null : 'v$since',
        post: postFile.existsSync() ? postFile.readAsStringSync() : null,
      ),
    );
  } on FormatException catch (e) {
    stderr.writeln('${postFile.path}: ${e.message}');
    return _problems;
  }

  // Sparkle hides the versions older than the installed one itself, so the
  // fragment holds six, or every version since the last public release
  // when that is more.
  final recent = notes.skip(index).take(max(6, 1 + earlier.length)).toList();
  final builds = <String, int>{};
  for (final release in recent) {
    final number = await _buildNumber(release.version);
    if (number == null) {
      stdout.writeln(
        'No build number for ${release.version}: its block in '
        'sparkle-notes.html has no data-sparkle-version.',
      );
    } else {
      builds[release.version] = number;
    }
  }
  write(
    'sparkle-notes.html',
    sparkleReleaseNotes(recent, buildNumbers: builds),
  );
  write(
    'appstream-releases.xml',
    appStreamReleases(notes.skip(index).toList()),
  );
  if (build == null) {
    stdout.writeln(
      'No build number for $wanted (pubspec.yaml has another version and '
      'there is no tag v$wanted): fdroid/default.txt needs renaming to '
      '<versionCode>.txt.',
    );
  }
  return _ok;
}

Future<void> main(List<String> arguments) async {
  // The forms without a command, which .github/workflows/release.yml and
  // docs/releasing.md use: `--check` is `check`, and options alone are
  // `build`.
  final args = switch (arguments) {
    ['--check'] => ['check'],
    [final first, ...] when first.startsWith('--') => ['build', ...arguments],
    _ => arguments,
  };
  if (args.isEmpty || !{'check', 'build'}.contains(args.first)) {
    stderr.writeln(_help);
    exit(_usage);
  }
  if (!File('CHANGELOG.md').existsSync()) {
    stderr.writeln('No CHANGELOG.md here: run from the repository root');
    exit(_usage);
  }
  final notes = _checked();
  if (notes == null) exit(_problems);
  if (args.first == 'check') {
    stdout.writeln(
      'CHANGELOG.md: ${notes.length} version(s) keep the grammar and the '
      'store rules',
    );
    exit(_ok);
  }
  exit(await _build(notes, args.skip(1).toList()));
}
