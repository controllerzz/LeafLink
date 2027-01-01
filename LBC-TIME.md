# Battery temperature history on LBC 5SF1B

[LeafLink](README.md) · [Battery controller reference](LBC-5SF1B.md) · [Histogram decoder](lib/lbc_histogram_data.dart)

Open **Battery → Histograms → Lifetime temperature** to see how long the battery spent in each temperature range. Choose a period, a sensor channel and a table. The tables come from the lithium-ion battery controller (LBC) and can include time before LeafLink was first installed.

| Select | What the LBC counted | Available temperature thresholds |
|---|---|---|
| **Use and storage** | Time with temperature and state of charge (SOC) readings, including eligible gaps between sessions | 33, **38**, 42, 46, 50 °C |
| **Battery activity** | Time with the controller running, including driving, charging and idling | 30, **37**, 42, 46, 50 °C |

Bold thresholds are the defaults. The LBC sets the available ranges. A threshold marks the start of a bin and has no diagnostic significance.

**Hottest sensor** uses the highest valid filtered temperature at the beginning of each interval and the highest at the end. **Coldest sensor** uses the two lowest readings in the same way. The physical sensors can change between readings. The LBC averages each pair. A reading of 40 °C at one end and 36 °C at the other puts that interval in the 38 °C bin. A brief peak in between can go unrecorded.

> The two tables cover overlapping time. The hottest and coldest channels also describe the same intervals. Use one table and one channel at a time. Adding the totals would count time twice.

## Reading the percentages

The denominator is the sum of all bins for the selected table, channel and period. In **Use and storage**, the temperature row totals and the SOC column totals each partition this same duration. A percentage uses the unrounded counts. LeafLink hides percentages for an empty table or if a counter in that table reached its limit in the selected or an earlier period.

To check exposure to heat at high charge, select **Use and storage**, **Hottest sensor** and **38 °C**. LeafLink adds the cells in the **SOC ≥ 85%** column for every row starting at 38 °C or above. It divides by the full table total, including time at lower SOC. **Battery activity** has no SOC columns. It cannot isolate driving or charging.

### Example from an emulator

In a complete `2165` reply, the hottest channel contained 3,362,102 minutes across all temperature and SOC bins.

| Temperature | Minutes at SOC ≥ 85% |
|---|---:|
| 38–41 °C | 439 |
| 42–45 °C | 309 |
| 46–49 °C | 14 |
| ≥ 50 °C | 5 |
| **Total** | **767** |

That is **12 h 47 min** out of **56,035 h 02 min**, or **0.023%**. The coldest channel yielded 1 h 21 min at the same thresholds. A period can still show zero full days in all four bins because each bin stores whole days separately.

## Lifetime and period data

| View | Request | Native unit | Limit per bin |
|---|---|---|---|
| Lifetime | `2165` | Minute | `0xFFFFFFFF` |
| Years 0–1, 1–2, 2–3, 3–5 and 5–8 | `2167` | Whole day, displayed as 24 h | 255 days |

The controller uses 365-day years. It measures age from elapsed minutes in `2165` at offset +374. At each age boundary it closes one period. While a period is open, its day counters can already contain values before the LBC saves the corresponding SOH and Hx snapshots. Lifetime counters keep advancing after year eight.

LeafLink selects the most recent complete reply of each type for the chosen vehicle. The date on each card identifies when LeafLink read that page. It uses only the `2165` age from the **same scan** to date a `2167` period. If age is unavailable, the app labels it unknown and shows periods with recorded time. It skips future and empty periods. Each page supplies its own totals. LeafLink never reconstructs minutes from the period archive or fills gaps in the archive from lifetime minutes.

### Why days can carry over

For each bin the controller calculates the day count for the current period from its lifetime minute counter.

```text
whole_days    = min(floor(lifetime_minutes / 1440), 65535)
previous_days = sum(stored days for this bin in every earlier period)
period_days   = clamp(whole_days - previous_days, 0, 255)
```

A fraction of a day can cross a period boundary. For example, 20 hours in the first year and another 4 hours in the next year can produce zero days in the first period and one in the second. When a bin reaches 255, LeafLink marks it with **≥**. Excess time may carry into a later period. A total calculated from the displayed day counts can therefore differ from the lifetime minute total.

## Byte layout

Offsets below are decimal and zero-based. Include the two response bytes `61 65` or `61 67`. Exclude CAN headers, ISO-TP framing and padding. The expected lengths are 380 and 622 bytes respectively. All multibyte values use big-endian byte order.

