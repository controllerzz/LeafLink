# ZE1 battery maps

[Home](README.md) · [User guide](USER-GUIDE.md) · [40 kWh](#40-kwh) · [62 kWh](#62-kwh) · [Layout code](lib/pack_layout.dart)

LeafLink draws the pack from above, with the front of the vehicle at the top. Left and right follow the direction of travel on both left-hand and right-hand drive cars. **MD** identifies a module. **T** identifies a temperature input on the lithium-ion battery controller (LBC).

The LBC reports 96 voltages in response to `21 02`. Each reading covers a group of cells connected in parallel. For example, on a 62 kWh pack, selecting group 19 highlights MD4. The reading applies to all three parallel cells together.

> **How accurate is the map?** LeafLink assumes that the order of the 96 readings follows the service manual. The team has yet to confirm every position on a Japanese 2020 ZE1. A stripe indicates a group within a module. Its position on the drawing cannot identify a particular pouch or its stacking order.

[![LeafLink showing group 19 inside MD4 on the 62 kWh pack](docs/images/tablet-cells.png)](docs/images/tablet-cells.png)

*Example with simulated data. Group 19 measures 4.046 V, about 15 mV below the pack average.*

## 62 kWh

The pack contains 288 physical cells in 16 modules, arranged as 96 series groups of three parallel cells (96S3P). Each front module has seven groups, each middle module has four and each rear module has nine.

| Row from front | Left | Center left | Center right | Right |
| --- | --- | --- | --- | --- |
| 1 | MD15 · 83–89 | MD16 · 90–96 | MD1 · 1–7 | MD2 · 8–14 |
| 2 | MD14 · 79–82 | MD13 · 75–78 | MD4 · 19–22 | MD3 · 15–18 · T3 |
| 3 | MD11 · 67–70 | MD12 · 71–74 | MD5 · 23–26 | MD6 · 27–30 |
| 4 | MD10 · 58–66 | MD9 · 49–57 · T2 | MD8 · 40–48 · T4 | MD7 · 31–39 · T1 |

**T2 and T4 have uncertain positions.** LeafLink places T2 at MD9 and T4 at MD8. Some removal instructions reverse this order. Both sensors are near the center of the rear row. The gradient between sensors is an estimate.

<details>
<summary>Sources and orientation for the 62 kWh pack</summary>

- [Nissan Japan](https://faq2.nissan.co.jp/faq/show/4673?site_domain=default) lists the cell and module counts. [Nissan Technical Review 85, figure 1](https://www2.nissan-global.com/JP/TECHNICALREVIEW/PDF/NISSAN_TECHINICAL_REVIEW_85.pdf#page=31) shows four 21-cell modules, eight 12-cell modules and four 27-cell modules. [The LEAF e+ study, table I](https://backend.orbit.dtu.dk/ws/portalfiles/portal/278427502/REST_22_Measurements_LEAF_e_plus_full_paper_FINAL.pdf#page=2) describes the electrical configuration.
- The front arrow on [Nissan drawing SIEMD-6174984-01-000235792](https://www.goingelectric.de/forum/download/file.php?id=179498&mode=view) points left, toward the junction box. Rotate the drawing 90° clockwise to match the app. A [community mapping table](https://www.goingelectric.de/forum/viewtopic.php?lang=en&p=2381432) and a [workshop diagram](https://autodonor.in.ua/ua/a508300-mistseznahodzhennya-komirok-paketiv.html) agree on the group ranges.
- The sensor positions follow the [2024 North American 60 kWh component description](https://lemon-manuals.gy/Nissan-Datsun/2024/Leaf%20S/Repair%20and%20Diagnosis%20%28Single%20Page%29/Hybrid%2FElectric%20Powertrain/Battery%20Management%20Systems/EV%20Battery%20System%2060%20KWH%20Li-Ion%20Battery/Description/Component%20Location/Battery%20Temperature%20Sensor/Component%20Description/). Only an indexed copy was available during the original review. The [2019 North American manual](https://www.scribd.com/document/878706795/2019-Leaf-Service-Manual) agrees on the four rows but lists T2 and T4 in the opposite order in the MD8 and MD9 removal procedures. Neither reference establishes the exact positions on every Japanese pack.

</details>

## 40 kWh

The pack contains 192 physical cells in 24 modules (96S2P). Each module holds four groups. Divide the group number by four and round up to get the MD number. For example, group 19 belongs to MD5 on this pack.

| Row from front | Vehicle left | Vehicle right |
| --- | --- | --- |
| 1 | MD17 (65–68) above MD16 (61–64) | MD20 (77–80) above MD21 (81–84) |
| 2 | MD18 (69–72, T4) above MD15 (57–60) | MD19 (73–76) above MD22 (85–88) |
| 3 | MD13 (49–52) | MD24 (93–96) |
| 4 | MD14 (53–56, T2) | MD23 (89–92) |
| Rear, left to right | MD12, MD11, MD10, MD9, MD8, MD7 | MD6 (21–24, T1), MD5, MD4, MD3, MD2, MD1 |

**The three sensor inputs are T1, T2 and T4.** The app retains the channel numbers returned by `21 04`. T3 can be absent on this pack. Use the channel readings directly if the detected layout or sensor count is uncertain.

<details>
<summary>Sources and orientation for the 40 kWh pack</summary>

- The [three service pages and photograph](https://www.goingelectric.de/forum/download/file.php?id=170131) from the [ZE1 discussion](https://www.goingelectric.de/forum/viewtopic.php?start=30&t=94569) show the group numbers on page 1, the stacks on page 2 and the physical arrangement on page 3. Rotate page 2 counterclockwise to put the front at the top. The app unfolds the two decks into adjacent strips. Row spacing and the upper deck positions are approximate.
- Use the 24-module layout in the [2019 service manual](https://www.scribd.com/document/878706795/2019-Leaf-Service-Manual). Its 48-module variant uses different numbering.
- The [2018+ sensor table, page 15](https://leafspy.com/wp-content/uploads/2024/04/LeafSpy-Help-1.3.10-iOS.pdf#page=15) places T1 near the middle of the rear stack, T2 on the left near the vehicle centerline and T4 farther forward on the same side.

</details>

See the [LBC field reference](LBC-5SF1B.md) for voltage and temperature decoding.
