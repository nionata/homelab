# Cap battery charging on Intel Macs that stay plugged in.
#
# Writes the SMC's BCLM (charge limit) and BFCL (LED green point) keys from
# the initrd. applesmc isn't loaded there, so nothing else is using the SMC
# ports. The SMC keeps both across power cycles. Re-applying them every boot
# covers SMC resets. applesmc then loads normally in stage 2, so fan control
# (e.g. mbpfan) is unaffected.
#
# Stopgap until mainline applesmc exposes BAT0/charge_control_end_threshold:
# https://github.com/nionata/homelab/issues/38

{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.homelab.batteryChargeLimit;
  bin = lib.getExe cfg.package;
in
{
  options.homelab.batteryChargeLimit = {
    enable = lib.mkEnableOption "an SMC battery charge limit";

    package = lib.mkPackageOption pkgs "smcChargeLimit" { };

    percent = lib.mkOption {
      # Same bounds as PERCENT in pkgs/smc-charge-limit/src/main.rs.
      type = lib.types.ints.between 20 100;
      default = 80;
      description = ''
        Charging stops at this percentage. The charger LED turns green 2%
        below it, since the battery floats slightly under the limit.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # The tool only runs safely while applesmc is absent from the initrd.
    assertions = [
      {
        assertion =
          !(lib.elem "applesmc" (
            config.boot.initrd.availableKernelModules ++ config.boot.initrd.kernelModules
          ));
        message = "homelab.batteryChargeLimit needs applesmc kept out of the initrd.";
      }
    ];

    boot.initrd.systemd.storePaths = [ bin ];

    boot.initrd.systemd.services.battery-charge-limit = {
      description = "Set SMC battery charge limit";
      # Only needs /sys and /dev, which PID 1 mounts before any unit. Wanted,
      # not required, so a failure can't block boot.
      unitConfig.DefaultDependencies = false;
      wantedBy = [ "initrd.target" ];
      before = [ "initrd.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${bin} ${toString cfg.percent}";
      };
    };
  };
}
