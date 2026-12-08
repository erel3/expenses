# Expenses: owner-only macOS app. SwiftPM builds the binaries; `just app` wraps them into
# dist/Expenses.app with the widget inside and the App Intents metadata (no Xcode project,
# Batteries' recipe).

sign_id := env("CODESIGN_ID", "Developer ID Application: Andrey Kim (73R36N2A46)")
notarize_profile := env("NOTARIZE_PROFILE", "Notarize")
# The Mac App Store build signs with these (`just appstore-mac`).
store_sign_id := env("STORE_CODESIGN_ID", "Apple Distribution: Andrey Kim (73R36N2A46)")
installer_id := env("INSTALLER_ID", "3rd Party Mac Developer Installer: Andrey Kim (73R36N2A46)")
app := "dist/Expenses.app"
appex := app + "/Contents/PlugIns/ExpensesWidget.appex"

# Build the core library, the app and the widget binaries (debug)
build:
  swift build

# Parse every file of the app's iCloud container again into the Mac's copy,
# ~/.local/share/expenses/payments.json (read only: the iCloud files are the apps' to write). The
# statement merge's report goes to the terminal.
reparse:
  #!/usr/bin/env bash
  set -euo pipefail
  swift build -c release --product ExpensesApp
  store="$HOME/.local/share/expenses"
  mkdir -p "$store"
  "$(swift build -c release --show-bin-path)/ExpensesApp" --reparse > "$store/payments.json.new"
  mv "$store/payments.json.new" "$store/payments.json"

# Build and sign dist/Expenses.app with the widget inside. Installs and launches nothing.
app: (_bundle "direct")

# Sandboxed, no updater (`-DAPPSTORE`), signed for the store. Needs the two Mac App Store profiles
# (Apple Developer → Profiles → Mac App Store Connect: "Expenses Mac App Store" for
# com.akim.expenses, "Expenses Widget Mac App Store" for com.akim.expenses.widget) saved as
# ~/.local/share/expenses/profiles/Expenses_Mac_App_Store.provisionprofile and
# Expenses_Widget_Mac_App_Store.provisionprofile.
# The Mac App Store build: dist/Expenses.pkg, for Transporter
appstore-mac: (_bundle "appstore")
  productbuild --component "{{app}}" /Applications --sign "{{installer_id}}" dist/Expenses.pkg
  @echo "Built dist/Expenses.pkg: drag it into Transporter"

# Needs the App Store Connect API key in ~/.appstoreconnect/private_keys/AuthKey_<id>.p8, its id
# and issuer id in ASC_KEY_ID / ASC_ISSUER or ~/.local/share/expenses/asc-key-id / asc-issuer
# (kept out of the repo).
# Builds the Mac App Store package and uploads it, no Transporter
appstore-mac-upload: appstore-mac
  #!/usr/bin/env bash
  set -euo pipefail
  dir="$HOME/.local/share/expenses"
  key="${ASC_KEY_ID:-$(cat "$dir/asc-key-id" 2>/dev/null || true)}"
  issuer="${ASC_ISSUER:-$(cat "$dir/asc-issuer" 2>/dev/null || true)}"
  [ -n "$key" ] && [ -n "$issuer" ] || { echo "no API key id / issuer id: see the comment above this recipe"; exit 1; }
  xcrun altool --upload-app -f dist/Expenses.pkg -t macos --apiKey "$key" --apiIssuer "$issuer"

