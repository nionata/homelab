# Configuration for a MacBook Pro 11,4 (Mid 2015, 15") run as a headless server

{ pkgs, ... }:

let
  # homepi over Tailscale
  kioskIp = "100.80.209.122/32";
  # Reolink Home Hub Pro on the camera link. The only device reachable there.
  hubIp = "10.25.0.79";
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

  # Reolink Home Hub Pro, cabled directly to the USB Ethernet adapter. homemac
  # runs a DHCP server on this link and pins the hub's address by MAC. No DNS
  # or NTP is offered, and forwarding is limited to Tailscale (below), so the
  # hub can't reach the internet or Reolink's cloud. This sorts before the
  # catch-all en* DHCP client network, so it takes precedence for this
  # interface. The subnet must not be 172.16.25.0/24. Reolink documents that
  # the hub breaks on an uplink in that range, likely because it uses the range
  # internally for its cameras. On it, the hub stopped answering IPv4.
  # Registration steps are in modules/smart-house/reolink.md.
  systemd.network.networks."10-camera" = {
    matchConfig.Name = "enp0s20u1";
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
      # homemac is offered as the router, so the hub has a route back to any
      # address. The forwarding rules below still keep it off the LAN and the
      # internet.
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
  # 67 serves DHCP. 3000 receives replies to reolink-cli's discovery broadcast.
  networking.firewall.interfaces.enp0s20u1.allowedUDPPorts = [
    67
    3000
  ];

  # Expose only the hub over Tailscale so tailnet devices can reach it
  # directly, for example the Reolink app on a laptop. The route must be
  # approved in the Tailscale admin console whenever it changes, and
  # tailscaled-set must be restarted after a deploy that changes it. Tailscale
  # SNATs subnet traffic to 10.25.0.1, so the hub needs no route back to the
  # tailnet. "server" turns on IP forwarding (IPv4 and IPv6) and loose
  # reverse-path filtering. Tailscale doesn't change these itself, and without
  # forwarding the advertised route does nothing.
  services.tailscale = {
    useRoutingFeatures = "server";
    extraSetFlags = [ "--advertise-routes=${hubIp}/32" ];
  };
  # With forwarding on, tailnet clients may open connections to the hub, and
  # the hub may only reply. It can't start connections into the tailnet, the
  # LAN or the internet, even though its default route points at homemac. Any
  # other device plugged into the link stays unreachable until it's added
  # here.
  #
  # The hub also gets no access to homemac itself beyond DHCP and discovery
  # replies. HA reaches the hub over connections it opens (HTTPS, Baichuan on
  # 9000, RTSP), and replies to those pass as established traffic. This also
  # blocks HA's ONVIF webhook (8123), a fallback that isn't needed while HA
  # gets Baichuan push events. The checks keep reloads from duplicating rules.
  networking.firewall.extraCommands = ''
    # Earlier versions of these rules. Drop them if a reload left them behind.
    iptables -D FORWARD -i enp0s20u1 ! -o tailscale0 -j DROP 2>/dev/null || true
    iptables -D FORWARD -o enp0s20u1 ! -i tailscale0 -j DROP 2>/dev/null || true

    iptables -N camera-fwd 2>/dev/null || iptables -F camera-fwd
    iptables -A camera-fwd -i tailscale0 -o enp0s20u1 -d ${hubIp} -j RETURN
    iptables -A camera-fwd -i enp0s20u1 -o tailscale0 -s ${hubIp} \
      -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    iptables -A camera-fwd -j DROP
    iptables -C FORWARD -i enp0s20u1 -j camera-fwd 2>/dev/null ||
      iptables -I FORWARD -i enp0s20u1 -j camera-fwd
    iptables -C FORWARD -o enp0s20u1 -j camera-fwd 2>/dev/null ||
      iptables -I FORWARD -o enp0s20u1 -j camera-fwd

    # useRoutingFeatures also turns on IPv6 forwarding. The link carries no
    # routable IPv6, but never forward any to or from it.
    ip6tables -C FORWARD -i enp0s20u1 -j DROP 2>/dev/null ||
      ip6tables -I FORWARD -i enp0s20u1 -j DROP
    ip6tables -C FORWARD -o enp0s20u1 -j DROP 2>/dev/null ||
      ip6tables -I FORWARD -o enp0s20u1 -j DROP

    iptables -N camera-in 2>/dev/null || iptables -F camera-in
    iptables -A camera-in -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    iptables -A camera-in -p udp --dport 67 -j RETURN
    iptables -A camera-in -p udp --dport 3000 -j RETURN
    iptables -A camera-in -j DROP
    iptables -C nixos-fw -i enp0s20u1 -j camera-in 2>/dev/null ||
      iptables -I nixos-fw -i enp0s20u1 -j camera-in
  '';
  networking.firewall.extraStopCommands = ''
    iptables -D FORWARD -i enp0s20u1 -j camera-fwd 2>/dev/null || true
    iptables -D FORWARD -o enp0s20u1 -j camera-fwd 2>/dev/null || true
    iptables -F camera-fwd 2>/dev/null || true
    ip6tables -D FORWARD -i enp0s20u1 -j DROP 2>/dev/null || true
    ip6tables -D FORWARD -o enp0s20u1 -j DROP 2>/dev/null || true
    iptables -X camera-fwd 2>/dev/null || true
    iptables -D nixos-fw -i enp0s20u1 -j camera-in 2>/dev/null || true
    iptables -F camera-in 2>/dev/null || true
    iptables -X camera-in 2>/dev/null || true
  '';

  # Reolink LAN CLI for discovery and setup. The released binaries are under a
  # proprietary EULA.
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