- `i` is the period index from 0 to 4, oldest first.
- `j` is the zero-based bin index within one table.
- RAM offsets are hexadecimal relative to `0x03FF0000`. The two offsets in each row refer to the minute and day arrays.

| Table | Bins | `2165` minute offset, u32 | `2167` day offset, u8 | RAM offsets |
|---|---:|---|---|---|
| Hottest × SOC | 30 | `22 + 4j` | `52 + 30i + j` | `3538 / 4338` |
| Hottest while active | 9 | `142 + 4j` | `202 + 9i + j` | `37E4 / 446A` |
| Coldest × SOC | 30 | `178 + 4j` | `247 + 30i + j` | `35B0 / 43CE` |
| Coldest while active | 9 | `298 + 4j` | `397 + 9i + j` | `3808 / 4497` |

There are 78 minute counters and 390 day counters. They measure duration. A separate [event histogram](LBC-5SF1B.md#event-histograms) counts trip and charging events.

### Bin boundaries

Each exact boundary belongs to the higher bin. The first bin contains values below the first boundary, and the last includes all values at or above the last boundary.

| Table | Temperature boundaries in °C | SOC columns | Bin index |
|---|---|---|---|
| Use and storage, 10 × 3 | 0, 11, 20, 27, 33, 38, 42, 46, 50 | <45%, 45–84%, ≥85% | `j = 3 × row + column` |
| Battery activity, 9 × 1 | 0, 12, 22, 30, 37, 42, 46, 50 | None | `j = row` |

For each temperature channel, average the two signed integer temperatures in °C and truncate toward zero, including negative averages. A value of −128 means the temperature is unavailable. For SOC, discard the missing value `0xFFFFFFFF`. Convert each valid endpoint to `min(100, floor(raw / 10000))`, then take the integer part of their average.

For example, 20–26 °C and 45–84% SOC map to row 3, column 1, so `j = 10`. The hottest channel stores that bin at offset +62 in `2165` and +62 in the first period of `2167`. The widths differ, four bytes for minutes and one byte for days.

## Which intervals count

**Between sessions.** The controller computes the nonnegative difference in minutes between the previous shutdown and the next startup. Both temperature channels and SOC must be available at both ends. Only **Use and storage** receives this duration. Temperatures and SOC during the gap are unknown.

**While active.** The controller counts ticks, divides by 600 and discards any incomplete minute. When both temperature channels are valid at both ends, it updates **Battery activity**. If SOC is also valid at both ends, it updates **Use and storage** too. This logic has no speed, motion or charge-mode check. Each minute counter saturates at `0xFFFFFFFF`.

## Evidence and scope

The layout comes from static analysis of the ZE1 **5SF1B** firmware. Other revisions may use different thresholds or offsets. A Viecar BLE emulator check on 2026-12-29 returned both complete pages. All 78 bins satisfied `floor(lifetime_minutes / 1440) = sum(five period day counts)` in that sample. Each channel contained 3,362,102 minutes in **Use and storage** and 391,248 minutes in **Battery activity**. The 5–8 year period already held data.

The following references are hexadecimal addresses in the analyzed image. RAM values use the base above.

| Evidence | Firmware locations |
|---|---|
| Response builders | `313A8` and `31830` |
| Start samples | `198D4–1996E` saves `6044`, `6045`, `33D8` to `A852`, `A853`, `A854` |
| End samples | `1B638` and `1BBA2` produce `4EC7`, `4EC6`, `4ED1` |
| Filtered high and low channels with healthy sensors | `7A8AC–7A9B6`, `7AABA–7AB1A`, `7ACEE–7AD4E` |
| SOC table | Temperature bounds `FD579`, SOC bounds `FD146`, classifiers `1C41E` and `1C486`, row stride in `1BD48`, `1BDD2`, `1BDF8`, `1BE82` |
| Active table | Temperature bounds `FD064`, classifier `1C4BC` |
| Off-time calculation | `19598–197BE`, `19832–198D2`, `199AE–19A34`. The call at `19A30` updates the SOC table via `1BCA8` |
| Active intervals | `19D52` counts ticks, `1BAF8–1BB12` converts them to minutes, `1BBE2–1BCA6` checks inputs. `1BC6E` calls `1BCA8` and `1BC9C` calls `1C0EA`. Duration is in `A7B8` |
| Age thresholds and rollover | `FD148`, `1C524–1C5DA`, elapsed minutes `37BC`, period index `4464` below 5 |
| Day conversion | `1BEA0–1C0E0`, `1C23A–1C416` |

See the [histogram implementation](lib/lbc_histograms.dart) and [tests](test/lbc_histograms_test.dart) for display and saturation behavior.
