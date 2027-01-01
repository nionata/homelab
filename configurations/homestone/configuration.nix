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

  # Account for the household, logged in at boot like a wall panel. The empty
  # password lets anyone at the machine log in or unlock it without typing one.
  # It isn't in wheel, so it can't sudo, and ssh only takes keys.
  users.users.home = {
    isNormalUser = true;
    description = "Home";
    hashedPassword = "";
  };
  services.displayManager.autoLogin = {
    enable = true;
    user = "home";
  };

  # Integrations for this home's devices. Each one is then set up in the UI.
  services.home-assistant.extraComponents = [
    # Doorbells and cameras, through Ring's cloud
    "ring"
  ];

  # The NixOS release this machine was installed with. Never change it, even
  # when upgrading. See `man configuration.nix`.
  system.stateVersion = "26.11";
}
