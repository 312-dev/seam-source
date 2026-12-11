// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:math';

/// A Render region a Blueprint can pin (seam-server
/// docs/onboarding/RENDER-HANDOFF.md, "Region"; `server/render/gen.sh`).
enum RenderRegion { oregon, ohio, virginia, frankfurt, singapore }

/// How the server is claimed, one Blueprint set each (`gen.sh`):
/// [secret] asks for `SEAM_CLAIM_SECRET`, which the app generates and the
/// user pastes; [nofield] asks nothing and the server falls back to the
/// first browser's one-time code. Which set ships is Grayson's call
/// (integration-notes, "Claim: second pass").
enum BlueprintVariant { secret, nofield }

/// Starter ($7/month) or Standard ($25/month, FLOW.md S4 "Bigger server").
enum RenderPlan { starter, standard }

/// The region for a phone in [ianaZone] (for example `America/Chicago`),
/// following RENDER-HANDOFF.md's table: US Pacific, Mountain, Alaska and
/// Hawaii to Oregon; the rest of the Americas to Ohio; Europe, Africa and
/// the Middle East to Frankfurt; Asia and Oceania to Singapore.
///
/// When the zone name is unknown or missing, [utcOffset] decides by the
/// same bands. Virginia is never the default; it is in the picker.
RenderRegion regionForTimeZone(String? ianaZone, Duration utcOffset) {
  final z = ianaZone ?? '';
  if (_west.contains(z) || _usWest.contains(z)) return RenderRegion.oregon;
  if (z.startsWith('America/') ||
      z.startsWith('US/') ||
      z.startsWith('Canada/') ||
      z.startsWith('Brazil/') ||
      z.startsWith('Mexico/') ||
      z.startsWith('Chile/')) {
    return RenderRegion.ohio;
  }
  if (z.startsWith('Europe/') ||
      z.startsWith('Africa/') ||
      z.startsWith('Atlantic/') ||
      _middleEast.contains(z)) {
    return RenderRegion.frankfurt;
  }
  if (z.startsWith('Asia/') ||
      z.startsWith('Australia/') ||
      z.startsWith('Pacific/') ||
      z.startsWith('Indian/')) {
    return RenderRegion.singapore;
  }
  final h = utcOffset.inMinutes / 60;
  if (h <= -7) return RenderRegion.oregon;
  if (h < -1) return RenderRegion.ohio;
  if (h < 5) return RenderRegion.frankfurt;
  return RenderRegion.singapore;
}

/// US zones west of the Central zone, and Canada's and Mexico's Pacific
/// and Mountain zones.
const _west = {
  'America/Los_Angeles',
  'America/Denver',
  'America/Phoenix',
  'America/Boise',
  'America/Anchorage',
  'America/Juneau',
  'America/Sitka',
  'America/Nome',
  'America/Yakutat',
  'America/Metlakatla',
  'America/Adak',
  'America/Vancouver',
  'America/Edmonton',
  'America/Whitehorse',
  'America/Dawson',
  'America/Dawson_Creek',
  'America/Fort_Nelson',
  'America/Yellowknife',
  'America/Inuvik',
  'America/Cambridge_Bay',
  'America/Creston',
  'America/Tijuana',
  'America/Hermosillo',
  'America/Mazatlan',
  'America/Ciudad_Juarez',
  'Pacific/Honolulu',
};

const _usWest = {
  'US/Pacific',
  'US/Mountain',
  'US/Arizona',
  'US/Alaska',
  'US/Aleutian',
  'US/Hawaii',
};

/// Zones under `Asia/` that RENDER-HANDOFF.md groups with Europe ("Middle
/// East").
const _middleEast = {
  'Asia/Amman',
  'Asia/Baghdad',
  'Asia/Bahrain',
  'Asia/Beirut',
  'Asia/Damascus',
  'Asia/Dubai',
  'Asia/Famagusta',
  'Asia/Gaza',
  'Asia/Hebron',
  'Asia/Jerusalem',
  'Asia/Tel_Aviv',
  'Asia/Kuwait',
  'Asia/Muscat',
  'Asia/Nicosia',
  'Asia/Qatar',
  'Asia/Riyadh',
  'Asia/Tehran',
  'Asia/Baku',
  'Asia/Tbilisi',
  'Asia/Yerevan',
  'Asia/Aden',
};

/// The public repository that holds one Blueprint per branch
/// (integration-notes, "Needs Grayson" 1). Not created yet.
const deployRepo = 'https://github.com/312-dev/seam-deploy';

/// The branch of [deployRepo] holding one Blueprint: `gen.sh` writes
/// `<variant>/<region>.yaml` and `<variant>/<region>-standard.yaml`, each to
/// "the root of its branch"; the branch is named after that path:
/// `secret-oregon`, `nofield-frankfurt-standard`. The repository's layout is
/// not settled, so this is the one place to change.
String blueprintBranch(
  BlueprintVariant variant,
  RenderRegion region,
  RenderPlan plan,
) =>
    '${variant.name}-${region.name}'
    '${plan == RenderPlan.standard ? '-standard' : ''}';

/// The Deploy to Render URL for one Blueprint. Render documents only the
/// `repo` parameter, with `/tree/<branch>` to pick a branch
/// (RENDER-HANDOFF.md step 3), so variant, region and plan are all chosen
/// by the branch.
Uri deployUrl({
  required BlueprintVariant variant,
  required RenderRegion region,
  RenderPlan plan = RenderPlan.starter,
  String repo = deployRepo,
}) => Uri.https('render.com', '/deploy', {
  'repo': '$repo/tree/${blueprintBranch(variant, region, plan)}',
});

/// A new `SEAM_CLAIM_SECRET`: 128 bits from the platform's secure random
/// source, as 32 lowercase hex digits (the security workstream's P1 asks
/// for at least 128 bits). The app keeps it in its deploy session and puts
/// it on the clipboard for the one field Render shows.
String newClaimSecret([Random? random]) {
  final r = random ?? Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
