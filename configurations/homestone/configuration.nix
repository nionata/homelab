# Configuration for a MacBook Pro 11,4 (Mid 2015, 15") run as a server with a desktop

{
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
  ];

  homelab = {
    enable = true;
    hostName = "homestone";
    macbookPro = true;
    desktop = true;
    homeAssistant.enable = true;
    # TODO: Remove once the new battery is calibrated, which needs full charges.
    batteryChargeLimit.enable = false;
  };

  time.timeZone = "America/New_York";

  # The NixOS release this machine was installed with. Never change it, even
  # when upgrading. See `man configuration.nix`.
  system.stateVersion = "26.11";
}
