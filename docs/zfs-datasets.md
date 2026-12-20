# ZFS datasets & impermanence — architectural pattern

This document defines how ZFS datasets and the impermanence module integrate
across the fleet. The concrete per-host inventory lives in each leaf's
`docs/zfs-datasets.md` (see `personal/docs/zfs-datasets.md`); this file is the
pattern those inventories follow. The implementation is
`modules/features/system/zfs.nix` (`mine.zfs.*`) plus
`modules/nixos/persistence.nix`.

## The mirror rule

All impermanence-backed datasets live under the pool's `persist` subtree,
mounted under `/persist`, with **the filesystem path mirroring the ZFS dataset
name**:

```
dataset      znix/persist/<X>          (pool `znix` on every host)
mountpoint   /persist/<X>
impermanence environment.persistence."/persist/<X>"
```

A bind for target path `P` declared in the persistence root `/persist/<X>`
sources from `/persist/<X>/P`. Example: user `mvilladsen`'s Steam data lives in
dataset `znix/persist/users/mvilladsen/apps/steam`, mounted at
`/persist/users/mvilladsen/apps/steam`; the persistence block for that root
binds `/home/mvilladsen/.local/share/Steam` from
`/persist/users/mvilladsen/apps/steam/home/mvilladsen/.local/share/Steam`. The
on-disk layout under a dataset always mirrors the root-filesystem layout of
what it backs.

The schema is **owner-first**, decoupled from mountpoints:

```
<pool>/
├── nix                              # nix store — direct mount at /nix
└── persist/                         # container: everything impermanence-backed
    ├── monolith/                    # blanket for state without its own dataset
    │   └── home/                    # blanket home content (shrinks as users
    │                                #   and apps carve out their own data)
    ├── users/                       # container: per-user hierarchies
    │   └── <user>/
    │       ├── monolith/            # per-user blanket (backs the home dir)
    │       └── apps/<app>/          # per-user app datasets (steam, dropbox, …)
    └── apps/<app>/                  # system-service app datasets (jellyfin, vm, …)
```

Rules:

- **Containers are implicit.** Parent datasets are created by the module's
  `zfs create -p` and inherit `mountpoint=none` from the pool root. Do not
  declare them; there is nothing to configure on them.
- **`monolith` datasets are the fallback**, not the goal: anything that is a
  real policy unit (per-app tuning, rollback granularity, replication scope)
  gets its own dataset and persistence root. Everything else stays in the
  blanket.
- **Other dataset "types" beyond `monolith` and `apps` are expected** — the
  subtree is open-ended; the mirror rule is the only invariant.
- The `nix` store sits outside `persist/`: it is mounted directly, not
  impermanence-bound, and is reproducible from the flake (no snapshots, no
  replication).

## Mounting convention

- Every dataset is created with `mountpoint=none` and is mounted by systemd
  `fileSystems` mount units. zfs never mounts anything (`zfs mount -a` cannot
  race the mount units), and the `mountpoint` property is **never converged
  after creation** — it is applied only at `zfs create` time. Changing where a
  dataset mounts means changing the `fileSystems` entry, not the property.
- Dataset creation/apply units (`zfs-dataset-*`) run oneshot before
  `local-fs-pre.target` and are `wantedBy multi-user.target`, so newly
  declared datasets are created at `nixos-rebuild switch` time, not just boot.
- Mountpoint changes to existing datasets land via `nixos-rebuild boot` +
  **reboot**, never `switch`: switch-to-configuration would unmount the live
  tree from under running services.

### `neededForBoot` datasets (impermanence persistence roots)

Impermanence requires the backing filesystem of **every** persistence root to
be `neededForBoot` (unconditional assertion in the module). Since
`neededForBoot` moves a dataset's mount into the initrd, impermanence-backed
(monolith) datasets have two extra rules the wave-2 migration learned the
hard way:

- **neededForBoot datasets must be declared in disko.** `neededForBoot` moves
  the mount out of stage 2 into the initrd (`x-initrd.mount`), and the initrd
  mounts it *before any stage-2 creation unit can run*. A dataset that only
  exists because a `zfs-dataset-*` service would create it makes the first
  boot fail in the initrd. Install-time creation (disko) is the guarantee;
  the module warns when a `neededForBoot` dataset is missing from the disko
  configuration.
