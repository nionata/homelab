# ZHA quirk that gives the sensor's Analog Input endpoints proper device classes.
# Joined into zhaCustomQuirks, which checks that it imports and registers.
{ runCommand }:
runCommand "zha-quirk-zigbee-co2-sensor" { } ''
  install -Dm644 ${./zha_quirk.py} $out/esphome_zigbee_co2_sensor.py
''
