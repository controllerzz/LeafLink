# Build and test LeafLink

[Home](README.md) · [Architecture](ARCHITECTURE.md) · [User guide](USER-GUIDE.md)

The Android and iOS apps share a Flutter project. Run the commands below from the repository root. No adapter, vehicle capture or controller firmware is required to build the app or run the Flutter tests.

## Development environment

| Component | Version used for 0.8.23 |
| --- | --- |
| Flutter | 3.47.4 stable |
| Dart | 3.13.3, bundled with Flutter |
| Android | SDK 36, Java and Kotlin target 17 |
| iOS | Xcode 26.1.1 on macOS, iOS 26 SDK, deployment target iOS 15.0 |

Check platform support with `flutter doctor -v`. The app uses native Bluetooth and networking APIs. Test adapter discovery and reconnects on a physical device.

## First build

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
```

The lockfile is checked in. If the required SDK versions differ, check the Flutter version before updating dependencies.

## Android

Build an ARM64 APK for local testing.

```sh
flutter build apk --release --no-pub --target-platform android-arm64
```

The result is `build/app/outputs/flutter-apk/app-release.apk`. Version 0.8.23 has package ID `app.finleaf.leaf_link`, version code 43 and a minimum Android API level of 24. A 32-bit Android installation needs its own build.

The [Gradle configuration](android/app/build.gradle.kts) signs release builds with the local Android debug key. A rebuild on another computer can have a different signature. Keep the signing key consistent for updates and configure a dedicated release key before store distribution. Keep signing material outside Git.

To check the downloaded test APK on macOS, run this from the directory containing the file and compare the result with the [release notes](RELEASES/v0.8.23.md).

```sh
shasum -a 256 LeafLink-0.8.23-arm64-test.apk
```

## iOS

For a simulator build on macOS, run the following command.

```sh
flutter build ios --simulator --debug --no-pub
```

For a physical device, open `ios/Runner.xcworkspace` in Xcode. Select the Runner target, choose your development team under **Signing & Capabilities** and use a registered bundle identifier. The default identifier is `app.finleaf.leafLink`.

```sh
flutter devices
flutter run -d DEVICE_ID
```

Replace `DEVICE_ID` with the identifier shown by Flutter. Use a phone or tablet when checking the adapter connection.

### Unsigned iOS build

```sh
flutter build ios --release --no-codesign --no-pub
```

For a packaged unsigned build, run `zsh tool/unsigned_ipa.sh` instead. The script runs analysis and tests, checks build metadata and creates `build/LeafLink-0.8.23-unsigned.ipa`. To install it, sign the app and embedded frameworks and supply a matching provisioning profile. The script checks the exact version and build number, so update it with [pubspec.yaml](pubspec.yaml) when cutting a new release.

## Bundled data

The offline ECU index and parameter tables are already in [assets](assets/). The build uses the compressed files directly. The extraction tools [ecu_catalogue.py](tool/ecu_catalogue.py) and [ecu_parameters.py](tool/ecu_parameters.py) require a separate diagnostic reference archive. The source archive, private logs, vehicle firmware and signing keys are excluded from this repository.

The icon source lives in [tool](tool/). On macOS, run `swift tool/icon.swift` only when you intend to regenerate the app icons.
