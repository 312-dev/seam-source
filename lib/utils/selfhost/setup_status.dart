// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

/// seamd's `GET /status` (seam-server `server/cmd/seamd/api.go`, `status`)
/// and the screen the app shows for it.
library;

Map<String, dynamic> _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const {};

String _str(Object? v) => v is String ? v : '';

/// A gate status: whether bridge traffic may leave, and the stable reason
/// when it may not (`sandbox/gate` `Status`).
class GateStatus {
  final bool open;
  final String code;
  final String detail;

  const GateStatus({required this.open, required this.code, this.detail = ''});

  factory GateStatus.fromJson(Map<String, dynamic> j) => GateStatus(
    open: j['open'] == true,
    code: _str(j['code']),
    detail: _str(j['detail']),
  );
}

/// The tunnel daemon's view (`gate.TunnelStatus`), under `egress.tunnel`.
class TunnelInfo {
  final bool deviceConnected;
  final String deviceId;
  final String deviceName;
  final String platform;
  final String reason;

  /// The daemon's static key, unpadded base64url: what the egress layer
  /// pins (`UseClaimedDevice`'s `serverKey`).
  final String serverKey;
  final String fingerprint;

  const TunnelInfo({
    this.deviceConnected = false,
    this.deviceId = '',
    this.deviceName = '',
    this.platform = '',
    this.reason = '',
    this.serverKey = '',
    this.fingerprint = '',
  });

  factory TunnelInfo.fromJson(Map<String, dynamic> j) => TunnelInfo(
    deviceConnected: j['device_connected'] == true,
    deviceId: _str(j['device_id']),
    deviceName: _str(j['device_name']),
    platform: _str(j['platform']),
    reason: _str(j['reason']),
    serverKey: _str(j['server_key']),
    fingerprint: _str(j['fingerprint']),
  );
}

/// A Tailscale exit node the server can use (`tsapi.ExitCandidates`).
class ExitNodeCandidate {
  final String ip;
  final String name;
  final bool online;

  const ExitNodeCandidate({
    required this.ip,
    this.name = '',
    this.online = false,
  });

  factory ExitNodeCandidate.fromJson(Map<String, dynamic> j) =>
      ExitNodeCandidate(
        ip: _str(j['ip']),
        name: _str(j['name']),
        online: j['online'] == true,
      );
}

class TailscaleInfo {
  final String backendState;
  final String loginUrl;
  final String exitNodeIp;
  final List<ExitNodeCandidate> candidates;

  const TailscaleInfo({
    this.backendState = '',
    this.loginUrl = '',
    this.exitNodeIp = '',
    this.candidates = const [],
  });

  factory TailscaleInfo.fromJson(Map<String, dynamic> j) => TailscaleInfo(
    backendState: _str(j['backend_state']),
    loginUrl: _str(j['login_url']),
    exitNodeIp: _str(j['exit_node_ip']),
    candidates: [
      for (final c in (j['exit_node_candidates'] as List? ?? const []))
        ExitNodeCandidate.fromJson(_map(c)),
    ],
  );
}

/// The stored egress check (`state.Check`).
class EgressCheckRecord {
  final DateTime? at;
  final String verdict;
  final String egressIp;
  final String deviceIp;

  const EgressCheckRecord({
    this.at,
    required this.verdict,
    this.egressIp = '',
    this.deviceIp = '',
  });

  factory EgressCheckRecord.fromJson(Map<String, dynamic> j) =>
      EgressCheckRecord(
        at: DateTime.tryParse(_str(j['at'])),
        verdict: _str(j['verdict']),
        egressIp: _str(j['egress_ip']),
        deviceIp: _str(j['device_ip']),
      );
}

class EgressStatus {
  /// `tunnel`, `tailscale` or empty (none chosen).
  final String mode;

  /// Why `auto` picked [mode]: `ios_cannot_host_tunnel`,
  /// `default_for_<platform>` or `chosen`.
  final String autoChose;
  final GateStatus gate;
  final String clientAccess;
  final bool vpnAck;
  final EgressCheckRecord? lastCheck;
  final TunnelInfo? tunnel;
  final TailscaleInfo? tailscale;

  const EgressStatus({
    this.mode = '',
    this.autoChose = '',
    this.gate = const GateStatus(open: false, code: ''),
    this.clientAccess = '',
    this.vpnAck = false,
    this.lastCheck,
    this.tunnel,
    this.tailscale,
  });

