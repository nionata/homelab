# Zigbee CO2 Sensor

A USB-powered CO2, temperature and humidity sensor that joins ZHA as a Zigbee end device. It runs custom ESPHome firmware on an nRF52840 board using ESPHome's native Zigbee support.

## Hardware

| Part | Details |
|------|---------|
| Board | Pro Micro nRF52840, a nice!nano clone ([Amazon](https://www.amazon.com/gp/product/B0CYLNZ6V4)) |
| Sensor | Sensirion SCD41 breakout, I²C address `0x62` ([Amazon](https://www.amazon.com/gp/product/B0C622SS34)) |
| Power | USB-C |

### Wiring

The board's silkscreen labels pins with the chip's own numbers, e.g. `017` for P0.17.

| SCD41 | Board pin |
|-------|-----------|
| VCC | VCC (switched by P0.13) |
| GND | GND |
| SDA | 017 |
| SCL | 020 |

The board's VCC pin is the only 3.3 V output, and it's switched by P0.13. ESPHome drives it low while setting up outputs, so `on_boot` turns it back on before the SCD41 driver's first command, 1 s into boot. If the sensor is unpowered then, or not connected, the log shows `Communication failed` and `scd4x.sensor is marked FAILED`, and the driver doesn't retry until the next boot.

## Bootloader

The board ships with the Adafruit nRF52 UF2 bootloader and Nordic's S140 SoftDevice. This is the `INFO_UF2.TXT` from the board's UF2 drive:

```
UF2 Bootloader 0.6.0 lib/nrfx (v2.0.0) lib/tinyusb (0.10.1-41-gdf0cda2d) lib/uf2 (remotes/origin/configupdate-9-gadbb8c7)
Model: nice!nano
Board-ID: nRF52840-nicenano
SoftDevice: S140 version 6.1.1
Date: Jun 19 2021
```

Flash layout with this bootloader:

| Range | Contents |
|-------|----------|
| `0x00000`–`0x26000` | S140 6.1.1 SoftDevice (Nordic's Bluetooth stack, left alone) |
| `0x26000`–`0xF4000` | Application, i.e. this firmware |
| `0xF4000`–`0x100000` | UF2 bootloader |

`bootloader: adafruit_nrf52_sd140_v6` in the YAML tells ESPHome to link the firmware at `0x26000` and to build the UF2 and DFU files for this layout. The SoftDevice version matters. S140 v7 is larger and moves the application start, so a board with v7 needs `adafruit_nrf52_sd140_v7`. The generic `adafruit` option doesn't reserve the SoftDevice region and ESPHome warns that the board might crash.

The firmware doesn't use the SoftDevice. Zigbee comes from the nRF Connect SDK's own radio stack, which reaches the radio through Nordic's MPSL (`CONFIG_MPSL=y` in the build), not the SoftDevice.

### Boot and interrupts

Everything here is in ordinary flash. The nRF52840 has no ROM bootloader, unlike the RP2040 or ESP32. If the Adafruit bootloader were erased, USB flashing would stop working, and recovery would need the SWD pads and a debug probe. The board maker flashed the bootloader and SoftDevice over SWD at the factory. The UF2 files built here only cover `0x26000` up, so flashing never touches them.

On reset:

1. **Nordic's MBR** (Master Boot Record) runs first. It's the first 4 KB of the SoftDevice, at `0x00000`, where the CPU starts. It jumps to the bootloader address stored in the chip's UICR registers.
2. **The Adafruit bootloader** checks for a double reset, the 1200-baud flag or a missing app. If any apply, it stays in UF2 or serial DFU mode. Otherwise it starts the app.
3. **The firmware** starts at `0x26000`.

After reset, the Cortex-M4 reads its interrupt table from `0x0`, which is the MBR's. Nordic's MBR can forward interrupts to the app, a design kept from the nRF51, whose Cortex-M0 can't move the table. This firmware doesn't rely on that. Early in startup, Zephyr's `z_prep_c()` points the M4's VTOR register at the firmware's own table at `0x26000` (`CONFIG_SW_VECTOR_RELAY` is off in the build).

### Board definition

ESPHome has no nice!nano board, so the YAML uses `adafruit_itsybitsy_nrf52840`. That's harmless because every pin uses the chip's own `P0.xx` names, which are the same on any nRF52840. Board-specific names like `D2` aren't.

## Firmware toolchain

ESPHome 2026.10.1 from nixpkgs. Native Zigbee on nRF52 needs ESPHome 2026.1 or newer.

On nRF52, ESPHome builds with its `sdk-nrf` toolchain, the default (the PlatformIO toolchain is deprecated). On the first compile, ESPHome downloads into `~/.cache`:

- A Python venv with west, cmake, ninja and adafruit-nrfutil
- The nRF Connect SDK 2.9.2 (Nordic's Zephyr-based SDK, which includes the ZBOSS Zigbee stack), cloned with west. About 2 GB.
- The Zephyr SDK 0.17.4 `arm-zephyr-eabi` GCC toolchain

ESPHome turns the YAML into C++, then builds it as a Zephyr application with the SDK.

### Nix

The firmware isn't a derivation, because those downloads need the network inside the build. Instead:

- `default.nix` is a script that compiles the YAML from `config.nix`'s output with Nix's `esphome`, so it only builds a validated config.
- `config.nix` runs `esphome config` offline. It's a flake check, so CI catches a config that a nixpkgs bump breaks.
- `nix develop .#esphome` gives a shell with the same tools for running ESPHome by hand.

The downloaded toolchain binaries are generic Linux builds. They run in the dev container and on NixOS hosts with `programs.nix-ld.enable`.

TODO(#47): Fetch the downloads as separate fixed-output derivations and compile the firmware offline in a derivation.

## Build

From the repo root:

```sh
nix run .#zigbeeCo2Sensor
```

It writes to `firmware/`, with ESPHome's build tree in `.esphome/`. Both are gitignored.

- `zigbee-co2-sensor.uf2`, for the UF2 drive
- `zigbee-co2-sensor-dfu.zip`, a DFU package for `adafruit-nrfutil` over serial

## Flash

The dev container can't see USB devices, so flash from the Mac. macOS asks to allow each new USB accessory, and the board shows up as a different device in each mode, so expect several prompts.

1. Put the board in UF2 mode. The board has no reset button. Short the RST and GND pins twice within about half a second, with tweezers or a jumper wire. A `NICENANO` drive mounts.
2. Copy the UF2 file to it:
   ```sh
   cp firmware/zigbee-co2-sensor.uf2 /Volumes/NICENANO/
   ```
   The board reboots into the new firmware when the copy finishes. macOS warns that the disk wasn't ejected properly, which is normal.

Once this firmware is on the board, `dfu: true` gives a way in without touching the pins:

```sh
stty -f /dev/cu.usbmodem* 1200   # reboot into the UF2 drive
stty -f /dev/cu.usbmodem* 2001   # reboot back into the app
```

## Logs

```sh
cat /dev/cu.usbmodem*
```

If lines step across the screen like a staircase, the terminal was left in raw mode, e.g. by `screen`. Run `stty sane` or open a new tab.

## Pairing

Put ZHA into pairing mode. Once the board joins, the log shows `Successfully joined Zigbee network!` and the config dump shows `Device is joined to the network: YES`. It joins as an end device with `power_source: DC_SOURCE` and exposes three endpoints, one each for CO2, temperature and humidity.

### ZHA quirk

ESPHome exposes each sensor as a generic Analog Input, so ZHA gives them no device class, and Home Assistant can't convert °C to °F. ZHA also only asks Analog Inputs to report every 30 s, on a change of 1 or more.

`zha_quirk.py` matches manufacturer `esphome` and model `zigbee-co2-sensor`. It replaces those entities with CO2, temperature and humidity sensors, and configures reporting for any change, at most every second. `zha-quirk.nix` packages it into `zhaCustomQuirks` with the other quirks. After deploying, reconfigure the device in ZHA (device page → ⋮ → Reconfigure) so the new reporting settings are written to it.
