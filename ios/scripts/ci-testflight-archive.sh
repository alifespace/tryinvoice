#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "${ROOT:-$(cd -- "$SCRIPT_DIR/../.." && pwd)}"

RUNNER_TEMP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
XCODEGEN_VERSION="${XCODEGEN_VERSION:-2.42.0}"
UPLOAD_TO_TESTFLIGHT="${UPLOAD_TO_TESTFLIGHT:-false}"
PROJECT="ios/TryInvoice.xcodeproj"
APP_BUNDLE_ID="com.tryinvoice.TryInvoice"
SHARE_BUNDLE_ID="com.tryinvoice.TryInvoice.ShareExtension"
TEMP_PROJECT_SPEC="ios/.testflight-project.yml"
XCCONFIG_PATH="$RUNNER_TEMP/testflight-Release.xcconfig"
EXPORT_OPTIONS="$RUNNER_TEMP/testflight-ExportOptions.plist"
ARCHIVE_PATH="$RUNNER_TEMP/testflight-TryInvoice.xcarchive"
EXPORT_PATH="$RUNNER_TEMP/testflight-export"
DERIVED_DATA="$RUNNER_TEMP/testflight-DerivedData"
KEYCHAIN_PATH="$RUNNER_TEMP/testflight-signing.keychain-db"
CERT_PATH="$RUNNER_TEMP/testflight-signing.p12"
APP_PROFILE="$RUNNER_TEMP/testflight-app.mobileprovision"
SHARE_PROFILE="$RUNNER_TEMP/testflight-share.mobileprovision"
AUTH_KEY="$RUNNER_TEMP/testflight-asc.p8"
PROFILE_DIR="$HOME/Library/MobileDevice/Provisioning Profiles"
TOOL_DIR="$RUNNER_TEMP/testflight-xcodegen-$XCODEGEN_VERSION"
REQUIRED_SECRETS="APPLE_TEAM_ID APPLE_SIGNING_CERT_P12_BASE64 APPLE_SIGNING_CERT_PASSWORD \
APPLE_PROVISIONING_PROFILE_APP_BASE64 APPLE_PROVISIONING_PROFILE_SHARE_EXT_BASE64 \
APP_STORE_CONNECT_API_KEY_ID APP_STORE_CONNECT_API_ISSUER_ID APP_STORE_CONNECT_API_KEY_P8_BASE64 \
TRYINVOICE_RELEASE_API_BASE_URL TRYINVOICE_RELEASE_SUPABASE_URL TRYINVOICE_RELEASE_SUPABASE_ANON_KEY"

cleanup() {
  security delete-keychain "$KEYCHAIN_PATH" >/dev/null 2>&1 || true
  rm -rf "$CERT_PATH" "$AUTH_KEY" "$APP_PROFILE" "$SHARE_PROFILE" "$TEMP_PROJECT_SPEC" \
    "$XCCONFIG_PATH" "$EXPORT_OPTIONS" "$ARCHIVE_PATH" "$EXPORT_PATH" "$DERIVED_DATA" "$TOOL_DIR.zip"
}
trap cleanup EXIT

if [[ "$UPLOAD_TO_TESTFLIGHT" == "true" ]]; then
  for name in $REQUIRED_SECRETS; do
    if [[ -z "${!name:-}" ]]; then
      echo "Missing required secret: $name" >&2
      exit 1
    fi
  done
fi

case "$XCODEGEN_VERSION" in
  2.42.0) EXPECTED_SHA256="a760b4bf97460341316a2c00d8c87b2946c6c2729eb57e9a72abb3ef7bc0ef82" ;;
  *) echo "Unsupported XcodeGen version: $XCODEGEN_VERSION" >&2; exit 1 ;;
esac

mkdir -p "$TOOL_DIR"
curl -fsSL -o "$TOOL_DIR.zip" \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN_VERSION/xcodegen.zip"
if [[ "$(shasum -a 256 "$TOOL_DIR.zip" | awk '{print $1}')" != "$EXPECTED_SHA256" ]]; then
  echo "XcodeGen archive SHA-256 mismatch" >&2
  exit 1
fi
unzip -q -o "$TOOL_DIR.zip" -d "$TOOL_DIR"
export PATH="$TOOL_DIR/xcodegen/bin:$PATH"

profile_field() { security cms -D -i "$1" | plutil -extract "$2" raw -; }

install_profile() {
  mkdir -p "$PROFILE_DIR"
  cp "$1" "$PROFILE_DIR/$(profile_field "$1" UUID).mobileprovision"
}

