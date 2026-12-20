{ inputs }:
{
  config,
  lib,
  ...
}:
{
  imports = [ inputs.impermanence.nixosModules.impermanence ];

  config = {
    environment = {
      sessionVariables.NIX_INDEX_DATABASE = "/var/cache/nix-index/";
      persistence."/persist/monolith" = {
        hideMounts = true;
        directories = [
          # Persist the canonical nixos config file location
          "/etc/nixos"
          # Persist ssh host keys
          "/etc/ssh"
          # Persist ad-hoc NetworkManager config
          "/etc/NetworkManager/system-connections"
          "/var/lib/nixos"
          "/var/log"
          "/var/lib"
          "/var/cache/nix-index"
          "/root"
        ]
        ++ lib.mapAttrsToList (_name: u: {
          # Persist user home directories
          directory = "/home/${u.username}";
          user = u.username;
          group = "users";
          mode = "0700";
        }) (lib.filterAttrs (_: u: !u.isSystemUser) config.mine.users);
        files = [ "/etc/machine-id" ];
      };
    };
  };
}
