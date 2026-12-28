#!/bin/bash
# archive: compiles the exported project without signing. upload: signs that archive and sends it to App Store Connect.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p logs
ARCHIVE="$PWD/Yanki.xcarchive"
PLACEHOLDER=com.yankigame.echorun

# Prints the lines that matter and keeps the rest in a file.
run() {
  local log="logs/$1.log"; shift
  local status=0
  "$@" > "$log" 2>&1 || status=$?
  grep -E "(^|[^a-z])(fatal )?error:|\*\* .* \*\*" "$log" | sort -u | head -60 || true
  if [ $status -ne 0 ]; then echo "--- end of $log"; tail -60 "$log"; fi
  return $status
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
  du -sm "$app" "$app"/* | sort -rn | head -12 | tee logs/size.txt
  find "$app" -name '*.xcprivacy'
  xcrun nm -gU "$app"/Frameworks/UnityFramework.framework/UnityFramework 2>/dev/null | grep -i "yanki" | head || true
}

upload() {
  : "${TEAM_ID:?the repository variable TEAM_ID is not set}"
  : "${ASC_KEY_P8:?the secret ASC_KEY_P8 is not set}" "${ASC_KEY_ID:?the secret ASC_KEY_ID is not set}" "${ASC_ISSUER_ID:?the secret ASC_ISSUER_ID is not set}"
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
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
  run upload xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist options.plist -exportPath out \
    -allowProvisioningUpdates -authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"
}

"$1"
