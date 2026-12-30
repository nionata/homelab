# MacBook Pro 11,4 (Mid 2015, 15") run as an always-on server

{
  config,
  lib,
  pkgs,
  ...
}:
{
  options.homelab.macbookPro = lib.mkEnableOption "MacBook Pro 11,4 always-on server settings";

  config = lib.mkIf config.homelab.macbookPro {
    # Use the systemd-boot EFI boot loader.
    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    # Blank the built-in display after 5 minutes idle at the console.
    boot.kernelParams = [ "consoleblank=300" ];

    # Set the sound card's mixer at boot. Mixer state isn't persisted, and the
    # driver brings Master up muted at 0. Every stage sits at 0 dB here, so
    # loudness is set by the player (MPD's volume from HA).
    systemd.services.speaker-mixer = {
      description = "Set built-in speaker mixer levels";
      wantedBy = [ "sound.target" ];
      after = [ "sound.target" ];
      serviceConfig.Type = "oneshot";
      path = [ pkgs.alsa-utils ];
      script = ''
        for control in Master Speaker "Bass Speaker" Headphone; do
          # Prints the control's resulting state to the journal
          amixer -c PCH sset "$control" 0dB unmute
        done
      '';
    };

    # Machine must always be on. Closing the lid must not suspend the server.
    services.logind.settings.Login.HandleLidSwitch = "ignore";
    # Nothing else may suspend it either. GNOME does when idle, both logged in
    # and at the login screen.
    systemd.sleep.settings.Sleep = {
      AllowSuspend = "no";
      AllowHibernation = "no";
    };

    # Plugged in 24/7, so the battery is only a UPS. Lithium-ion ages least
    # when held around half charge.
    homelab.batteryChargeLimit = {
      enable = lib.mkDefault true;
      percent = lib.mkDefault 50;
    };
  };
}
