// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:http/http.dart' as http;

import 'age_key.dart';
import 'device_key.dart';
import 'pair_link.dart' show isAllowedServer;
import 'request_signer.dart';
import 'setup_status.dart';

/// A refusal from seamd, with its stable code (`errcode` in the body).
///
/// seamd answers errors as `{"errcode": "<code>", "error": "<text>"}`
/// (`jsonErr` in `server/cmd/seamd/front.go`); a few 409s add fields
/// (`candidates`, `gate`, `last_verdict`), kept in [body]. The bridges
/// installer behind the relay answers `{"error": "<text>"}` with no code;
/// [code] is then `http_<status>`.
class SeamdException implements Exception {
  final int statusCode;
  final String code;
  final String message;
  final Map<String, dynamic> body;

  const SeamdException(
    this.statusCode,
    this.code, [
    this.message = '',
    this.body = const {},
  ]);

  @override
  String toString() => 'SeamdException($statusCode $code: $message)';
}

/// The platform names the claim accepts.
enum DevicePlatform { android, ios, macos, windows, linux }

/// What `POST /_seam/claim` returns (`claimResp` in
/// `server/cmd/seamd/claim.go`).
class ClaimResult {
  final String serverId;
  final String serverName;
  final String deviceId;
  final String homeserverUrl;
  final String userId;
  final String password;
  final String accessToken;
  final String matrixDeviceId;

  /// The tunnel daemon's key and its fingerprint; empty when the daemon was
  /// not running at the claim (`/status` has them under `egress.tunnel`
  /// once it is).
  final String serverFingerprint;
  final String tunnelServerKey;

  /// The fingerprint of the key the server bound, in the tunnel's format.
  final String deviceFingerprint;
  final String renderServiceId;

  const ClaimResult({
    required this.serverId,
    required this.serverName,
    required this.deviceId,
    required this.homeserverUrl,
    required this.userId,
    required this.password,
    required this.accessToken,
    required this.matrixDeviceId,
    this.serverFingerprint = '',
    this.tunnelServerKey = '',
    required this.deviceFingerprint,
    this.renderServiceId = '',
  });

  factory ClaimResult.fromJson(Map<String, dynamic> j) {
    String s(String k) => j[k] is String ? j[k] as String : '';
    return ClaimResult(
      serverId: s('server_id'),
      serverName: s('server_name'),
      deviceId: s('device_id'),
      homeserverUrl: s('homeserver_url'),
      userId: s('user_id'),
      password: s('password'),
      accessToken: s('access_token'),
      matrixDeviceId: s('matrix_device_id'),
      serverFingerprint: s('server_fingerprint'),
      tunnelServerKey: s('tunnel_server_key'),
      deviceFingerprint: s('device_fingerprint'),
      renderServiceId: s('render_service_id'),
    );
  }
}

/// The result of `POST /egress/check`.
class EgressCheckResult {
  /// `ok`, `ok_vpn_ack`, `ip_mismatch`, `vpn_lockdown`, `egress_down`,
  /// `device_ip_missing` or `device_ip_invalid`.
  final String verdict;
  final bool passing;
  final String egressIp;
  final String deviceIp;
  final bool vpnAck;

  /// What the user may do: `["vpn_ack"]` on a mismatch, empty on lockdown.
  final List<String> options;
  final GateStatus gate;

  const EgressCheckResult({
    required this.verdict,
    required this.passing,
    this.egressIp = '',
    this.deviceIp = '',
    this.vpnAck = false,
    this.options = const [],
    this.gate = const GateStatus(open: false, code: ''),
  });

  factory EgressCheckResult.fromJson(Map<String, dynamic> j) =>
      EgressCheckResult(
        verdict: j['verdict'] as String? ?? '',
        passing: j['passing'] == true,
        egressIp: j['egress_ip'] as String? ?? '',
        deviceIp: j['device_ip'] as String? ?? '',
        vpnAck: j['vpn_ack'] == true,
        options: [for (final o in (j['options'] as List? ?? const [])) '$o'],
        gate: j['gate'] is Map
            ? GateStatus.fromJson((j['gate'] as Map).cast())
            : const GateStatus(open: false, code: ''),
      );
}

/// One line of `POST /readiness`'s checklist: `claimed`, `sandbox`, `room`
/// (advice only), `egress`, `kill_switch`, `bridges`.
class ReadinessCheck {
  final String id;
  final bool ok;

  /// False only for advice (`room`): a red line that does not block.
  final bool blocking;
  final Map<String, dynamic> detail;

  const ReadinessCheck({
    required this.id,
    required this.ok,
    this.blocking = true,
    this.detail = const {},
  });
}

/// One bridge in the `bridges` check. seamd counts a bridge only when it
/// runs and the homeserver's appservice ping reaches it with the bridge's
/// tokens; [portAnswers] alone (the bridge answers HTTP on its port) is not
/// enough, as a bridge holding another `hs_token` still answers.
class BridgeReadiness {
  final String id;
  final bool running;
  final bool homeserverPing;

