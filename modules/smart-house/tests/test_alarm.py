"""One test per requirement in ../alarm.md, named after its id."""

import pytest

from conftest import DOOR, DOOR_TAMPER, SIREN_TAMPER, Alarm

ARMED_HOME = "The alarm is set to home."
ARMING_AWAY = "Arming away. You have a minute to leave."
ARMED_AWAY = "The alarm is set to away."
REFUSED = "Can't arm. The door is open."
OFF = "The alarm is now off."
DISARM_NOW = "Disarm the alarm now."

EXIT_DELAY = 60
ENTRY_DELAY = 60
TRIGGER_TIME = 180


async def armed_away(alarm: Alarm) -> None:
    await alarm.arm_away()
    await alarm.wait(EXIT_DELAY + 1)
    assert alarm.state == "armed_away"
    alarm.clear()


async def armed_home(alarm: Alarm) -> None:
    await alarm.arm_home()
    assert alarm.state == "armed_home"
    alarm.clear()


def said(alarm: Alarm, message: str) -> bool:
    """Whether a message was spoken. Piper's input may wrap across lines."""
    return any(" ".join(m.split()) == message for m in alarm.said)


# --- Arming ---


async def test_a1_arm_home(alarm: Alarm) -> None:
    await alarm.arm_home()
    assert alarm.state == "armed_home"
    assert alarm.said == [ARMED_HOME]


async def test_a2_arm_away(alarm: Alarm) -> None:
    await alarm.arm_away()
    assert alarm.state == "arming"
    assert alarm.said == [ARMING_AWAY]

    await alarm.wait(EXIT_DELAY - 1)
    assert alarm.state == "arming"

    await alarm.wait(2)
    assert alarm.state == "armed_away"
    assert alarm.said == [ARMING_AWAY, ARMED_AWAY]


async def test_a3_refuse_arm_home_with_door_open(alarm: Alarm) -> None:
    await alarm.open_door()
    alarm.clear()

    await alarm.arm_home()
    assert alarm.state == "disarmed"
    assert said(alarm, REFUSED)
    assert OFF not in alarm.said
    assert ARMED_HOME not in alarm.said


async def test_a3_refuse_arm_away_with_door_open(alarm: Alarm) -> None:
    await alarm.open_door()
    alarm.clear()

    await alarm.arm_away()
    assert alarm.state == "disarmed"
    assert said(alarm, REFUSED)
    assert OFF not in alarm.said

    # The refused exit delay doesn't come back to arm later.
    await alarm.wait(EXIT_DELAY + 1)
    assert alarm.state == "disarmed"


async def test_a4_refuse_mode_change_with_door_open(alarm: Alarm) -> None:
    await armed_home(alarm)
    # The only way to be armed with a door open (T6)
    await alarm.set(DOOR, "unavailable")
    await alarm.set(DOOR, "on")
    assert alarm.state == "armed_home"

    await alarm.arm_away()
    assert alarm.state == "disarmed"
    assert said(alarm, REFUSED)
    assert OFF not in alarm.said


async def test_a5_cancel_exit_delay(alarm: Alarm) -> None:
    await alarm.arm_away()
    await alarm.wait(10)
    alarm.clear()

    await alarm.disarm()
    assert alarm.state == "disarmed"
    assert alarm.said == [OFF]

    await alarm.wait(EXIT_DELAY)
    assert alarm.state == "disarmed"


async def test_a5_cancel_right_after_arming(alarm: Alarm) -> None:
    for arm in (alarm.arm_away, alarm.arm_home):
        await arm()
        await alarm.wait(1)
        alarm.clear()

        await alarm.disarm()
        assert alarm.state == "disarmed"
        assert alarm.said == [OFF]


async def test_a6_door_during_exit_delay_does_not_trip(alarm: Alarm) -> None:
    await alarm.arm_away()
    await alarm.wait(10)
    await alarm.open_door()
    await alarm.close_door()
    assert alarm.state == "arming"

    await alarm.wait(EXIT_DELAY)
    assert alarm.state == "armed_away"
    assert not alarm.siren_on


# --- Tripping ---


async def test_t1_door_while_armed_away(alarm: Alarm) -> None:
    await armed_away(alarm)

    await alarm.open_door()
    assert alarm.state == "pending"
    assert alarm.said == [DISARM_NOW]
    assert not alarm.siren_on

    await alarm.wait(ENTRY_DELAY - 1)
    assert alarm.state == "pending"

    await alarm.wait(2)
    assert alarm.state == "triggered"


async def test_t2_door_while_armed_home(alarm: Alarm) -> None:
    await armed_home(alarm)

    await alarm.open_door()
    assert alarm.state == "triggered"


async def test_t3_tamper_while_armed_away(alarm: Alarm) -> None:
    for tamper in (DOOR_TAMPER, SIREN_TAMPER):
        await armed_away(alarm)
        await alarm.set(tamper, "on")
        assert alarm.state == "pending", tamper
        await alarm.disarm()
        await alarm.set(tamper, "off")