- **neededForBoot mounts carry no stage-2 ordering options.** The module's
  `x-systemd.requires/after=zfs-dataset-*` options are stage-2-only ordering;
  `fstab-generator` applies them to the initrd unit too, where the referenced
  service does not exist — breaking (or disabling) the initrd mount. The
  module omits them for `neededForBoot` datasets; disko-declared datasets
  never had them.

These rules apply **only to impermanence persistence roots** — monolith
datasets, which are genuinely boot-adjacent (they back `/etc`, `/var`, user
homes). Per-app datasets take a different path entirely:

### Two-tier bind rule

- **Monolith roots → impermanence.** `environment.persistence."<root>"` on a
  `neededForBoot`, disko-declared dataset. Install-time creation, initrd
  mounts. Use for anything the boot path may depend on and for blanket
  state (`/persist/monolith`, `/persist/users/<user>/monolith`).
- **Per-app roots → `mine.zfs` binds.** `binds."<target>"` on a
  module-declared, lazily-created dataset — stage-2 only, ordered
  create → mount → bind, no `neededForBoot`, no disko involvement. Use for
  application and user-payload datasets (steam, dropbox, jellyfin, vm
  images): they are policy units, not boot dependencies, and their natural
  lifecycle is "declared in the feature, created at switch".

## Impermanence integration

Impermanence supports any number of independent persistence roots
(`environment.persistence."<path>"`). Under the two-tier rule it is used
exactly for monolith roots:

1. **System monolith** — `environment.persistence."/persist/monolith"` for
   system state (`/etc`, `/var`, `/root`, …).
2. **Per-user monolith** — `"/persist/users/<user>/monolith"` backing
   `/home/<user>`.

Per-app roots are **not** impermanence roots: they are `mine.zfs` binds
(see the two-tier rule above) — e.g. the jellyfin dataset binds
`/var/lib/jellyfin` and `/var/lib/media` from
`/persist/apps/jellyfin/var/lib/{jellyfin,media}` without impermanence
involvement.

Nesting works without any coordination. Impermanence generates bare bind
mounts (`type=none, options=bind, before=local-fs.target,
DefaultDependencies=false`) with no explicit dependencies, and systemd fills
in the graph implicitly (`systemd.mount(5)`, *Implicit Dependencies*):

> If a mount unit is beneath another mount unit in the file system hierarchy,
> both a requirement dependency and an ordering dependency between both units
> are created automatically.

This applies to **both** the target (`Where=`) and the source (`What=`) path
of every mount unit. Consequences, all free of charge:

- A bind's source under a dataset mount gets `Requires+After` that dataset's
  mount unit (backing ordered before bind).
- A bind whose target is a subdirectory of another bind (e.g.
  `/var/lib/jellyfin` over the `/var/lib` bind) gets `Requires+After` the
  parent bind — it layers on top deterministically.
- Failure isolation follows the same graph: if an app dataset fails to mount,
  only its binds fail; the monolithic roots still boot.

These implicit dependencies survive `DefaultDependencies=no`.

### The stale-shadow trap (operational rule)

When a per-app root takes over paths previously persisted in a monolithic
dataset, the old copies remain on the monolith's disk. While a per-app bind is
mounted it shadows them, but if the bind ever fails, the service silently sees
the **stale pre-migration data**. Therefore: after migrating data into a new
dataset and switching, **purge the old copies from the monolith — via the
backing path (`/persist/<monolith>/…`), never via the shadowed bind target**,
or you delete the new dataset's content through the bind.

#### Propagation shadows the backing path too

Binds of dataset subpaths can share a Linux mount **propagation peer group**
with the dataset's own mount (a bind may join the peer group of its source
mount; visible as identical `shared:<n>` tags in `/proc/self/mountinfo`). This
was observed live for the two-tier `/home` scheme: the impermanence bind
`/home/mvilladsen` and the user-monolith dataset mount are both `shared:11`, so
any mount created under `/home` propagates to the corresponding subpath under
the dataset mount. Mounting the Steam bind at
`/home/mvilladsen/.local/share/Steam` also mounts the Steam dataset, unbidden,
at `/persist/users/mvilladsen/monolith/home/mvilladsen/.local/share/Steam`,
with the identical fsroot. (Not every bind behaves this way on every boot —
the `/var/lib` bind sat in its own peer group — so the rule is: *verify, never
assume*.)

Consequences:

- The monolith backing path is shadowed **whenever the per-app bind is
  mounted**; the shadow vanishes and reappears with it. Purging "via the
  backing path" is impossible while the bind is up — an `rm -rf` through it
  hits the app dataset's **live** content (this destroyed the freshly cloned
  Dropbox tree during the wave-3 migration; the intact stale copy on the
  monolith was the reflink restore source, so nothing was lost).