  /// The homeserver's error when the ping failed, for example
  /// `returned unsuccessful HTTP response 401 Unauthorized`.
  final String detail;
  final bool portAnswers;

  const BridgeReadiness({
    required this.id,
    this.running = false,
    this.homeserverPing = false,
    this.detail = '',
    this.portAnswers = false,
  });

  factory BridgeReadiness.fromJson(Map<String, dynamic> j) => BridgeReadiness(
    id: j['id'] as String? ?? '',
    running: j['running'] == true,
    homeserverPing: j['homeserver_ping'] == true,
    detail: j['detail'] as String? ?? '',
    portAnswers: j['port_answers'] == true,
  );

  bool get reachable => running && homeserverPing;
}

/// The `bridges` check: how many are installed, how many the homeserver
/// reaches, and each one.
class BridgesReadiness {
  final int installed;
  final int reachable;
  final List<BridgeReadiness> bridges;

  const BridgesReadiness({
    this.installed = 0,
    this.reachable = 0,
    this.bridges = const [],
  });
}

class ReadinessResult {
  final bool ready;
  final List<ReadinessCheck> checks;

  const ReadinessResult({required this.ready, required this.checks});

  ReadinessCheck? check(String id) {
    for (final c in checks) {
      if (c.id == id) return c;
    }
    return null;
  }

  BridgesReadiness get bridges {
    final d = check('bridges')?.detail ?? const {};
    return BridgesReadiness(
      installed: (d['installed'] as num?)?.toInt() ?? 0,
      reachable: (d['reachable'] as num?)?.toInt() ?? 0,
      bridges: [
        for (final b in (d['bridges'] as List? ?? const []))
          if (b is Map) BridgeReadiness.fromJson(b.cast()),
      ],
    );
  }

  factory ReadinessResult.fromJson(Map<String, dynamic> j) => ReadinessResult(
    ready: j['ready'] == true,
    checks: [
      for (final c in (j['checks'] as List? ?? const []))
        if (c is Map)
          ReadinessCheck(
            id: c['id'] as String? ?? '',
            ok: c['ok'] == true,
            blocking: c['blocking'] != false,
            detail: c.cast<String, dynamic>(),
          ),
    ],
  );
}

/// The lines of the readiness screen (FLOW.md S11), in its order.
enum ReadinessStep { server, room, connection, protection, apps }

enum ReadinessRowState { passed, failed, advice }

/// Why the apps line is red.
enum BridgeFailure { noneInstalled, notRunning, homeserverCannotReach }

/// One line of the readiness screen. For the apps line, [bridge] names the
/// first bridge that fails and [detail] carries the homeserver's error for
/// it, which the screen shows under the line.
class ReadinessRow {
  final ReadinessStep step;
  final ReadinessRowState state;
  final String? bridge;
  final BridgeFailure? reason;
  final String detail;

  const ReadinessRow(
    this.step,
    this.state, {
    this.bridge,
    this.reason,
    this.detail = '',
  });
}

/// Maps seamd's checks to the screen's lines: `claimed` and `sandbox` make
/// "Server is running and paired", `room` is advice and never red, `egress`
/// is the connection, `kill_switch` the protection test, and `bridges` the
/// apps line, red for the first bridge that is not running or that the
/// homeserver's ping does not reach.
List<ReadinessRow> readinessRows(ReadinessResult r) {
  bool ok(String id) => r.check(id)?.ok == true;
  ReadinessRowState pass(bool v) =>
      v ? ReadinessRowState.passed : ReadinessRowState.failed;

  final b = r.bridges;
  ReadinessRow apps;
  final failing = b.bridges.where((e) => !e.reachable).firstOrNull;
  if (failing != null) {
    apps = ReadinessRow(
      ReadinessStep.apps,
      ReadinessRowState.failed,
      bridge: failing.id,
      reason: failing.running
          ? BridgeFailure.homeserverCannotReach
          : BridgeFailure.notRunning,
      detail: failing.detail,
    );
  } else if (b.bridges.isEmpty) {
    apps = const ReadinessRow(
      ReadinessStep.apps,
      ReadinessRowState.failed,
      reason: BridgeFailure.noneInstalled,
    );
  } else {
    apps = ReadinessRow(ReadinessStep.apps, pass(ok('bridges')));
  }
  return [
    ReadinessRow(ReadinessStep.server, pass(ok('claimed') && ok('sandbox'))),
    ReadinessRow(
      ReadinessStep.room,
      ok('room') ? ReadinessRowState.passed : ReadinessRowState.advice,
    ),
    ReadinessRow(ReadinessStep.connection, pass(ok('egress'))),
    ReadinessRow(ReadinessStep.protection, pass(ok('kill_switch'))),
    apps,
  ];
}

/// The purchase proof seamd verifies offline (`activation.Proof`): an Apple
/// JWS, Google's purchase JSON with its signature, or Seam's licence JWS.
class ActivationProof {
  /// `apple`, `google` or `seam`.
  final String source;
  final String data;
  final String signature;

  const ActivationProof.apple(String jws)
    : source = 'apple',
      data = jws,
      signature = '';
  const ActivationProof.google(String originalJson, this.signature)
    : source = 'google',
      data = originalJson;
  const ActivationProof.seam(String licenceJws)
    : source = 'seam',
      data = licenceJws,
      signature = '';

