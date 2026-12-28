{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.homelab;

  # Keys allowed to ssh in as nionata and root.
  sshKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDJB+a0Ie/YzZyLI1skx7P1l5+IaDFD9nQMeSGBcfn9b nionata@Nicks-MacBook-Air.local"
  ];
in
{

  options.homelab = {
    enable = lib.mkEnableOption "Whether to enable homelab things";

    hostName = lib.mkOption {
      description = "The hostname of the lab device";
      type = lib.types.str;
      example = "homepi";
    };

    networkManager = lib.mkEnableOption ''
      NetworkManager instead of networkd + iwd. Desktop hosts want it, since
      GNOME manages Wi-Fi through it.
    '';
  };

  config = lib.mkIf cfg.enable {
    time.timeZone = "America/Los_Angeles";

    # --- Networking ---
    networking = {
      hostName = cfg.hostName;

      networkmanager.enable = cfg.networkManager;

      # Use networkd, unless NetworkManager runs instead
      useNetworkd = !cfg.networkManager;
      # Don't use legacy DHCP
      useDHCP = false;

      wireless.iwd = lib.mkIf (!cfg.networkManager) {
        enable = true;
        settings = {
          Settings = {
            AutoConnect = true;
          };
          Network = {
            EnableIPv6 = true;
          };
        };
      };
    };

    systemd.network = lib.mkIf (!cfg.networkManager) {
      enable = true;
      # We don't need to wait for all interfaces. The wired interface is likely down.
      wait-online.anyInterface = true;
      networks = {
        # Handle any plugged-in Ethernet cable
        "20-ethernet-dhcp" = {
          matchConfig.Name = "en*";
          networkConfig = {
            DHCP = "yes";
            # Fallback to link-local ipv4 or ipv6 when DHCP connection fails
            LinkLocalAddressing = "yes";
          };
        };
        # Handle the Wi-Fi connection once wpa_supplicant authenticates it
        "30-wifi-dhcp" = {
          matchConfig.Name = "wl*";
          networkConfig.DHCP = "yes";
          networkConfig.IgnoreCarrierLoss = "3s";
        };
      };
    };

    services.avahi = {
      enable = true;
      nssmdns4 = true; # Allows resolving other .local items over IPv4
      openFirewall = true; # Automatically opens UDP port 5353 in the NixOS firewall

      settings.publish = {
        disable-publishing = false;
        publish-addresses = true; # Broadcasts the machine's IP address
        publish-workstation = true; # Broadcasts a generic workstation service descriptor
      };
    };

    services.tailscale.enable = true;
    # The nftables firewall doesn't see Tailscale's own accepts, so it has to
    # allow the tailnet and Tailscale's WireGuard port itself.
    networking.firewall.trustedInterfaces = lib.mkIf config.networking.nftables.enable [ "tailscale0" ];
    services.tailscale.openFirewall = lib.mkIf config.networking.nftables.enable true;

    # --- Access & Security ---
    # Key-only ssh. Passwords still work at the console and for sudo.
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "prohibit-password";
      };
    };

    users.users = {
      nionata = {
        isNormalUser = true;
        # wheel enables ‘sudo’ for the user. networkmanager lets them edit
        # connections without an admin prompt.
        extraGroups = [ "wheel" ] ++ lib.optional cfg.networkManager "networkmanager";
        password = "password";
        openssh.authorizedKeys.keys = sshKeys;
      };
      root = {
        initialPassword = "changeme"; # set a password with ‘passwd’.
        openssh.authorizedKeys.keys = sshKeys;
      };
    };

    # You can use https://search.nixos.org/ to find more packages (and options).
    environment.systemPackages = with pkgs; [
      vim
      htop
      tree
      tmux
      homed
    ];
  };
}
