# Nissan LEAF ZE1 diagnostics

[Home](README.md) · [PDF guide](LeafLink-Guide.pdf) · [User guide](USER-GUIDE.md) · [Scan](#scan-the-car) · [Live data](#monitor-selected-parameters) · [Useful searches](#useful-searches) · [Faults](#read-a-fault-code) · [Missing readings](#when-a-reading-is-missing)

Open **ECUs** to check the car’s electronic control units, see live readings and save fault codes for a workshop. The screenshots use simulated data.

## Scan the car

1. Park the car, end any trip recording and [connect the adapter](USER-GUIDE.md#first-connection).
2. Tap **ECUs → Scan**. Let the scan finish. **Found** shows how many systems replied.
3. Tap an area in **Layout** or choose a system in **List → Detected**. **Identification** opens automatically and shows the part number and software version when available.

| Scan results by area | Controller identification |
| :---: | :---: |
| <a href="docs/images/phone-ecu-map.png"><img src="docs/images/phone-ecu-map.png" width="300" alt="ZE1 system map with the Drive area in red"></a> | <a href="docs/images/phone-ecu-id.png"><img src="docs/images/phone-ecu-id.png" width="300" alt="Vehicle control module identification table"></a> |

The map shows approximate locations. In this example, 31 systems replied. Of those, 29 reported no faults, one reported a code and one had an unreadable fault list.

| Color | What it means |
| --- | --- |
| Green | The system reported no fault codes. |
| Red | The system reported a code. Open **Faults** to check its status. |
| Amber | The system replied, but the fault list is unknown. Try **Faults → Read faults**. |
| Gray | The system is unchecked or did not respond. Equipment varies by car. |
| Blue | The scan is in progress. |

**Save the report** before reconnecting or starting another scan. On **ECUs**, open the three-dot menu **Diagnostic tools → Copy report**. Paste the text into a note and save it with the mileage and any symptoms you noticed.

## Monitor selected parameters

1. Open a system and tap **Parameters**. Enter a name in **Search parameters** and tick the readings you want.
2. **Select all** adds every available match. **Deselect all** clears the entire selection, including hidden rows.
3. Tap **Start polling** to see live values and units. Use **Stop** to freeze the table, **Resume** to continue or **Edit** to change the selection.

| Search for battery | Select readings | Watch live values |
| :---: | :---: | :---: |
| <a href="docs/images/phone-ecu-search.png"><img width="260" src="docs/images/phone-ecu-search.png" alt="Search for battery"></a> | <a href="docs/images/phone-ecu-select.png"><img width="260" src="docs/images/phone-ecu-select.png" alt="Select readings"></a> | <a href="docs/images/phone-ecu-params.png"><img width="260" src="docs/images/phone-ecu-params.png" alt="Watch live values"></a> |

Check the **Unit** column. Here the 12 V battery reads **13,040 mV**, or **13.04 V**. The **390 V** reading belongs to the traction battery.

### Useful searches

Choose **VCM** for the vehicle control module or **LBC** for the traction battery controller. Try these search terms in the English interface.

| System | Search for | What to check |
| --- | --- | --- |
| VCM | `12V Battery` | Compare voltage and average current. |
| VCM | `HV Battery` | Check charge level (SOC) and pack voltage. |
| VCM | `Compressor Power` | Check the estimated power use of the A/C compressor. |
| LBC | `Battery Current` | Follow current as the battery charges. |
| LBC | `Cell 01` | Read the first group’s voltage. Change the number to compare other groups up to 96. |
| LBC | `Battery Temperature` | Compare the available sensors. A 40 kWh pack may show sensors 1, 2 and 4. |

## Read a fault code

In this example, the VCM has one active code. The airbag system shows **Codes not read**, so its status is unknown.

Open **ECUs → Faults** and select a system. Tap a code to expand its description and status. Use **Read faults** to check that system again.

| Whole car | One controller | Expanded code |
| :---: | :---: | :---: |
| <a href="docs/images/phone-ecu-summary.png"><img width="260" src="docs/images/phone-ecu-summary.png" alt="Whole car"></a> | <a href="docs/images/phone-ecu-dtc.png"><img width="260" src="docs/images/phone-ecu-dtc.png" alt="One controller"></a> | <a href="docs/images/phone-ecu-dtc-detail.png"><img width="260" src="docs/images/phone-ecu-dtc-detail.png" alt="Expanded code"></a> |

**Active** means the test failed at the last check. **Pending** means the system is waiting for confirmation. A **Confirmed** code can stay in memory after the symptom disappears. Keep the system name and full code together, including the suffix. In this example, record **VCM, P0AA6-1A**. Both descriptions refer to one high-voltage system isolation fault.

### Clearing codes

> **Save the report first.** Clearing can erase stored codes and the readings captured when a fault occurred. It does not fix the cause. If you plan to visit a workshop, leave the codes in place.

With the car stationary in **P**, choose **Clear ECU faults** for one system or **ECUs → Faults → Clear all faults** for the systems with codes in this scan. Review the list before confirming. Clearing can stop partway through. Check each result and scan again.

## When a reading is missing

- **No systems found?** Check that the car is powered on. Close other apps using the adapter, then open **ECUs → Diagnostic tools → ELM327 adapter** to check the connection.
- **One value missing?** Try **Identification → Refresh**, then select just one reading. Some systems provide fewer readings than others. A blank value does not mean zero.
- **Updates stopped?** Returning from another screen or reconnecting may require you to restart polling. Open **Parameters** and check your selection.

[Home](README.md) · [User guide](USER-GUIDE.md) · [All diagnostics screenshots](SCREENSHOTS.md#ecu-diagnostics)