  Map<String, dynamic> toJson() => {
    'source': source,
    'data': data,
    if (signature.isNotEmpty) 'signature': signature,
  };
}

class ActivationState {
  final bool active;
  final String source;
  final String ref;
  final String error;

  const ActivationState({
    required this.active,
    this.source = '',
    this.ref = '',
    this.error = '',
  });

  factory ActivationState.fromJson(Map<String, dynamic> j) {
    final r = j['result'] is Map
        ? (j['result'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    return ActivationState(
      active: j['active'] == true,
      source: r['source'] as String? ?? '',
      ref: r['ref'] as String? ?? '',
      error: j['error'] as String? ?? '',
    );
  }
}

const _ageHeader = [
  0x61,
  0x67,
  0x65,
  0x2d,
  0x65,
  0x6e,
  0x63,
  0x72,
  0x79,
  0x70,
  0x74, // age-encrypt
  0x69, 0x6f, 0x6e, 0x2e, 0x6f, 0x72, 0x67, 0x2f, 0x76, 0x31, // ion.org/v1
];

bool _startsWith(List<int> b, List<int> prefix) {
  for (var i = 0; i < prefix.length; i++) {
    if (b[i] != prefix[i]) return false;
  }
  return true;
}

/// `https://api.render.com/deploy/srv-...`, the only deploy hook seamd
/// accepts (`setDeployHook` in `server/cmd/seamd/image.go`).
bool isRenderDeployHook(String url) {
  final u = Uri.tryParse(url);
  return u != null &&
      u.scheme == 'https' &&
      u.host == 'api.render.com' &&
      !u.hasPort &&
      u.userInfo.isEmpty &&
      u.path.startsWith('/deploy/srv-');
}

/// [text] with the deploy hook [url], and its `key` wherever it appears
/// alone, replaced by `<deploy hook>`.
String redactDeployHook(String text, String url) {
  var out = text.replaceAll(url, '<deploy hook>');
  final key = Uri.tryParse(url)?.queryParameters['key'];
  if (key != null && key.isNotEmpty) {
    out = out.replaceAll(key, '<deploy hook>');
  }
  return out;
}

/// The single-use upload `POST /import/begin` hands out.
class ImportUpload {
  final String uploadPath;
  final Duration expiresIn;

  const ImportUpload({required this.uploadPath, required this.expiresIn});

  factory ImportUpload.fromJson(Map<String, dynamic> j) => ImportUpload(
    uploadPath: j['upload_path'] as String? ?? '',
    expiresIn: Duration(seconds: (j['expires_in_s'] as num?)?.toInt() ?? 0),
  );
}

class ImportResult {
  final bool imported;

  /// The old server's name, which the new one adopts.
  final String serverName;
  final String owner;

  /// The owner's new password: the import sets one, and every old session
  /// is logged out. It replaces the one from the claim; the app logs in
  /// with it ([SeamdClient.completeMove]) and keeps it nowhere else.
  final String ownerPassword;
  final String sourceServerId;

  /// False when the archive came from another device (or someone else):
  /// the app warns.
  final bool exportedByThisDevice;
  final List<ArchiveBridge> bridges;
  final String next;

  const ImportResult({
    required this.imported,
    this.serverName = '',
    this.owner = '',
    this.ownerPassword = '',
    this.sourceServerId = '',
    this.exportedByThisDevice = true,
    this.bridges = const [],
    this.next = '',
  });

  factory ImportResult.fromJson(Map<String, dynamic> j) => ImportResult(
    imported: j['imported'] == true,
    serverName: j['server_name'] as String? ?? '',
    owner: j['owner'] as String? ?? '',
    ownerPassword: j['owner_password'] as String? ?? '',
    sourceServerId: j['source_server_id'] as String? ?? '',
    exportedByThisDevice: j['exported_by_this_device'] != false,
    bridges: [
      for (final b in (j['bridges'] as List? ?? const []))
        if (b is Map)
          ArchiveBridge(
            b['id'] as String? ?? '',
            b['version'] as String? ?? '',
          ),
    ],
    next: j['next'] as String? ?? '',
  );

  /// The archive carries no tunnel state: the new server has its own
  /// tunnel key, so every egress device (this one included, through
  /// `handOffServerKey`) pairs again with it.
  bool get egressDevicesPairAgain => true;
}

/// A bridge the archive names; the new server installs the index's current
/// version, which may be newer.
class ArchiveBridge {
  final String id;
  final String version;
  const ArchiveBridge(this.id, this.version);
}

class WipeStep {
  final String step;
  final bool ok;
  final String error;

  const WipeStep(this.step, {required this.ok, this.error = ''});
}

class WipeResult {
  final bool wiped;
  final List<WipeStep> steps;
  final String next;

  const WipeResult({
    required this.wiped,
    this.steps = const [],
    this.next = '',
  });

  factory WipeResult.fromJson(Map<String, dynamic> j) => WipeResult(
    wiped: j['wiped'] == true,
    steps: [
      for (final s in (j['steps'] as List? ?? const []))
        if (s is Map)
          WipeStep(
            s['step'] as String? ?? '',
            ok: s['ok'] == true,
            error: s['error'] as String? ?? '',
          ),
    ],
    next: j['next'] as String? ?? '',
  );

  List<WipeStep> get failedSteps => [
    for (final s in steps)
      if (!s.ok) s,
  ];
}

/// The newest server image, as the signed core manifest names it.
class ImageRelease {
  final String version;
  final String ref;
  final String notes;

  const ImageRelease({
    required this.version,
    required this.ref,
    this.notes = '',
  });
}

/// `GET /image` (also `image` in `/status`; seam-server
/// docs/server/updates.md).
class ImageStatus {
  final String version;
  final ImageRelease? latest;
  final bool updateAvailable;
  final bool deployHookSet;

  const ImageStatus({
    required this.version,
    this.latest,
    this.updateAvailable = false,
    this.deployHookSet = false,
  });

  factory ImageStatus.fromJson(Map<String, dynamic> j) {
    final l = j['latest'];
    return ImageStatus(
      version: j['version'] as String? ?? '',
      latest: l is Map
          ? ImageRelease(
              version: l['version'] as String? ?? '',
              ref: l['ref'] as String? ?? '',
              notes: l['notes'] as String? ?? '',
            )
          : null,
      updateAvailable: j['update_available'] == true,
      deployHookSet: j['deploy_hook_set'] == true,
    );
  }
}

/// Where the signed API is mounted (seam-server docs/server/setup-api.md,
/// "Endpoints"). [management] answers in every phase while the client API
/// is reachable; [setup] answers only until setup completes.
enum SeamdApiMount {
  setup('/_seam/setup/v1'),
  management('/_matrix/client/unstable/dev.threeonetwo.seam/v1');

  final String prefix;
  const SeamdApiMount(this.prefix);
}

Future<Map<String, dynamic>> _decodeObject(http.BaseResponse r, String text) {
  if (text.isEmpty) return Future.value(const {});
  final v = jsonDecode(text);
  return Future.value(v is Map ? v.cast<String, dynamic>() : {'value': v});
}

SeamdException _refusal(int status, String text) {
  var body = const <String, dynamic>{};
  try {
    final v = jsonDecode(text);
    if (v is Map) body = v.cast<String, dynamic>();
  } catch (_) {}
  return SeamdException(
    status,
    body['errcode'] as String? ?? 'http_$status',
    body['error'] as String? ?? text,
    body,
  );
}

/// Claims an unclaimed server: binds [key] as its device and creates the
/// owner's Matrix account. [code] is the claim secret the app put in the
/// Blueprint (variant `secret`), the landing page's one-time code (variant
/// `nofield`, from the pair link's `c`), or `SETUP_TOKEN`.
///
/// Before returning, checks that the server bound this key: its
/// `device_fingerprint` must equal [DeviceKey.fingerprint]. When it reports
/// a tunnel key, its fingerprint must match `server_fingerprint`.
///
/// [server] must be https (`isAllowedServer`; a debug build also allows
/// loopback http): the answer carries the owner's password and token.
Future<ClaimResult> claimServer({
  required Uri server,
  required String code,
  required DeviceKey key,
  required String deviceName,
  required DevicePlatform platform,
  http.Client? client,
}) async {
  if (!isAllowedServer(server)) {
    throw ArgumentError('a Seam server must be https');
  }
  final c = client ?? http.Client();
  try {
    final r = await c.post(
      server.resolve('/_seam/claim'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'code': code,
        'device': {
          'name': deviceName,
          'platform': platform.name,
          'public_key': key.publicKeyBase64,
        },
      }),
    );
    if (r.statusCode != 200) throw _refusal(r.statusCode, r.body);
    final res = ClaimResult.fromJson(await _decodeObject(r, r.body));
    if (res.deviceFingerprint != key.fingerprint) {
      throw SeamdException(
        200,
        'device_key_mismatch',
        'the server bound ${res.deviceFingerprint}, not this device '
            '(${key.fingerprint})',
      );
    }
    if (res.tunnelServerKey.isNotEmpty &&
        tunnelKeyFingerprint(res.tunnelServerKey) != res.serverFingerprint) {
      throw const SeamdException(
        200,
        'server_key_mismatch',
        'tunnel_server_key does not match server_fingerprint',
      );
    }
    return res;
  } finally {
    if (client == null) c.close();
  }
}

/// The fingerprint of a tunnel key in its text form (unpadded base64url,
/// tunnel `proto.EncodeKey`). Throws [FormatException] on a malformed key.
String tunnelKeyFingerprint(String key) {
  final b = base64Url.decode(base64Url.normalize(key.trim()));
  if (b.length != 32) throw const FormatException('a tunnel key is 32 bytes');
  return keyFingerprint(b);
}

/// The signed setup and management API of one claimed server.
///
/// Calls are serialised: the server accepts a `Seam-Time` only if it is
/// greater than the last one it accepted, so two calls in flight could
/// arrive out of order and the later-signed one be refused as `replayed`.
/// A call holds the queue until its response headers arrive (the signature
/// is checked before anything is answered), so a long login stream does not
/// block the next call.
///
/// After a `clock_skew` or `replayed` refusal the client learns the
/// server's clock from the response's `Date` header and retries once.
///
/// [server] must be https (`isAllowedServer`; a debug build also allows
/// loopback http); the constructor throws [ArgumentError] otherwise, so no
/// signed call or archive upload goes out in clear.
class SeamdClient {
  final Uri server;
  final RequestSigner signer;
  final SeamdApiMount mount;
  final http.Client _http;
  Future<void> _queue = Future.value();

