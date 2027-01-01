# SOC at full charge

[Home](README.md) · [Reading histograms](USER-GUIDE.md#battery-archive-and-histograms) · [LBC reference](LBC-5SF1B.md) · [Display code](lib/histograms.dart)

**Each bar counts how often the battery controller registered its full-charge signal within one state-of-charge range.** The range uses the controller's internal SOC. The car can display a different percentage on the dashboard.

The lithium-ion battery controller (LBC) can assert the signal during AC or DC charging. Unplugging or stopping a charge manually does not, by itself, increment this histogram. The final row of the `21 62` reply contains eight accumulated counts. It contains no dates, charging mode, duration, exact SOC or trigger reason.

## Reading an example

The example below comes from a 5SF1B controller response. Repeated reads through a Viecar adapter returned the same row. Use the latest complete row once. Adding snapshots would count the same events repeatedly.

| Internal SOC | Byte offset in the `61 62` reply | Events |
| --- | ---: | ---: |
| Below 20% | 104 | 0 |
| 20% to below 30% | 106 | 0 |
| 30% to below 40% | 108 | 0 |
| 40% to below 50% | 110 | 0 |
| 50% to below 60% | 112 | 0 |
| 60% to below 70% | 114 | 0 |
| 70% to below 85% | 116 | 0 |
| 85% and above | 118 | **239** |

**85% is the lower edge of the last bin.** Any event at 85%, 95% or 100% goes into the same bar. A separate `21 01` snapshot showed an internal SOC of 86.0828% with the full-charge flag clear.

The adjacent charge-start histogram in this example contains 942 events, 56 in the top bin. Separate connection counters report 836 AC and 121 DC connections, or 957 total. Each series has its own counting rules. Dividing 239 by either 942 or 957 cannot establish how often the dashboard reached 100%. The page also leaves the exact recording period unknown.

## Evidence and limits

The analysis below traces the signal through one 5SF1B firmware image. The source bit, CAN identifier, byte position and controller logic agree. This gives high confidence in the signal name for that image. The timing of counter changes during a physical charge, reconnection or wake-up remains unverified. These counts alone cannot determine battery health.

The remainder is for developers checking the field mapping. Memory and instruction addresses are hexadecimal. Add `03FF0000` to short RAM addresses. CAN byte numbers and reply offsets are zero-based decimal indices, including the two reply header bytes. A suffix such as `.7` denotes a bit.

## From the flag to a histogram bin

1. **Signal and latch.** At `EAE0–EB40`, `ACCE.7` carries the signal and `A86A.7` prevents another count. These bits have different lifetimes.
2. **CAN output.** Code at `77BD8–77BE8` selects field table `8E570` and buffer `58B0`. At `77C64–77C72`, shifts of 24 left and 31 right extract bit 7 of `ACCE`. The packer at `77AC6` gets descriptor `8E570 + 0F = 8E57F` containing `03 04 01`. This describes one bit at byte 3, bit 4. Code at `8252A–82536` binds the eight-byte buffer to CAN ID `1DB`.
3. **Independent naming.** The [community ZE1 DBC](https://github.com/dalathegreat/leaf_can_bus_messages/blob/main/EV-can_ZE1.dbc#L96-L103) labels bit 28 as `LB_Full_CHARGE_flag`. The [Battery Emulator decoder](https://github.com/dalathegreat/Battery-Emulator/blob/main/Software/src/battery/NISSAN-LEAF-BATTERY.cpp) reads `(data[3] & 0x10) >> 4` as `battery_Full_CHARGE_flag`. The adjacent bits 5 and 3 carry other signals. These are community references.
4. **Live reply.** Code at `2FC9A–2FCD8` places `ACCE.7` in bit 1 of byte 42 of a valid `61 01` response. Test `(pdu[42] & 2) != 0` for the current flag. The histogram uses the 32-bit SOC value at `33D8`, loaded at `EB0C`. The same value appears at offsets 32–35 of `61 01` through `2FC06–2FCA2` and feeds CAN `55B` through `77FC2–77FF8` and `8258E–8259C`. Divide the internal value by 10,000 for percent.
5. **Thresholds and storage.** Code at `E994–E9EA` selects bin 0–7 from seven unsigned 32-bit entries at `FD3A8`. The boundaries are 200000, 300000, 400000, 500000, 600000, 700000 and 850000. Equality selects the higher bin. Code at `3128E–31354` copies eight big-endian unsigned 16-bit counters from `350C–351B` to offsets 104–119 of the 120-byte `61 62` reply. See the [LeafLink decoder](lib/ze1.dart).

## When a count changes

The main loop at `7BE40–7C638` handles history before recalculating the flag. Each stage has its own checks.

- **Consistency checks.** At `7C282–7C28A`, code calls `5888C–58992`. The usual path requires `45DB == 45EB`, `6073.0 == 8728.0` and `6044 == 871A`. When the first pair disagrees, the controller consults a third copy at `45EE` and skips counting for that pass. The last row has no requirement for `45DB` to equal `AA`.
- **Dispatch.** Both exits from `EB74–EC44` reach `EAE0` through `EB5A`. The paths from `EBEE` and `EC28` meet at `EB68`. The charge condition in neighboring routine `EA6A` applies to a different calculation.
- **Counting.** At `EAF8–EB06`, the controller skips the update if `A86A.7 == 1` or `ACCE.7 == 0`. On the first eligible observation of an active flag, `EB08–EB1A` reads SOC and stores the bin index in `A863`. At `EB1E–EB3C`, the counter `u16(350C + 2 × index)` increases by one when SOC differs from `FFFFFFFF` and the count is below 65,535. The counter saturates there. The code at `EB40` sets the latch even if SOC is unavailable or the bin is full.
- **Sampling time.** The logic samples the current level. It does not check for a rising edge. SOC can therefore be sampled slightly after the controller first asserts the flag. Polling the app more frequently cannot add events.
- **Initialization.** The startup path `17AFA → 39BAC` initializes RAM. The loop at `39E52–39F02` uses the table entry at `1693C` containing `03FFA798, 00016B28, 00000F12`. The byte at `16B28 + (A86A − A798) = 16BFA` is zero, clearing the latch. The accumulated counters at `350C` lie outside this range.

The only direct write to bit 7 found in the histogram code was at `EB40`. The reviewed paths show no reset when the signal drops, a stop request arrives or charging switches between AC and DC. This supports **at most one count per LBC initialization cycle** on the observed path. The relationship between that cycle and an ignition event, cable connection or wake-up still needs a vehicle test.

## How the controller sets the flag

The check at `5875C–5878A` requires `871A == 6044` and `8719 == 6045`. The path at `7C4D6–7C4DE` then calls `22A38`. The mode at `58E9` comes from VCM frame `1F2` through `78B46–78B9C` using descriptor `8E606 = 02 06 02`. The expression `(data[2] >> 5) & 3` decodes `CHG_STA_RQ`.

| Mode | Interpretation | Action |
| --- | --- | --- |
| 0 | Other | No fresh calculation at `22070`. A transition to 0 can leave `ACCE.7` set. |
| 1 | Normal charging | Run `229CE`. |
| 2 | Quick charging | Run `229CE`. |
| 3 | Stop request | Call `1FD5E` to reset intermediate flags and timing counters. |

On entry into a charging mode from another mode, `1FD5E` runs except on the first pass, which initializes the previous mode to the current one. The routine clears the low 13 bits of `ACCC` at `1FD74–1FD78` and the whole byte `ACCE` at `1FF1E`. The counting latch `A86A.7` survives.

Routine `229CE` evaluates internal limits at `21C40`, checks conditions at `21D88` and selects a branch at `22116`. At `22070–2209E`, **any one** of the four bits under mask `0D80` on the word at `ACCC` can set `ACCE.7`. A separate mask `0580` updates `ACCD.6`.

| Bit | Conditions in this firmware |
| --- | --- |
| `ACCC.7`, normal | The path `21FC4 → 21DBA, 21EA6, 21F32, 21F7C` checks `AC56 ≤ 25`. After 1,000 successful increments of `AC48`, the next eligible pass sets `ACCE.3`. Further confirmation cycles apply. |
| `ACCD.0`, quick | At `220A0–22114`, `AC56 ≤ 60` advances `AC4C`. After 1,000 increments, the next eligible pass sets the flag. A value above 60 resets the pending count. Once active, `AC56 ≥ 700` advances the release counter `AC4E` in a similar sequence. Values below 700 do not advance it. |
| `ACCD.2`, both modes | At `21FE2–22024`, the first check after clearing `ACCD.1` sets this bit if `A86C ≤ AD8E < FFFF`. The code then sets `ACCD.1` regardless. Later passes can clear the bit when the condition fails. Crossing the threshold again is insufficient to set it. |
| `ACCD.3`, both modes | At `21D88–21DB8` and `22026–2206E`, the checks `(u16(4A00) & 104F) == 0` and `(u16(4A00) & 0020) != 0` set `ACCC.6`. The range `clamp(A86C − 44, 0, 4550) ≤ AD8E < FFFF` sets `ACCD.3`. This path leaves that bit set if voltage later drops. |

<details>
<summary>Confirmation timing, internal units and filtered voltage</summary>

**Normal charging.** When `ACCE.3` is active, routine `21F32` compares `ACE2` with `ACB1`. While `ACE2 ≤ ACB1`, it increments the saturating counter, starts pause `ACCE.1` and leaves `ACCC.7` clear. During a pause `21EA6` resets `AC48`, `AC4A` and `ACCE.3`. The routine at `21F7C` tracks `ABF4` until it exceeds `ABF0`. When `ACE2 > ACB1` and `ACCE.3` is active again, it sets `ACCC.7`.

With a valid minimum temperature at `6045`, the tables at `FD03C/FD044` and `FD04C/FD22C` supply 2 and 30000 in this version. Starting from zero gives three pauses and a signal on the fourth confirmation. Either shared voltage path can assert the signal earlier. Once `ACCC.7` is active, the reverse delay uses `AC56 ≥ 700` and `AC4A`. Without `ACCE.3`, routine `21F32` clears `ACCC.7`.

**Internal quantity.** Both branches reset their counter pairs at `AC56 == −32768`. The quick branch can retain an active `ACCD.0`. The thresholds 25, 60 and 700 use internal units. Code at `21AFE–21B5E` clamps either `AC5A` or the mean of `AC5A` and `AC44` to 0–30000, depending on SOC hold request `A89D.1`. With missing inputs, `21C40` can skip the update. The physical units of `AC56` remain unconfirmed. The delays count eligible routine calls. Skipped calls make elapsed time uncertain.

**Filtered voltage.** The maximum of the 96 filtered channel voltages, in mV, is stored at `AD8E`. Code at `688AC–689EC` filters array `5E50` with coefficient 1/32, tracks the maximum in register `r29` and stores it at `68B7A`. The missing value is `FFFF` at `68A3A`. The threshold at `A86C` is the lower of `9864` and `9862`, selected at `62684–62828`. The 85% boundary belongs solely to the histogram.

</details>
