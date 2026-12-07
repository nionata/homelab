# PAT — Personal Applied Technology (Smart House, 1999)
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.homelab.smartHouse;
  hasAudio = cfg.audioDevice != null;

  # pyatv with its AirPlay ports pinned (see the airplay*Port options)
  packageOverrides = _: super: {
    pyatv = super.pyatv.overridePythonAttrs (old: {
      postPatch = (old.postPatch or "") + ''
        substituteInPlace pyatv/settings.py \
          --replace-fail "timing_port: int = 0" "timing_port: int = ${toString cfg.airplayTimingPort}" \
          --replace-fail "control_port: int = 0" "control_port: int = ${toString cfg.airplayControlPort}"
      '';
    });
  };

  # Install checks stay off as in the NixOS module's default package, since
  # they run HA's own test suite.
  homeAssistant = (pkgs.home-assistant.override { inherit packageOverrides; }).overrideAttrs {
    doInstallCheck = false;
  };

  airplayPortNote = ''
    pyatv binds this at random (port 0) unless set, and Home Assistant's
    apple_tv integration never sets it. It's pinned so the firewall can allow
    it. See https://github.com/postlund/pyatv/issues/2559.
  '';
in
{
  options.homelab.smartHouse = {
    enable = lib.mkEnableOption "PAT home automation hub with Kasa smart switch support";

    airplayTimingPort = lib.mkOption {
      type = lib.types.port;
      description = ''
        UDP port pyatv's AirPlay timing server binds on.
        ${airplayPortNote}'';
      default = 6020;
    };

    airplayControlPort = lib.mkOption {
      type = lib.types.port;
      description = ''
        UDP port pyatv's AirPlay control server binds on.
        ${airplayPortNote}'';
      default = 6021;
    };

    audioDevice = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      description = ''
        ALSA PCM for local sound (door chime, TTS). When set, MPD plays to it
        and HA drives MPD as a media player. List PCMs with `aplay -L`.
      '';
      default = null;
      example = "default:CARD=PCH";
    };
  };

  config = lib.mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = [ 8123 ];

    # AirPlay (apple_tv/pyatv) streaming to shairport-sync receivers. In classic
    # AirPlay the receiver sends clock-sync requests to pyatv's timing port and
    # resend requests to its control port. Nothing outbound opens conntrack
    # state for those, so the firewall must allow them. The pyatv override
    # below pins both. Only one stream can run at a time with fixed ports.
    networking.firewall.allowedUDPPorts = [
      cfg.airplayTimingPort
      cfg.airplayControlPort
    ];

    systemd.tmpfiles.rules = [
      # HA's local media dir (media_source) must exist and be writable for uploads.
      "d /var/lib/hass/media 0750 hass hass -"

      # The UI editors write to fixed paths in the config dir. HA fails to load
      # config if an !include target is missing, so seed them. `f` never
      # overwrites an existing file.
      "f /var/lib/hass/automations.yaml 0644 hass hass -"
      "f /var/lib/hass/scenes.yaml 0644 hass hass -"
      "f /var/lib/hass/scripts.yaml 0644 hass hass -"

      # Seed dashboards on a fresh install. `C` only copies if the target is
      # missing, so UI edits survive. Copy the live files back here to check
      # them in. HA creates .storage itself, but the seeds need it first.
      "d /var/lib/hass/.storage 0700 hass hass -"
      "C /var/lib/hass/.storage/lovelace_dashboards 0644 hass hass - ${./dashboards/registry.json}"
      "C /var/lib/hass/.storage/lovelace.dashboard_home 0644 hass hass - ${./dashboards/home.json}"
      "C /var/lib/hass/.storage/lovelace.map 0644 hass hass - ${./dashboards/map.json}"
    ]
    # The tones folder is a read-only link into the store. L+ replaces it on
    # every boot and switch, so new chimes take effect.
    ++ lib.optional hasAudio "L+ /var/lib/hass/media/tones - - - - ${pkgs.tones}";

    # Local sound. MPD plays to the sound card and HA controls it through the
    # mpd integration. For media (TTS, files in /var/lib/hass/media) HA hands
    # MPD a signed URL to its own web server, and MPD streams from there. MPD
    # listens on localhost only.
    services.mpd = lib.mkIf hasAudio {
      enable = true;
      settings.audio_output = [
        {
          type = "alsa";
          name = "Speakers";
          device = cfg.audioDevice;
          # MPD scales the audio itself when HA sets the volume. The card's
          # mixer controls are never changed, so they keep their boot levels.
          mixer_type = "software";
        }
      ];
    };

    # Consume mode drops each song from the queue once it has played, so
    # nothing is left as the current song. HA signs /media URLs with a secret
    # that is regenerated on every start. After an HA restart it would ask MPD
    # for the artwork of a leftover song, the stale signature is rejected, and
    # MPD falls back to probing cover.*, which logs failed logins. See
    # home-assistant/core#191832. Set on every start rather than relying on
    # /var/lib/mpd/state, so the setting comes from config.
    systemd.services.mpd.postStart = lib.mkIf hasAudio "${lib.getExe pkgs.mpc} -q --host 127.0.0.1 consume on";

    # Piper text-to-speech, served to HA over the Wyoming protocol. Only HA
    # uses it, so it binds to localhost. Zeroconf advertises the bind address,
    # so HA discovers it at 127.0.0.1 and nothing is exposed on the LAN. The
    # voice model is downloaded into /var/lib/wyoming/piper on first start.
    # Samples: https://rhasspy.github.io/piper-samples/
    services.wyoming.piper.servers.ha = {
      enable = true;
      voice = "en_US-norman-medium";
      uri = "tcp://127.0.0.1:10200";
    };

    services.home-assistant = {
      enable = true;

      package = homeAssistant;

      # Declare the desired integrations so they will be available at runtime.
      # default_config is intentionally excluded — it pulls in bluetooth and
      # other unwanted integrations. USB/bluetooth log noise comes from the
      # hardware integration which is always loaded and cannot be disabled.
      extraComponents = [
        # Enables airplay to devices.
        # Zeroconf discovery of Apple devices on the LAN starts apple_tv config.
        "apple_tv"
        # UI
        "frontend"
        # weather
        "met"
        # mDNS: DNS-SD and host resolution
        "zeroconf"
        # App
        "mobile_app"
        # wled
        "wled"
        # Zigbee hub
        "zha"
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
        # Talks to the local Piper text-to-speech server
        "wyoming"
      ]
      # Local sound through MPD
      ++ lib.optional hasAudio "mpd";

      config = {
        homeassistant = {
          name = "Home";
          unit_system = "us_customary";
          temperature_unit = "F";
          auth_providers = lib.mkBefore [ { type = "homeassistant"; } ];
        };

        # Declaring the integrations below ensures they are loaded on boot.
        # Integrations without YAML setup (apple_tv, met, systemmonitor, wled,
        # and the zha radio itself) must be added once in the UI. Discovery
        # prompts for most of them. Their config entries persist in
        # /var/lib/hass/.storage.
        frontend = { };
        zeroconf = { };
        mobile_app = { };
        media_source = { };
        zha.custom_quirks_path = "${pkgs.zhaCustomQuirks}";
        sun = { };
        history = { };
        logbook = { };

        # State history DB in /var/lib/hass. Raw states are purged after
        # purge_keep_days. Long-term statistics (hourly aggregates for sensors
        # with a state_class) are kept indefinitely. 3 years of raw states is
        # an estimated ~10 GB at ~8 MB/day.
        recorder = {
          purge_keep_days = 1095;
          commit_interval = 30;
        };

        # Same format as .storage/input_datetime, so UI helpers can be copied in.
        # No `initial`, since HA would reapply it on every start.
        input_datetime = lib.listToAttrs (
          map (helper: {
            name = helper.id;
            value = removeAttrs helper [ "id" ];
          }) (lib.importJSON ./input_datetime.json).data.items
        );

        # The alarm is a state machine only. What arms it, trips it, and what
        # happens on each state is in automations.yaml. No code: the button
        # disarms without one, and anyone who can open HA is trusted.
        alarm_control_panel = [
          {
            platform = "manual";
            name = "Home Alarm";
            unique_id = "home_alarm";
            # Defaults to true, which makes every arm request fail without a code.
            code_arm_required = false;
            arming_states = [
              "armed_away"
              "armed_home"
            ];
            # Away: time to leave after arming, and to disarm after coming in.
            arming_time = 60;
            delay_time = 60;
            # How long the siren runs before the alarm re-arms.
            trigger_time = 180;
            # Home: someone is in. Arm at once and trip at once.
            armed_home = {
              arming_time = 0;
              delay_time = 0;
            };
            # alarm_trigger does nothing while disarmed.
            disarmed.trigger_time = 0;
          }
        ];

        # Sensor sets the alarm automations use. Add new sensors here. Each is on
        # while any member is on, and its entity_id attribute lists the members.
        binary_sensor = [
          {
            platform = "group";
            name = "Doors";
            unique_id = "doors";
            device_class = "door";
            entities = [ "binary_sensor.sonoff_snzb_04pr2" ];
          }
          {
            platform = "group";
            name = "Tamper";
            unique_id = "tamper";
            device_class = "tamper";
            entities = [
              "binary_sensor.sonoff_snzb_04pr2_tamper"
              "binary_sensor.sonoff_snzb_09p_tamper"
            ];
          }
        ];

        # Declarative automations, scenes, and scripts live as YAML next to this file.
        # Same format the UI writes, so entries can be checked in verbatim.
        "automation nix" = "!include ${./automations.yaml}";
        "scene nix" = "!include ${./scenes.yaml}";
        "script nix" = "!include ${./scripts.yaml}";

        # Accept automation, scenes, and scripts imperatively added in the UI.
        # These should be checked in after initial experimentation.
        "automation ui" = "!include /var/lib/hass/automations.yaml";
        "scene ui" = "!include /var/lib/hass/scenes.yaml";
        "script ui" = "!include /var/lib/hass/scripts.yaml";
      };
    };

    # Build the patched pyatv:
    # nix build .#nixosConfigurations.<host>.config.system.build.pyatv
    system.build.pyatv = homeAssistant.python3Packages.pyatv;

    # The alarm's tests (./alarm.md) run against this host's config. The system
    # doesn't build, so it can't deploy, unless they pass. Run them alone with:
    # nix build .#nixosConfigurations.<host>.config.system.build.smartHouseTests
    system.build.smartHouseTests = pkgs.callPackage ./tests {
      haConfig = config.services.home-assistant.config;
    };
    system.checks = [ config.system.build.smartHouseTests ];
  };
}
