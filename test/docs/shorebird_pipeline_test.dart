import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // 用临时项目和替身命令实际执行发布脚本，不调用网络、真实签名或 SDK。
  bool hasBash;
  try {
    hasBash = Process.runSync('bash', ['-c', 'command -v awk']).exitCode == 0;
  } on ProcessException {
    hasBash = false;
  }

  group('Shorebird 热更新流水线', () {
    late Directory project;
    late String pubspec;
    File file(String name) => File('${project.path}/$name');

    setUp(() {
      project = Directory.systemTemp.createTempSync('koyze_shorebird_');
      addTearDown(() => project.deleteSync(recursive: true));
      pubspec = File('pubspec.yaml').readAsStringSync().replaceFirst(
        RegExp(r'^version:.*$', multiLine: true),
        'version: 2.3.4+17',
      );
      file('pubspec.yaml').writeAsStringSync(pubspec);
      File('.github/scripts/shorebird.sh').copySync(file('build.sh').path);
      file('macos/Runner/Release.entitlements')
        ..createSync(recursive: true)
        ..writeAsStringSync('original');
      file('sdk/build-tools/36/aapt')
        ..createSync(recursive: true)
        ..writeAsStringSync('#!/usr/bin/env bash\ncat "\$3"\n');
    });

    ProcessResult run(
      String mode, {
      String platform = 'android',
      String base = '2.3.4+17',
      String track = 'staging',
      String appId = '00000000-0000-0000-0000-000000000001',
      String baseUrl = '',
      bool wrongAbi = false,
      bool wrongCode = false,
      bool missingKey = false,
      bool wrongVersion = false,
    }) {
      final result = Process.runSync(
        'bash',
        [
          '-c',
          r'''
set -eu
chmod +x sdk/build-tools/36/aapt
export ANDROID_HOME="$PWD/sdk" RUNNER_TEMP="$PWD/temp" GITHUB_ENV="$PWD/job.env"
mkdir -p "$RUNNER_TEMP"
PlistBuddy() {
  case "$2" in
    'Add :com.apple.security.cs.allow-unsigned-executable-memory bool true') echo enabled >> "$3" ;;
    'Print :'*) cat "$3" ;;
    *) return 1 ;;
  esac
}
codesign() { echo true; }
lipo() { [[ "$WRONG_ABI" == 0 && "$*" == *' -verify_arch arm64 x86_64' ]]; }
manifest() {
  local version="$2"
  if [[ "$WRONG_VERSION" == 1 ]]; then version='2.3.4+16'; fi
  mkdir -p "$(dirname "$1")"
  cat > "$1" <<EOF
{
  "app_id": "$SHOREBIRD_APP_ID",
  "release_type": "$platform",
  "release_version": "$version",
  "patch_signing": {"mode": "managed", "key_id": 12}
}
EOF
}
config() {
  cat shorebird.yaml
  if [[ "$MISSING_KEY" == 0 ]]; then echo 'patch_public_key: test'; fi
}
shorebird.bat() { shorebird "$@"; }
shorebird() {
  grep -qx '    - shorebird.yaml' pubspec.yaml
  grep -qx "app_id: $SHOREBIRD_APP_ID" shorebird.yaml
  grep -qx 'auto_update: false' shorebird.yaml
  grep -qx 'patch_verification: strict' shorebird.yaml
  if [[ -n "${SHOREBIRD_BASE_URL:-}" ]]; then
    grep -Fqx "base_url: $SHOREBIRD_BASE_URL" shorebird.yaml
    [[ "${SHOREBIRD_HOSTED_URL:-}" == 'https://api.shorebird.dev' ]]
  else
    ! grep -Eq '^base_url:' shorebird.yaml
  fi
  if [[ "$2" == macos ]]; then grep -q enabled macos/Runner/Release.entitlements; fi
  if [[ "$2" != android ]]; then
    echo "$*" >> calls
    if [[ "$1" == patch ]]; then return; fi
    local assets suffix="$2"
    case "$2" in
      ios) assets='build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app/Frameworks/App.framework/flutter_assets' ;;
      macos) assets='build/macos/Build/Products/Release/Koyze.app/Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets' ;;
      windows) assets=build/windows/x64/runner/Release/data/flutter_assets; suffix=windows-x64 ;;
      linux) assets=build/linux/x64/release/bundle/data/flutter_assets ;;
      *) return 1 ;;
    esac
    manifest "build/shorebird/release-$suffix.json" '2.3.4+17'
    mkdir -p "$assets"
    config > "$assets/shorebird.yaml"
    return
  fi
  local abi="$ORG_GRADLE_PROJECT_koyzeShorebirdAbi"
  echo "$abi $*" >> calls
  if [[ "$1" == release ]]; then
    [[ " $* " == *' --no-upload '* ]]
    local code name
    for arg in "$@"; do
      case "$arg" in
        --build-number=*) code=${arg#*=} ;;
        --build-name=*) name=${arg#*=} ;;
      esac
    done
    manifest "$RUNNER_TEMP/shorebird-$abi/release-android.json" "$name+$code"
    mkdir -p build/app/outputs/flutter-apk
    if [[ "$WRONG_ABI" == 1 ]]; then abi=x86_64; fi
    cat >build/app/outputs/flutter-apk/app-release.apk <<EOF
package: name='com.koyze.app' versionCode='$code' versionName='$name'
native-code: '$abi'
EOF
  fi
}
unzip() {
  case "$3" in
    assets/flutter_assets/shorebird.yaml) config ;;
    base/lib/*/libapp.so) echo "code-$WRONG_CODE" ;;
    lib/*/libapp.so) echo 'code-0' ;;
    *) return 1 ;;
  esac
}
source ./build.sh "$1" "$2"
''',
          'bash',
          mode,
          platform,
        ],
        workingDirectory: project.path,
        environment: {
          'SHOREBIRD_APP_ID': appId,
          'SHOREBIRD_BASE_URL': baseUrl,
          'SHOREBIRD_TOKEN': 'test',
          'GITHUB_REF_NAME': 'v2.3.4',
          'TRACK': track,
          'RUNNER_OS': platform == 'windows' ? 'Windows' : 'Unix',
          'BASE_VERSION': base,
          'WRONG_ABI': wrongAbi ? '1' : '0',
          'WRONG_CODE': wrongCode ? '1' : '0',
          'MISSING_KEY': missingKey ? '1' : '0',
          'WRONG_VERSION': wrongVersion ? '1' : '0',
        },
      );
      expect(file('pubspec.yaml').readAsStringSync(), pubspec);
      expect(file('shorebird.yaml').existsSync(), isFalse);
      expect(
        file('macos/Runner/Release.entitlements').readAsStringSync(),
        'original',
      );
      return result;
    }

    test('保留原分包文件名、版本号，补丁准确指向相应基线', () {
      final baseline = run('release');
      expect(
        baseline.exitCode,
        0,
        reason: '${baseline.stdout}${baseline.stderr}',
      );
      final patch = run('patch');
      expect(patch.exitCode, 0, reason: '${patch.stdout}${patch.stderr}');
      final calls = file('calls').readAsLinesSync();
      expect(calls, hasLength(6));
      for (final (abi, target, code) in [
        ('armeabi-v7a', 'android-arm', 1017),
        ('arm64-v8a', 'android-arm64', 2017),
        ('x86_64', 'android-x64', 4017),
      ]) {
        final apk = file('build/android-release/Koyze-2.3.4-$abi.apk');
        expect(
          apk.readAsStringSync(),
          contains("versionCode='$code' versionName='2.3.4'"),
        );
        final release = calls.singleWhere(
          (s) => s.startsWith('$abi release android '),
        );
        expect(release.split(' '), contains('--target-platform=$target'));
        expect(release, contains('shorebird-$abi'));
        final patch = calls.singleWhere(
          (s) => s.startsWith('$abi patch android '),
        );
        expect(
          patch.split(' '),
          containsAll(['--release-version=2.3.4+$code', '--track=staging']),
        );
        expect(patch, isNot(contains('--allow-')));
      }
    });

    test('基线版本不一致时不会发布补丁', () {
      expect(run('patch', base: '2.3.4+18').exitCode, isNot(0));
      expect(file('calls').existsSync(), isFalse);
    });

    test('接受应用列表中的字母数字 ID，拒绝控制台网址和组织编号', () {
      final result = run(
        'release',
        platform: 'linux',
        appId: '01HA0VKXHRSJPHF4X05G9YS6VZ',
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        run('patch', appId: 'https://console.shorebird.dev/apps/id').exitCode,
        isNot(0),
      );
      final organization = run('release', appId: '12345');
      expect(organization.exitCode, isNot(0));
      expect(organization.stderr, contains('organization number'));
      expect(file('calls').readAsLinesSync(), hasLength(1));
    });

    for (final platform in ['ios', 'windows', 'linux', 'macos']) {
      test('$platform 基线和补丁共用原始版本，只对 iOS 禁用代码签名', () {
        for (final mode in ['release', 'patch']) {
          final result = run(mode, platform: platform, track: 'stable');
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}${result.stderr}',
          );
        }
        final calls = file('calls').readAsLinesSync();
        expect(calls, hasLength(2));
        expect(calls.first, startsWith('release $platform '));
        expect(
          calls.first.split(' '),
          containsAll(['--flutter-version=3.44.9', '--no-upload']),
        );
        expect(calls.last, startsWith('patch $platform '));
        expect(
          calls.last.split(' '),
          containsAll(['--release-version=2.3.4+17', '--track=stable']),
        );
        for (final call in calls) {
          expect(call.contains('--no-codesign'), platform == 'ios');
          expect(call, contains('--no-tree-shake-icons'));
          expect(call, isNot(contains('--allow-')));
        }
        if (platform == 'ios') {
          expect(
            file('job.env').readAsStringSync().trim(),
            'IOS_APP=build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app',
          );
        }
      });
    }

    test('任一构建缺少补丁公钥都会拒绝发布，iOS 不导出未验证的包路径', () {
      for (final platform in ['android', 'ios', 'windows', 'linux', 'macos']) {
        final result = run('release', platform: platform, missingKey: true);
        expect(result.exitCode, isNot(0));
        expect(
          result.stderr,
          contains('missing signing key'),
          reason: platform,
        );
      }
      expect(file('job.env').existsSync(), isFalse);
    });

    test('构建清单版本不匹配或 macOS 缺少架构时拒绝发布', () {
      final mismatch = run('release', platform: 'linux', wrongVersion: true);
      expect(mismatch.exitCode, isNot(0));
      expect(mismatch.stderr, contains('2.3.4+17'));
      expect(
        run('release', platform: 'macos', wrongAbi: true).exitCode,
        isNot(0),
      );
    });

    test('不支持的平台和无效频道不会启动补丁构建', () {
      expect(run('patch', platform: 'ohos').exitCode, isNot(0));
      expect(run('patch', platform: 'ios', track: 'stabel').exitCode, isNot(0));
      expect(file('calls').existsSync(), isFalse);
    });

    test('APK 的 Dart 产物与制作补丁的基线不一致时拒绝发布', () {
      final result = run('release', wrongCode: true);
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('Dart code differs'));
    });

    test('构建结果架构错误时拒绝分发，并恢复项目配置', () {
      expect(run('release', wrongAbi: true).exitCode, isNot(0));
      expect(file('calls').readAsLinesSync(), hasLength(1));
      expect(
        file('build/android-release/Koyze-2.3.4-armeabi-v7a.apk').existsSync(),
        isFalse,
      );
    });

    test('配置自定义反代 base_url 时写入 shorebird.yaml，CLI 仍直连官方接口', () {
      final ok = run(
        'release',
        platform: 'ios',
        baseUrl: 'https://koyze-update.kiseding.top',
      );
      expect(ok.exitCode, 0, reason: '${ok.stdout}${ok.stderr}');
      final patch = run(
        'patch',
        platform: 'ios',
        track: 'stable',
        baseUrl: 'https://koyze-update.kiseding.top',
      );
      expect(patch.exitCode, 0, reason: '${patch.stdout}${patch.stderr}');
      expect(
        run(
          'release',
          platform: 'ios',
          baseUrl: 'http://koyze-update.kiseding.top',
        ).exitCode,
        isNot(0),
      );
      expect(
        run(
          'release',
          platform: 'ios',
          baseUrl: 'https://koyze-update.kiseding.top/',
        ).exitCode,
        isNot(0),
      );
    });
  }, skip: !hasBash);
}
