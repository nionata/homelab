# GNOME desktop with PipeWire audio, for hosts with a screen people use.

{
  config,
  lib,
  pkgs,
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

    # GNOME Web struggles with the Home Assistant dashboard, so swap it for Chromium
    environment.systemPackages = [ pkgs.chromium ];
    environment.gnome.excludePackages = [ pkgs.epiphany ];
  };
}
