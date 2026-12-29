#!/bin/sh
set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
app_bundle="${APP_OUTPUT_DIR:-$project_root/build}/API账号聚合.app"
contents_directory="$app_bundle/Contents"
executable_directory="$contents_directory/MacOS"
resource_directory="$contents_directory/Resources"
framework_directory="$contents_directory/Frameworks"
iconset_directory="$project_root/.build/APIAccountHub.iconset"
app_version=${APP_VERSION:-2.0.2}
app_build=${APP_BUILD:-20}

cd "$project_root"
case "$app_version" in
    ''|*[!0-9.]*|.*|*.)
        printf '无效的应用版本：%s\n' "$app_version" >&2
        exit 1
        ;;
esac
case "$app_build" in
    ''|*[!0-9]*)
        printf '无效的构建号：%s\n' "$app_build" >&2
        exit 1
        ;;
esac

set -- -c release --product APIAccountHub --triple arm64-apple-macosx14.0
# The standalone Swift 6.4 command line tools omit the new SwiftUI state macro.
# Use the installed 26.x SDK in that configuration. Full Xcode keeps its default.
developer_dir=$(xcode-select -p)
if [ "$developer_dir" = /Library/Developer/CommandLineTools ] &&
    [ -d "$developer_dir/SDKs/MacOSX26.sdk" ]; then
    case "$(xcrun --sdk macosx --show-sdk-version)" in
        27.*)
            MACOS_SDK_PATH=${MACOS_SDK_PATH:-"$developer_dir/SDKs/MacOSX26.sdk"}
            set -- --build-system native "$@"
            ;;
    esac
fi
if [ -n "${MACOS_SDK_PATH:-}" ]; then
    set -- --sdk "$MACOS_SDK_PATH" "$@"
fi
swift build "$@"
bin_directory=$(swift build "$@" --show-bin-path)
sparkle_framework=$(find "$project_root/.build/artifacts" \
    -type d -path '*/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework' -print -quit)
if [ -z "$sparkle_framework" ]; then
    printf 'SwiftPM 缓存中未找到 Sparkle macOS Framework。\n' >&2
    exit 1
fi
sparkle_public_key=$(cat "$project_root/scripts/sparkle-public-key.txt")
case "$sparkle_public_key" in
    ''|*[!A-Za-z0-9+/=]*)
        printf 'Sparkle 公钥配置无效。\n' >&2
        exit 1
        ;;
esac

mkdir -p "$executable_directory"
cp "$bin_directory/APIAccountHub" "$executable_directory/APIAccountHub"
mkdir -p "$resource_directory" "$framework_directory" "$iconset_directory"
ditto "$sparkle_framework" "$framework_directory/Sparkle.framework"
resource_bundle="$bin_directory/APIAccountHub_APIAccountHub.bundle"
if [ ! -d "$resource_bundle" ]; then
    printf 'SwiftPM 资源目录不存在：%s\n' "$resource_bundle" >&2
    exit 1
fi
ditto "$resource_bundle" "$resource_directory/APIAccountHub_APIAccountHub.bundle"
for resource in \
    PortalCheckIn.js \
    PortalLogin.js \
    AgentRouterGitHubLogin.js \
    PortalAnnouncements.js; do
    cp "$project_root/Sources/APIAccountHub/Resources/$resource" "$resource_directory/$resource"
    cmp "$project_root/Sources/APIAccountHub/Resources/$resource" "$resource_directory/$resource"
done

# SwiftPM and ditto can retain resources from a previous incremental build.
for retired in egg-handoff-loading.mp4 egg-handoff-loading-poster.jpg \
    api-queue-checkin.mp4 api-queue-checkin-poster.jpg egg-loading-credits.txt; do
    rm -f "$resource_directory/$retired" "$resource_directory/APIAccountHub_APIAccountHub.bundle/$retired"
done

icon_source="$iconset_directory/icon_512x512@2x.png"
swift "$project_root/scripts/generate-app-icon.swift" "$icon_source"

create_icon_size() {
    icon_size="$1"
    icon_name="$2"
    sips -z "$icon_size" "$icon_size" "$icon_source" --out "$iconset_directory/$icon_name.png" >/dev/null
}

create_icon_size 16 icon_16x16
create_icon_size 32 icon_16x16@2x
create_icon_size 32 icon_32x32
create_icon_size 64 icon_32x32@2x
create_icon_size 128 icon_128x128
create_icon_size 256 icon_128x128@2x
create_icon_size 256 icon_256x256
create_icon_size 512 icon_256x256@2x
create_icon_size 512 icon_512x512
iconutil -c icns "$iconset_directory" -o "$resource_directory/AppIcon.icns"

cat > "$contents_directory/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>APIAccountHub</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.APIAccountHub</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>API 账号聚合</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$app_version</string>
    <key>CFBundleVersion</key>
    <string>$app_build</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>SUFeedURL</key>
    <string>https://github.com/99thsunset/api-account-hub/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key>
    <string>$sparkle_public_key</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>
    <key>SUScheduledCheckInterval</key>
    <integer>86400</integer>
    <key>SURequireSignedFeed</key>
    <true/>
    <key>SUVerifyUpdateBeforeExtraction</key>
    <true/>
    <key>SURequireFeedBundleIdentifier</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>用于连接您配置的局域网 API 中转站和官网。</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

codesign --force --sign - "$app_bundle"
codesign --verify --deep --strict "$app_bundle"

printf '应用已生成：%s\n' "$app_bundle"
