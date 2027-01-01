# LeafLink architecture

**0.8.23+43** · [Project overview](README.md) · [User guide](USER-GUIDE.md) · [LBC field map](LBC-5SF1B.md) · [ZE1 pack layout](ZE1-LAYOUT.md)

LeafLink is a local Flutter application for Nissan Leaf ZE1 diagnostics. One [`LeafSession`](lib/session.dart) owns the adapter, the current vehicle identity, the polling schedule and the active recording. The same Dart code runs on iOS and Android. Native code handles the radios, display, sharing and platform effects. Data stays on the device until the user chooses to share it.

## Contents

- [Runtime and views](#runtime-and-views)
- [Adapter discovery and transport](#adapter-discovery-and-transport)
- [ELM327 transactions and recovery](#elm327-transactions-and-recovery)
- [Polling schedule](#polling-schedule)
- [Battery and vehicle measurements](#battery-and-vehicle-measurements)
- [Cell groups and pack geometry](#cell-groups-and-pack-geometry)
- [Power flow and charging](#power-flow-and-charging)
- [Trip lifecycle and calculations](#trip-lifecycle-and-calculations)
- [Local storage and compatibility](#local-storage-and-compatibility)
- [History and trends](#history-and-trends)
- [ECU diagnostics](#ecu-diagnostics)
- [Verification](#verification)

## Runtime and views

[`main.dart`](lib/main.dart) creates the session and opens **Car → Energy**. An `IndexedStack` keeps the five [`AppTab`](lib/glass.dart) views mounted. A tab change preserves scroll position, the active layer and the selected module or group. When hidden, [`VehicleView`](lib/vehicle_view.dart) stops its animation and refresh timer and calls `showVehicleLayer(null)` to release layer-specific queries. Monitoring and trip recording continue.

| Tab | Responsibility | Main entry points |
| --- | --- | --- |
| Car | Connection settings, power paths, charging forecast, electrical readings, vehicle counters and trip controls | [Vehicle view](lib/vehicle_view.dart), [scene](lib/vehicle_scene.dart), [trip bar](lib/vehicle_trip.dart), [statistics](lib/vehicle_statistics.dart) |
| Battery | SOC, voltage, capacity, wear, SOH, Hx, insulation, temperature sensors, cell groups, contactors and LBC counters | [Battery page](lib/battery_page.dart), [dashboard](lib/battery_dashboard.dart), [readings](lib/battery_readings.dart) |
| Charts | Historical measurements, distributions and controller archives | [Charts](lib/graphs.dart), [trends](lib/trends_page.dart), [LBC archive](lib/lbc_archive.dart) |
| ECUs | Discovery, identification, parameter polling and diagnostic trouble codes (DTCs) | [ECU page](lib/ecu_page.dart), [scanner](lib/ecu_scanner.dart) |
| History | Saved runs, vehicle filtering, detailed trip analysis and export | [History](lib/history.dart), [run details](lib/run_details.dart), [trip panel](lib/trip_panel.dart) |

Card heights depend on the viewport and mode. For example, the forecast slot shows current and power while charging is unconfirmed. When a cell page is missing, the grid keeps its position and selection. Fresh data replaces the placeholder in place.

On landscape tablets at least 900 logical pixels wide with a shortest side of at least 600, the car stays on the left and the controls and measurements scroll on the right. Shared `pageBounds` constrain the other views. Rotation preserves the layer and selection. [Glass navigation](lib/glass.dart) supports taps and drags. The background uses [`UIGlassEffect`](https://developer.apple.com/documentation/uikit/uiglasseffect) on iOS 26, `UIBlurEffect` on earlier iOS versions and Flutter `BackdropFilter` on Android. Shared styling lives in [`theme.dart`](lib/theme.dart).

[`LeafLanguage`](lib/i18n.dart) defaults to English. Changing the language rebuilds `MaterialApp` and the open settings sheet while retaining the same session. The [English catalogue](lib/i18n_en.dart) applies at presentation time. The export isolate receives its own language selection. Raw CAN strings, command identifiers and saved measurement fields remain language-independent.

## Adapter discovery and transport

The [connection sheet](lib/settings.dart) calls `LeafSession.chooseAdapter`. While the sheet is open, automatic searches wait unless a trip needs recovery. Switching adapters closes the previous channel before discovering another. An explicit selection or reconnect sets `onlySelected` for that attempt. Nearby BLE results remain available in memory for up to 30 seconds.

[`adapter_search.dart`](lib/adapter_search.dart) runs one search at a time on startup, foreground entry, link loss or a connect action.

1. Try the saved transport first. With no saved device, scan BLE first. Retain the Wi-Fi endpoint when choosing BLE and the previous BLE identity in `savedBle` when choosing Wi-Fi.
2. In automatic mode, try the other transport if the preferred endpoint is unavailable. A new BLE device qualifies for automatic selection only when exactly one candidate matches **Viecar** or **OBDII**. Matching ignores case and accepts `OBD II`, `OBD_II` and `OBD-II`. Multiple matches require a selection.
3. Allow up to 3 seconds to open TCP or 6 seconds for a known BLE device during automatic selection. ECU reply deadlines are separate. Close a failed channel before starting the next attempt.
4. Save the endpoint once the ELM connection succeeds. Cancellation increments a revision so a late callback cannot start another attempt.

Trips are restricted to the original endpoint. Only the active transport contributes to the trip key. A negative ECU reply, `NO DATA` or a dropped measurement on a working channel leaves the selected adapter in place. `disconnectAdapter` cancels discovery or stops the exchange, records a gap if a trip is open and suspends retries until an explicit connection. The user can finish a paused trip from Car.

### Platform channels

[`adapter_link.dart`](lib/adapter_link.dart) connects both transports to [`ElmClient`](lib/elm327.dart).

| Channel | Contract |
| --- | --- |
| `leaflink/wifi` | `localAddress` finds a Wi-Fi interface on the adapter's IPv4 subnet. iOS uses `NWPathMonitor` and `getifaddrs`. Android examines available Wi-Fi networks, including those without internet access. TCP binds to the matching `sourceAddress`. Automatic discovery waits for the network. The app neither requests an SSID nor switches networks. |
| `leaflink/ble` | The platform discovers peripherals, opens GATT, subscribes to notifications and writes UART commands. Any named peripheral can be selected manually. Communication requires supported characteristics. Viecar uses service `FFF0`, notify `FFF1` and write `FFF2`. `BlePort` forwards bytes, since a notification can end halfway through a line. |
| `leaflink/display` | `keepAwake` holds the screen on during a foreground trip via `UIApplication.shared.isIdleTimerDisabled` on iOS and `FLAG_KEEP_SCREEN_ON` on Android. Backgrounding suspends polling and retry timers. |
| `leaflink/share` | Presents the native share sheet for a report chosen by the user. |

Native implementations live in [iOS Runner](ios/Runner) and [Android Kotlin](android/app/src/main/kotlin/app/finleaf/leaf_link).

## ELM327 transactions and recovery

[`ElmClient`](lib/elm327.dart) checks `ATI`, reads the adapter supply with `ATRV`, then configures CAN. It serializes every operation, including manual requests and catalogue reads. The next command waits for the ELM `>` prompt and, on BLE, the write acknowledgement. Notifications may arrive before the write completes.

Built-in routes use LBC `79B/7BB`, VCM `797/79A` and instrument cluster `743/763` (request/response). A route switch changes the transmit header, receive filter and flow-control header together. A switch between 11-bit and 29-bit addressing also resets the protocol to `ATSP6` or `ATSP7` respectively. If an older adapter rejects the full extended header, the client tries a separate priority byte with `ATCP`. A partially configured route cannot send a diagnostic payload.

### Timing profiles

| Profile | ELM response timer | ISO-TP separation time |
| --- | --- | --- |
| Standard | `ATST96` (600 ms) | `ATFCSD30000A` (10 ms) |
| Fast BLE | `ATST10` (64 ms) | `ATFCSD300003` (3 ms) |
| Fast TCP | `ATST10` (64 ms) | `ATFCSD30000A` (10 ms) |
| Paced OBDII BLE | `ATAT0` with `ATST28` (160 ms) for built-in readings and `ATST96` for manual and catalogue requests | `ATFCSD300032` (50 ms) throughout the connection, starting with VIN |

The client requests compact replies with `ATL0` and `ATS0`. Rejection of these formatting options is tolerable. TCP keeps the 10 ms gap because zero separation on `WIFI_OBDII` produced `BUFFER FULL` during the 198-byte `2102` reply and left fragments in the following `2104` exchange. Paced BLE allows only one cell request per cycle.

If an adapter rejects the fast timer or 3 ms setting, the client reapplies the full standard configuration and disables fast mode for that connection. A `?` for `ATAT0` or `ATST28` on paced BLE restores `ATST96` while keeping the 50 ms gap. Loss of required configuration or an adapter restart blocks further built-in CAN reads until reconnection. See the [ELM327 command reference](https://www.mouser.com/datasheet/2/813/ELM327DS-2489024.pdf).

### Reply boundaries

The default exchange deadline is 10 seconds. The reply limit is 4,096 bytes for routine reads and 24,576 bytes for `EcuCommand`. The client checks the source address, ISO-TP length and sequence, positive response prefix and expected payload length. [`Ze1.decode`](lib/ze1.dart) validates page layouts and value ranges.

| Observation | Action |
| --- | --- |
| A negative response, `NO DATA`, malformed ISO-TP data or an invalid byte followed by a clean prompt | Discard the affected sample and continue on the current link once the write completes. |
| Startup `CAN ERROR` with a prompt on VCM `2181`, LBC `2103` and LBC `2101` in succession | Hold the transport open. Probe `2181` every 2 seconds, then identify the vehicle again and restart monitoring when CAN responds. |
| Acknowledged fast BLE `2102` with no prompt and no new bytes for a full 1.2-second check interval | Drop the sample and probe the command boundary with `ATRV`. Require a distinct voltage reply, prompt and write acknowledgement. A delayed prompt alone is insufficient. This check excludes paced BLE, TCP and manual queries. |
| Link loss, failed boundary probe, reply overflow or an ordinary exchange timeout | Close the channel. Automatic recovery retries after 1, 2, 4 and 8 seconds, then every 15 seconds. |

A narrow retry rule applies to selected initial BLE reads and the VIN check when resuming a trip. A completed exchange with `NO DATA` or a damaged reply from the expected ECU may be retried once after 150 ms. Unknown text, the wrong ECU, a negative response, pending status, transport loss and an adapter restart prohibit replay. Ordinary startup excludes `2181` outside paced BLE, `2103`, `210B`, `2163`, `22124F`, charge mode and the five electrical queries. TCP, regular polling cycles and trip measurements do not use this retry.

### UDS response pending

The parser recognizes `03 7F <SID> 78` only in a correctly addressed single frame for the requested service, before the final message starts. A matching byte inside a DTC, padding or a continuation frame has no effect.

Each pending frame opens a 5.5-second window, including 0.5 seconds of transport allowance. A shorter caller deadline still applies. A separate cap runs for 30 seconds from the first pending frame. When the final reply starts, its remaining frames use the ordinary transfer deadline within that cap.

A prompt following `78` leaves the exchange open. The final message can follow in the same packet or a later notification without resending the request. If the window expires, the scanner records the ECU as present with the DTC list unavailable and skips fallback commands. Without a closing prompt the client probes with `ATRV` before using the channel again. An expired or cancelled read cannot authorize clearing DTCs.

## Polling schedule

[`LeafSession._poll`](lib/session.dart) uses a completion timer. [`OverviewCadence.pause`](lib/overview_cadence.dart) subtracts the elapsed time measured by a `Stopwatch` from the target period. When the transaction sequence takes longer than its budget the next cycle starts immediately after completion. No polls queue behind a busy adapter.

The normal cycle target is **650 ms**. The design goal is at least one complete set of 96 group voltages per second when the link permits. Trips target **450 ms** with a full pause after the initial pass. Three consecutive missed `2101` replies increase the period to **1,500 ms**. These periods govern scheduling. The measured intervals in the connection report show the actual sampling rate.

### Initial inventory

A monitoring session reads vehicle identity, relay signals, the pack, temperatures, health and usage pages, archive data, distance, charging counts and electrical readings. It reads `2163` once. The initial `210B` energy read is conditional on a 62 kWh estimate from `2161`. When the LBC is the selected insulation source and the first `2101` is incomplete, the scan tries `2105`. The continuous inventory ends on `2102`, so slow archive reads finish before the regular cell stream starts.

[`readVehicleCounters`](lib/vehicle_counters.dart) checks two additional values once a scan has data and before its final cell read.

| Counter | Route and request | Validation |
| --- | --- | --- |
| READY count | VCM `797/79A`, `221201` | Exactly two data bytes |
| Provisional ignition count | SBW profile 963, `79D/7BD`, `2102` | First three bytes of a 31-byte data record |

Both require the expected response prefix and reject all-ones counter values. The SBW response stays out of the LBC page map because these controllers use `2102` for different records.

A trip starts with `2103`, `2101`, `2102`, `2104`, the odometer, speed and electrical readings. VCM insulation, charge mode and a missing relay counter are conditional. The full inventory runs again after the user ends a trip.

### Recurring reads

| Measurement | Monitoring | Trip |
| --- | --- | --- |
| LBC `2101` voltage, current and SOC | Every cycle | Every cycle |
| LBC `2102` cell groups | At the start of each cycle, with extra reads on slower exchanges | Every other cycle, every cycle in Car → Cells |
| LBC `2104` temperatures | Every cycle | Every sixth cycle, every cycle on the temperature map |
| LBC `2103` relay | Before `2101` while available | Same rule |
| Insulation | LBC in `2101` or a separate VCM `22124F` | LBC in `2101` or VCM `22124F` immediately after a successful `2101` |
| VCM speed | Available through ECU diagnostics | `221102` or `22121A`. A miss switches the request. After two misses the next attempt is five cycles later. |
| VCM electrical data | Adaptive rotation or the Energy schedule below | Every 15 cycles for available signals, every 120 cycles for missing ones, with additional Energy or 12 V reads |
| Cluster `220E01` | Initial inventory only | Every 15 cycles |
| Adapter `ATRV` | Every sixth cycle when optional work is allowed | Every 15 cycles |
| User-selected fields | Managed by the ECU page | Up to eight fields, at most one extra command per cycle |

The relay schedule retries a single miss on the next cycle if the previous read succeeded. If `2103` never answered or two replies in a row are missing, the next check is 15 cycles later. The scheduler retains eligibility for a retry without carrying forward old relay bits.

### Preserving cell cadence

The session publishes core results as they arrive. A cycle with an incomplete cell set or missing pack current or voltage can defer optional requests. Two consecutive damaged monitoring cycles trigger a cycle with standard timing. During startup, three missing pack reads can trigger recovery if none of `2101`, `2102` or `2104` has ever arrived and the manual console is idle. Once the stream is established, a bad page alone leaves the channel open.

- In Energy, the VCM pairs `22114E` + `221261` and `221146` + `221247` alternate. The 12 V pair `221103` + `221183` follows in ordinary Energy cycles.
- During fast monitoring, Energy can request another `2102` after the temperature page if at least 100 ms have passed since the previous complete cell set. At 220 ms it can refresh cells before switching controllers or between VCM batches. A second relay read may update the display without changing an insulation point already recorded. Paced OBDII suppresses duplicate cell reads.
- Outside Energy, the optional electrical budget starts at one request. A cycle over 855 ms halves the budget, rounding up. A cycle under 650 ms with sufficient cell samples can add one slot, up to five. With LBC insulation, a cycle over 925 ms normally reserves the next three cycles for battery work. With VCM insulation, a cycle over 825 ms limits optional work to every third cycle. Due charge-mode checks can take a slot.
- When the trip panel leaves the car layer unset, the scheduler can reuse the VCM speed visit for 12 V readings between cell frames. This extra read is disabled on paced BLE. With VCM insulation, speed can follow `22124F` before returning to the LBC.

[`_TripPoll`](lib/trip_polling.dart) groups selected fields by transmit address and command, reuses readings already collected and rotates unserved groups. A missed extra read gets a full timeout on its next turn without slowing unrelated requests. Saved [channel selections](lib/trip_channels.dart) are checked against the catalogue, profile, route and allowed read services before use.

The connection report tracks successful `2102`, `221103` and `221183` responses independently. After two successes, each row shows the mean, maximum and latest of up to 30 intervals. Missed responses lengthen the next measured interval.

## Battery and vehicle measurements

[`Ze1.decode`](lib/ze1.dart) consumes an unpadded ISO-TP payload. Byte offsets start at the positive service byte, `61` or `62`. A value missing from a frame stays unavailable. All multi-byte fields below use big-endian order. See [the LBC field map](LBC-5SF1B.md) for the evidence and firmware scope of individual fields.

### Identity, capacity and age

[`VehicleId.decode`](lib/vehicle.dart) accepts a 17-character VIN or a Japanese chassis number with prefix `ZE1`, `ZE0` or `AZE0`, a hyphen and six digits. VCM `2181` is the identity source. The decoder strips edge padding, rejects invalid or placeholder identifiers and returns `null` for an unknown vehicle. Accepting an identifier does not establish a pack type or extend decoder coverage beyond ZE1.

[`BatteryRun.estimatedKwh`](lib/battery_run.dart) reads Ah and SOH from the same complete 331-byte `2161` page. It estimates original capacity as `Ah × 100 / SOH`, with SOH in percent. Within an inclusive ±3% of 115.4 Ah the estimate is 40 kWh. Within ±3% of 176.4 Ah it is 62 kWh. Outside both windows the profile is unknown. A trip can inherit `tripLayoutKwh` from the preceding scan on that connection. VIN, manual observations and the display layout never select the measured profile.

[`CapacityEstimate`](lib/capacity.dart) keeps charge and degradation separate. Measured Ah already reflects ageing.

| Quantity | Calculation |
| --- | --- |
| Wear in percent | `100 − SOH` |
| Remaining charge in Ah | `Ah × SOC / 100` |
| Estimated energy at full charge in kWh | `nominal kWh × SOH / 100` |
| Estimated energy at current SOC in kWh | `full-charge kWh × SOC / 100` |

For the 5SF1B model, `2161` encodes cycling loss at byte 195, calendar loss at 197, base SOH at 148, a signed correction at 158 and reported SOH at 4. [`LbcCounters`](lib/lbc_counters.dart) preserves hundredths of a percentage point from the raw words. Both loss terms must be at most 10,000 and both integer checks must pass before exposing the breakdown.

```text
base = clamp(10000 − cycling − calendar, 0, 10000)
SOH  = clamp(base + correction, 1, 10000)
```

[`LbcDate.commissioned`](lib/lbc_date.dart) rechecks the four-byte `2163` scan response and rejects dates later than the observation month. The packed BCD year/month interpretation is provisional. `LbcDate.estimate` separately subtracts elapsed LBC minutes from the controller clock or observation time. Its fallback uses model age with the controller's own timestamp. Controller years contain 365 days. Neither estimate assigns calendar dates to archive milestones. See [LBC timekeeping](LBC-TIME.md) and [full-charge observations](LBC-FULL-CHARGE.md).

### Electrical readings and freshness

[`Electrical.decode`](lib/electrical.dart) enforces the expected VCM prefix, length, unavailable codes and plausibility bounds for each layout.

| VCM request | Measurement | Conversion |
| --- | --- | --- |
| `221103` | Auxiliary battery voltage | `u8 × 0.08 V` |
| `221183` | Auxiliary battery current, positive into the battery | `i16 / 256 A` |
| `221247` | High-voltage bus | `u16 / 2 V` |
| `221261` | A/C power | `u8 × 50 W` |
| `221146` | Unsigned motor power | `u16 × 40 W` |
| `22114E` | Charging mode | 0 inactive, 1 or 2 AC, 3 DC |

An attempted refresh invalidates the previous value and page for that signal. Other signals keep their own timestamps. `Electrical.calculate` uses current-cycle VCM data and the same cycle's `2101` if at most 5 seconds old. It prefers VCM voltage for `P / U`. An inverter current estimate also requires negative LBC current. A new pack reading without discharge removes it. [`ElectricalPanel`](lib/electrical_panel.dart) marks derived currents with ≈.

[`VehicleFrame`](lib/vehicle_view.dart) checks each field against the current time for live displays and the run end for saved data. Older recordings without per-field timestamps retain their stored values.

| Maximum age | Fields |
| --- | --- |
| 3 s | Relay indication |
| 4.5 s | Pack voltage and current with matching timestamps, LBC auxiliary supply fallback |
| 5 s | SOC, speed and complete cell spread |
| 8.5 s | VCM auxiliary voltage and current, charging mode, motor and A/C power, individual temperature sensors |

The 12 V display prefers VCM voltage and falls back to LBC `auxVolts` from `2101`. Both 12 V readings are hidden during a connection pause. `ATRV` measures the adapter supply independently.

[`Temperature.decode`](lib/temperature.dart) preserves sensor numbers 1 through 4. A new `2104` clears the previous instantaneous sensor set. Mean and spread require three or four sensors from one reply. Older recordings can recover sensor numbers from a saved page while retaining the recorded extrema.

### Insulation and contactors

The default insulation source is LBC. The settings picker and the insulation card in **Battery → Summary** during monitoring call `selectIsolationSource`. The session saves the choice, clears the current reading and increments `_sourceRevision` to invalidate late replies. The source stays fixed during a trip.

| Source | Request and byte offset | Rule |
| --- | --- | --- |
| LBC | `2101` at 24, fallback `2105` at 26 | Prefer a complete pack page. The fallback covers an incomplete initial pack read. |
| VCM | `22124F` at 3 | Continue taking voltage, current and SOC from `2101`. Only the VCM reply supplies insulation. |

The valid 10-bit code range is 0 through 1022. `03 FF` represents an unavailable sample. The decoder computes `Vpp = raw × 5 / 1024` and interpolates linearly between voltage and kΩ calibration pairs, clamping at the end points. The [display scale](lib/isolation_scale.dart) applies before rounding. Red covers readings up to and including 0.250 MΩ, yellow extends above 0.250 to below 0.500 MΩ, and green starts at 0.500 MΩ. The colors describe a single reading. The app does not simulate VCM fault timers or enable conditions.

LBC `2103` byte 27 supplies RLYP and BTONFN. Both bits must agree. Disagreement, an expired frame or a pause leaves the live indicator unknown. Historical `contactors` has a stricter rule. The relay reply must belong to the same cycle and precede the measurement by at most 1.5 seconds. Unknown states stay distinct from open and closed states.

The final word of `2165` counts LBC sessions with the positive high-voltage relay active, including charging sessions. `FFFF` indicates saturation. The count cannot measure contact wear or distinguish every mechanical operation. A trip carries the count and original timestamp in `relaySessionsAtStart`. On recovery of a trip without a count, the client tries `2165` once after `2104`. It stays out of the recurring loop.

## Cell groups and pack geometry

LBC `2102` carries 96 series-group voltages in mV and two independent pack and bus voltage words at offsets 194 and 196. Group numbers on screen start at 1. Each group must be within 1,000 to 5,000 mV and the reported spread must match the frame's maximum minus minimum. A partial reply cannot complete an earlier set. On a missed update the [battery chart](lib/cell_chart.dart) marks the prior frame stale and the car grid hides its colors and values until a complete set arrives.

### Layout selection

Both the car menu and the battery chart call `LeafSession.setPackLayout`. A manual choice takes precedence over the estimated profile for the display and module calculations. Auto removes that choice. Without a usable estimate, Auto leaves the layout unknown. Changing the layout leaves raw pages, the measured capacity estimate and saved runs intact.

[`PackLayout`](lib/pack_layout.dart) defines module rectangles, LBC group ranges and sensor associations. The drawing looks down on the car with the front at the top.

| Layout | Modules | Sensor number → module |
| --- | --- | --- |
| 40 kWh | 24 modules of four groups, with stacked sections unfolded in the drawing | 1 → 6, 2 → 14, 4 → 18 |
| 62 kWh | 16 modules of four, seven or nine groups | 1 → 7, 2 → 9, 3 → 3, 4 → 8 |

The [layout notes](ZE1-LAYOUT.md) explain the sources and limits of these associations. Stripes within a module are schematic. [Zoom and selection](lib/vehicle_plan.dart) change the view without adding adapter requests. Switching profiles resets the group selection.

### Voltage, deviation and spread

The car, expanded plan and 96-group table share one `VehicleFrame`. Voltage mode maps the minimum to blue, the mean to gray and the maximum to orange. Relative mode subtracts the unrounded arithmetic mean of all 96 voltages from each group. Both ends of the relative scale use the largest absolute deviation in the frame. Equal voltages give zero deviation. Color encodes voltage or deviation and carries no balancer status.

Repeated taps on an extremum cycle through tied groups in LBC order. A lost frame preserves the selected number. [`PackBalance`](lib/pack_balance.dart) computes the following from the same observation.

- Module spread is the maximum minus the minimum within that module. Fill intensity scales to the largest module spread in the frame.
- A half-pack spread includes every group in every module whose rectangle center falls on that side. Both decks in a stack belong to the same half.
- A module's mean deviation compares its mean with the pack mean. Each of the 96 groups contributes equal weight to the pack mean.

## Power flow and charging

The [scene](lib/vehicle_scene.dart) isolates [flow animation](lib/vehicle_flow.dart) in a `RepaintBoundary` so moving arrows do not redraw the body and pack. Branches with stale, missing or sub-5 W power stay gray. The 5 W threshold matches display rounding to 0.01 kW. Active stroke width scales logarithmically with absolute power, saturating visually at 120 kW. Numeric values retain their full range. Archived views and reduced-motion mode keep arrows still.

- **Traction** requires a discharging pack, a valid positive `221146` reading, no active charging and no indication that the relay is open.
- **Regeneration** requires at least 5 W entering the pack and a fresh `22114E` mode of zero. An open relay, paused session, charging record or zero speed suppresses the return path. Trips require fresh positive speed. Monitoring can lack speed. The motor label shows net battery input because unsigned `221146` cannot establish direction.
- **External charging** lights the port when the VCM confirms AC or DC and power enters the pack. With an unknown source only the battery branch can indicate input. The source stroke includes measured climate load for visual weight. The displayed value remains net pack input.

### Forecast and observed charging

Positive pack current with SOC prompts a VCM mode check during monitoring. Outside Energy, `22114E` takes the last slot of the initial VCM sequence and then an optional slot every 4 seconds or five cycles, whichever comes first when polling is available. Energy has its own rotation. A bad mode reply clears the value, raw page, timestamp and averaging window. An inactive charging mode cannot establish whether a cable is physically attached.

[`ChargeForecast`](lib/charge_forecast.dart) requires SOC, voltage and current from one `2101` at most 5 seconds old and a confirmed AC or DC mode within 12 seconds. The car drawing separately uses the 8.5-second display limit. The calculation uses measured capacity in Ah and targets expressed in percentage points.

```text
minutes = (target − SOC) × Ah × 0.6 / mean charging current in A
```

The mean uses trapezoidal integration over consecutive positive samples in the last 30 seconds, bounded by the start of the confirmed mode. A gap, discharge or mode change ends the window. A single sample supplies its own current. The estimate reaches zero at the target and otherwise rounds to at least one minute. It assumes the measured mean continues and makes no prediction about future taper.

For `RunKind.scan`, `acInputSeconds`, `dcInputSeconds`, `acInputKwh` and `dcInputKwh` integrate adjacent confirmed positive readings in one mode up to 8 seconds apart. Energy uses trapezoids over `U × I`. These observations remain separate from trip integrals and completed charge sessions.

## Trip lifecycle and calculations

The [trip bar](lib/vehicle_trip.dart) calls `LeafSession.toggleTrip`. The session cancels the next timer, waits for in-flight work to finish and closes the previous `BatteryRun` before starting a new one on the same connection. Old callbacks cannot append samples across the boundary. [`TripPanel`](lib/trip_panel.dart) displays both live and saved runs.

### Recovery and completion

`pauseForReconnect` keeps accumulated values, marks a break and clears instantaneous readings. On launch the session restores only the unfinished run matching `active-trip.json`. It reconnects to the saved endpoint and reads VCM `2181` again.

| Identity after reconnect | Recording behavior |
| --- | --- |
| Same known identifier | Resume the saved trip after the break. |
| Previously known identifier now unavailable | Wait for confirmation. |
| Different identifier | End the old recording. |
| Both identifiers unknown | Require the original adapter as the only available identity check. |

The first available SOC and temperature within 35 seconds of the start become the initial values. A manual stop marks a run with data complete when the last sample is at most 15 seconds old or the recording is paused at its last saved break. Pauses break energy integration and reset voltage-sag references.

### Power, energy and temperature

[`BatteryRun`](lib/battery_run.dart) uses actual response times. LBC current `I` is positive into the pack. [`LoadTrace`](lib/load_trace.dart) retains this sign on disk and plots discharge upward using `drawAmps = −I` and `kW = −U × I / 1000`. Peak discharge and recovery use magnitudes.

Energy integrates the positive and negative areas of the linear power segment between consecutive samples separately. A sign change splits the segment at its zero crossing. Breaks and intervals longer than 8 seconds contribute nothing. `observedSeconds` sums accepted intervals. The regeneration estimate excludes confirmed plug-in charging and zero speed. Older runs missing both signals can count all input during a trip as estimated regeneration. `peakInputKw` retains the full input range.

Temperature minima and maxima come from individual sensors. The maximum sensor spread uses simultaneous readings from one frame. It cannot combine a trip minimum with a trip maximum from another time.

### Voltage sag and apparent resistance

[`TripSag`](lib/trip_sag.dart) uses the last paired sample with `|I| ≤ 5 A` as a reference. A discharge below −5 A qualifies when the reference is at most 30 seconds old and its voltage exceeds the new reading. Input above 5 A, missing data or expiry clears the reference. The peak retains both voltages, current and elapsed trip time.

[`PackResistance`](lib/pack_resistance.dart) uses two adjacent paired samples on a rising discharge load. Both must have 100–450 V and 0–600 A of draw. They must be 0.2–1.5 seconds apart, with a draw increase of at least 20 A and a positive voltage drop. Pauses, split traces, charging and falling loads disqualify the pair. These are LeafLink selection filters. The result depends on the timing of the replies relative to the actual load step.

```text
apparent resistance in mΩ = 1000 × (U_before − U_after) / (draw_after − draw_before)
```

The calculation processes new pairs once per trip and caches accepted points and their median. The live view, CSV and HTML share this implementation. SOC and temperature context use the most recent prior samples up to 15 seconds old, with no interpolation or reuse across a pause. Legacy trips can recover current only where power and voltage timestamps match exactly.

### Cells under load and interrupted traces

[`TripCells`](lib/trip_cells.dart) records each complete `2102` on any tab. A frame can reference only an earlier load from the same cycle, at most 1,500 ms away. A valid spread remains available if there is no eligible load. CSV preserves the two actual timestamps. [`TripBalance`](lib/trip_balance.dart) synchronizes the selected frame, group grid and module comparison. A trip without a known layout can use a manually chosen layout for analysis or export. Group spread alone cannot establish wear.

[`ChartGaps`](lib/chart_gaps.dart) draws a dashed segment in screen coordinates between adjacent continuous sections of the same trace. Each series has its own breaks. Cell frames over 8 seconds apart also split. Area fills stop at the gap. Separate acceleration events stay separate on the sag chart. Current and resistance scatter plots retain discrete points. Dashed connectors create no samples for cursors, statistics or integration.

## Local storage and compatibility

[`main.dart`](lib/main.dart) opens `elm-v1` under the application support directory. If storage is unavailable, live reading can still run and the UI shows a storage warning.

| Path under `elm-v1` | Purpose |
| --- | --- |
| `adapter.json` | Endpoint, auto-connect preference, saved BLE identity, insulation source and VIN masking |
| `language.txt` | App language, independent of run history |
| `<timestamp>[.<vehicle>].jsonl` | Append-only adapter supply log. A partial trailing row is ignored. |
| `last-adapter.txt` | Latest per-command status, response size, rejection reason and interval statistics, even without battery data |
| `events.json` | Last 300 diagnostic events |
| `active-trip.json` | Unfinished run key and original adapter endpoint |
| `trip-channels.json` | Selected trip fields |
| `pack-layouts.json` | Manual layouts keyed by normalized vehicle identifier, restricted to integers 40 and 62 |
| `trend-hidden.<VIN>.json` | Run keys hidden from one vehicle's trends |
| `runs/<vehicle>/` or `runs/unknown/` | Schema 1 JSON files, one per run |
| `ze1-62/` | Legacy files read in place under the unknown-vehicle group |

For unidentified runs an `Expando<int>` attaches a layout only to the current `BatteryRun` object. The car view can preview a layout before a run exists. Neither case writes a vehicle preference.

[`RunStore`](lib/battery_run.dart) serializes writes, flushes an exclusive temporary file and renames it into place. It rejects links at both directory levels. Drafts are saved after the initial cycle with data, then every four cycles during a trip or eight during monitoring, on interruption and at completion. Abrupt process termination can lose points since the last checkpoint.

### Schema 1

Run keys combine the start time in microseconds since the Unix epoch with the run kind. UTC `start` and `end` timestamps preserve the key across time zones. `localTime` restores the local representation on load. Earlier local timestamps without offsets retain their original parsing behavior. Series offsets use **microseconds from run start**.

| Field | Meaning and compatibility |
| --- | --- |
| `vin`, `kind`, `complete`, `pausedForReconnect`, `tripBreaks` | Identity, recording state and pause boundaries |
| `values`, `timeByField` | Latest decoded values and available per-field timestamps |
| `pages` | Accepted raw replies in hex. Initial trip replies for `2101`, `2104`, `220E01` and optionally `22124F` also use `start_` keys. These copies cannot replace current values. New decoders can read old pages without rewriting source files. |
| `isolationSource`, `isolationUnavailable` | `lbc` or `vcm`. Older files without a source default to LBC. An unrecognized source or the unavailable flag hides the current reading. |
| `values.isolation`, `values.resistance` | Raw code and **kΩ**. Restore VCM only from `22124F`. For LBC prefer complete `2101`, then `2105`, then legacy stored codes when pages are absent. Manual entries retain their entered resistance. |
| `insulationMeasurements` | `[offset, MΩ, contactors or null, source]`. Missing contactor evidence stays unknown. |
| `isolationSeries` | Full trip series of `[offset, MΩ or null, kW or null]` at the `2101` time. A following VCM reply fills resistance without counting energy twice. A missing `22124F` or invalid code preserves power. Missing `2101` leaves both values null. A legacy scalar cannot create a trace. |
| `loadSeries`, `voltageSeries`, `powerSeries` | Paired voltage and LBC current with break markers, plus full-resolution trip voltage and power |
| `cellSeries` | Complete group frame, spread, break flag and optional load timestamp. A spread up to 255 mV uses a big-endian minimum plus 96 byte offsets. Wider frames use 96 big-endian unsigned 16-bit values. Both encodings are lossless. |
| `socSeries`, `temperatureSeries` | Offset/value pairs with intermediate chart points thinned to about 10 seconds |
| `speedSeries`, `channelSeries` | Independent traces at actual reply times |
| `seconds`, `relaySessionsAtStart`, `tripLayoutKwh` | Integrated duration, carried relay observation and inherited pack estimate |

Trip insulation extrema consider valid resistance samples only and keep the first timestamp on ties. [Insulation history](lib/isolation_history.dart) keeps source and contactor state together when grouping measurements.

### Privacy and sharing

[`VinPrivacy`](lib/vin_privacy.dart) sits above the navigator and applies to tabs, cards and dialogs. A double tap toggles `hideVin`. In hidden mode `VinMask` blurs a substitute string. The actual identifier still appears in local run storage, vehicle-specific paths and the header of the adapter supply log. Unknown-vehicle history may contain several vehicles.

A hex comparison requires the same vehicle identifier, command and response length. `BatteryRun.diagnostics()` omits the identifier and identification replies from the clipboard payload. It can still include timestamps, distance and diagnostic values. The app does not collect coordinates or automatically upload history. The operating system may back up application data.

[`TripExport`](lib/trip_export.dart) builds a report in a separate isolate from an explicit list of series. It excludes diagnostic pages, vehicle and adapter identifiers, paths, free text and connection logs. [The HTML template](assets/trip.html) runs offline. CSV leaves unavailable values empty. The next export removes LeafLink HTML and CSV reports older than one day from `leaflink-share`. The user chooses a recipient through the system share sheet.

## History and trends

### Local observations

[`BatteryTrends`](lib/battery_trends.dart) uses saved runs and the active session without new requests. It captures the normalized identifier when the screen opens. An absent identifier prevents cross-run aggregation. Hx, SOH, cell voltages and insulation can have different timestamps within one run. Long recordings without a field time identify the run-end fallback. Distance comes only from that run's `odo`. Arrow controls select overlapping points. Decreasing odometer values break line continuity on the distance axis.

[`RunSpread`](lib/run_spread.dart) validates frames and computes each module's maximum independently for that run's layout. Two module peaks may occur at different times. A legacy snapshot supplies only its final spread. Summaries are cached in memory. Active trips process appended frames incrementally for peaks and insulation summaries. Per-run means use valid samples with equal weight, separately for each module and each combination of insulation source and contactor state.

[Clearing trends](lib/trend_visibility.dart) snapshots run keys for the selected vehicle and writes the hidden set asynchronously. Restore empties the set. Both operations update the screen after a successful write and preserve the original recordings for other views.

### Controller history

Controller age and local calendar dates are separate time axes. [`lbc_years.dart`](lib/lbc_years.dart) uses the LBC archive. The year selector for local degradation counters uses the local measurement date. Only complete validated `2161` and `2165` pages contribute counter observations. Initial copies and relay counts inherited by trips supply no new observations.

| Page | Interpretation |
| --- | --- |
| `2162` | Seven eight-bin tables cover drive and charge start temperatures, peak temperatures, start SOC and SOC at an LBC signal. Peak temperature cannot stand in for end-of-charge temperature. [Histograms](lib/histograms.dart) use the latest complete row of each table. [Trip starts](lib/vehicle_statistics.dart) use one complete temperature or SOC start table to avoid double counting. |
| `2165` | Lifetime counters and minute distributions. Signed current integrals represent net Ah. Absolute-power averages cannot separate discharge and regeneration. The experimental DC estimate multiplies mean kW by DC minutes divided by 60. |
| `2167` | Age intervals 0–1, 1–2, 2–3, 3–5 and 5–8 years. SOH and Hx describe interval ends. Distance, use and time counters describe intervals. Distance resolution is 6.4 km. Cumulative distance requires contiguous valid slots. Unused slots contain twin 100% health values with zero activity. |

[`LbcTimePeriod`](lib/lbc_histogram_data.dart) reads each complete page independently. Lifetime counters use minutes, archive bins use whole days. The age of a partial archive period comes from the same observation. Each of four overlapping tables has its own total. Adding the hot and cold tables together, or summing row and column totals, would count time twice.

The temperature/SOC tables use SOC bands below 45%, 45–84% and at least 85%. Temperature boundaries are 0, 11, 20, 27, 33, 38, 42, 46 and 50 °C. Temperature-only boundaries are 0, 12, 22, 30, 37, 42, 46 and 50 °C. The [high-exposure summary](lib/lbc_histograms.dart) selects the hottest-sensor bins at **38 °C or above with SOC at least 85%**. The app sums whole bins and suppresses percentages when totals are zero or counters have saturated. Locally observed temperatures have finer bins below 35 °C.

## ECU diagnostics

[`EcuScanner`](lib/ecu_scanner.dart) uses the same session and parser as monitoring. The routine poll yields the channel during a scanner sequence. Scanning and DTC clearing are unavailable during a trip.

### Catalogue generation

[`EcuCatalogue`](lib/ecu_catalogue.dart) loads on first opening the ECUs tab. Two importers generate [the ECU and DTC index](assets/ecu_catalogue.json.gz) and [per-family parameter files](assets/ecu_params). The bundled data covers 41 families, 146 profiles and 44 physical address pairs, including 37 standard and seven extended routes. Tests compare all pairs against the independent `EcuCommand.routes` allowlist.

The packaged parameter files contain 37,895 rows, 39,007 bindings including repeated rows and 26,522 rows with decoders. One formula may depend on several inputs. The [parameter importer](tool/ecu_parameters.py) supports linear scales, signed and unsigned integers, enumerations, text and hexadecimal fields. Ambiguous scales, units and layouts retain descriptive metadata. Runtime availability depends on the individual ECU's reply.

To regenerate both resources from the same matching local diagnostic export, run these commands from the project root.

```sh
python3 tool/ecu_catalogue.py /path/to/diag.zip
python3 tool/ecu_parameters.py /path/to/diag.zip
flutter test
```

[The index importer](tool/ecu_catalogue.py) and parameter importer read Markdown and embedded JSON without executing HTML scripts. They exclude recorded vehicle measurements and local source paths. The phone interprets supported decoder operations without executing catalogue expressions. Built-in battery polling remains independent of this library.

### Discovery and DTC interpretation

1. Query `19 02 FF` at each physical address. A valid `59 02` reply contains a status availability mask followed by four-byte DTC records. A negative response can establish presence while leaving fault status unknown. A green indicator requires a readable list with no qualifying faults.
2. On `NO DATA` at addresses `742` and `755`, the scanner may try `19 02 09`. The filtered list is complete only if the returned availability mask has no bits outside `09`. A pre-clear read always requires the full request.
3. When no DTC response establishes presence, try the active profile's identification probe. If `22 F1 87` or `22 F1 91` returns `NO DATA`, try `22 F1 A0`. The card records the successful request. An identity response alone leaves fault status unknown.

[Fault lookup](lib/ecu_catalogue.dart) uses the ECU family, active profile, base DTC and failure type byte (FTB). An explicit subtype `00` differs from an unspecified subtype. Definitions for other battery or charger variants are qualified. Status bits 4 and 6 alone indicate incomplete testing and cannot authorize a clear. See the [AUTOSAR diagnostic status definitions](https://www.autosar.org/fileadmin/standards/R21-11/AP/AUTOSAR_SWS_Diagnostics.pdf#page=28).

### Identification and selected parameters

The [ECU page](lib/ecu_page.dart) stores selected row indices by physical address and profile, since CONSULT keys can repeat. The identification view waits for a free channel on first display and reads the main fields once. Results persist across tab changes until the card closes. A changed address, profile or connection requires a fresh read. Refresh repeats identification. Rows matching on identifier, formula, unit, name and state set are shown once.

[`EcuParameters`](lib/ecu_parameters.dart) groups selected rows into an ordered list of unique `21` and `22` requests. All 96 LBC voltages require one `21 02` per pass. The table keeps its rows during misses. Commands run serially through `EcuScanner.read` with a 90 ms yield after each six commands in long passes and a 400 ms pause between passes. Adapter latency, ECU availability and the selected command count determine the actual update rate.

Stop increments the operation number, cancels the timer and marks the pending read for cancellation. A reply already in transit drains without updating the table. A changed connection clears the results. Restarting selected-field polling requires a user action.

### Manual reads and event log

The [diagnostic console](lib/diagnostics.dart) submits one validated manual request between polls via [`session_tools.dart`](lib/session_tools.dart). `UdsRequest.parse` requires distinct physical TX and RX addresses in `700` through `7FE`, excluding `7DF`. The allowed read forms are `21 XX`, `22 XX XX`, `19 01 XX` and `19 02 XX`. Manual reads share ISO-TP validation and route setup, and disconnecting cancels any queued read. The console can address another controller even if the LBC is unavailable.

The event log records state transitions immediately. It suppresses identical automatic results for 60 seconds and identical failures for 5 seconds per request. Bluetooth events retain system codes while excluding device addresses and exception text. Manual reply payloads stay in the request view.

### DTC clearing

The manual console and parameter table accept reads only. Clearing is a separate, explicitly confirmed operation. It can erase stored faults and freeze-frame data. The scanner preserves a pre-clear report and targets each selected physical address separately.

1. Verify the original connection and scan results. Read the full fault list again at the same address. Stop if codes or statuses changed or the list became unavailable.
2. The transport requires a positive list containing a DTC on that exact route within five minutes. It consumes this prerequisite even when the clear receives no reply.
3. Check VCM profile 1036 via `22 11 2A` for Park and `22 11 02` for zero speed. Both fresh one-byte results must pass within the four-second window.
4. Send the fixed `14 FF FF FF` once to that ECU, without retry or broadcast. A positive `54` acknowledges the command. Verification requires another readable list without qualifying faults.

Cancellation prevents further work but cannot retract a transmitted command. No queued clear survives a disconnect.

## Verification

Run the following checks after changing a decoder, schedule, persistence contract or diagnostic route.

```sh
flutter pub get
flutter analyze
flutter test
```

| Area | Focused regression tests |
| --- | --- |
| Discovery and transport boundaries | [Auto-connect](test/autoconnect_test.dart), [BLE](test/ble_transport_test.dart), [UDS pending over TCP](test/uds_pending_tcp_test.dart) |
| Timing and recovery | [Cadence](test/overview_cadence_test.dart), [Energy polling](test/car_energy_polling_test.dart), [trip resume](test/trip_resume_test.dart) |
| Pack and electrical data | [Decoder](test/ze1_decoder_test.dart), [layout](test/pack_layout_choice_test.dart), [VCM insulation](test/vcm_isolation_test.dart), [charging](test/charge_forecast_test.dart) |
| Recordings and analysis | [Trip cells](test/trip_cells_test.dart), [resistance](test/pack_resistance_test.dart), [export](test/trip_export_test.dart), [trends](test/battery_trends_test.dart) |
| ECU catalogue and operations | [Routes and scanner](test/ecu_scanner_test.dart), [wire protocol](test/ecu_wire_test.dart), [parameter data](test/ecu_parameters_test.dart), [live table](test/ecu_live_table_test.dart) |
| Presentation | [Language](test/language_test.dart), [tablet layout](test/tablet_layout_test.dart), [energy paths](test/power_flow_test.dart), [chart gaps](test/chart_gaps_test.dart) |