  SeamdClient({
    required this.server,
    required DeviceKey key,
    required String deviceId,
    this.mount = SeamdApiMount.management,
    http.Client? httpClient,
    DateTime Function()? now,
  }) : signer = RequestSigner(key: key, deviceId: deviceId, now: now),
       _http = httpClient ?? http.Client() {
    if (!isAllowedServer(server)) {
      throw ArgumentError('a Seam server must be https');
    }
  }

  void close() => _http.close();

  Uri _uri(String path, [Map<String, String>? query]) => server.replace(
    path: '${mount.prefix}$path',
    queryParameters: query == null || query.isEmpty ? null : query,
  );

  /// Sends one signed call and returns the streamed response once its
  /// headers are in. Non-2xx answers are thrown as [SeamdException].
  Future<http.StreamedResponse> send(
    String method,
    String path, {
    Object? json,
    Map<String, String>? query,
  }) {
    final body = json == null ? <int>[] : utf8.encode(jsonEncode(json));
    final uri = _uri(path, query);
    final done = Completer<void>();
    final previous = _queue;
    _queue = done.future;
    return previous.then((_) async {
      try {
        for (var attempt = 0; ; attempt++) {
          final req = http.Request(method, uri)
            ..headers.addAll(await signer.headers(method, uri, body))
            ..bodyBytes = body;
          if (json != null) req.headers['Content-Type'] = 'application/json';
          final r = await _http.send(req);
          if (r.statusCode >= 200 && r.statusCode < 300) return r;
          final text = await r.stream.bytesToString();
          final e = _refusal(r.statusCode, text);
          if (attempt == 0 &&
              r.statusCode == 401 &&
              (e.code == 'clock_skew' || e.code == 'replayed') &&
              _learnClock(r.headers['date'])) {
            continue;
          }
          throw e;
        }
      } finally {
        done.complete();
      }
    });
  }

