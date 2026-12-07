# Alarm

The alarm is `alarm_control_panel.home_alarm`, a `manual` panel defined in `default.nix`. The panel is only a state machine. The automations in `automations.yaml` arm it, trip it, run the siren, and speak each state through `script.announce`. Doors and tamper switches are every binary sensor of the device classes below.

Each requirement below has a test in `tests/test_alarm.py` named after its id. The tests are a `system.checks` entry of the smart-house module, so a host with the module only builds, and deploys, if they pass. Run them alone with:

```sh
nix build .#nixosConfigurations.homemac.config.system.build.smartHouseTests
```

### Running them with pytest

`nix develop` on the same attribute opens a shell with the tests' Python (Home Assistant, its pytest plugin, ZHA):

```sh
cd modules/smart-house/tests
nix develop ../../..#nixosConfigurations.homemac.config.system.build.smartHouseTests
pytest                       # all of them
pytest -k a3                 # one requirement
pytest -x -p no:logging      # stop at the first failure, without HA's debug log
```

Each `pytest` run reads the working tree: `automations.yaml` and `scripts.yaml` directly, and the panel and sensor groups through a `nix eval` of the host's config (about half a second). Edits to any of them show up on the next run without leaving the shell. Set `SMART_HOUSE_HOST` to test a host other than homemac.

## Which sensors count

The alarm picks its sensors by device class, what HA shows as "Show as" in an entity's settings:

| Role | Device classes |
|---|---|
| Door: trips the alarm, blocks arming while open, named in "Can't arm" | `door`, `opening`, `window`, `garage_door` |
| Tamper switch: trips the alarm | `tamper` |

A newly paired sensor of one of those classes is part of the alarm right away. Whether a sensor counts shows in its "Show as" setting.

To leave a sensor out, change its "Show as" to a class that isn't listed. The Third Reality smart switches report an `opening` sensor that isn't a door, so onboarding sets those to Power (`README.md`).

## Requirements

### Arming

- **A1.** Arming home arms at once and says "The alarm is set to home."
- **A2.** Arming away starts a 60 second exit delay and says "Arming away. You have a minute to leave." When it ends, the alarm is armed away and says "The alarm is set to away."
- **A3.** A request to arm while a door is open is refused. The alarm returns to disarmed and says "Can't arm. The door is open." It doesn't also say "The alarm is now off."
- **A4.** A request to change mode while a door is open is refused the same way. A door can only be open while armed if its sensor came back from unavailable as open (T6).
- **A5.** Disarming during the exit delay cancels it and says "The alarm is now off." That holds even right after arming. Only the refusal in A3 and A4 skips it.
- **A6.** A door opening during the exit delay doesn't trip the alarm. That's someone leaving.

### Tripping

- **T1.** While armed away, a door opening starts a 60 second entry delay and says "Disarm the alarm now." If nobody disarms, the alarm triggers when it ends.
- **T2.** While armed home, a door opening triggers the alarm at once.
- **T3.** While armed, a tamper switch trips the alarm like a door does: entry delay when away, at once when home.
- **T4.** While disarmed, doors and tamper switches do nothing.
- **T5.** If a door is still open when the exit delay ends, the alarm trips.
- **T6.** A sensor coming back from unavailable doesn't trip the alarm, even as open.
- **T7.** Disarming during the entry delay cancels it. The siren never sounds.
- **T8.** Doors and tamper switches are found by device class. A door, opening, window, or garage door sensor paired later counts as a door without a config change, and a tamper sensor as a tamper switch. Other classes are ignored.

### Siren

- **S1.** When the alarm triggers, the siren sounds.
- **S2.** Disarming while triggered stops the siren and says "The alarm is now off."
- **S3.** If nobody disarms, the siren stops after 180 seconds and the alarm re-arms in the mode it was in, without speaking.
- **S4.** If a door is still open when the alarm re-arms, it trips again.

### Button

The SNZB-01M's button 3:

- **B1.** A single press arms home.
- **B2.** A double press arms away.
- **B3.** A long press disarms.
- **B4.** A triple press does nothing.

### Door chime

- **C1.** A door opening plays `door-open.flac` and closing plays `door-closed.flac`. Changes to or from unavailable play nothing.