  factory EgressStatus.fromJson(Map<String, dynamic> j) => EgressStatus(
    mode: _str(j['mode']),
    autoChose: _str(j['auto_chose']),
    gate: GateStatus.fromJson(_map(j['gate'])),
    clientAccess: _str(j['client_access']),
    vpnAck: j['vpn_ack'] != null,
    lastCheck: j['last_check'] is Map
        ? EgressCheckRecord.fromJson(_map(j['last_check']))
        : null,
    tunnel: j['tunnel'] is Map ? TunnelInfo.fromJson(_map(j['tunnel'])) : null,
    tailscale: j['tailscale'] is Map
        ? TailscaleInfo.fromJson(_map(j['tailscale']))
        : null,
  );
}

/// `next`: the step seamd says comes next, and why the easy path is stuck.
class NextStep {
  /// `wait`, `choose_egress`, `connect_egress`, `verify_egress`,
  /// `install_bridges`, `complete` or `done`.
  final String step;

  /// The stable reason code, empty when nothing blocks.
  final String blockedCode;
  final String blockedDetail;

  const NextStep({
    required this.step,
    this.blockedCode = '',
    this.blockedDetail = '',
  });

  factory NextStep.fromJson(Map<String, dynamic> j) {
    final b = _map(j['blocked']);
    return NextStep(
      step: _str(j['step']),
      blockedCode: _str(b['code']),
      blockedDetail: _str(b['detail']),
    );
  }
}

enum ImportBridgeStatus { waiting, done, failed, unknown }

/// One bridge of a pending import: reinstalled from the signed index once
/// egress is up, then its sessions put back.
class ImportBridge {
  final String id;
  final String version;
  final ImportBridgeStatus status;
  final String detail;
  final int attempts;

  const ImportBridge({
    required this.id,
    this.version = '',
    required this.status,
    this.detail = '',
    this.attempts = 0,
  });

  factory ImportBridge.fromJson(Map<String, dynamic> j) => ImportBridge(
    id: _str(j['id']),
    version: _str(j['version']),
    status: switch (j['status']) {
      'waiting' => ImportBridgeStatus.waiting,
      'done' => ImportBridgeStatus.done,
      'failed' => ImportBridgeStatus.failed,
      _ => ImportBridgeStatus.unknown,
    },
    detail: _str(j['detail']),
    attempts: (j['attempts'] as num?)?.toInt() ?? 0,
  );
}

/// `/status` `import`, present while an import is pending.
class ImportProgress {
  final bool adminReset;
  final bool ownerReset;
  final bool waitingForEgress;
  final List<ImportBridge> bridges;

  const ImportProgress({
    this.adminReset = false,
    this.ownerReset = false,
    this.waitingForEgress = false,
    this.bridges = const [],
  });

  factory ImportProgress.fromJson(Map<String, dynamic> j) => ImportProgress(
    adminReset: j['admin_reset'] == true,
    ownerReset: j['owner_reset'] == true,
    waitingForEgress: j['waiting_for_egress'] == true,
    bridges: [
      for (final b in (j['bridges'] as List? ?? const []))
        ImportBridge.fromJson(_map(b)),
    ],
  );

  bool get done =>
      adminReset &&
      ownerReset &&
      bridges.every((b) => b.status == ImportBridgeStatus.done);
}

class SetupStatus {
  final String serverId;
  final String serverName;

  /// `unclaimed`, `claimed` or `complete`.
  final String phase;
  final bool homeserverReady;
  final EgressStatus egress;
  final NextStep next;
  final List<String> installedBridges;
  final String renderServiceId;
  final bool activated;
  final String serverFingerprint;
  final bool sandboxNetns;
  final Map<String, String> bridgeErrors;
  final Map<String, String> installErrors;

  /// The pending import, or null.
  final ImportProgress? importProgress;
  final Map<String, dynamic> raw;

  const SetupStatus({
    this.serverId = '',
    this.serverName = '',
    required this.phase,
    this.homeserverReady = false,
    this.egress = const EgressStatus(),
    required this.next,
    this.installedBridges = const [],
    this.renderServiceId = '',
    this.activated = false,
    this.serverFingerprint = '',
    this.sandboxNetns = true,
    this.bridgeErrors = const {},
    this.installErrors = const {},
    this.importProgress,
    this.raw = const {},
  });