_bundle variant:
  #!/usr/bin/env bash
  set -euo pipefail
  profiles="$HOME/.local/share/expenses/profiles"
  if [ "{{variant}}" = appstore ]; then
    flags=(-Xswiftc -DAPPSTORE)
    sign="{{store_sign_id}}"
    app_entitlements=App/Expenses-AppStore.entitlements
    widget_entitlements=Widget/Widget-AppStore.entitlements
    app_profile="$profiles/Expenses_Mac_App_Store.provisionprofile"
    widget_profile="$profiles/Expenses_Widget_Mac_App_Store.provisionprofile"
  else
    flags=()
    sign="{{sign_id}}"
    app_entitlements=App/Expenses.entitlements
    widget_entitlements=Widget/Widget.entitlements
    # The Developer ID profile that allows the app's iCloud container (Apple Developer → Profiles,
    # "Expenses Developer ID"); without it macOS refuses to launch the signed app.
    app_profile="$profiles/Expenses_Developer_ID.provisionprofile"
    widget_profile=""
  fi
  for profile in "$app_profile" $widget_profile; do [ -f "$profile" ] || { echo "missing $profile"; exit 1; }; done
  swift build -c release ${flags[@]+"${flags[@]}"}
  bin=$(swift build -c release ${flags[@]+"${flags[@]}"} --show-bin-path)
  rm -rf "{{app}}"
  mkdir -p "{{app}}/Contents/MacOS" "{{app}}/Contents/Resources" "{{appex}}/Contents/MacOS" "{{appex}}/Contents/Resources"
  cp "$bin/ExpensesApp" "{{app}}/Contents/MacOS/Expenses"
  cp "$bin/ExpensesWidget" "{{appex}}/Contents/MacOS/ExpensesWidget"
  # Siri and Shortcuts find the app's intents (SpendingIntent) only through Metadata.appintents,
  # which Xcode writes and `swift build` does not: made here from the compiler's const values,
  # as Xcode's "Extract App Intents Metadata" step does.
  objects="$(dirname "$(dirname "$bin")")/Intermediates.noindex/Expenses.build/Release/ExpensesApp-p.build/Objects-normal/arm64"
  test -f "$objects/ExpensesApp-primary.swiftconstvalues" || { echo "no App Intents const values in $objects"; exit 1; }
  echo "$objects/ExpensesApp-primary.swiftconstvalues" > "$objects/constvalues.list"
  xcrun appintentsmetadataprocessor --output "{{app}}/Contents/Resources" --module-name ExpensesApp \
    --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" --platform-family macOS \
    --deployment-target 15.0 --target-triple arm64-apple-macos15.0 --binary-file "{{app}}/Contents/MacOS/Expenses" \
    --source-file-list "$objects/ExpensesApp.SwiftFileList" --swift-const-vals-list "$objects/constvalues.list" 2>&1 | grep -v "^20.. " || true
  test -f "{{app}}/Contents/Resources/Metadata.appintents/extract.actionsdata" || { echo "App Intents metadata missing"; exit 1; }
  cp App/PrivacyInfo.xcprivacy "{{app}}/Contents/Resources/"
  cp App/PrivacyInfo.xcprivacy "{{appex}}/Contents/Resources/"
  cp App/Info.plist "{{app}}/Contents/Info.plist"
  # Assets.car (CFBundleIconName, what newer macOS reads) plus AppIcon.icns for older readers
  # Absolute paths: actool resolves relative ones against $PWD, which an earlier `cd iOS` in the same
  # just run left pointing at iOS/ (seen 2026-11-25: "output directory … iOS/dist … does not exist").
  xcrun actool "{{justfile_directory()}}/App/Assets.xcassets" --compile "{{justfile_directory()}}/{{app}}/Contents/Resources" --platform macosx \
    --minimum-deployment-target 15.0 --app-icon AppIcon --output-partial-info-plist /dev/null >/dev/null
  cp Widget/Info.plist "{{appex}}/Contents/Info.plist"
  version=$(cat VERSION)
  build=$(date +%y%m%d%H%M)
  for plist in "{{app}}/Contents/Info.plist" "{{appex}}/Contents/Info.plist"; do
    plutil -replace CFBundleShortVersionString -string "$version" "$plist"
    plutil -replace CFBundleVersion -string "$build" "$plist"
  done
  cp "$app_profile" "{{app}}/Contents/embedded.provisionprofile"
  [ -z "$widget_profile" ] || cp "$widget_profile" "{{appex}}/Contents/embedded.provisionprofile"
  # Extended attributes (provenance, Finder info) would ride into the pkg as ._ files.
  xattr -cr "{{app}}"
  # Inside out: the extension first, then the app that seals it.
  ts="--timestamp=none"; [ "${RELEASE:-0}" = 1 ] || [ "{{variant}}" = appstore ] && ts="--timestamp"
  codesign --force "$ts" -o runtime --entitlements "$widget_entitlements" --sign "$sign" "{{appex}}"
  codesign --force "$ts" -o runtime --entitlements "$app_entitlements" --sign "$sign" "{{app}}"
  codesign --verify --deep --strict "{{app}}"
  echo "Built {{app}} v$version ({{variant}})"

