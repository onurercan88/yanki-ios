#!/bin/bash
# The repository is public so that the Mac costs nothing. The game is not: it comes in encrypted (EXPORT_KEY) and the logs leave
# encrypted. Whatever is printed here can be read by everybody, so nothing about the Apple account may be printed.
# open: decrypts and unpacks the project. seal: packs and encrypts the logs.
# ready: is everything there that the upload needs? Asked first, because compiling takes most of the time.
# archive: compiles the exported project without signing. upload: signs that archive and sends it to App Store Connect.
# simulate: compiles the self-playing game for the iPhone simulator and lets it play the parts named in PARTS there.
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

# Keeps everything a command says for the encrypted logs. Compilers quote the game's code and signing names the owner of the
# account, so only the outcome is shown.
run() {
  local name="$1" status=0; shift
  "$@" > "logs/$name.log" 2>&1 || status=$?
  if [ $status -eq 0 ]; then echo "$name: done"
  else echo "error: $name failed ($status), $(grep -cE '(^|[^a-z])error:' "logs/$name.log" || true) error lines. Read them with Tools/ios/logs.ps1"; fi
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
  echo "warnings in our own plug-ins: $(grep -cE 'Yanki[A-Za-z]*\.mm.*warning:' logs/archive.log || true)"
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

simulate() {
  if [[ ! "$PARTS" =~ ^[a-z0-9\ ]+$ ]]; then echo "error: parts are names such as: menu testpanel l1 l50"; exit 1; fi
  xcodebuild -version
  find project -name '*.sh' -exec chmod +x {} +
  run compile xcodebuild build -project project/Unity-iPhone.xcodeproj -scheme Unity-iPhone -configuration Release \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath derived ARCHS=arm64 CODE_SIGNING_ALLOWED=NO
  local app; app=$(find derived/Build/Products -maxdepth 2 -name '*.app' -print -quit)
  local id; id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
  local phone; phone=$(xcrun simctl create yanki "$DEVICE")
  run boot xcrun simctl bootstatus "$phone" -b
  run install xcrun simctl install "$phone" "$app"
  local data; data=$(xcrun simctl get_app_container "$phone" "$id" data)
  local part failed=0
  local began; began=$(date '+%Y-%m-%d %H:%M:%S')
  for part in $PARTS; do play "$part" || failed=1; done
  network "$began" "$(basename "$app" .app)" || failed=1
  cp -R ~/Library/Logs/DiagnosticReports logs/crashes 2>/dev/null || true
  return $failed
}

# Whom the game talked to since it started: connections noted by the phone, names looked up, sockets with another end.
# The privacy policy says there are none. The browser and curl do all of it afterwards: were they not noted either, the
# empty lists of the game would prove nothing.
network() {
  local to=logs/network said seen asked control joined; mkdir -p "$to"
  xcrun simctl openurl "$phone" https://www.apple.com/ || true
  curl -s -o /dev/null https://www.apple.com/ || true
  sleep 15
  xcrun simctl spawn "$phone" log show --start "$1" --info --debug --style compact \
    --predicate 'subsystem == "com.apple.network" OR subsystem == "com.apple.CFNetwork"' > "$to/all.txt" 2>&1 || true
  # Columns: date, time, kind, process[pid:thread]
  # An "activity" is how the system times the start of every app; a connection is noted under other names.
  grep -E " $2\[" "$to/all.txt" | grep -vF '[com.apple.network:activity]' > "$to/game.txt" || true
  grep -E ' (MobileSafari|com\.apple\.WebKit\.Networking)\[' "$to/all.txt" > "$to/browser.txt" || true
  said=$(wc -l < "$to/game.txt" | tr -d ' '); seen=$(wc -l < "$to/browser.txt" | tr -d ' ')
  echo "connections: $said lines about the game, $seen about the browser"
  # The Mac looks names up for the simulator, whichever library asks.
  sudo log show --start "$1" --info --debug --style compact --predicate 'process == "mDNSResponder"' > "$to/names.txt" 2>&1 || true
  asked=$(grep -cF "($2)" "$to/names.txt" || true); control=$(grep -cF '(curl)' "$to/names.txt" || true)
  echo "names: $asked lines about the game, $control about curl"
  # Unity's library for the simulator is always the one for developers and waits for Unity's editor (UDP, TCP 55000).
  joined=$(cat logs/*/sockets.txt 2>/dev/null | grep -c -- '->' || true)
  echo "sockets: $joined with another end, seen in $(cat logs/*/sockets.txt 2>/dev/null | grep -c COMMAND || true) looks"
  [ "$seen" -gt 0 ] && [ "$control" -gt 0 ] && [ "$said$asked$joined" = 000 ]
}

# One start of the game, until it ends by itself or time is up. Uses the variables of simulate.
play() {
  local part="$1" second=0 to="logs/$1" pid said game
  mkdir -p "$to"
  # The game never sees arguments given to "launch", so they go in its environment.
  SIMCTL_CHILD_YANKI_TOUR="-tour $part -out $part -patience 4" \
    xcrun simctl launch --console-pty "$phone" "$id" > "$to/console.txt" 2>&1 &
  pid=$!
  while kill -0 $pid 2>/dev/null; do
    game=$(pgrep -f "/$(basename "$app")/" | head -1 || true)
    [ -z "$game" ] || lsof -nP -a -i -p "$game" >> "$to/sockets.txt" 2>/dev/null || true
    sleep 0.3
  done &
  while [ $second -lt 600 ] && kill -0 $pid 2>/dev/null; do
    # What the phone itself shows, with its notch: the first seconds, then now and then.
    if [ $second -lt 12 ] || [ $((second % 20)) -eq 0 ]; then
      xcrun simctl io "$phone" screenshot --type=jpeg --mask=black "$to/phone_$(printf %03d $second).jpg" >/dev/null 2>&1 || true
    fi
    sleep 2; second=$((second + 2))
  done
  xcrun simctl terminate "$phone" "$id" 2>/dev/null || true
  kill $pid 2>/dev/null || true
  cp "$data/Documents/$part"/*.txt "$data/Documents/$part"/save/*.txt "$to/" 2>/dev/null || true
  local picture
  for picture in "$data/Documents/$part"/*.png; do
    if [ -f "$picture" ]; then sips -s format jpeg --resampleHeight 1400 "$picture" --out "$to/$(basename "$picture" .png).jpg" >/dev/null 2>&1 || true; fi
  done
  said=$(grep -ho 'DONE failures.*' "$to"/report_*.txt 2>/dev/null || true)
  echo "$part after $second s: ${said:-did not finish}"
  [[ "$said" == "DONE failures 0, errors 0"* ]]
}

"$1"
