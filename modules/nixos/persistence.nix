{ inputs }:
{
  config,
  lib,
  ...
}:
{
  imports = [ inputs.impermanence.nixosModules.impermanence ];

  config = {
    environment.sessionVariables.NIX_INDEX_DATABASE = "/var/cache/nix-index/";

    environment.persistence = lib.mkMerge (
      [
        {
          # Blanket root for system state without its own dataset. User home
          # directories live in their own per-user roots below.
          "/persist/monolith" = {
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
            ];
            files = [ "/etc/machine-id" ];
          };
        }
      ]
      ++ lib.mapAttrsToList (_name: u: {
        # Per-user blanket root backing the home directory.
        "/persist/users/${u.username}/monolith" = {
          hideMounts = true;
          directories = [
            {
              directory = "/home/${u.username}";
              user = u.username;
              group = "users";
              mode = "0700";
            }
          ];
        };
      }) (lib.filterAttrs (_: u: !u.isSystemUser) config.mine.users)
    );
  };
}