# Owner only: quits a running copy, replaces /Applications/Expenses.app and registers its widget.
# Launching it stays a separate step: `open /Applications/Expenses.app`.
install: app
  pkill -x Expenses || true
  # A widget process from the old build keeps reporting the old version, and WidgetKit then rejects
  # every snapshot ("Bundle version did not match"). macOS relaunches it from the new build.
  pkill -x ExpensesWidget || true
  rm -rf /Applications/Expenses.app
  ditto "{{app}}" /Applications/Expenses.app
  # An app never opened is unknown to LaunchServices, and the widget gallery ignores its extension.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R /Applications/Expenses.app
  pluginkit -a /Applications/Expenses.app/Contents/PlugIns/ExpensesWidget.appex

# Release, as Batteries and LidGuard do: bump VERSION (BUMP=patch|minor|major), build with a secure
# timestamp, notarize and staple, commit, tag, push, publish a GitHub release with the zip. Needs
# RELEASE_NOTES.md. The installed app finds it there (Updater: every 12 h, offers it, never silent).
release:
  #!/usr/bin/env bash
  set -euo pipefail
  test -f RELEASE_NOTES.md || { echo "Error: RELEASE_NOTES.md is required. Write release notes first."; exit 1; }
  test -z "$(git status --porcelain -- . ':!RELEASE_NOTES.md')" || { echo "Error: commit your changes first."; exit 1; }
  IFS=. read -r major minor patch < VERSION
  case "${BUMP:-patch}" in
    major) version="$((major + 1)).0.0" ;;
    minor) version="$major.$((minor + 1)).0" ;;
    *) version="$major.$minor.$((patch + 1))" ;;
  esac
  echo "$version" > VERSION
  RELEASE=1 just app
  ditto -c -k --keepParent "{{app}}" dist/notarize.zip
  xcrun notarytool submit dist/notarize.zip --keychain-profile "{{notarize_profile}}" --wait
  xcrun stapler staple "{{app}}"
  rm -f dist/notarize.zip
  zip="dist/Expenses-$version.zip"
  ditto -c -k --keepParent "{{app}}" "$zip"
  git add VERSION
  git commit -m "chore: bump version to $version"
  git tag "v$version"
  git push origin main --tags
  gh release create "v$version" "$zip" --repo Erel3/expenses --title "v$version" --notes-file RELEASE_NOTES.md
  rm -f RELEASE_NOTES.md
  echo "Released v$version"

# Redraw the app icon set (Scripts/generate_icon.swift); `just icon preview.png` also writes a 1024 px PNG
icon *preview:
  swift Scripts/generate_icon.swift {{preview}}

# Unit and render tests. `EXPENSES_RENDER_DIR=/dir just test` also writes the rendered PNGs.
test:
  swift test

lint:
  swiftlint --strict

# The 20-year scale test (architecture v2), release build: `EXPENSES_PERF_YEARS=2 just perf` for a
# quick run, `EXPENSES_PERF_DUMP=/dir` also writes the made-up files.
perf:
  EXPENSES_PERF=1 swift test -c release --filter PerfTests

clean:
  rm -rf .build dist

# ── iPhone ───────────────────────────────────────────────────────────

# Generate iOS/Expenses.xcodeproj from iOS/project.yml (XcodeGen; the project is not committed)
ios-project:
  @[ -f ".build/ios/Handle Payment.shortcut" ] || just _automation
  cd iOS && xcodegen generate --quiet