  /// Sets [RequestSigner.serverOffset] from an HTTP `Date` header. The
  /// header has whole seconds, so the offset leans one second ahead: a time
  /// at or before the server's start is refused as a replay.
  bool _learnClock(String? date) {
    if (date == null) return false;
    final DateTime server;
    try {
      server = HttpDate.parse(date);
    } catch (_) {
      return false;
    }
    signer.serverOffset =
        server.difference(DateTime.now()) + const Duration(seconds: 1);
    return true;
  }

  Future<Map<String, dynamic>> _json(
    String method,
    String path, {
    Object? json,
    Map<String, String>? query,
  }) async {
    final r = await send(method, path, json: json, query: query);
    final text = await r.stream.bytesToString();
    return _decodeObject(r, text);
  }

  Future<SetupStatus> status() async =>
      SetupStatus.fromJson(await _json('GET', '/status'));

  /// Selects the egress mode. `null` sends `{}`: the server's platform
  /// default (`tunnel`, or `tailscale` for an iPhone). Returns the mode it
  /// chose and why.
  Future<({String mode, String why})> setEgressMode([String? mode]) async {
    final j = await _json(
      'POST',
      '/egress',
      json: mode == null ? const {} : {'mode': mode},
    );
    return (mode: j['mode'] as String? ?? '', why: j['why'] as String? ?? '');
  }

  /// Sets the Tailscale exit node; `null` picks the only one offering.
  /// A 409 `choose_exit_node` carries `candidates` in its body.
  Future<String> setExitNode([String? ip]) async {
    final j = await _json('POST', '/egress/exit-node', json: {'ip': ip ?? ''});
    return j['exit_node_ip'] as String? ?? '';
  }

  /// The connection check: [deviceIp] is what `https://api.ipify.org`
  /// returned to this device over its physical network; [lockdown] is
  /// whether an always-on VPN blocks bypassing it.
  Future<EgressCheckResult> checkEgress({
    required String deviceIp,
    bool lockdown = false,
  }) async => EgressCheckResult.fromJson(
    await _json(
      'POST',
      '/egress/check',
      json: {'device_ip': deviceIp, 'lockdown': lockdown},
    ),
  );

  /// Records (true) or revokes (false) the VPN acknowledgement. Revoking
  /// leaves the stored check as it is; the next check asks again.
  Future<bool> setVpnAcknowledged(bool acknowledged) async {
    final j = await _json(acknowledged ? 'PUT' : 'DELETE', '/egress/vpn-ack');
    return j['vpn_ack'] == true;
  }