async def test_t3_tamper_while_armed_home(alarm: Alarm) -> None:
    for tamper in (DOOR_TAMPER, SIREN_TAMPER):
        await armed_home(alarm)
        await alarm.set(tamper, "on")
        assert alarm.state == "triggered", tamper
        await alarm.disarm()
        await alarm.set(tamper, "off")


async def test_t4_disarmed_ignores_sensors(alarm: Alarm) -> None:
    for entity_id in (DOOR, DOOR_TAMPER, SIREN_TAMPER):
        await alarm.set(entity_id, "on")
        await alarm.set(entity_id, "off")

    await alarm.wait(ENTRY_DELAY + 1)
    assert alarm.state == "disarmed"
    assert not alarm.siren_on
    assert alarm.said == []


async def test_t5_door_open_when_exit_delay_ends(alarm: Alarm) -> None:
    await alarm.arm_away()
    await alarm.wait(10)
    await alarm.open_door()
    alarm.clear()

    await alarm.wait(EXIT_DELAY)
    assert alarm.state == "pending"
    assert alarm.said == [ARMED_AWAY, DISARM_NOW]

    await alarm.wait(ENTRY_DELAY + 1)
    assert alarm.state == "triggered"


async def test_t6_sensor_back_from_unavailable(alarm: Alarm) -> None:
    await armed_away(alarm)

    await alarm.set(DOOR, "unavailable")
    await alarm.set(DOOR, "on")
    await alarm.set(DOOR_TAMPER, "unavailable")
    await alarm.set(DOOR_TAMPER, "on")
    assert alarm.state == "armed_away"

    await alarm.wait(ENTRY_DELAY + 1)
    assert alarm.state == "armed_away"
    assert not alarm.siren_on


async def test_t7_cancel_entry_delay(alarm: Alarm) -> None:
    await armed_away(alarm)
    await alarm.open_door()
    await alarm.wait(30)
    alarm.clear()

    await alarm.disarm()
    assert alarm.state == "disarmed"
    assert alarm.said == [OFF]

    await alarm.wait(ENTRY_DELAY)
    assert alarm.state == "disarmed"
    assert not alarm.siren_on


async def test_t8_new_sensors_join_by_device_class(alarm: Alarm) -> None:
    back_door = "binary_sensor.back_door"
    window = "binary_sensor.window"
    motion = "binary_sensor.motion"
    hass = alarm.hass
    hass.states.async_set(back_door, "off", {"friendly_name": "Back Door", "device_class": "door"})
    hass.states.async_set(window, "off", {"friendly_name": "Window", "device_class": "window"})
    hass.states.async_set(motion, "off", {"friendly_name": "Motion", "device_class": "motion"})
    hub_tamper = "binary_sensor.hub_tamper"
    hass.states.async_set(hub_tamper, "off", {"friendly_name": "Hub Tamper", "device_class": "tamper"})
    await alarm.settle()

    # A newly paired door blocks arming, by name.
    await alarm.set(back_door, "on")
    alarm.clear()
    await alarm.arm_home()
    assert alarm.state == "disarmed"
    assert said(alarm, "Can't arm. The back door is open.")

    # Two open doors are named together.
    await alarm.open_door()
    alarm.clear()
    await alarm.arm_home()
    assert alarm.state == "disarmed"
    # In HA's state order, which this doesn't depend on
    assert said(alarm, "Can't arm. The back door and the door are open.") or said(
        alarm, "Can't arm. The door and the back door are open."
    )
    await alarm.close_door()
    await alarm.set(back_door, "off")

    # A window or a new tamper sensor trips the alarm. Other classes don't.
    for sensor in (window, hub_tamper):
        await armed_home(alarm)
        await alarm.set(motion, "on")
        await alarm.set(motion, "off")
        assert alarm.state == "armed_home"
        await alarm.set(sensor, "on")
        assert alarm.state == "triggered", sensor
        await alarm.disarm()
        await alarm.set(sensor, "off")


# --- Siren ---


async def test_s1_siren_on_trigger(alarm: Alarm) -> None:
    await armed_home(alarm)

    await alarm.open_door()
    assert alarm.state == "triggered"
    assert alarm.siren_on


async def test_s2_disarm_stops_siren(alarm: Alarm) -> None:
    await armed_home(alarm)
    await alarm.open_door()
    alarm.clear()

    await alarm.disarm()
    assert alarm.state == "disarmed"
    assert alarm.siren_off
    assert alarm.said == [OFF]


