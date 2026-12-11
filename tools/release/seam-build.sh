#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 312.dev LLC
#
# SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
# Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

# Release build of Seam for Android on macOS or Linux: seam-build.ps1 in bash.
# The signing key comes in through the environment and is written only to a
# temporary folder, which is removed when the build ends.
#
#   --mode bundle   Play bundle (.aab), signed with the upload key.
#                   Environment: SEAM_KS_B64 = UPLOAD_KEYSTORE_B64,
#                                SEAM_KS_PASSWORD = UPLOAD_KEYSTORE_PASSWORD.
#   --mode phone    arm64 APK, signed with the app signing key, so it installs
#                   over the Play build of dev.threeonetwo.seam.
#                   Environment: SEAM_KS_B64 = APP_SIGNING_KEYSTORE_B64,
#                                SEAM_KS_PASSWORD = APP_SIGNING_KEYSTORE_PASSWORD.
#
# Both keys are in op://Production/seam-signing; tools/release/README.md has
# the `op run` call that passes them in. --version-code is Seam's one
# versionCode counter and must be higher than any build already uploaded or
# installed.
#
# Both modes are the Play build, so they link Firebase Cloud Messaging for the
# duration of the build and send pushes through --push-gateway. That needs
# SEAM_GOOGLE_SERVICES_JSON, the contents of
# op://Production/seam-push/GOOGLE_SERVICES_JSON. --no-fcm builds without FCM
# or a gateway, as F-Droid does.
#
# SEAM_KLIPY_APP_KEY, when set, builds in the KLIPY GIF picker
# (op://Production/Klipy Seam Testing Key/credential; docs/klipy-gifs.md).
#
# The push gateway, the FCM package and the list of files that linking FCM
# changes are read from play-fcm.ps1, so the two scripts cannot disagree.

set -u

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mode=''
version_code=''
repo="$(cd "$here/../.." && pwd)"
flutter='fvm flutter'
log="${TMPDIR:-/tmp}/seam-build.log"
push_gateway=''
fcm=1

usage() {
  echo "usage: $0 --mode bundle|phone --version-code N [--repo DIR] [--flutter CMD]" >&2
  echo "          [--log FILE] [--push-gateway URL] [--no-fcm]" >&2
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --mode) mode="${2:-}"; shift 2 ;;
    --version-code) version_code="${2:-}"; shift 2 ;;
    --repo) repo="${2:-}"; shift 2 ;;
    --flutter) flutter="${2:-}"; shift 2 ;;
    --log) log="${2:-}"; shift 2 ;;
    --push-gateway) push_gateway="${2:-}"; shift 2 ;;
    --no-fcm) fcm=0; shift ;;
    *) usage ;;
  esac
done

case "$mode" in bundle|phone) ;; *) usage ;; esac
case "$version_code" in ''|*[!0-9]*) usage ;; esac
if [ "$version_code" -lt 3582 ] || [ "$version_code" -gt 2100000000 ]; then usage; fi

# $flutter may be two words ("fvm flutter").
read -r -a flutter_cmd <<<"$flutter"

fcm_ps1="$here/play-fcm.ps1"
# Prints the value of a single-quoted $Name = '...' assignment in play-fcm.ps1.
ps1_value() {
  sed -n "s/^\\\$$1 = '\\(.*\\)'\$/\\1/p" "$fcm_ps1"
}
# Prints the paths in $PlayFcmFiles, with forward slashes.
ps1_fcm_files() {
  sed -n '/^\$PlayFcmFiles = @(/,/^)/p' "$fcm_ps1" | sed -n "s/^ *'\\(.*\\)',\\{0,1\\}\$/\\1/p" | tr '\\' '/'
}

say() { printf '%s\n' "$*" >>"$log"; }
now() { date +%Y-%m-%dT%H:%M:%S%z; }

keydir="$(mktemp -d "${TMPDIR:-/tmp}/seam-ks-XXXXXXXX")"
fcm_backup=''
fcm_files=()
rc=1

unlink_fcm() {
  rm -f "$repo/android/app/google-services.json"
  if [ -z "$fcm_backup" ] || [ ! -d "$fcm_backup" ]; then return; fi
  local f
  for f in "${fcm_files[@]}"; do
    cp -f "$fcm_backup/$f" "$repo/$f"
  done
  rm -rf "$fcm_backup"
  fcm_backup=''
  say 'FCM taken out again'
}

finish() {
  if [ "$fcm" -eq 1 ]; then unlink_fcm; fi
  rm -rf "$keydir"
  if [ -e "$keydir" ]; then say "keydir STILL PRESENT $keydir"; else say "keydir removed $keydir"; fi
  say "DONE $(now)"
  exit "$rc"
}
trap finish EXIT
trap 'exit 1' INT TERM HUP

