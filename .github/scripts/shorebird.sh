#!/usr/bin/env bash
# 用法：bash .github/scripts/shorebird.sh release|patch android|ios|windows|macos|linux
set -euo pipefail
mode="${1:?Expected release or patch}"
platform="${2:?Expected platform}"
case "$platform" in
  android|ios|windows|macos|linux) ;;
  *) echo "Unsupported Shorebird platform: $platform" >&2; exit 1 ;;
esac
cli=shorebird
# Git Bash 默认找到的是 Unix 引导脚本。Windows 上显式使用原生入口。
if [[ "${RUNNER_OS:-}" == Windows ]]; then cli=shorebird.bat; fi
version="$(awk '/^version:/{print $2; exit}' pubspec.yaml)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+\+[1-9][0-9]*$ ]] || exit 1
name="${version%+*}"
build="${version#*+}"
case "$mode" in
  release)
    [[ "${GITHUB_REF_NAME:?}" == "v$name" ]] || exit 1
    ;;
  patch)
    [[ "${BASE_VERSION:?}" == "$version" ]] || {
      echo "::error::Patch base must match pubspec.yaml ($version)" >&2
      exit 1
    }
    [[ "${TRACK:?}" == stable || "$TRACK" == staging ]] || exit 1
    ;;
  *) exit 1 ;;
esac
: "${SHOREBIRD_TOKEN:?Set the SHOREBIRD_TOKEN Actions secret}"
# CLI 将应用 ID 作为字符串处理。只接受可安全写入配置的单个 ID，避免把控制台链接填进来。
: "${SHOREBIRD_APP_ID:?Set the SHOREBIRD_APP_ID repository variable}"
if [[ "$SHOREBIRD_APP_ID" =~ ^[0-9]+$ ]]; then
  echo '::error::SHOREBIRD_APP_ID looks like an organization number. Use the Koyze app ID from shorebird apps list.' >&2
  exit 1
