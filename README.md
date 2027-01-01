<img align="right" width="82" height="82" src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" alt="LeafLink blue leaf icon">

# LeafLink

**Battery diagnostics and trip recording for the Nissan LEAF ZE1.** Connect an ELM327 adapter over Bluetooth LE or Wi-Fi. Compare the 96 voltage readings, see how the pack responds under load and follow changes in battery health over time.

[Get the APK](#android-test-build) · [Screenshots](SCREENSHOTS.md) · [User guide](USER-GUIDE.md) · [Build from source](BUILDING.md) · [Technical reference](#technical-reference)

## On a phone

| Energy flow | Battery health | Voltage under load |
| :---: | :---: | :---: |
| <a href="docs/images/phone-traction.png"><img width="260" src="docs/images/phone-traction.png" alt="Power from the pack to the motor and climate system"></a> | <a href="docs/images/phone-battery.png"><img width="260" src="docs/images/phone-battery.png" alt="Charge, capacity, wear, Hx, SOH and insulation resistance"></a> | <a href="docs/images/phone-charts.png"><img width="260" src="docs/images/phone-charts.png" alt="Voltage, current and power on the same timeline"></a> |

## On a tablet

In landscape, the pack stays on the left while you scroll through readings on the right. Select a group to see its module and how far its voltage sits above or below the average.

[![LeafLink on a landscape tablet, with group 19 selected on the map and in the voltage grid](docs/images/tablet-cells.png)](docs/images/tablet-cells.png)

*These screens use simulated readings. [Open the full gallery](SCREENSHOTS.md) to compare regeneration, charging, module imbalance and temperature.*

## Android test build

**v0.8.23 · build 43 · Android 7.0 or later · ARM64**

1. Open **Releases** on the repository page and select **v0.8.23**.
2. Under **Assets**, download `LeafLink-0.8.23-arm64-test.apk`. Check the file against the [SHA-256 checksum](RELEASES/v0.8.23.md).
3. Open the APK on your device. If Android prompts you, allow installation from the app that opened the file.

This release build uses an Android debug signing key for testing. If Android rejects an update because the signing keys differ, back up your trips before removing any installed copy. Uninstalling can erase local history. For iOS, follow the [build and signing instructions](BUILDING.md#ios).

## Connect your car

Park the car and plug in the adapter. Close other apps using it. For **Bluetooth LE**, allow Bluetooth access. For **Wi-Fi**, first join the adapter network in your device settings. LeafLink tries the last working connection automatically. Open the gear on **Car** to choose an adapter or inspect the connection report.

| Tab | What you can do |
| --- | --- |
| [Car](USER-GUIDE.md#energy-and-charging) | Follow traction, regeneration and charging. Check the 12 V battery, inspect the pack map or start a trip. |
| [Battery](USER-GUIDE.md#battery-summary) | Compare SOH, Hx, capacity, insulation resistance, temperature sensors and the history stored by the battery controller. |
| [Charts](USER-GUIDE.md#trips-and-charts) | Inspect voltage sag alongside current and power. Review speed, cell spread and selected ECU parameters from a trip. |
| [ECUs](USER-GUIDE.md#ecu-diagnostics) | Identify control units, read faults and monitor selected parameters. Clearing codes can erase diagnostic evidence. |
| [History](USER-GUIDE.md#history-and-sharing) | Revisit trips and compare readings for one VIN or Japanese chassis number. |

## Coverage and privacy

- **ZE1 only.** LeafLink includes 40 and 62 kWh layouts. The archive mapping comes from a 2020 Japanese LEAF e+ with a 62 kWh pack and 5SF1B controller firmware. Other versions may return fewer fields or encode them differently.
- **One app for Android and iOS.** English is the default language. Russian is available in settings. The adapter must support BLE or Wi-Fi. Bluetooth Classic alone is insufficient.
- **Local history.** Double-tap the vehicle identifier to mask it on screen. Check exported files before sharing. They can still reveal mileage, dates or diagnostic data.

## Technical reference

| Document | Contents |
| --- | --- |
| [Build and test](BUILDING.md) | Flutter toolchain, locked dependencies, Android and iOS builds |
| [Architecture](ARCHITECTURE.md) | Adapter transport, polling, reconnection, storage and calculations |
| [Battery maps](ZE1-LAYOUT.md) | Group numbers, module layout, sensor positions and uncertainties |
| [LBC field reference](LBC-5SF1B.md) | Controller pages, offsets, scaling, counters and confidence limits |
| [Temperature history](LBC-TIME.md) | Time by temperature and state of charge |
| [SOC at full charge](LBC-FULL-CHARGE.md) | What triggers a full-charge event and how the controller counts it |

LeafLink is an independent project. Nissan has not endorsed the interpretations of controller data in this repository.
