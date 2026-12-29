# Tailscale on every homelab host, plus fixes for the upstream module.

{
  config,
  lib,
  ...
}:
let
  cfg = config.homelab.tailscale;
  ts = config.services.tailscale;
  nftables = config.networking.nftables.enable;
in
{
  options.homelab.tailscale = {
    exitNode = lib.mkEnableOption ''
      advertising this host as a Tailscale exit node. Approve it in the admin
      console (or with autoApprovers) before tailnet devices can use it
    '';
  };

  config = lib.mkIf config.homelab.enable (
    lib.mkMerge [
      {
        services.tailscale.enable = true;
        # The nftables firewall doesn't see Tailscale's own accepts, so it has to
        # allow the tailnet and Tailscale's WireGuard port itself.
        networking.firewall.trustedInterfaces = lib.mkIf nftables [ "tailscale0" ];
        services.tailscale.openFirewall = lib.mkIf nftables true;
      }

      (lib.mkIf cfg.exitNode {
        assertions = [
          {
            assertion = ts.enable;
            message = "homelab.tailscale.exitNode needs Tailscale (services.tailscale.enable)";
          }
        ];

        services.tailscale = {
          # Enables IP forwarding and loose reverse-path filtering
          useRoutingFeatures = "server";
          extraSetFlags = [ "--advertise-exit-node" ];
        };
      })

      (lib.mkIf (ts.enable && ts.extraSetFlags != [ ]) {
        systemd.services.tailscaled-set = {
          # Upstream only hangs this off tailscaled.service, so a switch that adds
          # it never starts it. A switch starts every active target, which picks up
          # new units wanted by multi-user.target.
          wantedBy = [ "multi-user.target" ];
          # Stay active so a switch re-applies changed flags
          serviceConfig.RemainAfterExit = true;
        };
      })
    ]
  );
}