- The shadow has no unit file (`systemctl cat` finds nothing): nothing in
  `/etc/fstab` or any module creates it. `findmnt` / `/proc/self/mountinfo`
  is the only source of truth for what is mounted where.

Purge procedure (the "purge window"): stop the affected services, `systemctl
stop` the per-app bind unit(s), **verify with `findmnt` that the backing path
is a plain directory on the monolith dataset**, snapshot the monolith
(`@pre-purge`), `rm -rf` the stale copies through the backing paths, remount
the binds, restart the services, verify under load, then destroy the snapshot.
The same window is the right place to purge other stale monolith copies (e.g.
the old blanket dataset) — they need no unmount, only the findmnt check.

### Persistence roots are never hardcoded

A feature declaring its own `environment.persistence.<path>` must derive
`<path>` from the dataset it backs, per the mirror rule — never spell out a
mountpoint that another module (or a dataset rename) owns. The restic feature
hardcoded `/nix/persist`; after the wave-1 rename its cache bind silently
re-sourced from an empty directory on the `znix/nix` dataset. Rename audits
are therefore a grep for persistence roots and hardcoded persist paths across
all repos, and a rename is not done until the grep comes back clean.

## Recipes

Monolith root (system blanket; structural datasets belong in the disko
config — dataset keys are **full dataset names including the pool**):

```nix
# lib/<host>-disk.nix (disco config, install-time creation)
"persist/users/${user}/monolith" = {
  type = "zfs_fs";
  mountpoint = "/persist/users/${user}/monolith";
  options = { "com.sun:auto-snapshot" = "true"; };
};

# impermanence root (core persistence module generates these per user)
environment.persistence."/persist/users/mvilladsen/monolith".directories = [
  { directory = "/home/mvilladsen"; user = "mvilladsen"; group = "users"; mode = "0700"; }
];
```

Per-app root (system service, feature-adjacent, lazily created at switch):

```nix
mine.zfs.datasets."znix/persist/apps/jellyfin" = {
  properties.recordsize = "1M";    # media
  mount.path = "/persist/apps/jellyfin";
  autoSnapshot.enable = true;
  sanoid.useTemplate = [ "standard" ];
  binds = {
    "/var/lib/jellyfin".user = "jellyfin";
    "/var/lib/jellyfin".group = "jellyfin";
    "/var/lib/media".user = "jellyfin";
    "/var/lib/media".group = "jellyfin";
  };
};
```

Per-user app carve-out (binds a home subpath to the dataset through the
home bind):

```nix
mine.zfs.datasets."znix/persist/users/mvilladsen/apps/steam" = {
  properties.recordsize = "1M";
  mount.path = "/persist/users/mvilladsen/apps/steam";
  autoSnapshot.enable = false;     # disposable
  binds."/home/mvilladsen/.local/share/Steam" = {
    user = "mvilladsen";
    group = "users";
  };
};
```

## Data movement conventions

- **Copy through snapshots, with reflinks.** Take a `zfs snapshot`, copy from
  the snapshot view (`<mount>/.zfs/snapshot/<name>/…`) with
  `cp -a --reflink=auto`. ZFS block cloning (pool feature `block_cloning`,
  OpenZFS ≥ 2.2) makes same-pool dataset-to-dataset copies near-instant;
  the snapshot view is the ideal clone source (read-only, consistent, no
  session churn). Verify `zpool get block_cloning <pool>` first; fall back to
  `rsync -a` if cloning is unavailable.
- **Switch, then reboot.** Snapshot drift between copy and cutover is bounded
  by rebooting right after the switchover.
- **Purge stale copies via backing paths** (see the stale-shadow trap).
- **Snapshot-before-rename**: `zfs rename` on systemd-mounted,
  `mountpoint=none` datasets is reversible, but probe the behavior on a
  scratch dataset before renaming load-bearing ones.

## Snapshot & replication (planned)

Sanoid/syncoid replace the zfs-auto-snapshot script: shared retention
templates defined in core (identical on every host), timers run with
`TZ=UTC` so snapshot names are comparable across machines. Replication is
pull-based from the backup server with syncoid, one job per replicated
dataset, landing at `bak/<host>/<rest-of-schema>` — possible because the
schema after `znix/` is identical on every host by construction. See
`personal/docs/zfs-datasets.md` for the current migration state.
