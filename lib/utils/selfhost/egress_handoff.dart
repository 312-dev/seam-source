// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'device_key.dart';
import 'seamd_client.dart';

/// The egress layer's entry for the claimed device (seam-server
/// docs/tunnel/APP-INTEGRATION.md, Pairing, case 1): the tunnel core's
/// `UseClaimedDevice(serverURL, serverKey, ed25519SeedBase64, deviceId)`.
/// The egress branches implement it as `EgressHost.useClaimedDevice` (the
/// Android service channel) and through `libseamtunnel` on the desktops.
abstract interface class ClaimedDeviceEgress {
  Future<void> useClaimedDevice({
    required String serverUrl,
    required String serverKey,
    required String seed,
    required String deviceId,
  });
}

class EgressHandoffException implements Exception {
  final String code;
  const EgressHandoffException(this.code);

  @override
  String toString() => 'EgressHandoffException($code)';
}

/// Gives the tunnel daemon's key to the egress layer so this device starts
/// carrying the server's bridge traffic.
///
/// The key comes from the claim when the daemon was running then
/// ([claim]'s `tunnel_server_key`), otherwise from `/status`
/// (`egress.tunnel.server_key`). [pinnedFingerprint] is the server code the
/// app already holds (from the claim, or the one the user confirmed): a key
/// with another fingerprint is refused, so a server that changes its key
/// between the claim and the hand-off is not followed silently.
///
/// Returns the key handed over. Throws [EgressHandoffException] with
/// `tunnel_key_missing` while the daemon has not reported a key yet (poll
/// again), or `tunnel_key_mismatch`.
Future<String> handOffServerKey({
  required ClaimedDeviceEgress egress,
  required SeamdClient client,
  required DeviceKey key,
  ClaimResult? claim,
  String? pinnedFingerprint,
}) async {
  var serverKey = claim?.tunnelServerKey ?? '';
  var reported = claim?.serverFingerprint ?? '';
  if (serverKey.isEmpty) {
    final t = (await client.status()).egress.tunnel;
    serverKey = t?.serverKey ?? '';
    reported = t?.fingerprint ?? '';
  }
  if (serverKey.isEmpty) {
    throw const EgressHandoffException('tunnel_key_missing');
  }
  final String fp;
  try {
    fp = tunnelKeyFingerprint(serverKey);
  } on FormatException {
    throw const EgressHandoffException('tunnel_key_mismatch');
  }
  final pin = pinnedFingerprint ?? '';
  if ((reported.isNotEmpty && fp != reported) ||
      (pin.isNotEmpty && fp != pin)) {
    throw const EgressHandoffException('tunnel_key_mismatch');
  }
  await egress.useClaimedDevice(
    serverUrl: client.server.toString(),
    serverKey: serverKey,
    seed: key.seedBase64,
    deviceId: client.signer.deviceId,
  );
  return serverKey;
}