  /// Advanced: `public` or `egress_only`.
  Future<String> setClientAccess(String mode) async {
    final j = await _json(
      'POST',
      '/egress/client-access',
      json: {'mode': mode},
    );
    return j['client_access'] as String? ?? '';
  }

  Future<ReadinessResult> readiness() async =>
      ReadinessResult.fromJson(await _json('POST', '/readiness'));

  /// Finishes setup. Refused with 409 `egress_not_configured`,
  /// `egress_down` or `egress_not_verified` until egress is up and a
  /// passing check is under 15 minutes old.
  Future<Map<String, dynamic>> complete() => _json('POST', '/complete');

  Future<ActivationState> uploadActivation(ActivationProof proof) async =>
      ActivationState.fromJson(
        await _json('PUT', '/activation', json: proof.toJson()),
      );

  Future<ActivationState> activation() async =>
      ActivationState.fromJson(await _json('GET', '/activation'));

  Future<Map<String, dynamic>> resources() => _json('GET', '/resources');

  /// A one-time pairing link for another device of the user's, from the
  /// tunnel daemon's `POST /v1/pairing-tokens`: `app_link` (the https form),
  /// `token`, `expires_at`, `server_key` and `fingerprint`.
  Future<Map<String, dynamic>> tunnelPairingLink({
    int? ttlSeconds,
    int? priority,
  }) => _json(
    'POST',
    '/egress/tunnel/pairing-link',
    json: {'ttl_s': ?ttlSeconds, 'priority': ?priority},
  );

  /// The tunnel daemon's status with every device and its fingerprint.
  Future<Map<String, dynamic>> tunnelDevices() =>
      _json('GET', '/egress/tunnel/devices');

  /// Exports the server: an age-encrypted archive of the homeserver
  /// database, every bridge, the tunnel daemon's state and seamd's secrets,
  /// encrypted to [key] (made by this device for this archive; keep its
  /// identity for the import). The archive is written to [out] as it
  /// streams; returns its size. The server's homeserver and bridges stop
  /// for the export and stay stopped, so two servers never run the same
  /// bridge sessions.
  ///
  /// Throws `not_an_archive` when the answer does not start with age's
  /// header, before anything else is written.
  Future<int> exportServer(AgeKey key, StreamSink<List<int>> out) async {
    final r = await send('POST', '/export', json: {'recipient': key.recipient});
    var n = 0;
    final head = <int>[];
    await for (final chunk in r.stream) {
      if (head.length < _ageHeader.length) {
        head.addAll(chunk);
        if (head.length < _ageHeader.length) continue;
        if (!_startsWith(head, _ageHeader)) {
          throw const SeamdException(200, 'not_an_archive');
        }
        out.add(head);
        n += head.length;
        continue;
      }
      out.add(chunk);
      n += chunk.length;
    }
    if (head.length < _ageHeader.length) {
      throw const SeamdException(200, 'not_an_archive');
    }
    return n;
  }

  /// Starts an import onto this freshly claimed server: hands it the
  /// archive's [key] and gets a single-use upload path, valid 30 minutes.
  /// Refused with 409 `not_fresh` once bridges are installed.
  Future<ImportUpload> importBegin(AgeKey key) async => ImportUpload.fromJson(
    await _json('POST', '/import/begin', json: {'identity': key.identity}),
  );

  /// Uploads the archive to [upload]'s path (`PUT /_seam/import/<token>`,
  /// not signed: the token stands for the signed call). seamd replaces its
  /// data, adopts the old server name and owner, keeps this device as the
  /// claimed one, and restarts; the owner logs in with the old password.
  Future<ImportResult> importUpload(
    ImportUpload upload,
    Stream<List<int>> archive, {
    required int length,
  }) async {
    final path = upload.uploadPath;
    if (!RegExp(r'^/_seam/import/[0-9A-Za-z]+$').hasMatch(path)) {
      throw ArgumentError('not an import path');
    }
    final req = http.StreamedRequest('PUT', server.replace(path: path))
      ..contentLength = length
      ..headers['Content-Type'] = 'application/octet-stream';
    final sent = _http.send(req);
    await archive.forEach(req.sink.add);
    await req.sink.close();
    final r = await sent;
    final text = await r.stream.bytesToString();
    if (r.statusCode != 200) {
      final e = _refusal(r.statusCode, text);
      // seamd refuses an archive in the first export format (schema 1,
      // which carried secrets) as `import_failed` with "archive schema 1";
      // the app tells the user to export again from an updated server.
      if (e.code == 'import_failed' &&
          RegExp(r'^archive schema \d+').hasMatch(e.message)) {
        throw SeamdException(
          e.statusCode,
          'archive_too_old',
          e.message,
          e.body,
        );
      }
      throw e;
    }
    return ImportResult.fromJson(await _decodeObject(r, text));
  }

