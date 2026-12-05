# Compiles the firmware and copies the flashable files to firmware/ in the
# current directory. It's a script rather than a derivation because ESPHome
# downloads the nRF Connect SDK and Zephyr toolchain into ~/.cache during the
# build.
# TODO(#47): Build the firmware as a sandboxed derivation.
#
#   nix run .#zigbeeCo2Sensor
{
  writeShellApplication,
  esphome,
  git,
  zigbeeCo2SensorConfig,
}:
writeShellApplication {
  name = "zigbee-co2-sensor-firmware";
  runtimeInputs = [
    esphome
    # west clones the nRF Connect SDK with git
    git
  ];
  text = ''
    name=zigbee-co2-sensor

    # The YAML is in the read-only Nix store, so ESPHome's build tree goes in
    # the current directory. The .gitignore it would write next to the YAML is
    # skipped.
    data="$PWD/.esphome"
    export ESPHOME_DATA_DIR="$data"
    export ESPHOME_NOGITIGNORE=1

    esphome compile ${zigbeeCo2SensorConfig}/$name.yaml

    build="$data/build/$name/.pioenvs/$name"
    out="$PWD/firmware"
    mkdir -p "$out"
    cp "$build/zephyr/zephyr.uf2" "$out/$name.uf2"
    cp "$build/firmware.zip" "$out/$name-dfu.zip"

    echo
    echo "UF2 for the bootloader drive: $out/$name.uf2"
    echo "DFU package for adafruit-nrfutil: $out/$name-dfu.zip"
  '';
}
