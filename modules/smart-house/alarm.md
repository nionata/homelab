# Alarm

`alarm_control_panel.home_alarm` is a `manual` panel (`default.nix`) driven by the automations in `automations.yaml`. Each requirement below has a test in `tests/test_alarm.py` named after its id. The tests are a `system.checks` entry, so the host only builds if they pass.

## Running the tests

```sh
nix build .#nixosConfigurations.homemac.config.system.build.smartHouseTests
```

Or iterate with pytest. Each run reads the working tree, so edits show up without leaving the shell:

```sh
cd modules/smart-house/tests
nix develop ../../..#nixosConfigurations.homemac.config.system.build.smartHouseTests
pytest -k a3 -p no:logging
```

`SMART_HOUSE_HOST` picks a host other than homemac.

A second check runs Home Assistant's `check_config` on the host's whole config. It fails on invalid integration config and on any automation or script that HA would disable:

```sh
nix build .#nixosConfigurations.homemac.config.system.build.haConfigCheck
```

## Which sensors count

Sensors count by device class ("Show as" in HA), so newly paired ones take part without a config change:

| Role | Device classes |
|---|---|
| Door | `door`, `opening`, `window`, `garage_door` |
| Tamper switch | `tamper` |

To leave a sensor out, change its "Show as". Onboarding does this for the Third Reality switches' `opening` sensors (`README.md`).

## Requirements

### Arming

- **A1.** Arming home arms at once and says "The alarm is set to home."
- **A2.** Arming away says "Arming away. You have a minute to leave.", then after 60 seconds arms and says "The alarm is set to away."
- **A3.** Arming while a door is open is refused: back to disarmed, saying "Can't arm. The door is open." and not "The alarm is now off."
- **A4.** Changing mode while a door is open is refused the same way.
- **A5.** Disarming during the exit delay cancels it and says "The alarm is now off.", even right after arming.
- **A6.** A door opening during the exit delay doesn't trip the alarm.

### Tripping

- **T1.** Armed away, a door opening starts a 60 second entry delay and says "Disarm the alarm now." Then the alarm triggers.
- **T2.** Armed home, a door opening triggers the alarm at once.
- **T3.** A tamper switch trips the alarm like a door.
- **T4.** Disarmed, doors and tamper switches do nothing.
- **T5.** A door still open when the exit delay ends trips the alarm.
- **T6.** A sensor coming back from unavailable doesn't trip the alarm, even as open.
- **T7.** Disarming during the entry delay cancels it.
- **T8.** Sensors paired later count by device class. Other classes are ignored.

### Siren

- **S1.** Triggering sounds the siren.
- **S2.** Disarming stops the siren and says "The alarm is now off."
- **S3.** After 180 seconds triggered, the siren stops and the alarm silently re-arms in its previous mode.
- **S4.** A door still open at re-arming trips the alarm again.

### Button

The SNZB-01M's button 3:

- **B1.** A single press arms home.
- **B2.** A double press arms away.
- **B3.** A long press disarms.
- **B4.** A triple press does nothing.

### Door chime

- **C1.** Any door sensor plays `door-open.flac` when opened and `door-closed.flac` when closed. Doors are `binary_sensor`s with a door device class (`door`, `opening`, `window` or `garage_door`), the same as for the alarm. Changes to or from unavailable or unknown, updates that only change attributes, and other sensors play nothing. A manual Run fails, since it has no door change to pick a tone from.
