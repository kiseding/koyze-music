#!/usr/bin/env bash
set -euo pipefail
umask 077
printf '%s' "${ANDROID_KEYSTORE_BASE64:?}" | base64 --decode > android/app/release.jks
test -s android/app/release.jks
cat > android/key.properties <<EOF
storeFile=release.jks
storePassword=${ANDROID_STORE_PASSWORD:?}
keyAlias=${ANDROID_KEY_ALIAS:?}
keyPassword=${ANDROID_KEY_PASSWORD:?}
EOF
keytool -list -keystore android/app/release.jks \
  -storepass:env ANDROID_STORE_PASSWORD -alias "$ANDROID_KEY_ALIAS" >/dev/null