# The ready automation the iPhone app ships (CaptureSetupView.automationFile): iOS/Handle Payment.plist
# (the owner's "Handle Payment", nothing personal) signed for anyone by the Shortcuts CLI. Apple's
# certificate lasts about 13 months, so every App Store build signs it afresh. Needs this Mac signed
# in to iCloud; the CLI reads only a binary plist named .shortcut.
_automation:
  #!/usr/bin/env bash
  set -euo pipefail
  mkdir -p .build/ios
  plutil -convert binary1 -o .build/ios/automation.shortcut "iOS/Handle Payment.plist"
  shortcuts sign --mode anyone --input .build/ios/automation.shortcut --output ".build/ios/Handle Payment.shortcut"

# The paired iPhone's id, read from devicectl, never hardcoded. Its state reads "available (paired)"
# or "connected (no DDI)" (no developer disk image yet: xcodebuild mounts it); never "unavailable".
_iphone:
  @xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && /physical/ && !/unavailable/ { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i; exit }'

# Build an Ad Hoc .ipa for the registered iPhone: archive, then export signed for "release-testing":
# one year per profile, never published. It still needs Developer Mode on (see ios-install). The first run registers the paired iPhone in the team (it has to be
# connected and unlocked then) and creates the profiles; later runs need no device at all.
ios-build: ios-project
  #!/usr/bin/env bash
  set -euo pipefail
  rm -rf .build/ios/Expenses.xcarchive .build/ios/export
  xcodebuild -project iOS/Expenses.xcodeproj -scheme ExpensesPhone -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath .build/ios -archivePath .build/ios/Expenses.xcarchive \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration archive | tail -2
  xcodebuild -exportArchive -archivePath .build/ios/Expenses.xcarchive -exportOptionsPlist iOS/ExportOptions.plist \
    -exportPath .build/ios/export -allowProvisioningUpdates | tail -2
  ls .build/ios/export/*.ipa

# Archives like ios-build, then signs for the App Store and uploads it to App Store Connect
# (TestFlight first, then review). Needs the app record in App Store Connect.
ios-appstore: _automation ios-project
  #!/usr/bin/env bash
  set -euo pipefail
  rm -rf .build/ios/Expenses.xcarchive .build/ios/appstore
  xcodebuild -project iOS/Expenses.xcodeproj -scheme ExpensesPhone -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath .build/ios -archivePath .build/ios/Expenses.xcarchive \
    -allowProvisioningUpdates MARKETING_VERSION="$(cat VERSION)" CURRENT_PROJECT_VERSION="$(date +%y%m%d%H%M)" archive | tail -2
  xcodebuild -exportArchive -archivePath .build/ios/Expenses.xcarchive -exportOptionsPlist iOS/ExportOptions-AppStore.plist \
    -exportPath .build/ios/appstore -allowProvisioningUpdates | tail -3

# Owner only: install the last ios-build on the paired iPhone (connected, unlocked). Developer Mode
# stays on: since iOS 16 any app installed from an .ipa, Ad Hoc included, by devicectl, Finder or
# Apple Configurator alike, needs it to open (Apple's docs; seen 2026-11-25). Only App Store,
# TestFlight (90-day builds) or enterprise apps run without it.
ios-install:
  #!/usr/bin/env bash
  set -euo pipefail
  device=$(just _iphone)
  test -n "$device" || { echo "no connected iPhone (xcrun devicectl list devices)"; exit 1; }
  xcrun devicectl device install app --device "$device" .build/ios/export/Expenses.ipa | tail -2

# Simulator build, unsigned: checks the iPhone target compiles without a certificate
ios-check: ios-project
  #!/usr/bin/env bash
  # Compiles for a device without signing: no simulator runtime needed (none is installed, and the
  # simulator destination used to build nothing while printing nothing). Fails when the build fails.
  set -euo pipefail
  xcodebuild -project iOS/Expenses.xcodeproj -scheme ExpensesPhone -destination 'generic/platform=iOS' \
    -derivedDataPath .build/ios-check CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
