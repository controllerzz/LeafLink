# ZE1 battery controller reference

[LeafLink](README.md) · [User guide](USER-GUIDE.md) · [Temperature history](LBC-TIME.md) · [Full-charge flag](LBC-FULL-CHARGE.md) · [Decoder](lib/ze1.dart)

This guide maps diagnostic replies to the values LeafLink displays. It covers the **5SF1B lithium-ion battery controller (LBC)** firmware for the Japanese-market 2020 Nissan LEAF ZE1 e+ with a 62 kWh battery. Firmware and field layouts can differ even within one model year. A controller or pack replacement can separate the recorded history from the battery now in the vehicle.

| Question | Where to look |
|---|---|
| How healthy is the battery? | [SOH, Hx and loss counters](#health-model) · [Capacity and energy](#capacity-and-remaining-energy) |
| What did the LBC record over time? | [Age milestones](#age-milestones) · [Temperature history](LBC-TIME.md) · [Event histograms](#event-histograms) |
| When did tracking begin? | [Dates and clock](#dates-and-clock) |
| Why do the distance readings differ? | [Mileage and odometer decreases](#mileage-and-odometer-decreases) |
| How much energy went in and out? | [Time, charge and energy](#time-charge-and-energy) |
| Which readings are live? | [Pack and sensors](#pack-and-sensors) · [Contactors](#contactors) · [Vehicle electrical readings](#vehicle-electrical-readings) · [Insulation resistance](#insulation-resistance) |
| How much has been verified? | [Evidence and limitations](#evidence-and-limitations) |

## Reading the archive

With the vehicle parked and its controllers awake, connect a supported Bluetooth LE or Wi-Fi adapter. Wait for automatic connection or select **Connect** in the connection settings. Let the initial scan finish before starting a trip. It requests the archive pages, including `2163`, `2165`, `2167` and `2169`. Reading them leaves the counters unchanged. Clearing fault codes is a separate action under **ECUs**.

Open **Battery** for totals, milestones and histograms. Saved sessions contain the raw replies. Check **Connection report** for missing pages. The longest reply, `2167`, requires 622 bytes across 89 ISO-TP frames. LeafLink rejects incomplete pages. The fast trip loop skips the archive. When resuming an existing trip with no saved relay count, LeafLink can request `2165` once.

## Request map

CAN addresses and request bytes are hexadecimal. All byte offsets are **decimal and zero-based** from the start of the reassembled response. Include the positive service byte and identifier. Exclude CAN headers, ISO-TP control bytes and padding. For `61 61 …`, the first two bytes occupy offsets 0 and 1. Multibyte fields are big-endian. `u` means unsigned, `i` means signed and the number gives the width in bits.

The addresses below run from the request ID to the reply ID. Lengths count bytes in the complete diagnostic reply, in request order.

| ECU and CAN IDs | Request | Length | Contents |
|---|---|---:|---|
| LBC `79B → 7BB` | `2101`, `2102` | 53, 198 | Pack and 96 cell-group voltages |
| LBC | `2103`, `2104`, `2105` | 28, 31, 79 | Contactor signals, temperatures, backup LBC insulation reading |
| LBC | `210B`, `210C` | 90, 7 | Provisional energy estimate, odometer including decreases |
| LBC | `2161`, `2162` | 331, 120 | Health model, counters and event histograms |
| LBC | `2163` | 4 | Possible commissioning month |
| LBC | `2165`, `2167` | 380, 622 | Lifetime totals and age milestones |
| LBC | `2169` | 7 | Number and sum of odometer decreases |
| Instrument cluster `743 → 763` | `220E01` | 6 | Odometer in km, `u24` at +3 |
| Vehicle control module (VCM) `797 → 79A` | `2181` | Variable | VIN or Japanese chassis number |
| VCM | `221205`, `221203` | 5, 5 | AC and DC connection counts, `u16` at +3 |
| VCM | `22114E`, `221201` | 4, 5 | Charge mode and READY count |
| VCM | `221102`, `22121A` | 4, 5 | Vehicle speed |
| VCM | `221103`, `221183`, `221247`, `221261`, `221146` | 4, 5, 5, 4, 5 | 12 V voltage and current, pack voltage, A/C and motor power |
| VCM | `22124F` | 5 | Insulation code, `u16` at +3 |
| Shift-by-wire (SBW) `79D → 7BD` | `2102` | 33 | Tentative ignition-on count, `u24` at +2 |

Two controllers can use the same local ID for different purposes. For example, `2102` returns cell voltages from the LBC and a different record from SBW. See the [request definitions](lib/elm327.dart) and [vehicle counters](lib/vehicle_counters.dart).

## Health model

The `2161` response contains both the current health estimate and the terms the LBC uses to calculate it. Hx is an LBC index that can exceed 100%. The physical meaning of a given Hx change remains uncertain.

| Offset | Type | Field and conversion |
|---|---|---|
| +2, +4 | u16 | Hx and final state of health (SOH), divide by 100 for % |
| +14 | u32 | Estimated full capacity, divide by 10,000 for Ah |
| +148 | u16 | Base SOH in hundredths of a percent |
| +150, +154 | u32 | Model age and the model time at the last correction update, seconds |
| +158 | i16 | Signed correction in hundredths of a percentage point |
| +160…165 | 6 × u8 | Model clock, year offset, month, day, hour, minute, second |
| +179 | u32 | Equivalent aging time in seconds |
| +183, +187, +191 | u32 | Raw model inputs, physical units unconfirmed |
| +195, +197 | u16 | Usage and calendar losses in hundredths of a percentage point |

LeafLink accepts the loss components only if each is at most 10,000 and **both** checks below match the transmitted values. Arithmetic uses integer hundredths.

```text
base      = max(0, 10000 - usage_loss - calendar_loss)
final_soh = clamp(base + signed_correction, 1, 10000)
```

In a [public 2020 reply][health-vector], the base is 100 − 1.92 − 5.82 = 92.26%. A correction of −4.83 percentage points produces **87.43% SOH**. Hx is 94.01%. In another capture, `00 30` at +195 and `02 7F` at +197 encode 0.48 and 6.39 percentage points. The resulting base is 93.13%, the correction is −4.06 points and final SOH is 89.07%.

Calendar loss reflects the model's equivalent aging time. Temperature history measures exposure. Neither gives a separate measurement of damage due to heat. The elapsed time since the correction update, `(+150 − +154) / 86400`, is displayed only when it falls within 0–90 days. It cannot predict the next SOH update.

The [raw counters view](lib/lbc_counters.dart) reads validated words from the same observation. The [age archive](#age-milestones) stores final SOH and Hx. Separate usage and calendar loss snapshots by age have yet to be verified. Changes in the signed correction prevent recovery of both losses from successive SOH readings.

## Capacity and remaining energy

LeafLink uses **one complete `2161` reply** to infer the pack profile from `reported Ah × 100 / SOH (%)`. The [CANair reference values][capacity-source] are 115.4 Ah for 40 kWh and 176.4 Ah for 62 kWh. A match within ±3% identifies a likely profile. Without a matching pair the profile stays unknown. This estimate cannot identify firmware, usable energy or a previous pack replacement.

The 5SF1B controller derives reported Ah from SOH and a 176.4 Ah reference. Reported Ah already accounts for aging. The [capacity display](lib/capacity.dart) uses separate calculations for charge and energy.

| Display | Calculation |
|---|---|
| Wear | `100 − SOH (%)` |
| Remaining charge in Ah | `reported Ah × SOC (%) / 100` |
| Estimated energy when full in kWh | `nominal kWh × SOH (%) / 100` |
| Estimated energy at current SOC in kWh | `estimated full kWh × SOC (%) / 100` |

**Experimental controller estimate.** During a continuous scan of a recognized 62 kWh pack, LeafLink requests `210B` once and shows the result separately as an estimate at connection. The 5SF1B response writes `A930` at +10 as a big-endian `u32`. The proposed scale is 0.01 Wh per count, so `kWh = raw / 100000`. The decoder requires a 90-byte `61 0B` reply, `FF` at +8 and throughout +51…89, and a raw value of 0–6,214,900.

Firmware `0x30598–0x305F8` writes the field. `0x1D540–0x1D57A` scales 62,149 Wh by SOH and `0x1F0FC–0x1F128` applies remaining-energy corrections. Two bench attempts returned `NO DATA`. A response from a vehicle is still needed to verify the scale.

## Dates and clock

### Possible commissioning month

A captured exchange contained request `79B 02 21 63` and reply `7BB 04 61 63 20 02 FF FF FF`. The four-byte payload is `61 63 20 02`. If +2 and +3 encode packed binary-coded decimal (BCD) year and month, `20 02` means **February 2020**. That matched the expected month for this example.

The dispatch code at `0x32BD0–0x32BDC` sets the reply length and calls `0x31356`. Instructions at `0x31360–0x3137E` copy +2 and +3 from `0x03FF3529` and `0x03FF3528`. The handler contains no calendar validation. **Both the field's purpose and the BCD interpretation are provisional.** An independent vehicle with a known October, November or December commissioning month would distinguish BCD from a plain binary month.

LeafLink requests `2163` once at scan startup, including single scans. It skips this page during trips. A displayed date requires a saved complete `61 63` response, valid BCD digits, month 01–12 and a year from 2017 onward. It cannot exceed the current month or the month of the scan. Manual entries and elapsed counters never supply this field.

### Estimated start of tracking

The [date estimator](lib/lbc_date.dart) subtracts elapsed minutes at `2165` +374 from the model clock at `2161` +160…165 in the same scan. The clock uses an inferred 2015 epoch and 365-day years. With elapsed minutes but no usable clock, the estimator uses the scan time. With a clock but no usable elapsed minutes, it subtracts the model age at `2161` +150…153.

In the example above, subtracting 3,481,575 minutes yielded **January 2020**, one month earlier than the possible commissioning date. A reset, controller replacement, incorrect clock, capped idle intervals or omitted leap days can shift the estimate.

## Mileage and odometer decreases

| Reading | Field | Interpretation |
|---|---|---|
| Instrument cluster | `220E01` +3, u24 | Current displayed kilometres, up to 999,999 |
| LBC distance | `2165` +18, u32 | Sum of positive odometer differences between session start and end |
| Decrease count | `2169` +2, u8 | Up to 255 events |
| Total decrease | `2169` +3, u32 | Up to 999,999 km |
| Adjusted odometer | `210C` +3, u32 | Current cluster odometer plus total decreases, capped at `0xFFFFFE`. A separate flag is at +2 |

A counter at its limit gives a lower bound. Before the adjusted odometer saturates, LeafLink compares all three terms from the same scan. Small differences are possible if the odometer advances between requests.

On the emulator, `210C` yielded 77,806 km, equal to 35,962 km on the cluster plus 41,844 km from `2169`, with one recorded decrease. The independently accumulated LBC distance was 75,322 km. The controller does not provide dates, amounts for individual events or their causes here. A decrease alone cannot establish tampering. Neither distance reliably describes a specific replacement battery's entire life.

## Age milestones

The five `2167` slots correspond to **1, 2, 3, 5 and 8 years** of LBC tracking time. A year is 365 days. The underlying `2165` counter at +374 includes time between sessions. Registration and model year do not set these boundaries.

| Slot `i` | SOH and Hx snapshot | Interval covered by distance, counts, charge and time |
|---:|---:|---|
| 0 | Year 1 | Years 0–1 |
| 1 | Year 2 | Years 1–2 |
| 2 | Year 3 | Years 2–3 |
| 3 | Year 5 | Years 3–5 |
| 4 | Year 8 | Years 5–8 |

| Decimal offset | Type | Meaning |
|---|---|---|
| `462 + 2i`, `612 + 2i` | u16 | Hx and SOH at the milestone, divide by 100 for % |
| `42 + 2i` | u16 | Interval distance, multiply by 6.4 km |
| `442 + 2i`, `452 + 2i` | u16 | DC group connections and its subset in this interval |
| `472 + 2i`, `482 + 2i` | u16, i16 | Net charge used outside charging and signed charge balance in special modes, multiply by 200 Ah |
| `532 + 4i`, `552 + 4i`, `572 + 4i`, `592 + 4i` | u32 | Minutes outside charging, in modes 4–5, on DC and on AC |

For interval values the controller subtracts **all** earlier periods. Distance uses `floor(km × 10 / 64)`, capped at 65,535 steps. LeafLink shows cumulative distance only for a contiguous sequence below saturation. At `0x1B7CA–0x1B914` the firmware initializes unused slots with both health values at 100% and zero interval counters. LeafLink skips those placeholders. A single genuine 100% reading is valid.

The path through `0x1C5F0`, `0x1C84C` and `0x1CCD6` divides ampere-seconds by 720,000 before subtracting previous periods. In the emulator's 3–5 year slot, 29 steps represent about 5,800 Ah. Conversion to kWh requires the voltage over time. Separate per-period ignition and AC connection counts remain unconfirmed.

The [temperature archive](LBC-TIME.md) can contain whole days in an open period before the controller saves its SOH and Hx. The separate phone history uses the latest available readings for each calendar year, including manual entries. It does not populate missing LBC slots.

## Time, charge and energy

| `2165` offset | Type | Field and conversion |
|---|---|---|
| +2, +6, +10 | u32 | Mean absolute power outside charging, in modes 4–5 and on DC. Experimental scale `raw × 125 / 2³²` kW |
| +334, +338 | i32 | Integrated current in drive mode and modes 4–5. Provisional scale `raw / 3600` Ah |
| +342, +346, +350, +354 | Undetermined scale | Four accumulators with unconfirmed physical units |
| +358, +362, +366, +370 | u32 | Minutes outside charging, in modes 4–5, on DC and on AC |
| +374 | u32 | Total tracking time in minutes |
| +378 | u16 | [Sessions with positive contactor active](#contactors) |

LBC mode 0 includes possible idle time. Mode 1 covers AC charging, while modes 2 and 3 cover DC charging. Modes 4 and 5 can include current flowing outward. Their exact use remains uncertain, so LeafLink keeps them separate. These internal modes differ from the VCM charge-mode codes below.

LeafLink estimates **DC energy** as `mean DC power in kW × DC minutes / 60`. This page has no separate mean AC power. Mean absolute power loses direction, and the drive charge integral includes returned charge. These values cannot separate lifetime energy drawn, received and recovered through regeneration.

### Energy measured on the phone

During a recording, [BatteryRun](lib/battery_run.dart) multiplies pack voltage by signed current. It integrates incoming and outgoing power separately for consecutive readings more than zero and at most eight seconds apart. A sign change splits the interval at zero power. A recording interruption breaks the integration.

In a trip, incoming energy is a candidate for regeneration. LeafLink excludes it when a recent VCM reading indicates active charging at either endpoint or when the speed at the current sample is zero. Charge-mode readings expire after 12 seconds. Missing speed and charge-mode signals can cause incoming energy to be misclassified. **Regeneration is already part of energy received.** Adding it again would overstate the total.

## Event histograms

The first three `2162` counters are `u16` values for AC connections at +2, the DC group at +4 and a DC subset with an additional threshold at +6. The subset is included in the DC group. The VCM records separate counters. One charge session can involve multiple connections.

Each row contains eight `u16` counters. The offsets below point to the first bin. Exact boundary values go into the higher bin.

| Row start | Event | Boundaries |
|---|---|---|
| +8 | Temperature at trip start | 35, 40, 45, 50, 55, 60, 65 °C |
| +24 | Temperature at charge start | Same temperature boundaries |
| +40 | Peak temperature during a trip | Same temperature boundaries |
| +56 | Peak temperature during charging | Same temperature boundaries |
| +72 | SOC at trip start | 20, 30, 40, 50, 60, 70, 85% |
| +88 | SOC at charge start | Same SOC boundaries |
| +104 | SOC when the LBC sets its full-charge flag | Same SOC boundaries |

The [full-charge flag](LBC-FULL-CHARGE.md) row occupies +104…119. The last bin spans 85–100% SOC. `2162` counters saturate at 65,535. The decoder excludes `0xFFFF` and the app plots only complete controller rows. These tables count events without individual dates.

A charge can end below its peak temperature. **Histograms → Records** shows end temperatures where a recorded charge session provides them. The current app offers manual recording for trips only. For time spent in a temperature range, see [Lifetime temperature](LBC-TIME.md).

## Pack and sensors

| Request | Offset and type | Conversion |
|---|---|---|
| `2101` | +8 i32, +20 u16, +22 u16 | Current in mA, pack voltage in 0.01 V, LBC supply in mV |
| `2101` | +24 u16, +30 u16 | Insulation code, Hx in 0.01% |
| `2101` | +33 u24, +37 u24 | SOC in 0.0001%, capacity in 0.0001 Ah |
| `2102` | +2…193, 96 × u16 | Series group voltages in mV |
| `2102` | +194, +196 u16 | Cell voltage sum and bus voltage in 0.01 V |
| [`2104`][thermistor-vector] | +2, +5, +8, +11 u16 and +4, +7, +10, +13 i8 | Thermistor codes and temperatures in °C for positions 1–4 |
| `2105` | +26 u16 | Same LBC insulation code as `2101` |

**Cell groups.** Each voltage must be between 1,000 and 5,000 mV. Minimum, maximum, mean and spread require all 96 valid readings in a single reply. The two trailing words are separate voltage measurements. The bus can sit well below the sum when disconnected. See the [pack layout](ZE1-LAYOUT.md).

**Temperature.** The [temperature decoder](lib/temperature.dart) skips thermistor codes `0000` and `FFFF` and readings outside −40 to +90 °C. A temperature byte of `FF` by itself means −1 °C. Sensor numbers are preserved, so a valid three-sensor reply can contain positions 1, 2 and 4. Mean, minimum, maximum and spread require at least three valid readings in one reply.

**Hx.** The word at `0x03FF3490` supplies `2101` +30 and `2161` +2. This follows from `0x2FC24–0x2FC50` and `0x30932–0x30964` in 5SF1B. The shorter reply can therefore supply Hx even when the longer one is unavailable.

**Current.** On 5SF1B positive current flows into the pack. The mapping to [EV-CAN 1DB][current-source] supports the mA scale. Check the direction during a known charging session when validating another controller. LBC SOC can differ from the dashboard. LBC supply voltage and adapter voltage come from different measurement points.

## Contactors

In `2103` +27, bits 1 and 3 correspond to RLYP and BTONFN in [ZE1 message 1D4][relay-source]. The 5SF1B code at `0x2FF24–0x2FF56` and `0x789D2–0x78A32` supports this interpretation. The decoder checks the 28-byte layout, plausible high and low cell voltages, and the flag byte before applying mask `0x0A`.

| Mask result | Interpretation |
|---|---|
| `0x0A` | Both set, external HV circuit appears connected |
| `0x00` | Both clear, external HV circuit appears disconnected |
| `0x02` or `0x08` | Signals disagree, state unknown |

These are controller signals. They cannot verify the physical contacts. A missing, invalid or stale reading leaves the state unknown. LeafLink pairs a state with an insulation sample only if the corresponding reading is at most 1.5 seconds old.

The **session count** at `2165` +378 increments once when RLYP becomes active and a latch prevents further increments in the same session. Charging sessions can contribute. The count saturates at 65,535. The implementation is visible at `0x19970–0x199AC` and `0x31818–0x3182A`. For example, `25 56` represents 9,558 sessions. A separate bench reply of `24 67` represents 9,319 sessions from a different recording. The two values do not form a time series. No separate opening count has been confirmed. This counter alone cannot measure contact wear.

## Vehicle electrical readings

The VCM answers `2181` with `61 81` followed by ASCII. A [CANair example][vin-source] documents VIN support on a 2018 ZE1. LeafLink can also recognize a Japanese chassis number. A Viecar emulator check returned a 21-byte reply containing one. Availability depends on the vehicle.

For VCM service `22` replies the data begin at +3, after `62` and the two-byte identifier. The linked OBDb examples come from separate 2020 observations.

| Request | Reading | Conversion | Example payload |
|---|---|---|---|
| [`221103`][v12-vector] | 12 V battery voltage | u8 × 0.08 V | `62 11 03 A3` → 13.04 V |
| [`221183`][i12-vector] | 12 V battery current, positive when charging | i16 / 256 A | `62 11 83 FF 4B` → −0.707 A |
| [`221261`][ac-vector] | Estimated A/C power | u8 × 50 W | `62 12 61 0B` → 550 W |
| [`221146`][motor-vector] | Motor power, five-byte replies only | u16 × 40 W | `62 11 46 00 36` → 2,160 W |
| `221247` | Traction battery voltage, provisional | u16 / 2 V | `62 12 47 03 15` → 394.5 V on the emulator |
| [`22114E`][mode-source] | Charge mode | u8 | `00` no active charging, `01` or `02` AC, `03` DC |
| `221102`, `22121A` | Vehicle speed | u8 km/h, u16 × 0.1 km/h | Values of 255 km/h or more are excluded |

Mode `00` alone cannot establish that the cable is unplugged. The decoder skips unknown modes. It also keeps the VCM READY count (`221201`, u16 at +3) separate from the tentative SBW ignition-on count and the LBC relay session count.

The emulator reported 394.5 V via `221247` while the LBC reported 394.62 V. Additional vehicle samples at different voltages are needed to verify the scale. The LBC current in `2101` measures total pack current. It cannot isolate the controller's own consumption. If `221103` is unavailable, the app labels the `2101` supply voltage separately. `ATRV` measures the adapter's supply.

### Estimated accessory and inverter current

The [electrical decoder](lib/electrical.dart) uses `current (A) = power (W) / pack voltage (V)` from the same polling batch. If `221247` is missing, returns `03FF` or falls outside 100–450 V, the calculation uses a valid `2101` voltage. Without a valid voltage there is no estimate.

- **A/C.** The source power is itself an estimate. A [CANair observation][ac-source] reported 450 W with A/C off and zero compressor speed. The field cannot establish whether the compressor is running.
- **Inverter.** Motor power is used only while the pack is discharging (`I < 0`). The app hides the estimate during regeneration or charging and when current is zero or unknown. The result is a DC-side equivalent that omits losses. Motor phase current requires a different measurement.

## Insulation resistance

Select **Insulation source** before a trip. LeafLink uses only the chosen controller and keeps the source fixed throughout the recording.

| Source | Request | Raw code |
|---|---|---|
| LBC `79B → 7BB` | `2101` | u16 at +24 in a 53-byte reply |
| LBC `79B → 7BB` | `2105` | u16 at +26 in a 79-byte reply, only on the initial scan if `2101` was incomplete |
| VCM `797 → 79A` | `22124F` | u16 at +3 in `62 12 4F HH LL` |

Both 5SF1B LBC pages read `0x03FF9354`. The VCM reports the amplitude code via DID `124F`. A single-frame request `22 12 4F` and reply `62 12 4F 03 85` have ISO-TP length bytes `03` and `05`. Exclude these length bytes when counting offsets.

Combine the bytes as `raw = (HH << 8) | LL`. Codes 0–1022 are valid. Codes starting at `0x03FF` mean no reading. Convert amplitude with `Vpp = raw × 5 / 1024`. [Ze1.isolationMegaohms](lib/ze1.dart) interpolates linearly between adjacent points in the 16-point R5F72531D VCM calibration table. Below its first point it returns 0.01 MΩ and above its last point it returns 10 MΩ.

| Bytes | Decimal code | Vpp in V | Resistance in MΩ |
|---|---:|---:|---:|
| `03 85` | 901 | 4.3994140625 | 4.981432 |
| `03 8B` | 907 | 4.4287109375 | 5.380330 |
| `03 FF` | 1023 | Unavailable | Unavailable |

**Trip timing.** The load chart defines positive power as discharge. It calculates `−U × I / 1000` kW from `2101`, where `U = u16(+20) / 100` V and `I = i32(+8) / 1000` A. LBC insulation comes from the same reply. In VCM mode a separate `22124F` follows `2101`. Both chart values use the time of the pack reply, so the VCM measurement has a small time offset. A missing `22124F` or `03 FF` code leaves the power sample intact. Only valid resistance readings contribute to extrema.

### Color scale

The [indicator](lib/isolation_scale.dart) uses the unrounded resistance. These raw-code ranges follow from all 1,023 valid codes with the R5F72531D calibration.

| Color | Resistance in kΩ | Raw code |
|---|---|---|
| Red | R ≤ 250 | 0–605 |
| Yellow | 250 < R < 500 | 606–734 |
| Green | R ≥ 500 | 735–1022 |

Codes 605 and 606 give 249.257 and 250.536 kΩ. Codes 734 and 735 give 498.485 and 501.220 kΩ. A manual entry of exactly 250 kΩ is red and exactly 500 kΩ is green.

> Color identifies a range only. LeafLink does not evaluate the VCM enable conditions or timing for P0AA6. The indicator cannot establish a fault code or determine whether the vehicle is safe.

The LBC conversion was compared with the reference C implementation across all 1,023 valid codes on both pages. The [VCM tests](test/vcm_isolation_test.dart) cover the same range and a reference example. Calibration can differ by VCM revision. Independent measurements are needed to validate a specific vehicle.

## Evidence and limitations

| Evidence | What it establishes |
|---|---|
| Static analysis of 5SF1B | Service `21` dispatch at `0x32702`. Builders for `2165`, `2167` and `2169` at `0x313A8`, `0x31830` and `0x32462`. All 380 and 622 bytes of the first two layouts and age markers at `0xFD149–0xFD14D` were traced. The image was never executed. |
| Archive logic | `0x1C524–0x1C5E0` stores SOH and Hx at age thresholds. `0x1A69C` and `0x1B592–0x1B632` link positive odometer changes to LBC mileage. `0x1C676` scales distance and `0x1C82C` begins subtracting earlier periods. |
| Emulator over Viecar BLE, 2026-12-29 | Two complete reads each of `2165` and `2167` yielded SOH and Hx at years 1, 2, 3 and 5. The open 5–8 year period already held temperature days. There was no year-eight snapshot. The 3,415,273 elapsed minutes and model clock suggested tracking began in April 2020. |
| [Public ZE1 examples][obdb-vectors] | Selected fields matched 406 complete replies across `2101` (165), `2102` (72), `2104` (12), `210C` (12) and `2161` (145). The 145 health replies matched published Hx and SOH values and both model equations. Attribution of losses still rests on the 5SF1B model. |
| VCM examples | The decoder reproduced 77 published readings across `221103` (20), `221183` (23), `221261` (22) and `221146` (12). They verify source values and scales. They contain no independent A/C or inverter current measurements. |

Counts above refer to replies. Multiple replies may come from one vehicle. The public sample reviewed did not contain complete `2165`, `2167` or `2169` reference pages. A matching layout in firmware and on an emulator cannot guarantee that a particular controller and adapter will return the archive. For a vehicle check, compare complete replies from the same scan.

[Decoder tests](test/ze1_decoder_test.dart) · [Archive tests](test/lbc_archive_test.dart) · [Date tests](test/lbc_date_test.dart) · [Raw counter tests](test/lbc_counters_test.dart)

[health-vector]: https://github.com/OBDb/Nissan-Leaf/blob/e2ca5b3ea691a91b8aa65d616bb796cb0085e6d5/tests/test_cases/2020/commands/79B.7BB.2161%7Cfc%3D1.yaml
[capacity-source]: https://github.com/philipkocanda/canair/blob/main/profiles/nissan-leaf-ze1-ev/ecus/lbc.yaml#L625-L633
[relay-source]: https://github.com/dalathegreat/leaf_can_bus_messages/blob/main/EV-can_ZE1.dbc#L171-L177
[mode-source]: https://github.com/OBDb/Nissan-Leaf/blob/main/signalsets/v3/default.json
[thermistor-vector]: https://github.com/OBDb/Nissan-Leaf/blob/e2ca5b3ea691a91b8aa65d616bb796cb0085e6d5/tests/test_cases/2019/commands/79B.7BB.2104%7Cfc%3D1.yaml
[current-source]: https://github.com/dalathegreat/leaf_can_bus_messages/blob/main/EV-can_ZE1.dbc#L96-L109
[vin-source]: https://github.com/philipkocanda/canair/blob/main/profiles/nissan-leaf-ze1-ev/ecus/vcm.yaml#L505-L512
[v12-vector]: https://raw.githubusercontent.com/OBDb/Nissan-Leaf/e2ca5b3ea691a91b8aa65d616bb796cb0085e6d5/tests/test_cases/2020/commands/797.79A.221103%7Cfc%3D1%2Cf%3D2013-.yaml
[i12-vector]: https://raw.githubusercontent.com/OBDb/Nissan-Leaf/e2ca5b3ea691a91b8aa65d616bb796cb0085e6d5/tests/test_cases/2020/commands/797.79A.221183%7Cfc%3D1%2Cf%3D2013-.yaml
[ac-vector]: https://raw.githubusercontent.com/OBDb/Nissan-Leaf/e2ca5b3ea691a91b8aa65d616bb796cb0085e6d5/tests/test_cases/2020/commands/797.79A.221261%7Cfc%3D1%2Cf%3D2013-.yaml
[motor-vector]: https://raw.githubusercontent.com/OBDb/Nissan-Leaf/e2ca5b3ea691a91b8aa65d616bb796cb0085e6d5/tests/test_cases/2020/commands/797.79A.221146%7Cfc%3D1%2Cf%3D2013-.yaml
[ac-source]: https://github.com/philipkocanda/canair/blob/main/profiles/nissan-leaf-ze1-ev/ecus/vcm.yaml#L565-L576
[obdb-vectors]: https://github.com/OBDb/Nissan-Leaf/tree/e2ca5b3ea691a91b8aa65d616bb796cb0085e6d5/tests/test_cases
