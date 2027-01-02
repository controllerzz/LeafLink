#!/bin/zsh
set -e
cd "${0:A:h}/.."
flutter pub get --enforce-lockfile
mkdir -p build
base="$PWD/build"
out="$base"
flutter analyze --no-pub >"$base/analyze-final.log" 2>&1 || { cat "$base/analyze-final.log"; exit 1; }
tail -2 "$base/analyze-final.log"
flutter test --no-pub -r expanded > "$base/tests-final.log" 2>&1 || { grep -A10 -m2 EXCEPTION "$base/tests-final.log"; tail -8 "$base/tests-final.log"; exit 1; }
tail -1 "$base/tests-final.log"
flutter build ios --release -t lib/main.dart --no-codesign --no-pub > "$base/ios-final.log" 2>&1 || { tail -32 "$base/ios-final.log"; exit 1; }
tail -7 "$base/ios-final.log"
grep 'FLUTTER_TARGET=lib/main.dart' ios/Flutter/Generated.xcconfig
stage=$(mktemp -d "$base/ios-XXXXXX")
mkdir -p "$stage/Payload"
ditto --noextattr --norsrc --noqtn build/ios/iphoneos/Runner.app "$stage/Payload/Runner.app"
cd "$stage"
runner="Payload/Runner.app"
for fw in "$runner"/Frameworks/*.framework; do
  ex=$(plutil -extract CFBundleExecutable raw "$fw/Info.plist")
  if codesign -dv "$fw" 2>&1 | grep -q '^Signature=adhoc'; then
     codesign --remove-signature "$fw"
  fi
  chmod 755 "$fw/$ex"
  if [[ -d "$fw/_CodeSignature" ]]; then rmdir "$fw/_CodeSignature"; fi
done
chmod -R u+rwX,go+rX Payload
COPYFILE_DISABLE=1 zip -qry -X "$stage/device.ipa" Payload
unzip -tq "$stage/device.ipa"
mkdir check
unzip -q "$stage/device.ipa" -d check
cd check
for key in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion MinimumOSVersion; do
  plutil -extract "$key" raw "$runner/Info.plist"
done
test "$(plutil -extract CFBundleShortVersionString raw "$runner/Info.plist")" = 0.8.24
test "$(plutil -extract CFBundleVersion raw "$runner/Info.plist")" = 44
if find . -name _CodeSignature -o -name embedded.mobileprovision | grep .; then exit 1; fi
for bin in "$runner"/Runner "$runner"/Frameworks/*.framework/*(.); do
  if ! file "$bin" |grep -q Mach-O; then continue; fi
  echo "$bin"
  test -x "$bin"
  lipo -archs "$bin" | grep -w arm64
  xcrun vtool -show-build "$bin" | grep -E 'platform IOS$'
  if otool -l "$bin" | grep -q LC_CODE_SIGNATURE; then echo "Signed";exit 1;fi
done
cp "$stage/device.ipa" "$out/LeafLink-0.8.24-unsigned.ipa"
ls -lh "$out/LeafLink-0.8.24-unsigned.ipa"
