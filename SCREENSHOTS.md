# LeafLink screenshots

[Home](README.md) · [PDF guide](LeafLink-Guide.pdf) · [User guide](USER-GUIDE.md) · [ECU diagnostics](DIAGNOSTICS.md)

These 54 screens come from LeafLink 0.8.23 running with simulated data. The examples use different sessions to show how readings change. Select any image for the full-size view.

| Explore | What to look for |
| --- | --- |
| [Energy and battery](#energy-and-battery) | Power direction, charging forecasts, voltage spread and temperature |
| [Controller history](#controller-history) | Battery age, event counts and time at high charge and temperature |
| [Trips and trends](#trips-and-trends) | Load, speed, voltage sag, insulation, individual groups and exports |
| [ECU diagnostics](#ecu-diagnostics) | Scan results, identification, parameter selection, live values and fault codes |
| [Tablet layouts](#tablet-layouts) | Landscape views of the car, the battery, charts and the ECU map |

## Energy and battery

### Follow the arrows

| Power to the motor | Regenerative braking | AC charging |
| :---: | :---: | :---: |
| <a href="docs/images/phone-traction.png"><img width="260" src="docs/images/phone-traction.png" alt="Power to the motor"></a> | <a href="docs/images/phone-regen.png"><img width="260" src="docs/images/phone-regen.png" alt="Regenerative braking"></a> | <a href="docs/images/phone-charge.png"><img width="260" src="docs/images/phone-charge.png" alt="AC charging"></a> |

The motor draws **27.50 kW** in the first view. The next view shows **15.59 kW** reaching the pack during regeneration. The last view shows the battery charging at **4.68 kW**. [Read about power flow](USER-GUIDE.md#energy-and-charging).

### Compare charge with capacity

| Battery summary | Capacity and wear | Charging forecast |
| :---: | :---: | :---: |
| <a href="docs/images/phone-battery.png"><img width="260" src="docs/images/phone-battery.png" alt="Battery summary"></a> | <a href="docs/images/phone-capacity.png"><img width="260" src="docs/images/phone-capacity.png" alt="Capacity and wear"></a> | <a href="docs/images/phone-forecast.png"><img width="260" src="docs/images/phone-forecast.png" alt="Charging forecast"></a> |

The example battery has **91.4% SOH** and **84.7% SOC**. It holds an estimated **48.0 kWh** out of **56.7 kWh** at full charge. At 12 A, the estimate to 90% is about 43 minutes. [How the estimate works](USER-GUIDE.md#estimate-time-to-charge).

### Locate a voltage difference

| Group voltage | Difference from the mean | Spread in each module |
| :---: | :---: | :---: |
| <a href="docs/images/phone-cells.png"><img width="260" src="docs/images/phone-cells.png" alt="Group voltage"></a> | <a href="docs/images/phone-relative.png"><img width="260" src="docs/images/phone-relative.png" alt="Difference from the mean"></a> | <a href="docs/images/phone-imbalance.png"><img width="260" src="docs/images/phone-imbalance.png" alt="Spread in each module"></a> |

Group 19 measures **4.046 V**, or **14.9 mV below** the mean. The full pack spans **27 mV**. Inside MD4 the spread is **20 mV**. A uniformly low module can have a small internal spread, so check both comparisons. [Check the layout](USER-GUIDE.md#choose-the-pack-layout).

### Read the battery map and history

| Temperature sensors | Insulation source | Battery age intervals |
| :---: | :---: | :---: |
| <a href="docs/images/phone-temperature.png"><img width="260" src="docs/images/phone-temperature.png" alt="Temperature sensors"></a> | <a href="docs/images/phone-insulation.png"><img width="260" src="docs/images/phone-insulation.png" alt="Insulation source"></a> | <a href="docs/images/phone-years.png"><img width="260" src="docs/images/phone-years.png" alt="Battery age intervals"></a> |

The four temperature sensors read 20 to 24 °C. Colors between them are estimates. Check the source and contactor state for each insulation reading. The last view shows the end of the three-to-five-year interval from the controller archive.

## Controller history

### Read the SOC histograms

| Charge starts | Trip starts | Full-charge signals |
| :---: | :---: | :---: |
| <a href="docs/images/phone-histograms.png"><img width="260" src="docs/images/phone-histograms.png" alt="Charge starts"></a> | <a href="docs/images/phone-histograms-trip.png"><img width="260" src="docs/images/phone-histograms-trip.png" alt="Trip starts"></a> | <a href="docs/images/phone-histograms-full.png"><img width="260" src="docs/images/phone-histograms-full.png" alt="Full-charge signals"></a> |

Each bar counts events in a state-of-charge range. These examples show 980 charge starts, 4,797 trip starts and 246 full-charge signals. A full-charge signal in the last bin could occur anywhere from 85% to 100% internal SOC. [How the controller counts events](USER-GUIDE.md#read-event-counts).

### Compare start and peak temperatures

| Charging temperatures | Trip temperatures | Active controller time |
| :---: | :---: | :---: |
| <a href="docs/images/phone-histograms-charge-temp.png"><img width="260" src="docs/images/phone-histograms-charge-temp.png" alt="Charging temperatures"></a> | <a href="docs/images/phone-histograms-trip-temp.png"><img width="260" src="docs/images/phone-histograms-trip-temp.png" alt="Trip temperatures"></a> | <a href="docs/images/phone-activity.png"><img width="260" src="docs/images/phone-activity.png" alt="Active controller time"></a> |

Start and peak histograms count sessions. The activity chart measures time, including charging, driving and idling with the controller operating. In the example, the hottest channel spent **102 h 10 min** at or above 37 °C during activity.

### Read one temperature and SOC range

| High SOC and heat | Time by temperature and SOC | Share of recorded time |
| :---: | :---: | :---: |
| <a href="docs/images/phone-exposure.png"><img width="260" src="docs/images/phone-exposure.png" alt="High SOC and heat"></a> | <a href="docs/images/phone-thermal.png"><img width="260" src="docs/images/phone-thermal.png" alt="Time by temperature and SOC"></a> | <a href="docs/images/phone-thermal-percent.png"><img width="260" src="docs/images/phone-thermal-percent.png" alt="Share of recorded time"></a> |

For the hottest sensor at **85% SOC or above**, the 38 to 41 °C band contains **3,971 minutes**. The next band adds 169 minutes. Together they account for **69 hours** at or above 38 °C, or about **0.13%** of the selected history. [Read the time tables](USER-GUIDE.md#check-time-at-high-temperature-and-high-soc).

## Trips and trends

### Return to one vehicle

| Saved trips | SOH over time | Trip summary |
| :---: | :---: | :---: |
| <a href="docs/images/phone-history.png"><img width="260" src="docs/images/phone-history.png" alt="Saved trips"></a> | <a href="docs/images/phone-trends.png"><img width="260" src="docs/images/phone-trends.png" alt="SOH over time"></a> | <a href="docs/images/phone-trip.png"><img width="260" src="docs/images/phone-trip.png" alt="Trip summary"></a> |

Choose the vehicle before comparing measurements. Here, 17 SOH readings show a decline of **2.40 percentage points**. Tap a point to check its date and mileage. [History and sharing](USER-GUIDE.md#history-and-sharing).

### Investigate a voltage drop

| Voltage, current and power | Largest drop selected | Pack resistance |
| :---: | :---: | :---: |
| <a href="docs/images/phone-charts.png"><img width="260" src="docs/images/phone-charts.png" alt="Voltage, current and power"></a> | <a href="docs/images/phone-sag.png"><img width="260" src="docs/images/phone-sag.png" alt="Largest drop selected"></a> | <a href="docs/images/phone-trip-resistance.png"><img width="260" src="docs/images/phone-trip-resistance.png" alt="Pack resistance"></a> |

The load chart shows a **5.7 V** drop. Select **Max sag** to inspect the point. In a separate trip, 32 changes in load yielded a median pack resistance of **46.3 mΩ**. [How LeafLink estimates resistance](USER-GUIDE.md#investigate-a-voltage-drop).

### Compare load, speed and insulation

| Sag by current | Sag by time | Insulation under load |
| :---: | :---: | :---: |
| <a href="docs/images/phone-trip-load.png"><img width="260" src="docs/images/phone-trip-load.png" alt="Sag by current"></a> | <a href="docs/images/phone-trip-load-time.png"><img width="260" src="docs/images/phone-trip-load-time.png" alt="Sag by time"></a> | <a href="docs/images/phone-trip-insulation.png"><img width="260" src="docs/images/phone-trip-insulation.png" alt="Insulation under load"></a> |

The first two views show a **4.58 V** drop at 97.5 A and 29 km/h. The insulation chart spans **1.413 to 1.479 MΩ**. Compare readings taken from the same source with the same contactor state.

### Trace a change to one module

| Final sample | Peak selected | Groups in MD4 |
| :---: | :---: | :---: |
| <a href="docs/images/phone-trip-cells.png"><img width="260" src="docs/images/phone-trip-cells.png" alt="Final sample"></a> | <a href="docs/images/phone-trip-peak.png"><img width="260" src="docs/images/phone-trip-peak.png" alt="Peak selected"></a> | <a href="docs/images/phone-trip-modules.png"><img width="260" src="docs/images/phone-trip-modules.png" alt="Groups in MD4"></a> |

The peak sample spans 37 mV across the pack and 31 mV within MD4. At the end of this trip, those figures fell to 24 mV and 18 mV. Inspect readings at the same time before comparing modules.

### Customize and share a trip

| Combined signals | Separate charts | Share trip |
| :---: | :---: | :---: |
| <a href="docs/images/phone-trip-plots.png"><img width="260" src="docs/images/phone-trip-plots.png" alt="Combined signals"></a> | <a href="docs/images/phone-trip-separate.png"><img width="260" src="docs/images/phone-trip-separate.png" alt="Separate charts"></a> | <a href="docs/images/phone-share.png"><img width="260" src="docs/images/phone-share.png" alt="Share trip"></a> |

Combined charts align the timestamps but use independent scales. Choose Separate for individual graphs. Share an interactive HTML report or open a CSV table in a spreadsheet. [Export options and privacy](USER-GUIDE.md#export-a-trip).

## ECU diagnostics

### Find a controller

| Scan by area | Detected systems | VCM identification |
| :---: | :---: | :---: |
| <a href="docs/images/phone-ecu-map.png"><img width="260" src="docs/images/phone-ecu-map.png" alt="Scan by area"></a> | <a href="docs/images/phone-ecu-list.png"><img width="260" src="docs/images/phone-ecu-list.png" alt="Detected systems"></a> | <a href="docs/images/phone-ecu-id.png"><img width="260" src="docs/images/phone-ecu-id.png" alt="VCM identification"></a> |

In this scan **31 systems** responded. Of these, 29 have no reported codes, one has a code and one has an unreadable fault list. Select a controller to check its identity. [Understand the scan colors](DIAGNOSTICS.md#scan-the-car).

### Choose live readings

| Search for battery | Choose seven readings | Live values and units |
| :---: | :---: | :---: |
| <a href="docs/images/phone-ecu-search.png"><img width="260" src="docs/images/phone-ecu-search.png" alt="Search for battery"></a> | <a href="docs/images/phone-ecu-select.png"><img width="260" src="docs/images/phone-ecu-select.png" alt="Choose seven readings"></a> | <a href="docs/images/phone-ecu-params.png"><img width="260" src="docs/images/phone-ecu-params.png" alt="Live values and units"></a> |

Search for **battery** and tick the readings you want. Add speed, gear and climate power to see how they change together. Here the 12 V battery reads **13,040 mV** (13.04 V). The main battery reads **390 V**. [Find useful readings](DIAGNOSTICS.md#useful-searches).

### Check a fault

| Results for the whole car | One controller | Fault description |
| :---: | :---: | :---: |
| <a href="docs/images/phone-ecu-summary.png"><img width="260" src="docs/images/phone-ecu-summary.png" alt="Results for the whole car"></a> | <a href="docs/images/phone-ecu-dtc.png"><img width="260" src="docs/images/phone-ecu-dtc.png" alt="One controller"></a> | <a href="docs/images/phone-ecu-dtc-detail.png"><img width="260" src="docs/images/phone-ecu-dtc-detail.png" alt="Fault description"></a> |

The vehicle control module reports one active fault, **P0AA6-1A**. The two descriptions refer to that same fault. The airbag system shows **Codes not read**, so its status remains unknown. [Save and review the results](DIAGNOSTICS.md#read-a-fault-code).

## Tablet layouts

### Scan results across the car

The map groups control units by approximate area. The red Drive group and amber Cabin group have different outcomes. Open the list to inspect individual systems.

[![An ECU scan in landscape with 31 responding systems](docs/images/tablet-ecu-map.png)](docs/images/tablet-ecu-map.png)

### Power direction

| Motor and climate demand | Energy returning to the pack |
| :---: | :---: |
| <a href="docs/images/tablet-traction.png"><img width="300" src="docs/images/tablet-traction.png" alt="Motor and climate demand"></a> | <a href="docs/images/tablet-regen.png"><img width="300" src="docs/images/tablet-regen.png" alt="Energy returning to the pack"></a> |

### Charging and temperature

| Port and charging forecast | Sensor positions and values |
| :---: | :---: |
| <a href="docs/images/tablet-charge.png"><img width="300" src="docs/images/tablet-charge.png" alt="Port and charging forecast"></a> | <a href="docs/images/tablet-temperature.png"><img width="300" src="docs/images/tablet-temperature.png" alt="Sensor positions and values"></a> |

### All 96 voltage groups

| Selected voltage in MD4 | Signed differences in mV |
| :---: | :---: |
| <a href="docs/images/tablet-cells.png"><img width="300" src="docs/images/tablet-cells.png" alt="Selected voltage in MD4"></a> | <a href="docs/images/tablet-relative.png"><img width="300" src="docs/images/tablet-relative.png" alt="Signed differences in mV"></a> |

### Module spread and load

| Spread within each module | Voltage, current and power |
| :---: | :---: |
| <a href="docs/images/tablet-imbalance.png"><img width="300" src="docs/images/tablet-imbalance.png" alt="Spread within each module"></a> | <a href="docs/images/tablet-charts.png"><img width="300" src="docs/images/tablet-charts.png" alt="Voltage, current and power"></a> |

[Back to the project](README.md) · [Open the illustrated guide](LeafLink-Guide.pdf)
