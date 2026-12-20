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
in
{
  options.homelab.reolink = {
    enable = lib.mkEnableOption "a Reolink Home Hub on a dedicated Ethernet uplink";

    hub = {
      interface = lib.mkOption {
        type = lib.types.str;
        description = "Ethernet interface the hub is cabled to";
        example = "enp0s20u1";
      };
      macAddress = lib.mkOption {
        type = lib.types.str;
        description = "Hub MAC address, pinned in DHCP";
      };
      address = lib.mkOption {
        type = lib.types.str;
        default = "10.25.0.79";
        description = "Hub address. Never in 172.16.25.0/24, which the hub uses internally.";
      };
      hostAddress = lib.mkOption {
        type = lib.types.str;
        default = "10.25.0.1/24";
        description = "This host's address and prefix on the uplink";
      };
    };

    tailscaleRoute = lib.mkEnableOption "routing the hub's address to the tailnet";

    tools = lib.mkEnableOption "reolink-cli (unfree) and reolink-register";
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
            EmitRouter = true;
            EmitNTP = false;
          };
          dhcpServerStaticLeases = [
            {
              MACAddress = cfg.hub.macAddress;
              Address = address;
            }
          ];
        };

        # DHCP, and replies to reolink-cli discover
        networking.firewall.interfaces.${interface}.allowedUDPPorts = [
          67
          3000
        ];

        # The hub reaches this host for nothing else. Runs before the main
        # input chain, so its drop wins over globally open ports.
        networking.nftables.tables.hub-uplink = {
          family = "inet";
          content = ''
            chain input {
              type filter hook input priority filter - 1; policy accept;
              iifname "${interface}" ct state established,related accept
              iifname "${interface}" udp dport { 67, 3000 } accept
              iifname "${interface}" drop
            }
          '';
        };

        # Drop all forwarding that isn't explicitly allowed, IPv6 included
        networking.firewall.filterForward = true;
      }

      (lib.mkIf cfg.tailscaleRoute {
        services.tailscale = {
          useRoutingFeatures = "server";
          extraSetFlags = [ "--advertise-routes=${address}/32" ];
        };
        # Stay active so a switch re-applies changed flags
        systemd.services.tailscaled-set.serviceConfig.RemainAfterExit = true;
        # Tailnet may open connections to the hub. Replies pass as established.
        networking.firewall.extraForwardRules = ''
          iifname "tailscale0" oifname "${interface}" ip daddr ${address} accept
        '';
      })

      (lib.mkIf cfg.tools {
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
