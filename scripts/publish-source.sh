#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 312.dev LLC
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Publishes the Corresponding Source of one Seam release to
# github.com/312-dev/seam-source: the tree at <ref> without the files that are
# not needed to build, install, run or modify the app (EXCLUDE below), plus a
# short README. Each release is one commit on seam-source's main branch,
# tagged v<version>, so seam-source holds nothing but release snapshots.
#
#   scripts/publish-source.sh <ref> <version> [--build] [--push [--tag]]
#
#   <ref>      the commit or tag the release binaries were built from
#   <version>  x.y.z, as in pubspec.yaml at <ref>
#   --build    build the export on its own (flutter pub get, then a macOS
#              debug build) before publishing, to prove it is complete
#   --push     commit the export on seam-source's main and push it; without
#              it the export is left in a temporary directory and its path is
#              printed
#   --tag      also tag that commit v<version> and push the tag. The release
#              workflow leaves this out: it creates a draft release targeting
#              the commit, and GitHub makes the tag when the draft is published
#
# The snapshot commit's SHA is printed as `commit=<sha>`, and appended to
# $GITHUB_OUTPUT when that is set.
#
# SEAM_SOURCE_URL overrides the push target (default
# https://github.com/312-dev/seam-source.git). In CI, the credential is a token
# limited to seam-source (.github/workflows/release.yml).

set -euo pipefail

usage() { echo "usage: $0 <ref> <version> [--build] [--push [--tag]]" >&2; exit 2; }
[[ $# -ge 2 ]] || usage
ref=$1 version=$2; shift 2
build=false push=false tag=false
for arg in "$@"; do
  case $arg in
    --build) build=true ;;
    --push) push=true ;;
    --tag) tag=true ;;
    *) usage ;;
  esac
done
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must be x.y.z" >&2; exit 2; }
if $tag && ! $push; then usage; fi

repo=$(git rev-parse --show-toplevel)
target=${SEAM_SOURCE_URL:-https://github.com/312-dev/seam-source.git}
commit=$(git -C "$repo" rev-parse --verify "$ref^{commit}")

pubspec_version=$(git -C "$repo" show "$commit:pubspec.yaml" | sed -n 's/^version: *\([0-9.]*\).*/\1/p')
[[ $pubspec_version == "$version" ]] || {
  echo "pubspec.yaml at $ref says $pubspec_version, not $version" >&2; exit 1; }

# Not part of the Corresponding Source: design notes and agent notes,
# community and contribution files, issue and CI templates, tests, mockups and
# prototypes, dev tools, and store listing copy. Everything used to build,
# package or sign a release stays, including .github/workflows/release.yml and
# the scripts it calls.
EXCLUDE=(
  docs
  CLAUDE.md
  'STATUS*.md'
  CONTRIBUTING.md
  CODE_OF_CONDUCT.md
  SECURITY.md
  SUPPORT.md
  PRIVACY.md
  README.md
  .github/ISSUE_TEMPLATE
  .github/CODEOWNERS
  .github/pull_request_template.md
  .github/dependabot.yml
  .github/workflows/integrate.yaml
  .github/workflows/flutter_update.yaml
  .github/workflows/matrix_notify.yaml
  .github/workflows/stale.yaml
  .vscode
  test
  integration_test
  tool
  tools/devctl
  android/store
)

pathspec=(.)
for p in "${EXCLUDE[@]}"; do pathspec+=(":(exclude,glob)$p" ":(exclude,glob)$p/**"); done

out=$(mktemp -d "${TMPDIR:-/tmp}/seam-source-$version.XXXXXX")
git -C "$repo" archive --format=tar "$commit" -- "${pathspec[@]}" | tar -x -C "$out"

cat > "$out/README.md" <<EOF
<!--
SPDX-FileCopyrightText: 2026 312.dev LLC

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Seam

All your chats in one place: a Matrix app for chats bridged from other networks.
<https://seam.312.dev>

- Android: [Google Play](https://play.google.com/store/apps/details?id=dev.threeonetwo.seam)
- iPhone, iPad and Mac: [TestFlight](https://testflight.apple.com/join/wcnKmm5D), or the Mac
  disk image from [seam.312.dev/download](https://seam.312.dev/download)
- Windows: [Microsoft Store](https://apps.microsoft.com/detail/9NQ35GKZK2BJ)
- Linux: [Snap Store](https://snapcraft.io/seam)

Source code for each Seam release, published under AGPL-3.0-or-later. See LICENSE.
EOF

echo "exported $commit as $version to $out"

if $build; then
  # The export has no .git: Flutter and the build scripts must not need one.
  (cd "$out" && flutter pub get && flutter build macos --debug)
  echo "export builds: $out/build/macos/Build/Products/Debug"
  rm -rf "$out/build" "$out/.dart_tool"
fi

$push || exit 0

work=$(mktemp -d "${TMPDIR:-/tmp}/seam-source-push.XXXXXX")
trap 'rm -rf "$work"' EXIT
if git ls-remote --exit-code --heads "$target" main >/dev/null 2>&1; then
  git clone -q --depth 1 --branch main "$target" "$work/repo"
  if git -C "$work/repo" ls-remote --exit-code --tags origin "refs/tags/v$version" >/dev/null 2>&1; then
    echo "v$version is already on seam-source" >&2; exit 1
  fi
else
  git init -q -b main "$work/repo"
  git -C "$work/repo" remote add origin "$target"
fi
# Replace the whole tree with the export.
git -C "$work/repo" rm -rq --ignore-unmatch .
cp -R "$out"/. "$work/repo"/
git -C "$work/repo" add -A
git -C "$work/repo" -c user.name='Grayson Adams' -c user.email='gray@grayada.ms' \
  commit -q -m "release: seam $version"
git -C "$work/repo" push -q origin main
sha=$(git -C "$work/repo" rev-parse HEAD)
if $tag; then
  git -C "$work/repo" tag "v$version"
  git -C "$work/repo" push -q origin "refs/tags/v$version"
fi
echo "commit=$sha"
[[ -z ${GITHUB_OUTPUT:-} ]] || echo "commit=$sha" >> "$GITHUB_OUTPUT"
