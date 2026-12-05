{
  lib,
  runCommand,
  esphome,
}:

# Validates the ESPHome config offline and outputs it.
runCommand "zigbee-co2-sensor-config"
  {
    nativeBuildInputs = [ esphome ];
    meta = {
      description = "ESPHome config for an nRF52840 Zigbee CO2 sensor";
      homepage = "https://github.com/nionata/homelab";
      license = lib.licenses.mit;
    };
  }
  ''
    export HOME=$TMPDIR
    cp ${./zigbee-co2-sensor.yaml} zigbee-co2-sensor.yaml
    esphome config zigbee-co2-sensor.yaml > /dev/null
    install -Dm644 zigbee-co2-sensor.yaml $out/zigbee-co2-sensor.yaml
  ''
