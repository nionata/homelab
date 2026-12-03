# Zigbee CO2 Sensor

A USB-powered CO2, temperature and humidity sensor that joins ZHA as a Zigbee end device. It runs custom ESPHome firmware on an nRF52840 board using ESPHome's native Zigbee support. See [#42](https://github.com/nionata/homelab/issues/42).

## Hardware

| Part | Details |
|------|---------|
| Board | Pro Micro nRF52840, a nice!nano clone ([Amazon](https://www.amazon.com/gp/product/B0CYLNZ6V4)) |
| Sensor | Sensirion SCD41 breakout, I²C address `0x62` ([Amazon](https://www.amazon.com/gp/product/B0C622SS34)) |
| Power | USB-C |

The nRF52840 has a built-in 2.4 GHz radio that speaks Zigbee (802.15.4) and Bluetooth, so no extra radio chip is needed.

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

The firmware doesn't use the SoftDevice. Zigbee comes from the nRF Connect SDK's own radio stack.

### Board definition

The YAML says `board: adafruit_itsybitsy_nrf52840`. ESPHome has no nice!nano board, and macOS reports the bootloader as an "Adafruit Feather nRF52840 Express". None of that matters because every pin in the YAML uses the chip's own `P0.xx` names, which are the same on any nRF52840. Arduino-style names like `D2` map to different chip pins on different boards.

## Firmware toolchain

ESPHome 2026.10.1 from nixpkgs. Native Zigbee on nRF52 needs ESPHome 2026.1 or newer.

On nRF52, ESPHome builds with its `sdk-nrf` toolchain, the default (the PlatformIO toolchain is deprecated). On the first compile, ESPHome downloads into `~/.cache`:

- A Python venv with west, cmake, ninja and adafruit-nrfutil
- The nRF Connect SDK 2.9.2 (Nordic's Zephyr-based SDK, which includes the ZBOSS Zigbee stack), cloned with west. About 2 GB.
- The Zephyr SDK 0.17.4 `arm-zephyr-eabi` GCC toolchain

ESPHome turns the YAML into C++, then builds it as a Zephyr application with the SDK.

### Nix

Those downloads happen at build time, so the firmware isn't a derivation. Instead:

- `default.nix` runs `esphome config` on the YAML offline and outputs it. It's in the flake's `checks`, so CI catches a config that a nixpkgs bump breaks.
- `nix develop .#esphome` gives a shell with `esphome` and `git` for compiling and flashing.

The downloaded toolchain binaries are generic Linux builds. They run in the dev container and on NixOS hosts with `programs.nix-ld.enable`.

## Build

From the repo root:

```sh
nix develop .#esphome
esphome compile pkgs/zigbee-co2-sensor/zigbee-co2-sensor.yaml
```

Outputs land in `pkgs/zigbee-co2-sensor/.esphome/build/zigbee-co2-sensor/.pioenvs/zigbee-co2-sensor/`:

- `zephyr/zephyr.uf2`, for the UF2 drive
- `firmware.zip`, a DFU package for `adafruit-nrfutil` over serial

## Flash

The dev container can't see USB devices, so flash from the Mac. macOS asks to allow each new USB accessory, and the board shows up as a different device in each mode, so expect several prompts.

1. Put the board in UF2 mode. The board has no reset button. Short the RST and GND pins twice within about half a second, with tweezers or a jumper wire. A `NICENANO` drive mounts.
2. Copy the UF2 file to it:
   ```sh
   cp pkgs/zigbee-co2-sensor/.esphome/build/zigbee-co2-sensor/.pioenvs/zigbee-co2-sensor/zephyr/zephyr.uf2 /Volumes/NICENANO/
   ```
   The board reboots into the new firmware when the copy finishes. macOS warns that the disk wasn't ejected properly, which is normal.

Opening the serial port at 1200 baud (`stty -f /dev/cu.usbmodem* 1200`) also enters the bootloader, but in serial-only DFU mode with no drive. That mode works with `adafruit-nrfutil dfu serial --package firmware.zip`.

## Logs

The firmware logs over USB serial. Zephyr ends lines with a bare line feed, so `screen` draws them as a staircase. `cat` displays them correctly:

```sh
cat /dev/cu.usbmodem*
```

## Pairing

Put ZHA into pairing mode. Once the board joins, the log shows `Successfully joined Zigbee network!` and the config dump shows `Device is joined to the network: YES`. It joins as an end device with `power_source: DC_SOURCE` and exposes three endpoints, one each for CO2, temperature and humidity.

### ZHA quirk

ESPHome exposes each sensor as a generic Zigbee Analog Input without an application type, so on its own ZHA shows them as plain numbers with no device class. Home Assistant then can't convert °C to °F. ZHA's default reporting for Analog Inputs is also at most every 30 s and only on a change of 1 or more.

`zha_quirk.py` matches manufacturer `esphome` and model `zigbee-co2-sensor`. It replaces those entities with CO2, temperature and humidity sensors, and configures reporting for any change, at most every second. `zha-quirk.nix` packages it into `zhaCustomQuirks` with the other quirks. After deploying, reconfigure the device in ZHA (device page → ⋮ → Reconfigure) so the new reporting settings are written to it.
