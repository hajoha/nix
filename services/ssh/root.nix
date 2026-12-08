{ pkgs, inputs, ... }:
{
  services.openssh = {
    enable = true;
    ports = [ 22 ];
    settings = {
      PasswordAuthentication = false;
      # also needed: NixOS defaults this to true, and it can still ask for the PAM password
      KbdInteractiveAuthentication = false;
      AllowUsers = [ "root" ]; # Allows all users by default. Can be [ "user1" "user2" ]
      UseDns = false;
      X11Forwarding = true;
      PermitRootLogin = "prohibit-password"; # "yes", "without-password", "prohibit-password", "forced-commands-only", "no"
    };
    openFirewall = true;
  };
  networking.firewall.allowedTCPPorts = [ 22 ];

}
