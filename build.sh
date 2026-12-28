#!/bin/bash
# The repository is public so that the Mac costs nothing. The game is not: it comes in encrypted (EXPORT_KEY) and the logs leave
# encrypted. Whatever is printed here can be read by everybody, so nothing about the Apple account may be printed.
# open: decrypts and unpacks the project. seal: packs and encrypts the logs.
# ready: is everything there that the upload needs? Asked first, because compiling takes most of the time.
# archive: compiles the exported project without signing. upload: signs that archive and sends it to App Store Connect.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p logs
ARCHIVE="$PWD/Yanki.xcarchive"
PLACEHOLDER=com.yankigame.echorun

crypt() { openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -md sha256 -salt -pass env:EXPORT_KEY "$@"; }

open() {
  : "${EXPORT_KEY:?the secret EXPORT_KEY is not set: publish.ps1 does that}"
  mkdir project
  crypt -d -in xcode.enc | tar -xzf - -C project
  rm xcode.enc
  ls project | head -40
}

seal() { tar -czf - logs | crypt -e -out logs.enc; }

# Prints the lines that matter and keeps the rest in a file.
run() {
  local name="$1" log="logs/$1.log"; shift
  local status=0
  "$@" > "$log" 2>&1 || status=$?
  if [ "$name" = upload ]; then
    # Signing names the owner of the account: only the encrypted log may.
    if [ $status -eq 0 ]; then echo "sent to App Store Connect"; else echo "error: signing or sending failed, read the logs with Tools/ios/logs.ps1"; fi
    return $status
  fi
  grep -E "(^|[^a-z])(fatal )?error:|\*\* .* \*\*" "$log" | sort -u | head -60 || true
  if [ $status -ne 0 ]; then echo "--- end of $log"; tail -60 "$log"; fi
  return $status
}

ready() {
  local name missing=
  for name in TEAM_ID BUNDLE_ID ASC_KEY_P8 ASC_KEY_ID ASC_ISSUER_ID; do
    if [ -z "${!name:-}" ]; then missing="$missing $name"; fi
  done
  if [ -n "$missing" ]; then echo "error: not set in Settings > Secrets and variables > Actions:$missing"; exit 1; fi
  case "$ASC_KEY_P8" in
    *"BEGIN PRIVATE KEY"*"END PRIVATE KEY"*) ;;
    *) echo "error: ASC_KEY_P8 must be the whole text of the .p8 file, with its BEGIN and END lines"; exit 1 ;;
  esac
  if [[ ! "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]; then echo "error: TEAM_ID must be the ten characters of the membership page"; exit 1; fi
  if [[ ! "$BUNDLE_ID" =~ ^[A-Za-z0-9.-]+$ ]]; then echo "error: BUNDLE_ID may hold letters, digits, dots and hyphens only"; exit 1; fi
  echo "everything is there"
}

archive() {
  xcodebuild -version
  cd project
  # Windows knows no executable bit.
  find . -name '*.sh' -exec chmod +x {} +
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" Info.plist
  if [ -n "${BUNDLE_ID:-}" ]; then
    sed -i '' "s/$PLACEHOLDER/$BUNDLE_ID/g" Unity-iPhone.xcodeproj/project.pbxproj
  elif [ "$MODE" = testflight ]; then
    echo "error: the repository variable BUNDLE_ID is not set"; exit 1
  fi
  echo "version $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist) ($BUILD_NUMBER), $(grep -m1 -o 'PRODUCT_BUNDLE_IDENTIFIER = [^;]*' Unity-iPhone.xcodeproj/project.pbxproj)"
  cd ..
  run archive xcodebuild archive -project project/Unity-iPhone.xcodeproj -scheme Unity-iPhone -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -derivedDataPath derived \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=
  local app; app=$(ls -d "$ARCHIVE"/Products/Applications/*.app)
  echo "--- warnings about our own code"
  grep -E "Yanki[A-Za-z]*\.mm.*warning:" logs/archive.log | sort -u || echo none
  echo "--- the app"
  /usr/libexec/PlistBuddy -c "Print" "$app/Info.plist" | tee logs/info.txt | grep -E "CFBundleIdentifier|CFBundleVersion|CFBundleShortVersion|MinimumOSVersion|DTXcode |DTSDKName"
  du -sm "$app" "$app"/* | sort -rn | sed -n 1,12p | tee logs/size.txt
  find "$app" -name '*.xcprivacy'
}

upload() {
  # A test version has the panel that opens every level: App Store Connect must not let it reach the store.
  local internal=true; case "$EXPORT" in store-*) internal=false ;; esac
  local key="$RUNNER_TEMP/asc.p8"
  trap 'rm -f "$RUNNER_TEMP/asc.p8"' EXIT
  (umask 077; printf '%s\n' "$ASC_KEY_P8" > "$key")
  cat > options.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>uploadSymbols</key><true/>
  <key>testFlightInternalTestingOnly</key><$internal/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
  local status=0
  run upload xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist options.plist -exportPath out \
    -allowProvisioningUpdates -authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" || status=$?
  # What Apple's servers answered is only in here.
  cp -R "${TMPDIR:-/tmp}"/*.xcdistributionlogs logs/ 2>/dev/null || true
  return $status
}

"$1"