  /// After [importUpload]: waits for the server to come back under the
  /// imported name, then logs the owner in with the new password through
  /// [logIn] (the Matrix login; the password goes nowhere else). The old
  /// password no longer works. Bridges come back afterwards, once egress is
  /// up ([SetupStatus.importProgress]).
  Future<SetupStatus> completeMove(
    ImportResult result, {
    required Future<void> Function(String userId, String password) logIn,
    Duration timeout = const Duration(minutes: 5),
    Duration poll = const Duration(seconds: 2),
  }) async {
    final until = DateTime.now().add(timeout);
    while (true) {
      try {
        final s = await status();
        if (s.serverName == result.serverName) {
          await logIn(result.owner, result.ownerPassword);
          return s;
        }
      } on SeamdException {
        // Restarting: refusals while it comes back.
      } on Exception {
        // Not answering yet.
      }
      if (DateTime.now().isAfter(until)) {
        throw const SeamdException(0, 'move_timeout');
      }
      await Future<void>.delayed(poll);
    }
  }

  /// Wipes the server and unpairs every device: removes each bridge
  /// (logged out where the bridge supports it), logs tailscaled out, and
  /// deletes the homeserver, the bridges, the tunnel's state and seamd's
  /// state. seamd then exits and comes back empty and unclaimed.
  Future<WipeResult> wipe() async => WipeResult.fromJson(
    await _json('POST', '/wipe', json: {'confirm': 'wipe'}),
  );

  /// This image's version and the newest one the signed manifest names.
  Future<ImageStatus> image() async =>
      ImageStatus.fromJson(await _json('GET', '/image'));

  /// Gives the server the Render service's deploy hook, for one-tap image
  /// updates. Only `https://api.render.com/deploy/srv-...` is accepted,
  /// here as on the server.
  ///
  /// The hook's `key` can redeploy the service, so it never appears in an
  /// error: a refused URL is not quoted, and a server refusal has the URL
  /// and its key cut out of its text.
  Future<ImageStatus> setDeployHook(String url) async {
    if (!isRenderDeployHook(url)) {
      throw ArgumentError('not a Render deploy hook');
    }
    try {
      return ImageStatus.fromJson(
        await _json('PUT', '/image/deploy-hook', json: {'url': url}),
      );
    } on SeamdException catch (e) {
      throw SeamdException(
        e.statusCode,
        e.code,
        redactDeployHook(e.message, url),
      );
    }
  }

  /// Has seamd call the deploy hook with the newest image; returns the
  /// image reference being deployed. 409 `image_update_failed` when no
  /// newer image is known or no hook is set.
  Future<String> triggerImageUpdate() async =>
      (await _json('POST', '/image/update'))['deploying'] as String? ?? '';

  /// The bridges installer API, relayed by seamd under `/bridges/v1/`.
  late final BridgesRelay bridges = BridgesRelay(this);
}

/// A bridge the user can add (`MarketEntry`, seam-server
/// docs/bridges/API.md).
class MarketEntry {
  final String id;
  final String displayName;
  final String description;
  final String icon;
  final bool verified;
  final String version;
  final int ramMib;
  final List<String> loginKinds;
  final bool installed;

  const MarketEntry({
    required this.id,
    required this.displayName,
    this.description = '',
    this.icon = '',
    this.verified = false,
    this.version = '',
    this.ramMib = 0,
    this.loginKinds = const [],
    this.installed = false,
  });

  factory MarketEntry.fromJson(Map<String, dynamic> j) => MarketEntry(
    id: j['id'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    description: j['description'] as String? ?? '',
    icon: j['icon'] as String? ?? '',
    verified: j['verified'] == true,
    version: j['version'] as String? ?? '',
    ramMib: (j['ram_mib'] as num?)?.toInt() ?? 0,
    loginKinds: [for (final k in (j['login_kinds'] as List? ?? const [])) '$k'],
    installed: j['installed'] == true,
  );
}

/// An installed bridge (`Status`).
class BridgeStatus {
  final String id;
  final String displayName;
  final String version;
  final bool verified;
  final String origin;
  final bool running;
  final bool? healthy;
  final String supervisedBy;
  final Map<String, dynamic> raw;

  const BridgeStatus({
    required this.id,
    this.displayName = '',
    this.version = '',
    this.verified = false,
    this.origin = '',
    this.running = false,
    this.healthy,
    this.supervisedBy = '',
    this.raw = const {},
  });

  factory BridgeStatus.fromJson(Map<String, dynamic> j) => BridgeStatus(
    id: j['id'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    version: j['version'] as String? ?? '',
    verified: j['verified'] == true,
    origin: j['origin'] as String? ?? '',
    running: j['running'] == true,
    healthy: j['health'] is Map ? (j['health'] as Map)['ok'] == true : null,
    supervisedBy: j['supervised_by'] as String? ?? '',
    raw: j,
  );
}

/// One line of an NDJSON stream from the installer: `progress` and
/// `result` for install, update and remove; the login events (`qr`,
/// `code`, `emoji`, `ask`, `cookies`, `waiting`, `done`, `error`,
/// `cancelled`) for a login.
class BridgeEvent {
  final String type;
  final Map<String, dynamic> raw;

  const BridgeEvent(this.type, this.raw);

  /// True for the line that ends the stream.
  bool get isFinal =>
      type == 'result' ||
      type == 'done' ||
      type == 'error' ||
      type == 'cancelled';

