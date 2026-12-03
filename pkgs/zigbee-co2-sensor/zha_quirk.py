"""ZHA quirk for the ESPHome Zigbee CO2 sensor in this directory.

ESPHome exposes each sensor as a generic Analog Input endpoint without an
application type, so ZHA can't tell what they measure. Its default entities get
a unit but no device class, which means no unit conversion in Home Assistant.
They also use ZHA's Analog Input reporting (at most every 30s, on a change of
1 or more), which drops temperature changes under 1 degree.

This quirk replaces them with CO2, temperature and humidity sensors. The
firmware already filters out small changes, so any change is reported.
"""

from zigpy.zcl.clusters.general import AnalogInput

from zhaquirks.builder import (
    CONCENTRATION_PARTS_PER_MILLION,
    PERCENTAGE,
    QuirkBuilder,
    ReportingConfig,
    SensorDeviceClass,
    SensorStateClass,
    UnitOfTemperature,
)

# Report any change, at most once a second, and at least every 5 minutes.
REPORTING = ReportingConfig(min_interval=1, max_interval=300, reportable_change=0)

# Endpoint numbers follow the order of the sensors in zigbee-co2-sensor.yaml.
SENSORS = (
    (1, "co2", "CO2", SensorDeviceClass.CO2, CONCENTRATION_PARTS_PER_MILLION),
    (2, "temperature", "Temperature", SensorDeviceClass.TEMPERATURE, UnitOfTemperature.CELSIUS),
    (3, "humidity", "Humidity", SensorDeviceClass.HUMIDITY, PERCENTAGE),
)

# ESPHome reports "esphome" as the manufacturer and the device name as the model.
builder = QuirkBuilder("esphome", "zigbee-co2-sensor").prevent_default_entity_creation(
    cluster_id=AnalogInput.cluster_id,
    # ZHA's generic Analog Input sensor. The ones below use their own suffixes.
    unique_id_suffix="analog_input",
)

for endpoint_id, suffix, name, device_class, unit in SENSORS:
    builder = builder.sensor(
        AnalogInput.AttributeDefs.present_value.name,
        AnalogInput.cluster_id,
        endpoint_id=endpoint_id,
        device_class=device_class,
        state_class=SensorStateClass.MEASUREMENT,
        unit=unit,
        reporting_config=REPORTING,
        unique_id_suffix=suffix,
        fallback_name=name,
    )

builder.add_to_registry()