setup_signing() {
  local password
  printf '%s' "$APPLE_SIGNING_CERT_P12_BASE64" | base64 --decode > "$CERT_PATH"
  printf '%s' "$APPLE_PROVISIONING_PROFILE_APP_BASE64" | base64 --decode > "$APP_PROFILE"
  printf '%s' "$APPLE_PROVISIONING_PROFILE_SHARE_EXT_BASE64" | base64 --decode > "$SHARE_PROFILE"
  printf '%s' "$APP_STORE_CONNECT_API_KEY_P8_BASE64" | base64 --decode > "$AUTH_KEY"
  APP_PROFILE_NAME="$(profile_field "$APP_PROFILE" Name)"
  SHARE_PROFILE_NAME="$(profile_field "$SHARE_PROFILE" Name)"
  install_profile "$APP_PROFILE"
  install_profile "$SHARE_PROFILE"
  password="$(openssl rand -hex 24)"
  security create-keychain -p "$password" "$KEYCHAIN_PATH"
  security set-keychain-settings -lut 3600 "$KEYCHAIN_PATH"
  security unlock-keychain -p "$password" "$KEYCHAIN_PATH"
  security import "$CERT_PATH" -k "$KEYCHAIN_PATH" \
    -P "$APPLE_SIGNING_CERT_PASSWORD" -T /usr/bin/codesign
  security set-key-partition-list -S apple-tool:,apple:,codesign: \
    -s -k "$password" "$KEYCHAIN_PATH" >/dev/null
  security list-keychains -d user -s "$KEYCHAIN_PATH" \
    $(security list-keychains -d user | tr -d '"')
}

write_project_overrides() {
  {
    printf 'include:\n  - project.yml\ntargets:\n'
    for pair in "TryInvoice:$APP_PROFILE_NAME" "TryInvoiceShareExtension:$SHARE_PROFILE_NAME"; do
      printf '  %s:\n    settings:\n      configs:\n        Release:\n' "${pair%%:*}"
      printf '          DEVELOPMENT_TEAM: "%s"\n' "$APPLE_TEAM_ID"
      printf '          CODE_SIGN_IDENTITY: "Apple Distribution"\n'
      printf '          PROVISIONING_PROFILE_SPECIFIER: "%s"\n' "${pair#*:}"
    done
  } > "$TEMP_PROJECT_SPEC"
}

escape_url() { printf '%s' "$1" | sed 's#https://#https:/$()/#g'; }

write_xcconfig() {
  {
    printf 'API_BASE_URL = %s\n' "$(escape_url "$TRYINVOICE_RELEASE_API_BASE_URL")"
    printf 'SUPABASE_URL = %s\n' "$(escape_url "$TRYINVOICE_RELEASE_SUPABASE_URL")"
    printf 'SUPABASE_ANON_KEY = %s\n' "$TRYINVOICE_RELEASE_SUPABASE_ANON_KEY"
  } > "$XCCONFIG_PATH"
}

write_export_options() {
  cat > "$EXPORT_OPTIONS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>manual</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>provisioningProfiles</key>
  <dict>
    <key>$APP_BUNDLE_ID</key><string>$APP_PROFILE_NAME</string>
    <key>$SHARE_BUNDLE_ID</key><string>$SHARE_PROFILE_NAME</string>
  </dict>
</dict>
</plist>
PLIST
}

if [[ "$UPLOAD_TO_TESTFLIGHT" != "true" ]]; then
  xcodegen generate --spec ios/project.yml
  xcodebuild build -project "$PROJECT" -scheme TryInvoice -configuration Release \
    -destination "generic/platform=iOS" -derivedDataPath "$DERIVED_DATA" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
  exit 0
fi

setup_signing
write_project_overrides
write_xcconfig
write_export_options
xcodegen generate --spec "$TEMP_PROJECT_SPEC"
mkdir -p "$EXPORT_PATH"
xcodebuild archive -project "$PROJECT" -scheme TryInvoice -configuration Release \
  -destination "generic/platform=iOS" -archivePath "$ARCHIVE_PATH" \
  -derivedDataPath "$DERIVED_DATA" -xcconfig "$XCCONFIG_PATH" \
  CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES
xcodebuild -exportArchive -archivePath "$ARCHIVE_PATH" -exportPath "$EXPORT_PATH" \
  -exportOptionsPlist "$EXPORT_OPTIONS" -authenticationKeyPath "$AUTH_KEY" \
  -authenticationKeyID "$APP_STORE_CONNECT_API_KEY_ID" \
  -authenticationKeyIssuerID "$APP_STORE_CONNECT_API_ISSUER_ID"
