# Reolink Home Hub on its own Ethernet uplink, local only. See README.md.

{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.homelab.reolink;
  inherit (cfg.hub) interface address;
  # DHCP, and replies to reolink-cli discover
  hubUdpPorts = [
    67
    3000
  ];
in
{
  options.homelab.reolink = {
    enable = lib.mkEnableOption ''
      a Reolink Home Hub cabled directly to this host. The host serves the
      hub DHCP on the uplink and keeps it off the LAN and the internet
    '';

    hub = {
      interface = lib.mkOption {
        type = lib.types.str;
        description = ''
          Ethernet interface the hub's WAN port is cabled to. Nothing else
          should share it.
        '';
        example = "enp0s20u1";
      };
      macAddress = lib.mkOption {
        type = lib.types.str;
        description = ''
          The hub's MAC address. DHCP gives the hub `address` only when its
          request comes from this MAC.
        '';
        example = "ec:71:db:62:88:a7";
      };
      address = lib.mkOption {
        type = lib.types.str;
        default = "10.25.0.79";
        description = ''
          Address the hub gets on the uplink. It must be outside
          172.16.25.0/24. The hub runs its camera Wi-Fi on that range and stops
          answering when its uplink is on it too.
        '';
      };
      hostAddress = lib.mkOption {
        type = lib.types.str;
        default = "10.25.0.1/24";
        description = ''
          This host's address on the uplink, with the prefix length. It must be
          in the same subnet as `address`. The hub uses it as its gateway.
        '';
      };
    };

    enableTailscaleRoute = lib.mkEnableOption ''
      a Tailscale subnet route to the hub. Tailnet devices can then open
      connections to the hub, and the hub can only reply. Approve the route in
      the Tailscale admin console after it changes
    '';

    enableTools = lib.mkEnableOption ''
      the Reolink command line tools: reolink-cli, which is unfree, and
      reolink-register, for setting up a factory-fresh device
    '';
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = config.networking.nftables.enable;
            message = "homelab.reolink needs the nftables firewall (networking.nftables.enable)";
          }
        ];

        systemd.network.networks."10-hub-uplink" = {
          matchConfig.Name = interface;
          address = [ cfg.hub.hostAddress ];
          networkConfig = {
            DHCPServer = true;
            LinkLocalAddressing = "no";
            IPv6AcceptRA = false;
          };
          dhcpServerConfig = {
            EmitDNS = false;
            EmitNTP = false;
          };
          dhcpServerStaticLeases = [
            {
              MACAddress = cfg.hub.macAddress;
              Address = address;
            }
          ];
        };

        # The main firewall must accept these ports from the hub. The table
        # below only drops everything else.
        networking.firewall.interfaces.${interface}.allowedUDPPorts = hubUdpPorts;

        # Limits the hub to DHCP and discovery replies on this host, even for
        # ports that are open on every interface. It runs before the main input
        # chain, and a drop in any chain is final. Its accepts only pass
        # packets on to the main chain.
        networking.nftables.tables.hub-uplink = {
          family = "inet";
          content = ''
            chain input {
              type filter hook input priority filter - 1; policy accept;
              # Replies to connections this host opened, like Home Assistant's
              iifname "${interface}" ct state established,related accept
              iifname "${interface}" udp dport { ${lib.concatMapStringsSep ", " toString hubUdpPorts} } accept
              iifname "${interface}" drop
            }
          '';
        };

        # Drop all forwarding that isn't explicitly allowed, IPv6 included
        networking.firewall.filterForward = true;
      }

      (lib.mkIf cfg.enableTailscaleRoute {
        assertions = [
          {
            assertion = config.services.tailscale.enable;
            message = "homelab.reolink.enableTailscaleRoute needs Tailscale (services.tailscale.enable)";
          }
        ];
        services.tailscale = {
          useRoutingFeatures = "server";
          extraSetFlags = [ "--advertise-routes=${address}/32" ];
        };
        # Stay active so a switch re-applies changed flags
        systemd.services.tailscaled-set.serviceConfig.RemainAfterExit = true;
        # filterForward drops new forwarded connections by default. This lets
        # tailnet devices open them to the hub. The hub's replies pass as
        # established traffic.
        networking.firewall.extraForwardRules = ''
          iifname "tailscale0" oifname "${interface}" ip daddr ${address} accept
        '';
      })

      (lib.mkIf cfg.enableTools {
        nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "reolink-cli";
        environment.systemPackages = [
          pkgs.reolink-cli
          pkgs.reolink-register
        ];
      })

      (lib.mkIf config.services.home-assistant.enable {
        services.home-assistant = {
          extraComponents = [ "reolink" ];
          # The hub has no NTP. TODO(#69): serve NTP and drop this.
          config."automation reolink" = [
            {
              id = "reolink_hub_time_sync";
              alias = "Reolink Hub Time Sync";
              triggers = [
                {
                  trigger = "time";
                  at = "03:30:00";
                }
              ];
              actions = [
                {
                  action = "button.press";
                  target.entity_id = "button.reolink_home_hub_pro_synchronize_time";
                  continue_on_error = true;
                }
              ];
            }
          ];
        };
      })
    ]
  );
}