  factory SetupStatus.fromJson(Map<String, dynamic> j) {
    final sandbox = _map(j['sandbox']);
    return SetupStatus(
      serverId: _str(j['server_id']),
      serverName: _str(j['server_name']),
      phase: _str(j['phase']),
      homeserverReady: j['homeserver'] == true,
      egress: EgressStatus.fromJson(_map(j['egress'])),
      next: NextStep.fromJson(_map(j['next'])),
      installedBridges: [
        for (final b in (j['bridges'] as List? ?? const []))
          _str(_map(b)['id']),
      ],
      renderServiceId: _str(j['render_service_id']),
      activated: _map(j['activation'])['active'] == true,
      serverFingerprint: _str(j['server_fingerprint']),
      sandboxNetns: sandbox['netns'] != false,
      bridgeErrors: {
        for (final e in _map(sandbox['bridge_errors']).entries)
          e.key: '${e.value}',
      },
      installErrors: {
        for (final e in _map(j['install_errors']).entries) e.key: '${e.value}',
      },
      importProgress: j['import'] is Map
          ? ImportProgress.fromJson(_map(j['import']))
          : null,
      raw: j,
    );
  }
}

/// Which device the user's chats connect through, as the app knows it
/// (FLOW.md S7). seamd only knows the egress mode; this is the app's side.
enum EgressRole {
  /// This device runs Seam's tunnel (Android, macOS, Windows).
  thisDevice,

  /// Another device of the user's runs it (the only tunnel choice on iOS).
  otherDevice,

  /// Tailscale with an exit node.
  tailscale,
}

/// What the app shows for a status (FLOW.md screen ids), each with the
/// easiest way forward first.
sealed class SetupScreen {
  const SetupScreen();
}

/// S6 while the homeserver installs: wait and poll.
class WaitForServer extends SetupScreen {
  const WaitForServer();
}

/// A host problem with no fix in the app (`sandbox_netns_unavailable`).
class HostProblem extends SetupScreen {
  final String code;
  const HostProblem(this.code);
}

/// S7: choose the connection device. [askUser] is false on Android and the
/// desktops, where the default (this device, Seam's tunnel) needs no
/// question: the app sends `POST /egress {}` at once.
class ChooseConnection extends SetupScreen {
  final bool askUser;
  const ChooseConnection({required this.askUser});
}

/// S8 tunnel: hand the server key to the egress layer and start it on this
/// device (Android, macOS, Windows).
class StartTunnelHere extends SetupScreen {
  final String serverKey;
  const StartTunnelHere(this.serverKey);
}

/// S8c on an iPhone, or the iOS "connection device offline" banner: the
/// other device that carries the tunnel is not connected.
class ConnectionDeviceOffline extends SetupScreen {
  final String deviceName;
  const ConnectionDeviceOffline(this.deviceName);
}

/// S8b: open Tailscale's login link for the server.
class TailscaleLogin extends SetupScreen {
  final String loginUrl;
  const TailscaleLogin(this.loginUrl);
}

/// S8b: turn on "Run as exit node", or pick one of several.
class ChooseExitNode extends SetupScreen {
  final List<ExitNodeCandidate> candidates;
  const ChooseExitNode(this.candidates);
}

/// The chosen exit node went away; fix it on that device.
class ExitNodeProblem extends SetupScreen {
  final String code;
  const ExitNodeProblem(this.code);
}

/// The chosen mode could not be installed or its daemon is not answering:
/// offer the other mode ([fallbackMode]) after an optional wait.
class EgressModeUnavailable extends SetupScreen {
  final String code;
  final String fallbackMode;
  final bool waitFirst;
  const EgressModeUnavailable(
    this.code, {
    required this.fallbackMode,
    this.waitFirst = false,
  });
}

/// Something is starting or the gate is re-checking: wait, keep polling.
class EgressStarting extends SetupScreen {
  final String code;
  const EgressStarting(this.code);
}

/// S9: run the connection check (no result yet, or it could not get out).
class RunConnectionCheck extends SetupScreen {
  final bool retry;
  const RunConnectionCheck({this.retry = false});
}

/// S8a: the check saw another IP; ask for the VPN acknowledgement.
class AskVpnAcknowledgement extends SetupScreen {
  const AskVpnAcknowledgement();
}

