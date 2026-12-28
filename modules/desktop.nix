# GNOME desktop with PipeWire audio, for hosts with a screen people use.

{
  config,
  lib,
  ...
}:
let
  cfg = config.homelab.desktop;
in
{
  options.homelab.desktop = lib.mkEnableOption "the GNOME desktop";

  config = lib.mkIf cfg {
    # GNOME manages Wi-Fi through NetworkManager
    homelab.networkManager = lib.mkDefault true;

    services.displayManager.gdm.enable = true;
    services.desktopManager.gnome.enable = true;

    services.pulseaudio.enable = false;
    security.rtkit.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
    };
  };
}
