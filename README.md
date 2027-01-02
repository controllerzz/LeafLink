<img align="right" width="82" height="82" src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" alt="LeafLink blue leaf icon">

# LeafLink

Join our **[Telegram group @leaf_ze1](https://t.me/leaf_ze1)** for questions and feedback.

**Battery monitoring, trip recording and ECU diagnostics for the Nissan LEAF ZE1.** Connect an ELM327 adapter over Bluetooth LE or Wi-Fi. Inspect all 96 voltage groups, check battery history and compare voltage spread across the pack and within each module.

[Download the Android APK](https://github.com/controllerzz/LeafLink/releases/download/v0.8.24/LeafLink-0.8.24-arm64-test.apk) · [Illustrated guide (PDF)](LeafLink-Guide.pdf) · [54 screenshots](SCREENSHOTS.md) · [Diagnostics](DIAGNOSTICS.md) · [User guide](USER-GUIDE.md)

**New in 0.8.24** · [Manual Bluetooth search](USER-GUIDE.md#choose-an-adapter) now lists unnamed devices with a short ID and signal strength. [Check device compatibility](#android-test-build) before installing the test build.

## Energy and battery health

| Energy flow | Health and capacity | Voltage under load |
| :---: | :---: | :---: |
| <a href="docs/images/phone-traction.png"><img width="260" src="docs/images/phone-traction.png" alt="Energy flow"></a> | <a href="docs/images/phone-battery.png"><img width="260" src="docs/images/phone-battery.png" alt="Health and capacity"></a> | <a href="docs/images/phone-charts.png"><img width="260" src="docs/images/phone-charts.png" alt="Voltage under load"></a> |

Follow the arrows to see where energy goes. Tap a chart to compare voltage, current and power at the same moment. [Connect your adapter](USER-GUIDE.md#first-connection) or [record a trip](USER-GUIDE.md#record-a-trip).

## ECU diagnostics

| Scan the car | Monitor selected readings | Inspect a fault code |
| :---: | :---: | :---: |
| <a href="docs/images/phone-ecu-map.png"><img width="260" src="docs/images/phone-ecu-map.png" alt="Scan the car"></a> | <a href="docs/images/phone-ecu-params.png"><img width="260" src="docs/images/phone-ecu-params.png" alt="Monitor selected readings"></a> | <a href="docs/images/phone-ecu-dtc-detail.png"><img width="260" src="docs/images/phone-ecu-dtc-detail.png" alt="Inspect a fault code"></a> |

Open **ECUs → Scan** while parked. Select a system to check its identity, choose live parameters or read fault codes. The example shows a VCM fault and its status flags. [Open the diagnostics guide](DIAGNOSTICS.md) to understand the map colors, find useful readings and save a report for your workshop.

## Battery history and trips

| Temperature and SOC | SOH history | Imbalance during a trip |
| :---: | :---: | :---: |
| <a href="docs/images/phone-thermal.png"><img width="260" src="docs/images/phone-thermal.png" alt="Temperature and SOC"></a> | <a href="docs/images/phone-trends.png"><img width="260" src="docs/images/phone-trends.png" alt="SOH history"></a> | <a href="docs/images/phone-trip-peak.png"><img width="260" src="docs/images/phone-trip-peak.png" alt="Imbalance during a trip"></a> |

See how many hours the battery spent at high charge and temperature. Compare dated readings for the same vehicle or select a peak to inspect voltage spread inside one module. [Read the controller archive](USER-GUIDE.md#battery-archive-and-histograms) or [review a saved trip](USER-GUIDE.md#history-and-sharing).

## On a tablet

In landscape, compare the selected group on the map with its voltage, module and position relative to the pack mean.

[![Group 19 in module MD4 and its voltage in the 96-group grid](docs/images/tablet-cells.png)](docs/images/tablet-cells.png)

*All screenshots show the English interface with simulated data. [Explore the complete gallery](SCREENSHOTS.md) or [open the 27-page offline guide](LeafLink-Guide.pdf).*

## Android test build

The [v0.8.24 release](https://github.com/controllerzz/LeafLink/releases/tag/v0.8.24) includes an Android test build for 64-bit ARM devices with Android 7.0 or later. Under **Assets**, choose `LeafLink-0.8.24-arm64-test.apk`. Open the downloaded file on your device to install it.

If an existing installation uses a different signing key, Android may reject the update. Export important trips before removing any installed copy. Uninstalling can erase local history.

## Connect your car

Park the car, plug in the adapter and close other apps using it. For **Bluetooth LE**, allow Bluetooth access. For **Wi-Fi**, join the adapter network first. LeafLink tries the last working connection automatically. Tap the gear on **Car** to choose an adapter or change the language.

| Tab | What to try first |
| --- | --- |
| [Car](USER-GUIDE.md#energy-and-charging) | Follow the energy flow. Check the 12 V battery or start a trip. |
| [Battery](USER-GUIDE.md#battery-summary) | Compare charge and health. Check cell groups, temperatures, insulation and the battery history. |
| [Charts](USER-GUIDE.md#trips-and-charts) | Compare voltage, current and power at the same moment. Tap a peak to see the load and speed. |
| [ECUs](DIAGNOSTICS.md) | Find the car's control units, watch readings and save fault codes. |
| [History](USER-GUIDE.md#history-and-sharing) | Revisit trips and follow changes in one car by date or mileage. |

## Coverage and privacy

- **Nissan LEAF ZE1 only.** LeafLink supports 40 and 62 kWh battery layouts. Available readings depend on the adapter, car and battery controller. Some cars provide less history than the examples.
- **English and Russian.** The app opens in English. You can change the language in Settings.
- **Local history.** Double-tap the vehicle identifier to blur it on screen. Check reports before sharing because they may include dates and mileage.

LeafLink is an independent project. Nissan has not endorsed the interpretations of controller data in this guide.
