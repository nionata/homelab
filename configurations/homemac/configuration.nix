# Configuration for a MacBook Pro 11,4 (Mid 2015, 15") run as a headless server

{ pkgs, ... }:

let
  # homepi over Tailscale
  kioskIp = "100.80.209.122/32";
  # Reolink Home Hub Pro and its uplink (USB Ethernet). See
  # modules/smart-house/reolink.md.
  hubIp = "10.25.0.79";
  hubIf = "enp0s20u1";
in
{
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
  ];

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

  homelab = {
    enable = true;
    hostName = "homemac";
    smartHouse = {
      enable = true;
      # Built-in speakers (Cirrus CS4208). The HDA default PCM goes through
      # dmix, so other players can share the card later.
      audioDevice = "default:CARD=PCH";
    };
    # Plugged in 24/7, so the battery is only a UPS. Lithium-ion ages least
    # when held around half charge.
    batteryChargeLimit = {
      enable = true;
      percent = 50;
    };
    powerMetrics.enable = true;
  };

  # The homepi kiosk logs in without a password. It's matched by its Tailscale
  # IP and can only be the non-admin kiosk user.
  services.home-assistant.config.homeassistant.auth_providers = [
    {
      type = "trusted_networks";
      trusted_networks = [ kioskIp ];
      trusted_users.${kioskIp} = [ "f16568c513d54e3eaf1b919369c19a55" ];
      allow_bypass_login = true;
    }
  ];

  # Hub uplink: DHCP for the hub only, no DNS or NTP. Never 172.16.25.0/24,
  # which the hub uses internally.
  systemd.network.networks."10-hub-uplink" = {
    matchConfig.Name = hubIf;
    address = [ "10.25.0.1/24" ];
    networkConfig = {
      DHCPServer = true;
      LinkLocalAddressing = "no";
      IPv6AcceptRA = false;
    };
    dhcpServerConfig = {
      PoolOffset = 100;
      PoolSize = 20;
      EmitDNS = false;
      EmitRouter = true;
      EmitNTP = false;
    };
    dhcpServerStaticLeases = [
      {
        MACAddress = "ec:71:db:62:88:a7";
        Address = hubIp;
      }
    ];
  };
  # DHCP, and replies to reolink-cli discover
  networking.firewall.interfaces.${hubIf}.allowedUDPPorts = [
    67
    3000
  ];

  # Route the hub to the tailnet. "server" enables IP forwarding.
  services.tailscale = {
    useRoutingFeatures = "server";
    extraSetFlags = [ "--advertise-routes=${hubIp}/32" ];
  };
  # Stay active so a switch re-applies changed flags
  systemd.services.tailscaled-set.serviceConfig.RemainAfterExit = true;

  # Tailnet may connect to the hub, and the hub may only reply. It reaches
  # homemac only for DHCP and discovery replies.
  networking.firewall.extraCommands = ''
    iptables -N hub-fwd 2>/dev/null || iptables -F hub-fwd
    iptables -A hub-fwd -i tailscale0 -o ${hubIf} -d ${hubIp} -j RETURN
    iptables -A hub-fwd -i ${hubIf} -o tailscale0 -s ${hubIp} \
      -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    iptables -A hub-fwd -j DROP
    iptables -C FORWARD -i ${hubIf} -j hub-fwd 2>/dev/null ||
      iptables -I FORWARD -i ${hubIf} -j hub-fwd
    iptables -C FORWARD -o ${hubIf} -j hub-fwd 2>/dev/null ||
      iptables -I FORWARD -o ${hubIf} -j hub-fwd

    ip6tables -C FORWARD -i ${hubIf} -j DROP 2>/dev/null ||
      ip6tables -I FORWARD -i ${hubIf} -j DROP
    ip6tables -C FORWARD -o ${hubIf} -j DROP 2>/dev/null ||
      ip6tables -I FORWARD -o ${hubIf} -j DROP

    iptables -N hub-in 2>/dev/null || iptables -F hub-in
    iptables -A hub-in -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    iptables -A hub-in -p udp --dport 67 -j RETURN
    iptables -A hub-in -p udp --dport 3000 -j RETURN
    iptables -A hub-in -j DROP
    iptables -C nixos-fw -i ${hubIf} -j hub-in 2>/dev/null ||
      iptables -I nixos-fw -i ${hubIf} -j hub-in
  '';
  networking.firewall.extraStopCommands = ''
    iptables -D FORWARD -i ${hubIf} -j hub-fwd 2>/dev/null || true
    iptables -D FORWARD -o ${hubIf} -j hub-fwd 2>/dev/null || true
    iptables -F hub-fwd 2>/dev/null || true
    iptables -X hub-fwd 2>/dev/null || true
    ip6tables -D FORWARD -i ${hubIf} -j DROP 2>/dev/null || true
    ip6tables -D FORWARD -o ${hubIf} -j DROP 2>/dev/null || true
    iptables -D nixos-fw -i ${hubIf} -j hub-in 2>/dev/null || true
    iptables -F hub-in 2>/dev/null || true
    iptables -X hub-in 2>/dev/null || true
  '';

  # Reolink LAN CLI. The released binaries are unfree.
  nixpkgs.config.allowUnfreePredicate = pkg: pkgs.lib.getName pkg == "reolink-cli";
  environment.systemPackages = [ pkgs.reolink-cli ];

  # Run an iperf3 server for network benchmarking.
  # openFirewall only opens TCP. Add UDP manually for iperf3 UDP tests.
  services.iperf3 = {
    enable = true;
    openFirewall = true;
  };
  networking.firewall.allowedUDPPorts = [ 5201 ];

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.05"; # Did you read the comment?
}
