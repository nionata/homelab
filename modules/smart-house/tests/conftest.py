"""Load the alarm config from the repo into a test Home Assistant.

The panel comes from the host's NixOS config: ALARM_CONFIG, a
JSON file default.nix writes, or else a `nix eval` of the working tree for
SMART_HOUSE_HOST (default homemac). Automations and scripts are the repo's YAML
files: AUTOMATIONS and SCRIPTS, or else the files next to this directory.
Services the alarm calls on real devices (TTS, media player, siren switches) are
mocked and recorded.
"""

from __future__ import annotations

import functools
import io
import json
import os
import subprocess
from dataclasses import dataclass, field
from datetime import timedelta
from pathlib import Path
from unittest.mock import patch

import pytest
from freezegun.api import FrozenDateTimeFactory
from homeassistant.core import HomeAssistant, ServiceCall
from homeassistant.helpers import device_registry as dr
from homeassistant.setup import async_setup_component
from homeassistant.util.yaml import parse_yaml
from pytest_homeassistant_custom_component.common import (
    MockConfigEntry,
    async_fire_time_changed,
    async_mock_service,
)
from zhaquirks.const import COMMAND, ENDPOINT_ID
from zhaquirks.sonoff.snzb01m import BUTTONS, TRIGGER_MAP

MODULE_DIR = Path(__file__).resolve().parent.parent
REPO_DIR = MODULE_DIR.parent.parent
AUTOMATIONS = os.environ.get("AUTOMATIONS", MODULE_DIR / "automations.yaml")
SCRIPTS = os.environ.get("SCRIPTS", MODULE_DIR / "scripts.yaml")

PANEL = "alarm_control_panel.home_alarm"
DOOR = "binary_sensor.kitchen_back_door"
DOOR_TAMPER = "binary_sensor.kitchen_back_door_tamper"
SIREN_TAMPER = "binary_sensor.sonoff_snzb_09p_tamper"
SIREN = "switch.sonoff_snzb_09p_siren_on"

# The button's HA device id, as referenced in automations.yaml
BUTTON_DEVICE_ID = "d719992b1f85e2af09603f3995b04c89"
BUTTON_IEEE = "a4:c1:38:10:26:80:ff:ff"

# Automations under test. The rest of automations.yaml needs integrations
# (sun, input_datetime, notify) these tests don't set up.
AUTOMATIONS_UNDER_TEST = {
    "button_arm_alarm_home",
    "button_arm_alarm_away",
    "button_disarm_alarm",
    "alarm_trip",
    "alarm_siren_on",
    "alarm_siren_off",
    "alarm_announce",
    "door_chime",
}

# The SNZB-01M's trigger table, built the same way as in its ZHA quirk. Using
# the quirk's own constants makes a typo'd type or subtype in
# automations.yaml fail to attach.
BUTTON_TRIGGERS = {
    (trigger, button): {COMMAND: command, ENDPOINT_ID: ep}
    for ep, button in BUTTONS.items()
    for command, trigger in TRIGGER_MAP.items()
}


@dataclass
class Alarm:
    """Drives the alarm and records what it did."""

    hass: HomeAssistant
    freezer: FrozenDateTimeFactory
    speech: list[ServiceCall]
    play_media: list[ServiceCall]
    volume_set: list[ServiceCall]
    switch_on: list[ServiceCall]
    switch_off: list[ServiceCall]
    states: list[str] = field(default_factory=list)

    @property
    def state(self) -> str:
        return self.hass.states.get(PANEL).state

    @property
    def said(self) -> list[str]:
        return [call.data["message"] for call in self.speech]

    @property
    def played(self) -> list[str]:
        return [call.data["media_content_id"] for call in self.play_media]

    def siren_switched(self, calls: list[ServiceCall]) -> bool:
        return any(SIREN in call.data.get("entity_id", []) for call in calls)

    @property
    def siren_on(self) -> bool:
        return self.siren_switched(self.switch_on)

    @property
    def siren_off(self) -> bool:
        return self.siren_switched(self.switch_off)

    def clear(self) -> None:
        """Forget recorded calls, to assert on what happens next."""
        for calls in (self.speech, self.play_media, self.volume_set, self.switch_on, self.switch_off):
            calls.clear()
        self.states.clear()

    async def settle(self) -> None:
        await self.hass.async_block_till_done()

    async def set(self, entity_id: str, state: str) -> None:
        old = self.hass.states.get(entity_id)
        self.hass.states.async_set(entity_id, state, old.attributes if old else {})
        await self.settle()

    async def open_door(self) -> None:
        await self.set(DOOR, "on")

    async def close_door(self) -> None:
        await self.set(DOOR, "off")

    async def call(self, service: str) -> None:
        await self.hass.services.async_call(
            "alarm_control_panel", service, {"entity_id": PANEL}, blocking=True
        )
        await self.settle()

    async def arm_home(self) -> None:
        await self.call("alarm_arm_home")

    async def arm_away(self) -> None:
        await self.call("alarm_arm_away")

    async def disarm(self) -> None:
        await self.call("alarm_disarm")

    async def wait(self, seconds: float) -> None:
        """Move the clock forward and run whatever became due."""
        self.freezer.tick(timedelta(seconds=seconds))
        async_fire_time_changed(self.hass)
        await self.settle()

    async def press(self, command: str, endpoint: int = 3) -> None:
        """Press one of the button's keys, as ZHA reports it."""
        self.hass.bus.async_fire(
            "zha_event",
            {"device_ieee": BUTTON_IEEE, "endpoint_id": endpoint, "command": command},
        )
        await self.settle()