fail() {
  say "error: $*"
  exit 1
}

say "start $(now) mode $mode versionCode $version_code fcm $fcm repo $repo keydir $keydir"

if [ -z "${SEAM_KS_B64:-}" ] || [ -z "${SEAM_KS_PASSWORD:-}" ]; then
  fail 'SEAM_KS_B64 and SEAM_KS_PASSWORD must be set (see tools/release/README.md)'
fi
if [ "$fcm" -eq 1 ] && [ -z "${SEAM_GOOGLE_SERVICES_JSON:-}" ]; then
  fail 'SEAM_GOOGLE_SERVICES_JSON must be set, or pass --no-fcm (see tools/release/README.md)'
fi

ks="$keydir/key.keystore"
(umask 077 && printf '%s' "$SEAM_KS_B64" | base64 -d >"$ks") || fail 'SEAM_KS_B64 is not base64'
password="$SEAM_KS_PASSWORD"
google_services_json="${SEAM_GOOGLE_SERVICES_JSON:-}"
unset SEAM_KS_B64 SEAM_KS_PASSWORD SEAM_GOOGLE_SERVICES_JSON

# build.gradle.kts refuses a build that has both keys, so clear the other.
unset SEAM_APP_SIGNING_KEYSTORE SEAM_APP_SIGNING_PASSWORD
unset SEAM_UPLOAD_STORE_FILE SEAM_UPLOAD_STORE_PASSWORD SEAM_UPLOAD_KEY_ALIAS SEAM_UPLOAD_KEY_PASSWORD
if [ "$mode" = bundle ]; then
  export SEAM_UPLOAD_STORE_FILE="$ks"
  export SEAM_UPLOAD_STORE_PASSWORD="$password"
  export SEAM_UPLOAD_KEY_PASSWORD="$password"
  export SEAM_UPLOAD_KEY_ALIAS='upload'
  build=(build appbundle --release "--build-number=$version_code")
else
  export SEAM_APP_SIGNING_KEYSTORE="$ks"
  export SEAM_APP_SIGNING_PASSWORD="$password"
  build=(build apk --release --target-platform android-arm64 "--build-number=$version_code")
fi
password=''

cd "$repo" || fail "no repo at $repo"

if [ "$fcm" -eq 1 ]; then
  package="$(ps1_value PlayFcmPackage)"
  [ -n "$push_gateway" ] || push_gateway="$(ps1_value PlayPushGateway)"
  while IFS= read -r f; do fcm_files+=("$f"); done < <(ps1_fcm_files)
  if [ -z "$package" ] || [ -z "$push_gateway" ] || [ "${#fcm_files[@]}" -eq 0 ]; then
    fail "could not read the FCM package, gateway and file list from $fcm_ps1"
  fi

  fcm_backup="$(mktemp -d "${TMPDIR:-/tmp}/seam-fcm-XXXXXXXX")"
  for f in "${fcm_files[@]}"; do
    mkdir -p "$fcm_backup/$(dirname "$f")"
    cp "$repo/$f" "$fcm_backup/$f" || fail "cannot copy $f"
  done

  (umask 077 && printf '%s' "$google_services_json" >"$repo/android/app/google-services.json")
  google_services_json=''

  "${flutter_cmd[@]}" pub add "$package" >>"$log" 2>&1 || fail "flutter pub add $package failed"

  dart='lib/utils/background_push.dart'
  grep -q '//<GOOGLE_SERVICES>' "$dart" || fail "no //<GOOGLE_SERVICES> lines in $dart"
  kotlin='android/app/src/main/kotlin/chat/fluffy/fluffychat/FcmPushService.kt'
  # The class is one block comment: /* on the first line, */ on the last.
  # perl edits in place the same way on macOS and Linux.
  perl -pi -e 's{//<GOOGLE_SERVICES>}{}g' "$dart" || fail "cannot edit $dart"
  perl -pi -e 's{^/\*}{}; s{\*/(?=\r?$)}{}' "$kotlin" || fail "cannot edit $kotlin"

  say "FCM linked, originals in $fcm_backup"
  build+=("--dart-define=SEAM_PUSH_GATEWAY_URL=$push_gateway")
fi

# The KLIPY GIF picker is built in only when SEAM_KLIPY_APP_KEY is set
# (docs/klipy-gifs.md). The key goes to flutter as a define and is never
# written to the log.
if [ -n "${SEAM_KLIPY_APP_KEY:-}" ]; then
  build+=("--dart-define=SEAM_KLIPY_APP_KEY=$SEAM_KLIPY_APP_KEY")
  say "KLIPY key passed"
fi

"${flutter_cmd[@]}" "${build[@]}" >>"$log" 2>&1
rc=$?
say "flutter rc=$rc"