  String get step => raw['step'] as String? ?? '';
  String get data => raw['data'] as String? ?? '';
  String get instructions => raw['instructions'] as String? ?? '';
  String get message => raw['message'] as String? ?? '';
  bool get ok => raw['ok'] == true;

  /// The login session id, for `input` and `cancel`.
  String get session => raw['session'] as String? ?? '';
}

/// Splits an NDJSON byte stream into [BridgeEvent]s, ending after the final
/// line.
Stream<BridgeEvent> parseNdjson(Stream<List<int>> bytes) async* {
  await for (final line
      in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.trim().isEmpty) continue;
    final v = jsonDecode(line);
    if (v is! Map) continue;
    final e = BridgeEvent(v['type'] as String? ?? '', v.cast());
    yield e;
    if (e.isFinal) return;
  }
}

/// The bridges installer (seam-server docs/bridges/API.md), reached through
/// seamd's signed relay at `<mount>/bridges/v1/...`.
class BridgesRelay {
  final SeamdClient _c;
  BridgesRelay(this._c);

  /// Bridges the user can add. Verified only by default (the app's default
  /// view); [all] adds unverified ones for "more options".
  Future<List<MarketEntry>> marketplace({bool all = false}) async {
    final j = await _c._json(
      'GET',
      '/bridges/v1/marketplace',
      query: all ? const {'all': '1'} : null,
    );
    return [
      for (final e in (j['entries'] as List? ?? const []))
        if (e is Map) MarketEntry.fromJson(e.cast()),
    ];
  }

  Future<List<BridgeStatus>> installed() async {
    final r = await _c.send('GET', '/bridges/v1/bridges');
    final v = jsonDecode(await r.stream.bytesToString());
    return [
      for (final e in (v as List? ?? const []))
        if (e is Map) BridgeStatus.fromJson(e.cast()),
    ];
  }

  Future<BridgeStatus> status(String id) async =>
      BridgeStatus.fromJson(await _c._json('GET', '/bridges/v1/bridges/$id'));

  Future<Stream<BridgeEvent>> _stream(
    String method,
    String path, {
    Object? json,
    Map<String, String>? query,
  }) async => parseNdjson(
    (await _c.send(method, path, json: json, query: query)).stream,
  );

  /// Installs a verified bridge from the index by id (the one-tap path).
  Future<Stream<BridgeEvent>> install(
    String id, {
    Map<String, String> inputs = const {},
  }) => _stream(
    'POST',
    '/bridges/v1/bridges',
    json: {'index': id, if (inputs.isNotEmpty) 'inputs': inputs},
  );

  /// Advanced: installs a mautrix bridgev2 bridge from a GitHub repository
  /// ("add from GitHub URL"). Never shown as verified.
  Future<Stream<BridgeEvent>> installFromRepo(String repo, {String? version}) {
    final r = parseGithubRepo(repo);
    if (r == null) {
      throw ArgumentError.value(repo, 'repo', 'not a GitHub repository');
    }
    return _stream(
      'POST',
      '/bridges/v1/bridges',
      json: {'repo': r, 'version': ?version},
    );
  }

  Future<Stream<BridgeEvent>> remove(String id, {bool keepData = false}) =>
      _stream(
        'DELETE',
        '/bridges/v1/bridges/$id',
        query: keepData ? const {'keep_data': '1'} : null,
      );

  /// Restarts one bridge; the others keep running.
  Future<bool> restart(String id) async =>
      (await _c._json('POST', '/bridges/v1/bridges/$id/restart'))['ok'] == true;

  Future<Map<String, dynamic>> loginFlows(String id) =>
      _c._json('GET', '/bridges/v1/bridges/$id/login/flows');

  /// Starts a login; an empty [flow] is the bridge's first one. Closing the
  /// stream cancels the login.
  Future<Stream<BridgeEvent>> login(String id, {String flow = ''}) =>
      _stream('POST', '/bridges/v1/bridges/$id/login', json: {'flow': flow});

  Future<void> loginInput(String session, Map<String, String> fields) =>
      _c._json(
        'POST',
        '/bridges/v1/login/$session/input',
        json: {'fields': fields},
      );

  Future<void> loginCancel(String session) =>
      _c._json('POST', '/bridges/v1/login/$session/cancel');
}

/// Normalises what a user pastes as a bridge's GitHub address to the
/// installer's `github.com/<owner>/<repo>`, or null when it is not one.
String? parseGithubRepo(String input) {
  var s = input.trim();
  s = s.replaceFirst(RegExp(r'^https?://'), '');
  s = s.replaceFirst(RegExp(r'^www\.'), '');
  s = s.replaceFirst(RegExp(r'(\.git)?/*$'), '');
  final m = RegExp(
    r'^github\.com/([A-Za-z0-9](?:[A-Za-z0-9-]{0,38}))/([A-Za-z0-9._-]{1,100})$',
  ).firstMatch(s);
  if (m == null || m.group(2) == '.' || m.group(2) == '..') return null;
  return 'github.com/${m.group(1)}/${m.group(2)}';
}
