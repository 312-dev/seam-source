// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

/// Bech32 (BIP 173), the text encoding of age's keys (`age1...`,
/// `AGE-SECRET-KEY-1...`). An encoding, not cryptography: a checksum over
/// 5-bit groups. age uses it without BIP 173's 90-character limit, so this
/// has none.
library;

const _charset = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l';
const _gen = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3];

int _polymod(List<int> values) {
  var chk = 1;
  for (final v in values) {
    final top = chk >> 25;
    chk = (chk & 0x1ffffff) << 5 ^ v;
    for (var i = 0; i < 5; i++) {
      if ((top >> i) & 1 == 1) chk ^= _gen[i];
    }
  }
  return chk;
}

List<int> _hrpExpand(String hrp) => [
  for (final c in hrp.codeUnits) c >> 5,
  0,
  for (final c in hrp.codeUnits) c & 31,
];

/// Encodes [hrp] and 5-bit [data] groups, lower case.
String bech32Encode5(String hrp, List<int> data) {
  final mod = _polymod([..._hrpExpand(hrp), ...data, 0, 0, 0, 0, 0, 0]) ^ 1;
  final checksum = [for (var i = 0; i < 6; i++) (mod >> 5 * (5 - i)) & 31];
  return '${hrp}1${[...data, ...checksum].map((d) => _charset[d]).join()}';
}

/// Decodes a Bech32 string to its human-readable part (lower case) and its
/// 5-bit data groups, checksum removed. Throws [FormatException] on mixed
/// case, a human-readable part that is empty or has characters outside
/// 33..126, a character outside the data alphabet, or a bad checksum.
(String, List<int>) bech32Decode5(String s) {
  if (s != s.toLowerCase() && s != s.toUpperCase()) {
    throw const FormatException('mixed-case bech32');
  }
  final lower = s.toLowerCase();
  final sep = lower.lastIndexOf('1');
  if (sep < 1 || sep + 7 > lower.length) {
    throw const FormatException('no separator, empty prefix or short data');
  }
  final hrp = lower.substring(0, sep);
  if (hrp.codeUnits.any((c) => c < 33 || c > 126)) {
    throw const FormatException('prefix character out of range');
  }
  final data = <int>[];
  for (final c in lower.substring(sep + 1).split('')) {
    final d = _charset.indexOf(c);
    if (d < 0) throw const FormatException('bad bech32 character');
    data.add(d);
  }
  if (_polymod([..._hrpExpand(hrp), ...data]) != 1) {
    throw const FormatException('bad bech32 checksum');
  }
  return (hrp, data.sublist(0, data.length - 6));
}

List<int> _convert(List<int> data, int from, int to, {required bool pad}) {
  var acc = 0, bits = 0;
  final out = <int>[];
  final maxv = (1 << to) - 1;
  for (final v in data) {
    if (v < 0 || v >> from != 0) throw const FormatException('bad bech32 data');
    acc = (acc << from) | v;
    bits += from;
    while (bits >= to) {
      bits -= to;
      out.add((acc >> bits) & maxv);
    }
  }
  if (pad) {
    if (bits > 0) out.add((acc << (to - bits)) & maxv);
  } else if (bits >= from || ((acc << (to - bits)) & maxv) != 0) {
    throw const FormatException('bad bech32 padding');
  }
  return out;
}

/// Encodes [bytes] under [hrp], lower case.
String bech32EncodeBytes(String hrp, List<int> bytes) =>
    bech32Encode5(hrp, _convert(bytes, 8, 5, pad: true));

/// Decodes to the human-readable part and the bytes it carries.
(String, List<int>) bech32DecodeBytes(String s) {
  final (hrp, data) = bech32Decode5(s);
  return (hrp, _convert(data, 5, 8, pad: false));
}