@functools.cache
def _load_alarm_config() -> dict:
    if path := os.environ.get("ALARM_CONFIG"):
        with open(path) as f:
            return json.load(f)
    host = os.environ.get("SMART_HOUSE_HOST", "homemac")
    out = subprocess.run(
        [
            "nix",
            "eval",
            "--json",
            f"{REPO_DIR}#nixosConfigurations.{host}.config.services.home-assistant.config",
            "--apply",
            "c: { inherit (c) alarm_control_panel; }",
        ],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    return json.loads(out)


def _load_automations(device_id: str) -> list[dict]:
    with open(AUTOMATIONS) as f:
        text = f.read().replace(BUTTON_DEVICE_ID, device_id)
    # Named after the file, so !include resolves next to it
    stream = io.StringIO(text)
    stream.name = str(AUTOMATIONS)
    return [a for a in parse_yaml(stream) if a["id"] in AUTOMATIONS_UNDER_TEST]


@pytest.fixture
async def alarm(hass: HomeAssistant, freezer: FrozenDateTimeFactory) -> Alarm:
    config = _load_alarm_config()
    with open(SCRIPTS) as f:
        scripts = parse_yaml(f.read())

    hass.states.async_set(DOOR, "off", {"friendly_name": "Door", "device_class": "opening"})
    hass.states.async_set(DOOR_TAMPER, "off", {"friendly_name": "Door Tamper", "device_class": "tamper"})
    hass.states.async_set(SIREN_TAMPER, "off", {"friendly_name": "Siren Tamper", "device_class": "tamper"})

    alarm = Alarm(
        hass=hass,
        freezer=freezer,
        speech=async_mock_service(hass, "tts", "speak"),
        play_media=async_mock_service(hass, "media_player", "play_media"),
        volume_set=async_mock_service(hass, "media_player", "volume_set"),
        switch_on=async_mock_service(hass, "switch", "turn_on"),
        switch_off=async_mock_service(hass, "switch", "turn_off"),
    )
    async_mock_service(hass, "select", "select_option")

    # The button's automations use ZHA device triggers. Those need a device in
    # the registry under a zha config entry, and ZHA's lookup of the device's
    # IEEE address and trigger table, which normally needs a running radio.
    entry = MockConfigEntry(domain="zha")
    entry.add_to_hass(hass)
    device = dr.async_get(hass).async_get_or_create(
        config_entry_id=entry.entry_id, identifiers={("zha", BUTTON_IEEE)}
    )

    with patch(
        "homeassistant.components.zha.device_trigger._get_device_trigger_data",
        return_value=(BUTTON_IEEE, BUTTON_TRIGGERS),
    ):
        assert await async_setup_component(
            hass, "alarm_control_panel", {"alarm_control_panel": config["alarm_control_panel"]}
        )
        assert await async_setup_component(hass, "script", {"script": scripts})
        assert await async_setup_component(
            hass, "automation", {"automation": _load_automations(device.id)}
        )
        await hass.async_block_till_done()

        for automation_id in AUTOMATIONS_UNDER_TEST:
            state = next(
                s for s in hass.states.async_all("automation")
                if s.attributes.get("id") == automation_id
            )
            assert state.state == "on", f"automation {automation_id} failed to set up"

        assert alarm.state == "disarmed"
        yield alarm


@pytest.fixture
def expected_lingering_timers() -> bool:
    """The manual panel schedules its next state change and leaves it pending."""
    return True