fi
[[ "$SHOREBIRD_APP_ID" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]+$ ]] || {
  echo '::error::Expected the app ID from shorebird apps list in SHOREBIRD_APP_ID' >&2
  exit 1
}
SHOREBIRD_BASE_URL="${SHOREBIRD_BASE_URL:-}"
if [[ -n "$SHOREBIRD_BASE_URL" ]]; then
  if [[ "$SHOREBIRD_BASE_URL" == */ ]] ||
     [[ ! "$SHOREBIRD_BASE_URL" =~ ^https://[A-Za-z0-9._-]+(:[0-9]+)?(/[A-Za-z0-9._~/-]*)?$ ]]; then
    echo '::error::SHOREBIRD_BASE_URL must be an https:// URL without a trailing slash' >&2
    exit 1
  fi
  # 客户端打包写入自定义反代域名，但 CI 里的 shorebird CLI 发布仍直连官方接口，
  # 避免反代需要暴露发布端管理接口。
  export SHOREBIRD_HOSTED_URL="${SHOREBIRD_HOSTED_URL:-https://api.shorebird.dev}"
fi

# 只为这次 CI 构建添加资源。普通 Flutter 包、Web 构建副本不依赖账号或占位 ID。
[[ ! -e shorebird.yaml ]] || { echo 'shorebird.yaml already exists' >&2; exit 1; }
original="$(mktemp -d)"
cp pubspec.yaml "$original/pubspec.yaml"
restore_project() {
  cp "$original/pubspec.yaml" pubspec.yaml
  if [[ -f "$original/Release.entitlements" ]]; then
    cp "$original/Release.entitlements" macos/Runner/Release.entitlements
  fi
  rm -f shorebird.yaml "$original/pubspec.yaml" "$original/Release.entitlements"
  rmdir "$original"
}
trap restore_project EXIT
cat > shorebird.yaml <<EOF
app_id: $SHOREBIRD_APP_ID
auto_update: false
patch_verification: strict
EOF
if [[ -n "$SHOREBIRD_BASE_URL" ]]; then
  printf 'base_url: %s\n' "$SHOREBIRD_BASE_URL" >> shorebird.yaml
fi
# 只改顶层 flutter 段。兼容 macOS 的 BSD 工具和已声明其他资源的项目。
awk '
  /^flutter:$/ { section=1; found=1 }
  section && /^[^[:space:]#]/ && !/^flutter:$/ { section=0 }
  { print }
  section && /^  assets: *$/ { print "    - shorebird.yaml" }
  END { if (!found) exit 1 }
' "$original/pubspec.yaml" > pubspec.yaml
if ! grep -qx '    - shorebird.yaml' pubspec.yaml; then
  awk '{ print } /^flutter:$/ { print "  assets:"; print "    - shorebird.yaml" }' \
    "$original/pubspec.yaml" > pubspec.yaml
fi

verify_config() {
  local config="$1"
  if ! grep -Eq "^app_id: *$SHOREBIRD_APP_ID[[:space:]]*$" <<< "$config" ||
     ! grep -Eq '^auto_update: *false[[:space:]]*$' <<< "$config" ||
     ! grep -Eq '^patch_verification: *strict[[:space:]]*$' <<< "$config" ||
     ! grep -Eq '^patch_public_key: *[A-Za-z0-9+/]+={0,2}[[:space:]]*$' <<< "$config" ||
     grep -Eq '^channel:' <<< "$config"; then
    echo "::error::Invalid Shorebird settings or missing signing key in $platform package" >&2
    exit 1
  fi
  if [[ -n "$SHOREBIRD_BASE_URL" ]]; then
    if ! grep -Fqx "base_url: $SHOREBIRD_BASE_URL" <<< "$config"; then
      echo "::error::Missing expected base_url in $platform package" >&2
      exit 1
    fi
  elif grep -Eq '^base_url:' <<< "$config"; then
    echo "::error::Unexpected base_url in $platform package" >&2
    exit 1
  fi
}

# CLI 从实际产物读取版本。核对上传清单，避免错用其他平台或构建号的基线。
verify_manifest() {
  local manifest="$1" expected="$2"
  if ! grep -Fq "\"release_version\": \"$expected\"" "$manifest" ||
     ! grep -Fq "\"release_type\": \"$platform\"" "$manifest" ||
     ! grep -Fq "\"app_id\": \"$SHOREBIRD_APP_ID\"" "$manifest" ||
     ! grep -Fq '"mode": "managed"' "$manifest" ||
     ! grep -Eq '"key_id": [0-9]+' "$manifest"; then
    echo "::error::Expected a managed-signed $platform baseline for $expected in $manifest" >&2
    exit 1
  fi
}

args=(--no-tree-shake-icons)
if [[ "$platform" == ios ]]; then
  # 基线和补丁都产出未签名 xcarchive，用户自行签名侧载。
  args+=(--no-codesign)
elif [[ "$platform" == macos ]]; then
  # Flutter 3.44 的双架构补丁需要此权限。仅为 Shorebird 构建临时添加。
  entitlements=macos/Runner/Release.entitlements
  cp "$entitlements" "$original/Release.entitlements"
  export PATH="/usr/libexec:$PATH"
  PlistBuddy -c 'Add :com.apple.security.cs.allow-unsigned-executable-memory bool true' "$entitlements"
fi

if [[ "$platform" != android ]]; then
  if [[ "$mode" == patch ]]; then
    "$cli" patch "$platform" --release-version="$version" --track="$TRACK" "${args[@]}"
    exit 0
  fi
  "$cli" release "$platform" --flutter-version=3.44.9 --no-upload "${args[@]}"
  manifest="build/shorebird/release-$platform.json"
  if [[ "$platform" == windows ]]; then manifest=build/shorebird/release-windows-x64.json; fi
  verify_manifest "$manifest" "$version"
  case "$platform" in
    ios)
      apps=(build/ios/archive/*.xcarchive/Products/Applications/Runner.app)
      [[ ${#apps[@]} == 1 && -d "${apps[0]}" ]]
      assets="${apps[0]}/Frameworks/App.framework/flutter_assets"
      ;;
    macos)
      app=build/macos/Build/Products/Release/Koyze.app
      framework="$app/Contents/Frameworks/App.framework"
      lipo "$app/Contents/MacOS/Koyze" -verify_arch arm64 x86_64
      lipo "$framework/App" -verify_arch arm64 x86_64
      codesign -d --entitlements - "$app" > "$RUNNER_TEMP/koyze-entitlements.plist"
      for key in com.apple.security.cs.allow-unsigned-executable-memory com.apple.security.network.client; do
        [[ "$(PlistBuddy -c "Print :$key" "$RUNNER_TEMP/koyze-entitlements.plist")" == true ]]
      done
      assets="$framework/Versions/A/Resources/flutter_assets"
      ;;
    linux) assets=build/linux/x64/release/bundle/data/flutter_assets ;;
    windows) assets=build/windows/x64/runner/Release/data/flutter_assets ;;
  esac
  verify_config "$(cat "$assets/shorebird.yaml")"
  if [[ "$platform" == ios ]]; then echo "IOS_APP=${apps[0]}" >> "$GITHUB_ENV"; fi
  exit 0
fi

# Android 以 versionName+versionCode 标识发布版本。每个 ABI 都要对应旧分包规则。
if [[ "$mode" == release ]]; then
  tools="$ANDROID_HOME/build-tools/$(ls "$ANDROID_HOME/build-tools" | sort -V | tail -1)"
  mkdir -p build/android-release
fi

build_abi() {
  local abi="$1" target="$2" code=$((build + $3))
  export ORG_GRADLE_PROJECT_koyzeShorebirdAbi="$abi"
  if [[ "$mode" == patch ]]; then
    # CLI 自动从这个基线取引擎版本和架构。不要忽略原生或资源差异。
    "$cli" patch android --release-version="$name+$code" --track="$TRACK" "${args[@]}"
    return
  fi
  local apk="build/app/outputs/flutter-apk/app-release.apk"
  local output="build/android-release/Koyze-$name-$abi.apk"
  rm -f "$apk"
  # 热更新新增的图标也必须能在基线中找到对应字形。
  "$cli" release android --artifact apk --target-platform="$target" "${args[@]}" \
    --build-name="$name" --build-number="$code" --flutter-version=3.44.9 \
    --no-upload --export-dir "$RUNNER_TEMP/shorebird-$abi"
  verify_manifest "$RUNNER_TEMP/shorebird-$abi/release-android.json" "$name+$code"
  # Shorebird 用导出的 App Bundle 制作差分，用户安装的是 APK。两份 Dart
  # 代码必须逐字节一致，否则设备无法用补丁还原新版本。
  local baseline="$RUNNER_TEMP/shorebird-$abi/build/app/outputs/bundle/release/app-release.aab"
  local apk_hash base_hash info config
  apk_hash="$(unzip -p "$apk" "lib/$abi/libapp.so" | sha256sum)"
  base_hash="$(unzip -p "$baseline" "base/lib/$abi/libapp.so" | sha256sum)"
  [[ "$apk_hash" == "$base_hash" ]] || {
    echo "::error::Dart code differs between APK and Shorebird baseline ($abi)" >&2
    exit 1
  }
  info="$("$tools/aapt" dump badging "$apk")"
  grep -Fq "package: name='com.koyze.app' versionCode='$code' versionName='$name'" <<< "$info"
  grep -Eq "^native-code: '$abi'[[:space:]]*$" <<< "$info"
  config="$(unzip -p "$apk" assets/flutter_assets/shorebird.yaml)"
  verify_config "$config"
  cp "$apk" "$output"
}

build_abi armeabi-v7a android-arm 1000
build_abi arm64-v8a android-arm64 2000
build_abi x86_64 android-x64 4000
