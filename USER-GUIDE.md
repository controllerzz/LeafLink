# LeafLink user guide

[Project home](README.md) · [Battery data reference](LBC-5SF1B.md) · [Pack layout](ZE1-LAYOUT.md)

LeafLink reads a Nissan LEAF **ZE1** through an ELM327 adapter over Bluetooth Low Energy (BLE) or Wi-Fi. The app keeps readings and trips on your device. This guide uses the English controls in version **0.8.23**.

The battery archive was mapped on a 2020 Japanese LEAF e+ with a 62 kWh pack and **5SF1B** battery controller firmware. LeafLink also has a 40 kWh module layout. Available fields depend on the controller, firmware, vehicle equipment and adapter.

| I want to… | Start here |
| --- | --- |
| Connect an adapter or change vehicles | [First connection](#first-connection) |
| See where power goes and estimate charging time | [Energy and charging](#energy-and-charging) |
| Find low cell groups and hot areas | [Cells and temperatures](#cells-and-temperatures) |
| Understand capacity, wear and counters | [Battery summary](#battery-summary) |
| Compare insulation readings | [Insulation resistance](#insulation-resistance) |
| Read earlier years and temperature history | [Battery archive and histograms](#battery-archive-and-histograms) |
| Record a drive and inspect voltage sag | [Trips and charts](#trips-and-charts) |
| Track changes for one car and export a trip | [History and sharing](#history-and-sharing) |
| Scan control units and read faults | [ECU diagnostics](#ecu-diagnostics) |
| Investigate gaps, slow readings or a connection failure | [Troubleshooting](#troubleshooting) |

## First connection

1. Park the car, plug the adapter into the diagnostic socket and close any other app using it.
2. For **Bluetooth LE**, enable Bluetooth and grant LeafLink access. For **Wi-Fi**, join the adapter's network in your device settings. On iPhone, allow local network access.
3. Open LeafLink and keep it in the foreground. **Auto-connect** starts enabled. On a new installation, LeafLink looks for a single Viecar or OBDII device over BLE, then checks Wi-Fi. On later launches, it tries the last working connection first.
4. Open **Car** and tap the gear to open **Settings**. Once the first readings arrive, check **Connection report** to see which requests succeeded. Confirm that the VIN or Japanese chassis ID matches your car.

The vehicle control module (**VCM**) supplies the vehicle ID. LeafLink groups records by that ID. A session without a recognized ID goes into **No VIN**, which can contain records from several cars.

### Choose an adapter

| Connection | What to do in Settings |
| --- | --- |
| Bluetooth LE | Tap **Find via Bluetooth**, select the adapter and tap **Save**. Check **Other devices** for unfamiliar names. Use the last four ID characters and signal strength to distinguish similar names. Classic Bluetooth is unsupported. |
| Wi-Fi | For `WIFI_OBDII`, try IP address `192.168.0.10` and port `35000`. Use the adapter's own settings if they differ. Your device controls which Wi-Fi network it joins. |
| Manual attempt | Select a Bluetooth device or enter the Wi-Fi address and port, then tap **Connect**. This attempt uses the selected adapter only. |

**Saved** marks a remembered device absent from the latest scan. **Reconnect** retries the same adapter. **Change adapter** closes the current connection and starts a Bluetooth search. You can switch to Wi-Fi after the search. Finish a trip before switching adapters.

**Disconnect** and **Stop retrying** suspend automatic attempts. Tap **Connect** to resume. The same settings are available from **ECUs → Diagnostic tools → ELM327 adapter**.

### Move around the app

Tap or swipe the bottom bar to switch among **Car**, **Battery**, **Charts**, **ECUs** and **History**. On a wide tablet in landscape orientation, the car stays on the left while the readings on the right scroll. Switch between English and Russian in **Settings**.

Double-tap the VIN or chassis ID to blur it across the app before recording your screen. Double-tap it again to reveal it. LeafLink remembers the display setting and continues to save records by vehicle ID. Review copied text and raw responses separately before sharing.

## Energy and charging

Open **Car → Energy**. Wider, more saturated lines indicate more power. Each branch reflects the latest available reading, so two branches can represent slightly different times.

| Color | Meaning |
| --- | --- |
| Orange | Power leaving the traction battery, including propulsion |
| Green | Power entering the battery. During regeneration, arrows run from the motor to the battery. External charging starts at the port. |
| Blue | Climate control consumption |
| Gray | No confirmed flow on that branch. Check the label to distinguish zero from a missing value. |

The regeneration label shows net power reaching the battery after losses and other loads. Charge power is measured on the battery side. A reading of **Not charging** does not establish whether the cable is plugged in.

**Check the sign before comparing screens.** The **LBC current** reading follows the battery controller's convention. Positive means charging. **Load** charts and trip export columns for load current and power use positive for discharge and negative for energy entering the pack.

### Check the 12 V battery

The small battery under the hood shows voltage and current. Positive 12 V current means charging. In **Electrical**, the VCM supplies the 12 V readings. **12 V LBC** indicates a fallback voltage measured at the lithium-ion battery controller (**LBC**). The separate **Battery current via LBC** row refers to the traction battery.

The `≈` symbol identifies estimates. LeafLink divides estimated A/C or motor power by traction battery voltage to estimate high-voltage current. Inverter current during discharge excludes losses. Motor phase current is unavailable.

### Estimate time to charge

Tap the green charging card to see times to **80%, 90% and 100%**, the estimated finish time on your device, average current and energy received during observation. The percentages follow the LBC state of charge (SOC), which can differ from the dashboard.

LeafLink uses the battery's present full capacity in ampere-hours and average charge current over the last 30 seconds. For example, at 86.08% SOC, 157.08 Ah and 11.87 A, the estimate to 90% is about 31 minutes. Falling charge current increases the remaining time. The card requires fresh VCM charging confirmation and positive LBC current.

**Battery → Summary → Charging while monitoring** totals confirmed AC and DC intervals observed during ordinary monitoring. Time in the background and trip recording fall outside these totals. Controller charge counters cover a different period.

## Cells and temperatures

### Choose the pack layout

On **Car**, tap **Layout** or the kWh value near the gear. Alternatively, open **Battery → Summary → Module layout** below the cell chart.

- **Auto** estimates the original pack size from ampere-hours and state of health (SOH) in one complete LBC `2161` response. `≈` marks the estimate. An incomplete or ambiguous result leaves the layout unknown.
- **40 kWh** and **62 kWh** select how the 96 voltage groups are assigned to modules. LeafLink remembers the choice per VIN or chassis ID. Without an ID it applies only to the current session.

Changing the layout affects module calculations. The original voltages, estimated capacity and saved records stay unchanged. See [Pack layout](ZE1-LAYOUT.md) for placement accuracy.

### Find a weak group

1. Open **Car → Cells → Voltage → All 96**. Each tile shows a group number and voltage in mV. Tap a group, or use **Min** and **Max** to cycle through tied extremes.
2. Switch to **± vs mean**. The selected group stays highlighted. Blue means below the mean of all 96 groups, gray near it and orange above it. The colors describe voltage differences. They do not indicate whether balancing is active.
3. Open **Imbalance**. Compare left with right and front with rear. Each value is the highest voltage minus the lowest within that region. A half-pack can show more spread than any single module.
4. Tap **Map** to inspect modules. The front of the car is at the top. A gold outline marks modules with the largest internal spread in this sample. Tap a module to compare its own mean against the pack mean.

For example, every group in one module might sit 20 mV below the pack mean while differing from each other by only 2 mV. **Imbalance** would show 2 mV for that module. **± vs mean** would reveal the common drop. Compare both views under similar loads.

### Read temperature sensors

Open **Car → Temperature → Map**. Dots mark sensor readings. Color between sensors is an estimate based on distance. The 40 kWh layout expects T1, T2 and T4. The 62 kWh layout provides four positions. LeafLink preserves a reported T3 even if its location is unknown. The T2 and T4 positions on the Japanese e+ remain approximate.

**Battery → Summary** lists individual temperatures, the average and the spread. At least three valid readings are required for an average.

## Battery summary

Open **Battery → Summary**. The battery fill shows **SOC**, or how much charge is present. The round marker on the health gradient shows **SOH**, the LBC estimate of retained capacity. Charging changes SOC independently of that marker.

Tap **Capacity**. The blue-green portion is charge currently stored, the light portion is room to charge and orange hatching represents lost capacity. The dot marks the present full capacity.

| Reading | How to interpret it |
| --- | --- |
| Wear | 100% minus SOH. An SOH of 90% corresponds to 10% wear. |
| Current capacity in Ah | The LBC figure already includes wear. A 150 Ah pack at 60% SOC holds about 90 Ah. |
| Full and remaining kWh | Linear estimates using nominal size, SOH and SOC. Buffers, conditions and charging losses limit their usefulness for range prediction. |
| LBC remaining | Separate estimate at connection from a matching 62 kWh `210B` response. The scale is provisional. |
| Hx | A separate controller index. Follow its trend independently of SOH. |
| Calendar and cycle loss | Cumulative values from the LBC battery aging model, expressed in percentage points. Check **Raw LBC counters** in a saved session for the source values. |

### Which counters belong to the car?

- **Car → Energy → Mileage and trips** separates instrument cluster distance, LBC mileage, READY starts and ignition events. The SBW ignition count is experimental. LBC non-charging time includes idle time. **Saved trips** and **Time recorded** describe this device's records.
- LBC mileage covers the controller's tracking period. Changing a battery or controller can affect comparisons. An odometer decrease alone cannot establish its cause or prove tampering.
- **Car → Energy → Contactors** shows the reported state and the number of sessions in which the main positive contactor closed. A charging session counts. Several closures in one session count once. `≥ 65,535` marks the counter limit. This figure cannot establish contact wear.
- **Recorded energy** counts measured energy in and out. Regenerated energy is part of the incoming total. The app excludes confirmed charging and measured standstill from regeneration. Older trips or missing speed and charging signals can include charging energy.

## Insulation resistance

Choose **Settings → Insulation source** or tap **Battery → Summary → Insulation resistance** before starting a trip. **LBC** is the default. **VCM** uses a separate vehicle controller response. Switching clears the previous reading until the selected controller replies. A missing response or `03 FF` produces **No reading**. The source stays fixed during a trip.

Tap the reading to inspect its source, raw code and Vpp amplitude. LeafLink applies these display colors before rounding.

| Color | Resistance in MΩ | Resistance in kΩ |
| --- | --- | --- |
| Red | ≤ 0.250 | ≤ 250 |
| Yellow | > 0.250 and < 0.500 | > 250 and < 500 |
| Green | ≥ 0.500 | ≥ 500 |

These are app display bands. A color alone cannot diagnose P0AA6 or determine vehicle safety. The contactor status comes from controller messages and cannot verify that a high-voltage circuit is de-energized.

Compare readings from the **same source and contactor state**. Closed contactors include the external high-voltage circuit. Open contactors represent the battery alone. A stale, transitional or missing state appears as unknown. See the [LBC reference](LBC-5SF1B.md) for conversion details.

## Battery archive and histograms

### Compare years

Open **Battery → By year**. The LBC archive uses five age intervals ending at **1, 2, 3, 5 and 8 years**. Tap a period to see available end-of-period SOH and Hx, distance, DC connections and time in operating modes. The last two periods span multiple years. The archive requires response `2167`.

**On-device readings** uses the latest available observation from each calendar year. **Annual LBC counters** lets you follow calendar loss, cycle loss and positive contactor sessions using dated readings saved by LeafLink. These series can only extend as far back as the available records for that vehicle.

**In-service date** is a tentative year and month decoded from `2163`. The interpretation has been checked against one example. **Tracking since** is an independent estimate from battery counters. Either can be absent.

### Read event counts

In **Battery → Histograms**, choose the source first.

| Source | Available details |
| --- | --- |
| **Controller → Charging** | SOC and temperature at charge start, peak temperature during charging, AC and DC counts |
| **Controller → Trip** | SOC and temperature at trip start, peak trip temperature |
| **Controller → Full charge** | Internal SOC when the LBC raised its full-charge flag. The last bin spans 85% through 100%. See [Full-charge events](LBC-FULL-CHARGE.md). |
| **Records** | Starting SOC and temperature from recorded sessions. Where completed charge records exist, they also supply end temperature and AC/DC duration distributions. |

A charging peak can occur before charging ends. A full-charge flag can occur below 100% internal SOC. The controller's cumulative counts and local records overlap, so keep them separate.

### Check time at high temperature and high SOC

1. Open **Battery → Histograms → Lifetime temperature**. Choose **Hottest sensor** or **Coldest sensor** and a period.
2. Select **Use and storage**. Read the highlighted time at **38 °C or above with SOC of at least 85%**. Tap the temperature threshold to choose another supported boundary.
3. Switch between **Hours** and **Percentage**. Tap a row for raw units. Totals cover the selected table, sensor channel and period.
4. Select **Battery activity** to see temperature time while the controller was active, including charging, driving and idle time. This table has no SOC breakdown.

The hottest and coldest channels use readings from the ends of each interval. Different sensors can supply the extremes at different times. **Use and storage** can include time between starts, where intermediate temperature changes are unknown. Both channels describe overlapping time. Adding the channels or the two tables double-counts intervals.

Lifetime data uses minute counters. Age periods use whole days, so a period may show zero despite several hours of exposure. `≥` marks a counter limit, and percentages can be unavailable. See [Time by temperature](LBC-TIME.md) for the exact bins and calculation.

## Trips and charts

### Record a trip

1. While parked, wait for the first poll to finish and tap **Car → Start trip**. Use **Trip** in the top row to return to the recording after looking at other views.
2. Keep LeafLink in the foreground. It keeps the screen awake. A disconnect or backgrounding pauses recording. Missing intervals contribute no energy. Dashed chart segments connect the last point before a gap to the first point after it. The data in between stays empty.
3. After stopping, tap **Car → End trip**. LeafLink saves the trip to **History** and resumes ordinary monitoring. You can also end a trip while disconnected.

After a disconnect, LeafLink waits for the same adapter and checks the vehicle ID. If a previously known ID is temporarily unavailable, the trip stays paused. If the ID changes, LeafLink saves the previous trip separately. When no ID was ever available, the adapter is the fallback. End the trip before moving that adapter to another car.

### Investigate a voltage drop

- **Charts → Load** shows voltage, current and power on a common timeline. Drag across a line to inspect that moment. Tap **Max sag** to jump to the largest drop.
- **Trip → Load → By current** plots sag against discharge current. Use **By time** to see how voltage changed as current rose. Sag requires discharge above 5 A and a reference within the preceding 30 seconds at a current between −5 A and +5 A. A missing reference leaves a gap.
- **Trip → Load → Resistance** estimates whole-pack resistance from adjacent readings 0.2–1.5 seconds apart, with a discharge current rise of at least 20 A and a voltage drop. For example, a 4 V drop over an 80 A increase gives 50 mΩ. The dashed horizontal line marks the median. Compare trips at similar SOC, temperature and load changes. Connections, transient response and adapter timing also affect the estimate.
- **Trip → Cells** overlays pack spread in orange and selected module spread in blue. Tap a peak, then inspect nearby current, power and sag. **Modules** shows each group's deviation from its own module and all 96 groups.
- **Trip → Insulation** compares insulation in **MΩ** with battery power in kW. Tap **Minimum** or **Maximum** to inspect the load at each extreme. LBC supplies both values in one response. VCM insulation follows a separate LBC power reading, so allow for timing differences under rapidly changing loads.

**Battery resistance in mΩ** describes the voltage drop under load. **Insulation resistance in MΩ** describes electrical isolation. They have different units and purposes.

### Build a custom chart

Open **Trip charts → Select parameters**. Choose built-in lines such as speed, voltage, current, power, sag, SOC, temperature or imbalance. During a live trip, use **Add from ECU** to select up to eight extra numeric parameters. Tap **Apply**. More distinct requests increase the time between samples.

**Combined** overlays lines on a shared timeline with individual vertical scales. Compare the timing of changes and read the actual values by tapping the graph. Use **Separate** for a graph per signal. Each reading has its own timestamp, including VCM speed. Already recorded points stay available after changing the selection.

## History and sharing

### Track a single car

Select the vehicle ID, then open **History → Battery trends** or **Charts → Readings → Battery trends**. For additional measurements such as SOC and capacity, use **Charts → Readings**. Records with no vehicle ID remain available individually.

Tap or drag across a chart for the reading time, value and change since the first point in the selected window. Tap the session name to open the full record. SOH and Hx differences use percentage points. The 30, 90 and 365 day windows end at the latest reading of that metric.

- **Date** includes sessions with no odometer value. **Mileage** uses the instrument cluster value for that session. Decreases remain visible as separate points.
- **Imbalance** supports **Whole pack** or an individual module. Choose **Latest**, **Trip peak** or **Mean**. Each module's peak may occur at a different time.
- **Insulation** separates source, contactor state and manual readings. Choose **Latest**, **Minimum** or **Mean**. A mean gives equal weight to each valid sample in a session.
- **LBC** shows model loss counters and contactor sessions with the original code and last observation per calendar year. Manual readings stay separate.

With the adapter disconnected, select **Battery → Add reading** to enter a dated external report. Use **MΩ** for insulation and percentage points for cumulative model losses. Check the selected vehicle before saving.

**Clear trends** hides existing sessions from the selected car's charts, including the current session. New sessions appear normally. **Restore history** brings the hidden sessions back. **Delete session** removes an individual saved record permanently.

### Export a trip

Open **History → Trips**, choose the trip and tap **Share trip**. Choose a destination in the system share sheet.

| Format | Best for |
| --- | --- |
| **Chart report** (HTML) | Interactive charts. Open in a browser with JavaScript enabled if an attachment preview looks blank. |
| **Readings table** (CSV) | Spreadsheet analysis. Import as UTF-8 with a semicolon delimiter and decimal comma. |

Trip exports omit the VIN, adapter address and connection log. They include times and readings. **Copy data** in a saved session copies JSON and removes the recognized vehicle ID and its response. Review dates, mileage and other raw responses before sharing.

## ECU diagnostics

Park and finish trip recording before scanning. An **ECU** is an electronic control unit. A **DTC** is a diagnostic trouble code.

### Scan and inspect

1. Connect the adapter, open **ECUs** and tap **Scan**. The catalogue contains 44 address pairs for 41 system families. Several addresses can represent one system.
2. Open **Layout** for approximate locations or **List → Detected** to show responding systems. Tap a system to open **Identification**. Use **Refresh** to read again. Check the address, profile, part number and software details before relying on decoded fields.
3. Open **Faults** for a summary or one controller's list. Tap a code for status, failure type and available definitions. **Diagnostic tools → DTC reference** works offline. Opening an ECU from the fault summary goes directly to its faults. Identification starts when you first open that tab.

| Map color | Result |
| --- | --- |
| Green | The returned list contains no codes. |
| Red | The ECU reports codes, which can include stored faults. |
| Yellow | The ECU replied, but its fault list is unavailable. |
| Gray | Unchecked or no response. Equipment, vehicle state, gateway access and adapter limitations can affect detection. |

### Monitor selected parameters

1. Open an ECU's **Parameters** tab. Search by name, field number or request. For example, search for `22 13 08` in VCM profile 1036 to find contactor fields.
2. Tick individual rows or use **Select all** for the readable rows in the current filter. **Deselect all** removes all selections for this ECU and profile.
3. Tap **Start polling**. The table shows parameter, value and unit. Tap a row for the sample time, description and raw hexadecimal response. Some fields only provide raw bytes.
4. Use **Stop** to freeze the table, **Resume** to continue or **Edit** to change the selection. In the selection list, the arrow reads a single row once. Leaving the page, backgrounding the app or losing the connection stops polling. Restart it after reconnecting.

### Clear fault codes

> [!WARNING]
> Clearing codes can erase stored faults and freeze frames. **Copy report** first. A copied report cannot restore erased ECU data. The underlying fault can remain.

Use **Clear ECU faults** for one controller or **ECUs → Faults → Clear all faults** for the addresses with confirmed codes in this scan. Review the affected controllers in the confirmation window. LeafLink rechecks the fault list, Park position and zero speed before each command. A changed list or missing prerequisite cancels the operation. Check each outcome and scan again. The **Before clearing** report is held in memory until the next clear or app exit.

## Troubleshooting

Open **Settings → Connection report** to identify missing groups. For details, open **Settings → Log → Faults**. The log holds up to 300 events and groups repeated messages. **Pause display** freezes scrolling while logging continues. Copy only the details you need.

| Symptom | What to check |
| --- | --- |
| Adapter missing | Close other OBD apps. Check Bluetooth permission, range and **Other devices**. For Wi-Fi, verify the joined network, local network access, IP and port. |
| Adapter voltage appears with **No CAN connection** | The adapter responds, but the car has yet to reply. LeafLink keeps the link open and retries after about two seconds. Check vehicle state and the adapter's CAN connection. |
| Repeated BLE or Wi-Fi disconnects | The log shows BLE system events or TCP failures. Automatic retry delays increase from 1 to 15 seconds. **Connect now** skips the delay. |
| Slow cell readings | In **Connection report**, compare average, maximum and latest intervals for `2102` (all 96 groups), `221103` (12 V voltage) and `221183` (12 V current). One second is a target. A tested OBDII BLE adapter needed about 1.55 seconds for the cells alone. |
| `NO DATA` or `BUFFER FULL` | The first means no response, the second an adapter buffer overflow. Long archive requests such as `2165` and `2167` can fail even while live data works. |
| `ATRV > OK` or **No update** | The adapter responded to a link check. LeafLink skips an incomplete sample and waits for the next complete one. |
| `7F 19 78` when reading faults | The ECU is still processing the request. LeafLink waits for the final reply. If it never arrives, check the log for the timeout. |

### Read one diagnostic value manually

Open **Settings → UDS request**. Choose a preset or **Custom**. For example, choose LBC with TX `79B`, RX `7BB` and request `21 01`. Enter just the request bytes, omit the transport length and header, then tap **Send**.

This window accepts read requests `21 XX`, `22 XX XX`, `19 01 XX` and `19 02 XX`. TX and RX must differ and fall within `700` to `7FE`, excluding `7DF`. The request runs once between polls. Resend it after a disconnect. Raw replies can contain vehicle identifiers.

[Back to the project](README.md) · [Architecture](ARCHITECTURE.md) · [LBC field map](LBC-5SF1B.md)
