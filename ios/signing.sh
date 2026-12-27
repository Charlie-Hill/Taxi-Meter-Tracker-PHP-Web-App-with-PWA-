#!/usr/bin/env bash
# Signs the app for your own iPhone without a Mac. Run the first two in Git Bash on Windows; GitHub runs the others.
#   bash signing.sh csr         make a private key and a certificate request to upload to Apple
#   bash signing.sh pack        check Apple's files and bundle them into one GitHub secret, IOS_SIGNING
#   bash signing.sh unpack DIR  (cloud) unpack the secret
#   bash signing.sh sign DIR APP (cloud) sign the built app
# Files stay in a folder outside the repo: it holds your private key, so keep it to yourself.
set -euo pipefail
umask 077
die() { echo "Error: $*" >&2; exit 1; }
work="${SIGNING_DIR:-$HOME/taxi-meter-signing}"

# A provisioning profile is a signed plist. Print it on one line.
plist() { openssl smime -inform der -verify -noverify -in "$1" 2>/dev/null | tr -d '\r\n\t'; }
value() { sed -n "s|.*<key>$2</key> *<[a-z]*>\([^<]*\)<.*|\1|p" <<<"$1"; } # string or date after a key

csr() {
  mkdir -p "$work"; cd "$work"
  [ ! -e key.pem ] || die "$work/key.pem already exists. Its certificate depends on it, so it was left alone."
  openssl genrsa -out key.pem 2048 2>/dev/null
  MSYS_NO_PATHCONV=1 openssl req -new -key key.pem -subj "/CN=Taxi Meter" -out request.certSigningRequest
  echo "Upload this to Apple: $(cygpath -w "$PWD/request.certSigningRequest" 2>/dev/null || echo "$PWD/request.certSigningRequest")"
}

pack() {
  cd "$work" 2>/dev/null || die "Run 'bash signing.sh csr' first."
  shopt -s nullglob
  local cers=(*.cer) profiles=(*.mobileprovision) app="" app_id="" widgets="" widgets_id="" f p id now
  [ -f key.pem ] || die "key.pem is missing from $work. Run 'bash signing.sh csr' first."
  [ ${#cers[@]} = 1 ] || die "Expected one .cer file in $work, found ${#cers[@]}."
  [ ${#profiles[@]} = 2 ] || die "Expected two .mobileprovision files in $work, found ${#profiles[@]}."
  openssl x509 -inform der -in "${cers[0]}" -out cert.pem 2>/dev/null || die "${cers[0]} is not an Apple certificate."
  [ "$(openssl x509 -in cert.pem -noout -pubkey)" = "$(openssl pkey -in key.pem -pubout 2>/dev/null)" ] ||
    die "${cers[0]} was not made from this folder's request. Create the certificate again with request.certSigningRequest."
  openssl x509 -in cert.pem -noout -checkend 0 >/dev/null || die "${cers[0]} has expired."
  local der; der="$(base64 < "${cers[0]}" | tr -d '\r\n')"
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

  for f in "${profiles[@]}"; do
    p="$(plist "$f")"
    [ -n "$p" ] || die "$f is not a provisioning profile."
    [[ "$(value "$p" ExpirationDate)" > "$now" ]] || die "$f has expired."
    [[ "${p// /}" == *"$der"* ]] || die "$f does not include your certificate. Edit the profile, select the certificate and download it again."
    [[ "$p" == *"<key>ProvisionedDevices</key>"* ]] || die "$f has no devices. Make an Ad Hoc profile, not an App Store one."
    id="$(value "$p" application-identifier)"; id="${id#*.}"
    [[ "$id" != *"*"* ]] || die "$f is a wildcard profile. Use an explicit App ID."
    if [[ "$id" == *.widgets ]]; then widgets="$f"; widgets_id="$id"
    else
      app="$f"; app_id="$id"
      [[ "$p" == *"<key>com.apple.developer.carplay-driving-task</key>"* ]] ||
        die "$f does not include CarPlay. Turn the capability on for the App ID $id, then make a NEW profile."
    fi
  done
  [ -n "$app" ] && [ "$widgets_id" = "$app_id.widgets" ] || die "The App IDs must be NAME and NAME.widgets. Found '$app_id' and '$widgets_id'."

  mkdir -p bundle
  [ -s password.txt ] || openssl rand -hex 16 > password.txt
  cp password.txt bundle/password
  # The older algorithms are the ones the macOS keychain can import.
  openssl pkcs12 -export -inkey key.pem -in cert.pem -name TaxiMeter -out bundle/identity.p12 \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 -passout file:password.txt
  openssl x509 -in cert.pem -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' > bundle/fingerprint
  echo "$app_id" > bundle/app_id
  cp "$app" bundle/app.mobileprovision
  cp "$widgets" bundle/widgets.mobileprovision
  tar -czf - -C bundle . | base64 | tr -d '\r\n' > secret.txt
  rm -r bundle
  [ "$(wc -c < secret.txt)" -lt 48000 ] || die "The bundle is too big for a GitHub secret."
  echo "All good: $app_id, with CarPlay."
  if command -v clip >/dev/null; then clip < secret.txt; echo "Copied. Paste it as the value of a GitHub secret named IOS_SIGNING."
  else echo "Paste the contents of $work/secret.txt as the value of a GitHub secret named IOS_SIGNING."; fi
  echo "If your repository is public, the download is a zip with this password: $(cat password.txt)"
}

unpack() {
  mkdir -p "$1"
  base64 --decode <<<"${IOS_SIGNING:?}" | tar -xzf - -C "$1"
}

sign() {
  local dir="$1" app="$2" kc="$1/build.keychain-db" pass bundle profile
  pass="$(cat "$dir/password")"
  security create-keychain -p "$pass" "$kc"
  security set-keychain-settings -lut 3600 "$kc"
  security unlock-keychain -p "$pass" "$kc"
  security import "$dir/identity.p12" -k "$kc" -P "$pass" -T /usr/bin/codesign >/dev/null
  curl -fsSL https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer -o "$dir/wwdr.cer"
  security import "$dir/wwdr.cer" -k "$kc" >/dev/null || true # usually there already
  security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$kc" >/dev/null
  security list-keychains -d user -s "$kc" login.keychain-db

  # Inside out: the widgets, then the app that contains them.
  for bundle in "$app/PlugIns/TaxiWidgets.appex:widgets" "$app:app"; do
    profile="$dir/${bundle##*:}.mobileprovision"; bundle="${bundle%:*}"
    cp "$profile" "$bundle/embedded.mobileprovision"
    security cms -D -i "$profile" > "$dir/profile.plist"
    /usr/libexec/PlistBuddy -x -c "Print :Entitlements" "$dir/profile.plist" > "$dir/entitlements.plist"
    /usr/libexec/PlistBuddy -c "Delete :keychain-access-groups" "$dir/entitlements.plist" 2>/dev/null || true # a wildcard; the app uses its own
    codesign --force --sign "$(cat "$dir/fingerprint")" --keychain "$kc" --generate-entitlement-der --entitlements "$dir/entitlements.plist" "$bundle"
  done
  codesign --verify --deep --strict "$app"
  codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q carplay-driving-task || die "The signed app has no CarPlay entitlement."
  echo "Signed, with CarPlay."
}

case "${1:-}" in
  csr | pack) "$1" ;;
  unpack) unpack "${2:?}" ;;
  sign) sign "${2:?}" "${3:?}" ;;
  *) sed -n '2,7p' "$0" ;;
esac