async def test_s3_rearms_after_trigger_time(alarm: Alarm) -> None:
    for arm, mode, delay in (
        (armed_home, "armed_home", 0),
        (armed_away, "armed_away", ENTRY_DELAY),
    ):
        await arm(alarm)
        # Trip with a tamper so no door stays open (that's S4).
        await alarm.set(DOOR_TAMPER, "on")
        await alarm.set(DOOR_TAMPER, "off")
        # 1 second into triggered
        await alarm.wait(delay + 1)
        assert alarm.state == "triggered", mode
        alarm.clear()

        await alarm.wait(TRIGGER_TIME - 2)
        assert alarm.state == "triggered", mode

        await alarm.wait(2)
        assert alarm.state == mode
        assert alarm.siren_off
        assert alarm.said == []

        await alarm.disarm()


async def test_s4_rearms_with_door_open(alarm: Alarm) -> None:
    await armed_away(alarm)
    await alarm.open_door()
    await alarm.wait(ENTRY_DELAY + 1)
    assert alarm.state == "triggered"
    alarm.clear()

    await alarm.wait(TRIGGER_TIME + 1)
    assert alarm.siren_off
    assert alarm.state == "pending"
    assert alarm.said == [DISARM_NOW]


# --- Button ---


async def test_b1_single_press_arms_home(alarm: Alarm) -> None:
    await alarm.press("single")
    assert alarm.state == "armed_home"


async def test_b2_double_press_arms_away(alarm: Alarm) -> None:
    await alarm.press("double")
    assert alarm.state == "arming"


async def test_b3_hold_disarms(alarm: Alarm) -> None:
    await armed_away(alarm)
    await alarm.press("hold")
    assert alarm.state == "disarmed"


async def test_b4_triple_press_does_nothing(alarm: Alarm) -> None:
    await alarm.press("triple")
    assert alarm.state == "disarmed"

    await armed_home(alarm)
    await alarm.press("triple")
    assert alarm.state == "armed_home"


# --- Door chime ---

TONES = "media-source://media_source/local/tones/"
OPEN_TONE = TONES + "door-open.flac"
CLOSED_TONE = TONES + "door-closed.flac"


async def add_sensor(alarm: Alarm, entity_id: str, state: str, device_class: str) -> None:
    alarm.hass.states.async_set(entity_id, state, {"device_class": device_class})
    await alarm.settle()


async def test_c1_door_chime(alarm: Alarm) -> None:
    await alarm.open_door()
    await alarm.close_door()
    assert alarm.played == [OPEN_TONE, CLOSED_TONE]


# Listed here, not read from door_classes.yaml, so dropping one there fails
@pytest.mark.parametrize("device_class", ["door", "opening", "window", "garage_door"])
async def test_c1_door_chime_every_door_class(alarm: Alarm, device_class: str) -> None:
    door = f"binary_sensor.new_{device_class}"
    await add_sensor(alarm, door, "off", device_class)
    await alarm.set(door, "on")
    await alarm.set(door, "off")
    assert alarm.played == [OPEN_TONE, CLOSED_TONE]


async def test_c1_door_chime_ignores_other_sensors(alarm: Alarm) -> None:
    # Tamper, or a plug's opening sensor shown as power
    for entity_id, device_class in [(DOOR_TAMPER, "tamper"), ("binary_sensor.plug_opening", "power")]:
        await add_sensor(alarm, entity_id, "off", device_class)
        await alarm.set(entity_id, "on")
        await alarm.set(entity_id, "off")

    # A garage door opener: a cover, with a door class
    opener = "cover.garage_door_opener"
    await add_sensor(alarm, opener, "closed", "garage_door")
    await alarm.set(opener, "open")
    await alarm.set(opener, "closed")

    assert alarm.played == []


async def test_c1_door_chime_ignores_unavailable_and_unknown(alarm: Alarm) -> None:
    for gone in ("unavailable", "unknown"):
        await alarm.set(DOOR, gone)
        await alarm.set(DOOR, "on")
        await alarm.set(DOOR, gone)
        await alarm.set(DOOR, "off")
    assert alarm.played == []


async def test_c1_door_chime_ignores_attribute_changes(alarm: Alarm) -> None:
    await alarm.open_door()
    alarm.clear()

    # Same state, new attributes: a state_changed event, but not a door change
    attributes = {**alarm.hass.states.get(DOOR).attributes, "battery": 80}
    alarm.hass.states.async_set(DOOR, "on", attributes)
    await alarm.settle()
    assert alarm.played == []


async def test_c1_door_chime_manual_run_fails(alarm: Alarm) -> None:
    runs = []
    alarm.hass.bus.async_listen("automation_triggered", runs.append)

    await alarm.hass.services.async_call(
        "automation", "trigger", {"entity_id": "automation.door_chime"}, blocking=True
    )
    await alarm.settle()

    # It ran and set the volume, then failed at play_media with no trigger to
    # pick a tone from.
    assert [run.data["entity_id"] for run in runs] == ["automation.door_chime"]
    assert len(alarm.volume_set) == 1
    assert alarm.played == []
