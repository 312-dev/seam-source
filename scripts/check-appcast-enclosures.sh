#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 312.dev LLC
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Fails unless every <enclosure> in a Sparkle appcast downloads from the
# seam-source release of the version being published:
#
#   scripts/check-appcast-enclosures.sh <appcast.xml> <version> [owner/repo]
#
# owner/repo defaults to 312-dev/seam-source. The release workflow runs this
# on the signed appcast in the macOS job and again before the draft release
# is made, so a feed that sends Sparkle anywhere else is never published.

set -euo pipefail

[[ $# -ge 2 ]] || { echo "usage: $0 <appcast.xml> <version> [owner/repo]" >&2; exit 2; }
appcast=$1 version=$2 repo=${3:-312-dev/seam-source}
want="https://github.com/$repo/releases/download/v$version/"

urls=$(grep -o '<enclosure[^>]*>' "$appcast" | sed -n 's/.*[[:space:]]url="\([^"]*\)".*/\1/p')
count=$(grep -o '<enclosure' "$appcast" | wc -l | tr -d ' ')
[[ $count -gt 0 ]] || { echo "$appcast has no <enclosure>" >&2; exit 1; }
[[ $(printf '%s\n' "$urls" | grep -c .) -eq $count ]] || {
  echo "$appcast has an <enclosure> without a url" >&2; exit 1; }

bad=0
while IFS= read -r url; do
  if [[ $url != "$want"* ]]; then
    echo "enclosure points at $url, not under $want" >&2
    bad=1
  fi
done <<< "$urls"
[[ $bad -eq 0 ]] || exit 1
echo "$count enclosure(s) under $want"
