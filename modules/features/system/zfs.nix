# Declarative ZFS dataset and volume management.
#
# `mine.zfs.datasets` / `mine.zfs.volumes` declare a dataset or zvol by pool,
# name and zfs properties (plus mountpoint/ownership and snapshot policy).
# Each declaration generates a oneshot systemd unit that creates the dataset
# if missing and re-applies the declared properties on every boot. Any
# failing `zfs` command fails the unit: convergence failures are loud, never
# silent. Datasets are only ever created, never destroyed.
#
# Division of labor with disko: disko remains the install-time source of
# truth for datasets needed during installation (`nix`, persist, …). With
# `mine.zfs.importDisko` (default) those declarations are pulled in here so
# their properties also converge after install. Application datasets are
# declared only here — not in the disko config — which makes them survive
# reinstalls: disko lays down the install-critical datasets, and the first
# boot of this module creates everything else with its declared properties
# before any consumer starts.
#
# Subsumes the `services.zfs` (autoSnapshot/autoScrub) wiring that used to
# live in `modules/nixos/system-programs.nix`.
_: {
  flake.modules.nixos.zfs =
    {
      config,
      lib,
      utils,
      ...
    }:
    let
      cfg = config.mine.zfs;

      # Properties that can only be set at creation time (zfsprops(7)).
      # They are applied via `zfs create -o` and excluded from the `zfs set`
      # convergence pass, which would otherwise fail on existing datasets.
      createOnlyProperties = [
        "casesensitivity"
        "encryption"
        "keyformat"
        "normalization"
        "utf8only"
        "volblocksize"
      ];

      # Properties owned by dedicated module options; setting them directly
      # would create two writers for one property (the disko-zfs #16 class of
      # bug). Only enforced on user declarations — disko imports legitimately
      # declare mountpoint and com.sun:auto-snapshot.
      ownedProperties = [
        "com.sun:auto-snapshot"
        "mountpoint"
      ];

      # Shared option definitions for datasets and volumes (no `mount`:
      # volumes have no mountpoint).
      sharedDatasetOptions = {
        properties = lib.mkOption {
          type = lib.types.attrsOf (lib.types.either lib.types.int lib.types.str);
          default = { };
          description = ''
            zfs(7) properties for this dataset, e.g. `recordsize = "1M";`.
            `mountpoint` and `com.sun:auto-snapshot` are owned by the
            dedicated module options; create-only properties (encryption,
            normalization, …) are rejected here.
          '';
        };

        autoSnapshot.enable = lib.mkOption {
          type = lib.types.nullOr lib.types.bool;
          default = null;
          description = ''
            Sets `com.sun:auto-snapshot` on this dataset: `true` opts it into
            `services.zfs.autoSnapshot` runs, `false` hard-disables snapshots
            even when inherited from the pool root. The default (`null`)
            leaves the property untouched.
          '';
        };

        sanoid.useTemplate = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = ''
            sanoid templates to apply to this dataset, merged into
            `services.sanoid.datasets`. For knobs beyond `useTemplate` and
            `recursive`, set `services.sanoid.datasets.<name>` directly.
          '';
        };

        sanoid.recursive = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether sanoid snapshots this dataset recursively.";
        };

        binds = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                user = lib.mkOption {
                  type = lib.types.nullOr lib.types.str;
                  default = null;
                  description = "Owner of the bound directories (source and target).";
                };
                group = lib.mkOption {
                  type = lib.types.nullOr lib.types.str;
                  default = null;
                  description = "Group of the bound directories (source and target).";
                };
                mode = lib.mkOption {
                  type = lib.types.str;
                  default = "0755";
                  description = "Mode of the bound directories (source and target).";
                };
              };
            }
          );
          default = { };
          description = ''
            Impermanence-style binds backed by this dataset: each key is the
            target path in the live filesystem, sourced from
            `<dataset mountpoint>/<target path>` (the mirror rule). Binds
            are stage-2 only — ordered after the dataset's create/apply unit
            and its mount via `x-systemd` — so datasets carrying binds are
            created lazily at `nixos-rebuild switch`/boot time and must not
            be `neededForBoot` (they cannot back impermanence persistence
            roots, which need initrd mounts; use an impermanence persistence
            root for those instead).
          '';
        };
      };

      datasetSubmodule = {
        options = {
          mount = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = ''
                Whether this dataset should be mounted. When false the
                dataset gets `mountpoint=none` and is a pure container
                (e.g. `znix/apps`). No `fileSystems` entry is generated.
              '';
            };
            path = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = ''
                Absolute mountpoint. Defaults to `/<dataset path>` (e.g.
                dataset `znix/apps/immich` mounts at `/apps/immich`).
              '';
            };
            owner = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Owner of the mountpoint directory (via tmpfiles).";
            };
            group = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Group of the mountpoint directory (via tmpfiles).";
            };
            mode = lib.mkOption {
              type = lib.types.str;
              default = "0755";
              description = "Mode of the mountpoint directory (via tmpfiles).";
            };
            neededForBoot = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Whether the mount is needed during stage 2 boot.";
            };
          };

          binds = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule {
                options = {
                  user = lib.mkOption {
                    type = lib.types.nullOr lib.types.str;
                    default = null;
                    description = "Owner of the bound directories (source and target).";
                  };
                  group = lib.mkOption {
                    type = lib.types.nullOr lib.types.str;
                    default = null;
                    description = "Group of the bound directories (source and target).";
                  };
                  mode = lib.mkOption {
                    type = lib.types.str;
                    default = "0755";
                    description = "Mode of the bound directories (source and target).";
                  };
                };
              }
            );
            default = { };
            description = ''
              Impermanence-style binds backed by this dataset: each key is
              the target path in the live filesystem, sourced from
              `<dataset mountpoint>/<target path>` (the mirror rule). Binds
              are stage-2 only — ordered after the dataset's create/apply
              unit and its mount via `x-systemd` — so datasets carrying
              binds are created lazily at `nixos-rebuild switch`/boot time
              and must not be `neededForBoot` (they cannot back
              impermanence persistence roots, which need initrd mounts; use
              an impermanence persistence root for those instead).
            '';
          };
        }
        // sharedDatasetOptions;
      };

      volumeSubmodule = {
        options = {
          size = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "zvol size (e.g. `\"500G\"`). Required to create the volume.";
          };
        }
        // sharedDatasetOptions;
      };

      # Split "pool/a/b" into { pool = "pool"; path = "a/b"; }.
      splitDataset =
        name:
        let
          parts = lib.splitString "/" name;
        in
        {
          pool = lib.head parts;
          path = lib.concatStringsSep "/" (lib.tail parts);
        };

      # Normalize a declaration (user submodule config, or a bare attrset
      # imported from the disko configuration) into the shape the generated
      # units need.
      normalize =
        name: declared:
        let
          inherit (splitDataset name) pool path;
          fullName = if path == "" then pool else "${pool}/${path}";
          mount = {
            enable = declared.mount.enable or false;
            path = if (declared.mount.path or null) == null then "/${path}" else declared.mount.path;
            owner = declared.mount.owner or null;
            group = declared.mount.group or null;
            mode = declared.mount.mode or "0755";
            neededForBoot = declared.mount.neededForBoot or false;
          };
          # systemd owns all mounting (via `fileSystems` mount units), so the
          # `mountpoint` property is pinned to `none` for user datasets: zfs
          # never mounts them, `zfs mount -a` cannot race the mount units,
          # and `zfs set mountpoint` on existing datasets is never needed.
          # Imports (mount.enable absent) pass their disko properties
          # through untouched — mountpoint stays `none`/inherited there too,
          # because disko already generated the `fileSystems` entries.
          mountpointProperty =
            if (declared.mount.enable or null) == null then { } else { mountpoint = "none"; };
          # Snapshot property: only injected when explicitly requested. Left
          # untouched by default so imported disko declarations keep their
          # own `com.sun:auto-snapshot` semantics.
          snapshotProperty =
            if (declared.autoSnapshot.enable or null) == null then
              { }
            else
              { "com.sun:auto-snapshot" = if declared.autoSnapshot.enable then "true" else "false"; };
          properties = lib.recursiveUpdate (lib.recursiveUpdate (declared.properties or { }
          ) mountpointProperty) snapshotProperty;
        in
        {
          inherit
            fullName
            pool
            mount
            properties
            ;
          inherit path;
          isVolume = (declared.type or "dataset") == "volume";
          size = declared.size or null;
          sanoid = {
            useTemplate = declared.sanoid.useTemplate or [ ];
            recursive = declared.sanoid.recursive or false;
          };
          binds = declared.binds or { };
          autoSnapshot = {
            enable = declared.autoSnapshot.enable or null;
          };
          # Properties applied on an existing dataset/volume. Create-only
          # properties are applied at creation and then left alone, and
          # `mountpoint` is never converged: systemd owns mounting, and
          # setting the property on existing datasets would make
          # `zfs mount -a` race the mount units (nixpkgs#212762).
          settableProperties = lib.filterAttrs (
            n: _: !(lib.elem n (createOnlyProperties ++ [ "mountpoint" ]))
          ) properties;
        };

      # Service name for a dataset/volume, escaped per systemd unit rules.
      unitName = fullName: "zfs-dataset-${utils.escapeSystemdPath fullName}";

      # The create/apply script for one dataset or volume. Creation
      # properties are passed to `zfs create -o`; on existing datasets the
      # settable properties are re-applied with `zfs set` (idempotent
      # convergence). The dataset is created with `mountpoint=none`, so zfs
      # never mounts it and the systemd mount unit (not zfs) owns the
      # mount; the `zfs unmount` below is only a safety net for imports
      # whose disko properties carry a native mountpoint.
      applyScript =
        normalized:
        let
          zfs = "${config.boot.zfs.package}/bin/zfs";
          inherit (normalized)
            fullName
            isVolume
            properties
            settableProperties
            size
            ;
          listType = if isVolume then "volume" else "filesystem";
          createArgs = lib.concatStringsSep " " (
            lib.mapAttrsToList (n: v: "-o ${n}=${lib.escapeShellArg (toString v)}") properties
          );
          setCommands =
            let
              commands = lib.concatStrings (
                lib.mapAttrsToList (
                  n: v: "${zfs} set ${n}=${lib.escapeShellArg (toString v)} ${lib.escapeShellArg fullName}\n"
                ) settableProperties
              );
            in
            # An empty `else` branch is a bash syntax error; emit an explicit
            # no-op when every declared property is create-only or absent.
            if settableProperties == { } then
              ''
                echo "${fullName} already exists; nothing to converge"
              ''
            else
              commands;
          createCommand =
            if isVolume then
              if size == null then
                ''
                  echo "error: zvol ${fullName} does not exist and no size is declared" >&2
                  echo "       add mine.zfs.volumes.\"${fullName}\".size" >&2
                  exit 1
                ''
              else
                ''
                  ${zfs} create -p ${createArgs} -V ${lib.escapeShellArg size} ${lib.escapeShellArg fullName}
                ''
            else
              ''
                ${zfs} create -p ${createArgs} ${lib.escapeShellArg fullName}
                # Let the systemd mount unit own the mount instead of zfs.
                ${zfs} unmount ${lib.escapeShellArg fullName} 2>/dev/null || true
              '';
        in
        ''
          set -euo pipefail
          if ! ${zfs} list -H -t ${listType} -o name ${lib.escapeShellArg fullName} >/dev/null 2>&1; then
            echo "creating ZFS ${if isVolume then "volume" else "dataset"} ${fullName}"
            ${createCommand}
          else
            ${setCommands}
          fi
        '';

      mkUnit = normalized: {
        name = unitName normalized.fullName;
        value = {
          description = "Ensure ZFS ${
            if normalized.isVolume then "volume" else "dataset"
          } ${normalized.fullName} exists with declared properties";
          unitConfig.DefaultDependencies = false;
          requiredBy = [ "local-fs-pre.target" ];
          # `wantedBy` makes the unit explicitly enabled, which is what makes
          # switch-to-configuration start (new datasets) or restart (changed
          # properties) it on `nixos-rebuild switch` — an already-active
          # target's `Requires=` does not pull in units after that target has
          # been reached. At boot the `Requires=` from `local-fs-pre.target`
          # still starts the unit early; the multi-user want is a no-op for
          # an already-active oneshot (`RemainAfterExit`).
          wantedBy = [ "multi-user.target" ];
          before = [
            "local-fs-pre.target"
            "zfs-mount.service"
          ];
          after = [
            "zfs-import.target"
            "zfs-import-${normalized.pool}.service"
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = applyScript normalized;
        };
      };

      # All datasets/volumes to converge, keyed by full name: user
      # declarations win over (optional) imports of the disko configuration.
      importedDatasets =
        let
          hasDisko = (config.disko or { }) ? devices;
        in
        lib.optionals (cfg.importDisko && hasDisko) (
          lib.concatMap (
            pool:
            # Pool root: disko injects `datasets.__root` with the
            # `rootFsOptions`; the pool dataset is named after the pool.
            # disko keeps owning the `fileSystems` entries for its own
            # datasets — imports only contribute properties.
            [ (normalize pool.name { properties = pool.rootFsOptions; }) ]
            ++ lib.mapAttrsToList (
              datasetName: dataset:
              let
                fullName = "${pool.name}/${datasetName}";
                # `mountpoint` is deliberately NOT folded in from disko's
                # separate `mountpoint` field: mounting is owned by systemd
                # (disko's generated `fileSystems` entries), so converging
                # the property would only feed the zfs-mount race.
                properties = dataset.options or { };
              in
              if dataset.type == "zfs_volume" then
                normalize fullName {
                  type = "volume";
                  inherit properties;
                  size = dataset.size or null;
                }
              else
                normalize fullName { inherit properties; }
            ) (lib.filterAttrs (n: _: n != "__root") pool.datasets)
          ) (lib.attrValues config.disko.devices.zpool)
        );

      userDatasets = lib.mapAttrsToList (name: d: normalize name d) cfg.datasets;
      userVolumes = lib.mapAttrsToList (name: v: normalize name (v // { type = "volume"; })) cfg.volumes;

      allDatasets = builtins.foldl' (acc: x: acc // { ${x.fullName} = x; }) { } (
        importedDatasets ++ userDatasets ++ userVolumes
      );

      mountableDatasets = lib.filter (d: d.mount.enable) (lib.attrValues allDatasets);

      sanoidDatasets = lib.filter (d: d.sanoid.useTemplate != [ ] || d.sanoid.recursive) (
        lib.attrValues allDatasets
      );

      # Pools that carry user-declared datasets/volumes. Pools that are
      # already root filesystems (imported via `fileSystems` by disko or
      # hardware-configuration) must not go into `boot.zfs.extraPools`.
      userPools = lib.unique (map (d: d.pool) (userDatasets ++ userVolumes));
      rootPools = lib.unique (
        map (fs: lib.head (lib.splitString "/" fs.device)) (
          lib.filter (fs: fs.fsType == "zfs") (lib.attrValues config.fileSystems)
        )
      );
      extraPools = lib.filter (pool: !(lib.elem pool rootPools)) userPools;

      # Create-only / owned property checks apply to the *raw* user
      # declarations: the normalized set legitimately carries
      # `mountpoint`/`com.sun:auto-snapshot` injected by this module, and
      # disko imports legitimately declare them. Only user-declared
      # `properties` must respect module ownership.
      rawUserDecls = lib.mapAttrsToList (
        name: decl:
        let
          inherit (splitDataset name) pool path;
        in
        {
          fullName = if path == "" then pool else "${pool}/${path}";
          inherit (decl) properties;
        }
      ) (cfg.datasets // cfg.volumes);

      userPropertyChecks = lib.concatMap (
        d:
        map (property: {
          assertion = !(lib.elem property createOnlyProperties);
          message = "mine.zfs: `${property}` on ${d.fullName} is a create-only property and cannot be declared in `properties`";
        }) (lib.filter (property: lib.elem property createOnlyProperties) (lib.attrNames d.properties))
        ++ map (property: {
          assertion = !(lib.elem property ownedProperties);
          message = "mine.zfs: `${property}` on ${d.fullName} is owned by a dedicated module option and must not be set in `properties`";
        }) (lib.filter (property: lib.elem property ownedProperties) (lib.attrNames d.properties))
      ) rawUserDecls;

      # Binds are stage-2 constructs: they need the dataset mounted in
      # stage 2 (mount.enable) and cannot live on neededForBoot datasets,
      # whose mounts are initrd-only.
      bindChecks = lib.concatMap (
        d:
        lib.optionals (d.binds != { }) [
          {
            assertion = d.mount.enable;
            message = "mine.zfs: dataset ${d.fullName} declares binds but has mount.enable = false — binds require the dataset to be mounted";
          }
          {
            assertion = !d.mount.neededForBoot;
            message = "mine.zfs: dataset ${d.fullName} declares binds but is neededForBoot — binds are stage-2 only; neededForBoot datasets are mounted by the initrd and cannot back binds";
          }
        ]
      ) (lib.attrValues allDatasets);

      datasetNameChecks = map (d: {
        assertion = d.path != "";
        message = "mine.zfs: dataset name `${d.fullName}` must include the pool and at least one path component (e.g. \"${d.pool}/name\")";
      }) userDatasets;

      # Names of datasets declared in the disko configuration (pool root
      # included). Independent of `importDisko`: the install-time creation
      # guarantee matters regardless of whether the module also converges
      # the properties.
      diskoDatasetNames =
        if (config.disko or { }) ? devices then
          builtins.foldl' (
            acc: pool:
            acc
            // builtins.listToAttrs (
              map (n: {
                name = if n == "__root" then pool.name else "${pool.name}/${n}";
                value = true;
              }) (builtins.attrNames pool.datasets)
            )
          ) { } (lib.attrValues config.disko.devices.zpool)
        else
          { };

      # `neededForBoot` datasets are mounted by the initrd, before any
      # stage-2 creation unit can run, so they must be created at install
      # time — i.e. declared in disko. A module-only declaration would make
      # the first boot fail in the initrd.
      neededForBootWarnings =
        map
          (d: ''
            mine.zfs: dataset ${d.fullName} is neededForBoot (it backs an impermanence persistence root) but is not declared in the disko configuration; the initrd mounts neededForBoot datasets before any stage-2 creation unit can run, so the first boot would fail — declare it in disko instead
          '')
          (
            lib.filter (d: d.mount.neededForBoot && !(diskoDatasetNames ? ${d.fullName})) (
              lib.attrValues allDatasets
            )
          );

      snapshotSanoidWarnings =
        map
          (
            d:
            "mine.zfs: ${d.fullName} has both autoSnapshot and sanoid configuration; `com.sun:auto-snapshot` only affects services.zfs.autoSnapshot, sanoid ignores it"
          )
          (
            lib.filter (d: d.sanoid.useTemplate != [ ] && d.autoSnapshot.enable == true) (
              userDatasets ++ userVolumes
            )
          );
    in
    {
      options.mine.zfs = {
        importDisko = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Import datasets (and pool-root properties) declared in the disko
            configuration into this module's convergence set. disko keeps
            owning install-time creation and the `fileSystems` entries; this
            only makes the declared properties converge after install.
          '';
        };

        datasets = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule datasetSubmodule);
          default = { };
          description = ''
            ZFS datasets to declare, keyed by full dataset name including the
            pool, e.g. `"znix/apps/immich"`. The pool is the first path
            component.
          '';
          example = lib.literalExpression ''
            {
              "znix/apps/immich" = {
                properties.recordsize = "1M";
                mount.owner = "immich";
                autoSnapshot.enable = true;
              };
            }
          '';
        };

        volumes = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule volumeSubmodule);
          default = { };
          description = ''
            ZFS volumes (zvols) to declare, keyed by full volume name
            including the pool, e.g. `"znix/vms/win10"`.
          '';
        };

        autoSnapshot = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = ''
              Run `services.zfs.autoSnapshot` (the zfs-auto-snapshot script).
              Applies to every dataset that carries the
              `com.sun:auto-snapshot=true` property.
            '';
          };
          flags = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Flags for zfs-auto-snapshot; null leaves the upstream default.";
          };
          frequent = lib.mkOption {
            type = lib.types.nullOr lib.types.int;
            default = null;
            description = "Number of frequent snapshots to keep; null leaves the upstream default.";
          };
          hourly = lib.mkOption {
            type = lib.types.nullOr lib.types.int;
            default = null;
            description = "Number of hourly snapshots to keep; null leaves the upstream default.";
          };
          daily = lib.mkOption {
            type = lib.types.nullOr lib.types.int;
            default = null;
            description = "Number of daily snapshots to keep; null leaves the upstream default.";
          };
          weekly = lib.mkOption {
            type = lib.types.nullOr lib.types.int;
            default = null;
            description = "Number of weekly snapshots to keep; null leaves the upstream default.";
          };
          monthly = lib.mkOption {
            type = lib.types.nullOr lib.types.int;
            default = null;
            description = "Number of monthly snapshots to keep; null leaves the upstream default.";
          };
        };

        autoScrub.enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Periodically scrub ZFS pools.";
        };
      };

      config = lib.mkMerge [
        # Subsumed from `modules/nixos/system-programs.nix`, where it did
        # not belong. Defaults match the previous wiring (autoSnapshot +
        # autoScrub on, upstream retention defaults). Gated like the old
        # wiring, on `boot.zfs.enabled`.
        (lib.mkIf config.boot.zfs.enabled {
          services.zfs = {
            autoSnapshot = lib.mkIf cfg.autoSnapshot.enable {
              enable = true;
              flags = lib.mkIf (cfg.autoSnapshot.flags != null) cfg.autoSnapshot.flags;
              frequent = lib.mkIf (cfg.autoSnapshot.frequent != null) cfg.autoSnapshot.frequent;
              hourly = lib.mkIf (cfg.autoSnapshot.hourly != null) cfg.autoSnapshot.hourly;
              daily = lib.mkIf (cfg.autoSnapshot.daily != null) cfg.autoSnapshot.daily;
              weekly = lib.mkIf (cfg.autoSnapshot.weekly != null) cfg.autoSnapshot.weekly;
              monthly = lib.mkIf (cfg.autoSnapshot.monthly != null) cfg.autoSnapshot.monthly;
            };
            autoScrub.enable = lib.mkDefault cfg.autoScrub.enable;
          };
        })

        # Dataset/volume machinery is deliberately NOT gated on
        # `boot.zfs.enabled`: that option depends on `fileSystems`
        # containing ZFS mounts, and this block contributes ZFS
        # `fileSystems` entries itself, which would recurse.
        # Gated on `allDatasets` (not just the user declarations) so that
        # `importDisko` also converges disko-declared datasets on hosts
        # that declare nothing here.
        (lib.mkIf (allDatasets != { }) {
          systemd.services = lib.listToAttrs (map mkUnit (lib.attrValues allDatasets));

          # Dataset mounts (one per mountable dataset) followed by
          # impermanence-style binds (one per declared target, sourced from
          # `<dataset mountpoint>/<target>` and ordered after the dataset's
          # create/apply unit and its mount). Binds are stage-2 only —
          # datasets carrying them are created lazily at switch/boot.
          fileSystems = lib.listToAttrs (
            map (
              d:
              lib.nameValuePair d.mount.path (
                {
                  device = d.fullName;
                  fsType = "zfs";
                  # Stage-2 create-before-mount ordering applies only to
                  # datasets mounted in stage 2. `neededForBoot` datasets
                  # are mounted by the initrd (`x-initrd.mount`) before any
                  # stage-2 unit exists — the x-systemd options would
                  # reference a non-existent unit there and break the
                  # initrd mount. Such datasets must be created at install
                  # time (declared in disko) instead; a warning below
                  # enforces that pairing.
                  options =
                    lib.optionals (!d.mount.neededForBoot) [
                      "x-systemd.requires=${unitName d.fullName}.service"
                      "x-systemd.after=${unitName d.fullName}.service"
                    ]
                    ++ [ "zfsutil" ];
                }
                // lib.optionalAttrs d.mount.neededForBoot {
                  neededForBoot = true;
                }
              )
            ) mountableDatasets
            ++ lib.concatMap (
              d:
              lib.mapAttrsToList (
                target: _b:
                lib.nameValuePair target {
                  device = "${d.mount.path}${target}";
                  fsType = "none";
                  options = [
                    "bind"
                    "x-systemd.requiresMountsFor=${d.mount.path}"
                    "x-systemd.after=${unitName d.fullName}.service"
                  ];
                }
              ) d.binds
            ) (lib.filter (d: d.binds != { }) (lib.attrValues allDatasets))
          );

          systemd.tmpfiles.rules =
            map (
              d:
              "d ${d.mount.path} ${d.mount.mode} ${if d.mount.owner == null then "-" else d.mount.owner} ${
                if d.mount.group == null then "-" else d.mount.group
              } - -"
            ) mountableDatasets
            ++ lib.concatMap (
              d:
              lib.concatMap (
                bind:
                let
                  target = bind.name;
                  b = bind.value;
                in
                [
                  # Source directory (on the dataset) and target directory,
                  # both permissioned like impermanence's create-directories.
                  "d ${d.mount.path}${target} ${b.mode} ${if b.user == null then "-" else b.user} ${
                    if b.group == null then "-" else b.group
                  } - -"
                  "d ${target} ${b.mode} ${if b.user == null then "-" else b.user} ${
                    if b.group == null then "-" else b.group
                  } - -"
                ]
              ) (lib.attrsToList d.binds)
            ) (lib.filter (d: d.binds != { }) (lib.attrValues allDatasets));

          boot.zfs.extraPools = extraPools;

          services.sanoid = lib.mkIf (sanoidDatasets != [ ]) {
            enable = true;
            datasets = lib.listToAttrs (
              map (
                d:
                lib.nameValuePair d.fullName {
                  useTemplate = d.sanoid.useTemplate;
                  recursive = d.sanoid.recursive;
                }
              ) sanoidDatasets
            );
          };
        })

        {
          assertions = userPropertyChecks ++ datasetNameChecks ++ bindChecks;
          warnings = snapshotSanoidWarnings ++ neededForBootWarnings;
        }
      ];
    };
}
