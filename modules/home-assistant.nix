# Home Assistant with the integrations any home wants. Device integrations and
# automations for a specific home go in its host config or a module on top of
# this one, like smart-house.
#
# The web port (8123) isn't opened in the firewall, so it's only reachable over
# the tailnet. That gives the app one URL that works both at home and away.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  ha = config.services.home-assistant.package;

  # Opens the dashboard in its own Chromium window, without tabs or an address bar
  desktopItem = pkgs.makeDesktopItem {
    name = "home-assistant";
    desktopName = "Home Assistant";
    exec = "${lib.getExe pkgs.chromium} --app=http://localhost:8123";
    icon = "${ha.frontend}/${ha.python3Packages.python.sitePackages}/hass_frontend/static/icons/favicon-512x512.png";
    categories = [ "Utility" ];
    # The window's app ID, so GNOME shows this icon for it instead of Chromium's
    startupWMClass = "chrome-localhost__-Default";
  };

  # GNOME has no desktop icons of its own
  desktopIcons = pkgs.gnomeExtensions.desktop-icons-ng-ding;
in
{
  options.homelab.homeAssistant.enable = lib.mkEnableOption "a basic Home Assistant install";

  config = lib.mkIf config.homelab.homeAssistant.enable (
    lib.mkMerge [
      {
        systemd.tmpfiles.rules = [
          # HA's local media dir (media_source) must exist and be writable for uploads.
          "d /var/lib/hass/media 0750 hass hass -"

          # The UI editors write to fixed paths in the config dir. HA fails to load
          # config if an !include target is missing, so seed them. `f` never
          # overwrites an existing file.
          "f /var/lib/hass/automations.yaml 0644 hass hass -"
          "f /var/lib/hass/scenes.yaml 0644 hass hass -"
          "f /var/lib/hass/scripts.yaml 0644 hass hass -"
        ];

        services.home-assistant = {
          enable = true;

          # Declare the desired integrations so they will be available at runtime.
          # default_config is intentionally excluded — it pulls in bluetooth and
          # other unwanted integrations. USB/bluetooth log noise comes from the
          # hardware integration which is always loaded and cannot be disabled.
          extraComponents = [
            # UI
            "frontend"
            # weather
            "met"
            # mDNS: DNS-SD and host resolution
            "zeroconf"
            # App
            "mobile_app"
            # Local media and the Media panel. Also needed to play TTS.
            "media_source"
            # CPU, memory, disk, and network sensors
            "systemmonitor"
            # Sun position and dawn/dusk sensors
            "sun"
            # State history DB and long-term statistics
            "recorder"
            # History panel and entity graphs
            "history"
            # Logbook panel
            "logbook"
          ];

          config = {
            homeassistant = {
              name = "Home";
              unit_system = "us_customary";
              temperature_unit = "F";
            };

            # Declaring the integrations below ensures they are loaded on boot.
            # Integrations without YAML setup (met, systemmonitor, and most device
            # integrations) must be added once in the UI. Discovery prompts for
            # many of them. Their config entries persist in /var/lib/hass/.storage.
            frontend = { };
            zeroconf = { };
            mobile_app = { };
            media_source = { };
            sun = { };
            recorder = { };
            history = { };
            logbook = { };

            # Accept automations, scenes, and scripts added in the UI.
            "automation ui" = "!include /var/lib/hass/automations.yaml";
            "scene ui" = "!include /var/lib/hass/scenes.yaml";
            "script ui" = "!include /var/lib/hass/scripts.yaml";
          };
        };
      }

      (lib.mkIf config.homelab.desktop {
        # Dashboard shortcut: in the app grid, pinned to the dock, and as an icon
        # on the desktop
        environment.systemPackages = [
          desktopItem
          desktopIcons
        ];
        programs.dconf.profiles.user.databases = [
          {
            settings."org/gnome/shell" = {
              favorite-apps = [
                "home-assistant.desktop"
                "chromium-browser.desktop"
                "org.gnome.Nautilus.desktop"
              ];
              enabled-extensions = [ desktopIcons.extensionUuid ];
            };
            # Overrides pins changed in GNOME, and stops new changes
            locks = [ "/org/gnome/shell/favorite-apps" ];
          }
        ];

        # Puts the icon on the desktop at each login. It's a copy marked as trusted,
        # since the extension won't launch it otherwise. Only the user can set that
        # mark, as gvfs keeps it in their home.
        systemd.user.services.home-assistant-desktop-icon = {
          description = "Put the Home Assistant shortcut on the desktop";
          wantedBy = [ "graphical-session-pre.target" ];
          before = [ "graphical-session-pre.target" ];
          # Normal users only, not the login screen's
          unitConfig.ConditionGroup = "users";
          serviceConfig.Type = "oneshot";
          environment.GIO_EXTRA_MODULES = "${config.services.gvfs.package}/lib/gio/modules";
          path = [
            pkgs.glib
            pkgs.xdg-user-dirs
          ];
          script = ''
            icon="$(xdg-user-dir DESKTOP)/home-assistant.desktop"
            install -D -m 755 ${desktopItem}/share/applications/home-assistant.desktop "$icon"
            gio set "$icon" metadata::trusted true
          '';
        };
      })
    ]
  );
}
