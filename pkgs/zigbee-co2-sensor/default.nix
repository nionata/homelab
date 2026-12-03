# Compiles the firmware and copies the flashable files to firmware/ at the repo
# root. It's a script rather than a derivation because ESPHome downloads the
# nRF Connect SDK and Zephyr toolchain into ~/.cache during the build.
# TODO(#47): Build the firmware as a sandboxed derivation.
#
#   nix run .#zigbeeCo2Sensor
{
  writeShellApplication,
  esphome,
  git,
}:
writeShellApplication {
  name = "zigbee-co2-sensor-firmware";
  runtimeInputs = [
    esphome
    # west clones the nRF Connect SDK with git
    git
  ];
  text = ''
    root=$(git rev-parse --show-toplevel)
    dir="$root/pkgs/zigbee-co2-sensor"
    name=zigbee-co2-sensor

    esphome compile "$dir/$name.yaml"

    build="$dir/.esphome/build/$name/.pioenvs/$name"
    out="$root/firmware"
    mkdir -p "$out"
    cp "$build/zephyr/zephyr.uf2" "$out/$name.uf2"
    cp "$build/firmware.zip" "$out/$name-dfu.zip"

    echo
    echo "UF2 for the bootloader drive: $out/$name.uf2"
    echo "DFU package for adafruit-nrfutil: $out/$name-dfu.zip"
  '';
}
