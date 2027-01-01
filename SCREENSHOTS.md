# LeafLink screenshots

[Home](README.md) · [Phone](#phone) · [Tablet](#tablet) · [User guide](USER-GUIDE.md)

The Flutter app rendered these screens in English with simulated data for a 62 kWh pack. The samples contain no vehicle ID. Select any image to open it at full resolution.

## Phone

### Follow the power

| Driving | Regenerative braking | AC charging |
| :---: | :---: | :---: |
| <a href="docs/images/phone-traction.png"><img width="260" src="docs/images/phone-traction.png" alt="Orange arrows from the pack to the motor"></a> | <a href="docs/images/phone-regen.png"><img width="260" src="docs/images/phone-regen.png" alt="Green arrows from the motor to the pack"></a> | <a href="docs/images/phone-charge.png"><img width="260" src="docs/images/phone-charge.png" alt="Plugged in with a charging time estimate"></a> |

Follow the arrows to distinguish energy recovered while driving from energy supplied by a charger. The blue branch shows the climate system. [Read about power and charging](USER-GUIDE.md#energy-and-charging).

### Locate a voltage difference

| Group voltage | Difference from the mean | Spread in each module |
| :---: | :---: | :---: |
| <a href="docs/images/phone-cells.png"><img width="260" src="docs/images/phone-cells.png" alt="Lowest and highest voltage groups on the pack"></a> | <a href="docs/images/phone-relative.png"><img width="260" src="docs/images/phone-relative.png" alt="Group 19 compared with all 96 readings"></a> | <a href="docs/images/phone-imbalance.png"><img width="260" src="docs/images/phone-imbalance.png" alt="Voltage spread in millivolts for every module"></a> |

In this example, group 19 reads **4.046 V**. Its voltage is **14.9 mV below** the mean. The spread across all 96 groups is **27 mV**, while the widest difference inside one module is **20 mV**. [Check the layout](ZE1-LAYOUT.md).

### Inspect the pack under load

| Battery health | Temperature sensors | Voltage, current and power |
| :---: | :---: | :---: |
| <a href="docs/images/phone-battery.png"><img width="260" src="docs/images/phone-battery.png" alt="Remaining capacity, SOH and Hx"></a> | <a href="docs/images/phone-temperature.png"><img width="260" src="docs/images/phone-temperature.png" alt="Four sensor readings with a temperature gradient"></a> | <a href="docs/images/phone-charts.png"><img width="260" src="docs/images/phone-charts.png" alt="Voltage sag during acceleration"></a> |

The sample pack has **84.7% charge** and **91.4% state of health**. The four sensor readings range from 20 to 24 °C. Colors between the sensors are estimates.

## Tablet

### Energy returning to the pack

The motor supplies both the battery and the climate system. The example shows **15.59 kW** reaching the pack.

[![Regeneration with the electrical readings on the right](docs/images/tablet-regen.png)](docs/images/tablet-regen.png)

### Voltage by group

[![Group 19 highlighted in module MD4 and in the voltage grid](docs/images/tablet-cells.png)](docs/images/tablet-cells.png)

### Difference from the pack mean

[![Signed voltage differences in millivolts](docs/images/tablet-relative.png)](docs/images/tablet-relative.png)

### Spread inside each module

[![Module map highlighting MD4 with a spread of 20 millivolts](docs/images/tablet-imbalance.png)](docs/images/tablet-imbalance.png)

### Load chart

The three traces share one time axis. In this example, the highlighted voltage drop is **5.7 V**. [Learn how to inspect a drop](USER-GUIDE.md#investigate-a-voltage-drop).

[![Voltage drop aligned with a change in load current and power](docs/images/tablet-charts.png)](docs/images/tablet-charts.png)
