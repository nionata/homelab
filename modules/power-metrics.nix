# Power metrics for Intel Macs, as Home Assistant sensors.
#
# A root timer samples the SMC, RAPL and the battery into a JSON file. HA can't
# read these itself. SMC keys need a root-only write to applesmc's key_at_index,
# RAPL's energy_uj is root-only, and the HA unit is sandboxed. HA's
# command_line sensors then read the file.
# https://github.com/nionata/homelab/issues/39

{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.homelab.powerMetrics;
  out = "/run/homemac-power.json";
  interval = 30;

  collect = pkgs.writeShellApplication {
    name = "power-metrics";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
    ];
    text = ''
      export LC_ALL=C
      smc=/sys/devices/platform/applesmc.768
      bat=/sys/class/power_supply/BAT0

      # Selects an SMC key by name. The SMC lists keys sorted, so this is a
      # binary search, as applesmc does internally.
      smc_select() {
        local key=$1 lo=0 hi mid name
        hi=$(($(cat "$smc/key_count") - 1))
        while ((lo <= hi)); do
          mid=$(((lo + hi) / 2))
          echo "$mid" >"$smc/key_at_index"
          name=$(cat "$smc/key_at_index_name")
          if [[ $name == "$key" ]]; then return 0; fi
          if [[ $name < "$key" ]]; then lo=$((mid + 1)); else hi=$((mid - 1)); fi
        done
        return 1
      }

      # Prints a little-endian float key, or null if the key is missing.
      smc_float() {
        if smc_select "$1"; then
          od -An -tf4 -N4 "$smc/key_at_index_data" | awk -v p="$2" '{printf "%.*f", p, $1}'
        else
          echo null
        fi
      }

      # CPU package power from RAPL, averaged over 1s. The counter can wrap.
      rapl=/sys/class/powercap/intel-rapl:0
      e0=$(cat "$rapl/energy_uj")
      sleep 1
      e1=$(cat "$rapl/energy_uj")
      max=$(cat "$rapl/max_energy_range_uj")
      cpu_w=$(awk -v a="$e0" -v b="$e1" -v m="$max" \
        'BEGIN {d = b - a; if (d < 0) d += m; printf "%.2f", d / 1e6}')

      # Battery. The sbs driver reports current_now as a magnitude, so status
      # gives the sign. Charging is positive, as in the kernel power_supply ABI.
      status=$(cat "$bat/status")
      v=$(cat "$bat/voltage_now")
      i=$(cat "$bat/current_now")
      battery_w=$(awk -v v="$v" -v i="$i" -v s="$status" \
        'BEGIN {w = v * i / 1e12; if (s == "Discharging") w = -w; printf "%.2f", w}')
      battery_v=$(awk -v v="$v" 'BEGIN {printf "%.3f", v / 1e6}')

      # Adapter and bus, read right after the battery. System power subtracts
      # the two, so a plug or unplug between the reads would skew it.
      # PDTR, VD0R are the power and voltage in from the adapter. VP0R is the
      # main rail (PPBUS_G3H) voltage per community key lists. It sits near
      # 12.66V on AC and follows the battery otherwise.
      adapter_w=$(smc_float PDTR 2)
      adapter_v=$(smc_float VD0R 3)
      bus_v=$(smc_float VP0R 3)

      # What the machine draws, whichever side supplies it.
      system_w=null
      if [[ $adapter_w != null ]]; then
        system_w=$(awk -v a="$adapter_w" -v b="$battery_w" 'BEGIN {printf "%.2f", a - b}')
      fi

      tmp=$(mktemp "${out}.XXXXXX")
      printf '{"system_w":%s,"adapter_w":%s,"adapter_v":%s,"cpu_w":%s,"battery_w":%s,"battery_v":%s,"bus_v":%s,"battery_status":"%s"}\n' \
        "$system_w" "$adapter_w" "$adapter_v" "$cpu_w" "$battery_w" "$battery_v" "$bus_v" "$status" >"$tmp"
      chmod 644 "$tmp"
      mv "$tmp" "${out}"
    '';
  };

  # One HA sensor per JSON field.
  sensor = name: field: extra: {
    sensor = {
      inherit name;
      unique_id = "homemac_${field}";
      command = "${pkgs.coreutils}/bin/cat ${out}";
      value_template = "{{ value_json.${field} }}";
      scan_interval = interval;
    }
    // extra;
  };
  power = {
    unit_of_measurement = "W";
    device_class = "power";
    state_class = "measurement";
  };
  voltage = {
    unit_of_measurement = "V";
    device_class = "voltage";
    state_class = "measurement";
  };
in
{
  options.homelab.powerMetrics.enable = lib.mkEnableOption "SMC, RAPL and battery power metrics in Home Assistant";

  config = lib.mkIf cfg.enable {
    systemd.services.power-metrics = {
      description = "Sample power metrics for Home Assistant";
      after = [ "systemd-modules-load.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe collect;
      };
    };

    systemd.timers.power-metrics = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "1min";
        OnUnitActiveSec = "${toString interval}s";
        AccuracySec = "1s";
      };
    };

    services.home-assistant = lib.mkIf config.services.home-assistant.enable {
      extraComponents = [ "command_line" ];

      config.command_line = [
        (sensor "homemac System Power" "system_w" power)
        (sensor "homemac Adapter Power" "adapter_w" power)
        (sensor "homemac Adapter Voltage" "adapter_v" voltage)
        (sensor "homemac Battery Power" "battery_w" power)
        (sensor "homemac CPU Power" "cpu_w" power)
        (sensor "homemac Battery Voltage" "battery_v" voltage)
        (sensor "homemac System Bus Voltage" "bus_v" voltage)
        (sensor "homemac Battery Status" "battery_status" { })
      ];
    };
  };
}