/// S8a lockdown: a hard stop with instructions.
class VpnLockdown extends SetupScreen {
  const VpnLockdown();
}

/// The app sent no or a bad device IP: a bug in the app, logged.
class AppError extends SetupScreen {
  final String code;
  const AppError(this.code);
}

/// S10: connect apps (bridges).
class ConnectApps extends SetupScreen {
  const ConnectApps();
}

/// S11 then S12: readiness check, then activation.
class ReadinessThenActivate extends SetupScreen {
  const ReadinessThenActivate();
}

/// S13 / S14: set up.
class SetupDone extends SetupScreen {
  const SetupDone();
}

/// A move is finishing on this server (`/status` `import`): bridges are
/// reinstalled and their sessions put back, with egress up.
class FinishingMove extends SetupScreen {
  final ImportProgress progress;
  const FinishingMove(this.progress);
}

/// The step or code is one this app does not know (a newer server): show
/// the generic wait screen and keep polling.
class UnknownStep extends SetupScreen {
  final String step;
  final String code;
  const UnknownStep(this.step, this.code);
}

/// Maps a status to the screen to show, following FLOW.md and the
/// reason-code table of seam-server docs/server/setup-api.md.
///
/// [isIos] decides the S7 question (iOS has no single easy default);
/// [role] is how this app set up the connection, when it has.
SetupScreen screenFor(SetupStatus s, {required bool isIos, EgressRole? role}) {
  // seamd reports the host problem as `sandbox.netns: false`, and as each
  // bridge's error text (`sandbox.bridge_errors`, "sandbox_netns_unavailable:
  // ...").
  if (!s.sandboxNetns ||
      s.bridgeErrors.values.any(
        (e) => e.startsWith('sandbox_netns_unavailable'),
      )) {
    return const HostProblem('sandbox_netns_unavailable');
  }
  // A pending import shows its own progress once egress is up; until then
  // the egress steps below get it there.
  final progress = s.importProgress;
  if (progress != null && s.egress.gate.open) return FinishingMove(progress);
  final code = s.next.blockedCode;
  final otherMode = s.egress.mode == 'tunnel' ? 'tailscale' : 'tunnel';
  switch (s.next.step) {
    case 'wait':
      return const WaitForServer();
    case 'choose_egress':
      return ChooseConnection(askUser: isIos);
    case 'connect_egress':
      switch (code) {
        case 'egress_not_configured':
          return ChooseConnection(askUser: isIos);
        case 'tunnel_waiting_for_device':
          final here =
              !isIos && (role == null || role == EgressRole.thisDevice);
          final key = s.egress.tunnel?.serverKey ?? '';
          if (here && key.isNotEmpty) return StartTunnelHere(key);
          return ConnectionDeviceOffline(s.egress.tunnel?.deviceName ?? '');
        case 'tunnel_unavailable':
        case 'tailscale_unavailable':
          return EgressModeUnavailable(code, fallbackMode: otherMode);
        case 'tunnel_daemon_unreachable':
          return EgressModeUnavailable(
            code,
            fallbackMode: otherMode,
            waitFirst: true,
          );
        case 'tailscale_needs_login':
          return TailscaleLogin(s.egress.tailscale?.loginUrl ?? '');
        case 'tailscale_no_exit_node':
          return ChooseExitNode(s.egress.tailscale?.candidates ?? const []);
        case 'tailscale_wrong_exit_node':
        case 'exit_node_offline':
        case 'exit_node_not_offering':
          return ExitNodeProblem(code);
        case 'tailscale_not_running':
        case 'tailscale_unreachable':
        case 'checking':
        case 'held':
          return EgressStarting(code);
      }
      return UnknownStep(s.next.step, code);
    case 'verify_egress':
      switch (code) {
        case '':
          return const RunConnectionCheck();
        case 'egress_down':
          return const RunConnectionCheck(retry: true);
        case 'ip_mismatch':
          return const AskVpnAcknowledgement();
        case 'vpn_lockdown':
          return const VpnLockdown();
        case 'device_ip_missing':
        case 'device_ip_invalid':
          return AppError(code);
      }
      return UnknownStep(s.next.step, code);
    case 'install_bridges':
      return const ConnectApps();
    case 'complete':
      return const ReadinessThenActivate();
    case 'done':
      return const SetupDone();
  }
  return UnknownStep(s.next.step, code);
}
