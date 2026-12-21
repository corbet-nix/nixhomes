# nixhomes

`lib.homes` derives user homes from one rule. You declare one row per system (its name, operating
system, kind and the hosts it lives on). The library derives everything else, the same way for every
operating system: the home datasets, the app-data volumes, the drives each system is given, the
dataset rows for a dataset plane, the rights of every top directory, and a list of errors when the
facts break the rule. The library is pure Nix (builtins only), and the flake also exports the
app-data ensure script helper (`lib.appDataEnsure`), home bind-mount view helper
(`lib.view.mkViewScripts`), plus shared NixOS and system-manager modules
(`nixosModules.{default,homes,appDataEnsure,shareView}`,
`systemManagerModules.{default,homes,appDataEnsure,shareView}`).

## The rule: what every system gets

A system is anything that has a user's session: a bare-metal host, a container, a seat virtual
machine (a person's desktop) or a use-case virtual machine (a build or test clone).

| Piece | Host / container | Seat VM | Use-case VM |
|---|---|---|---|
| 1. its own home `<pool>/homes/<name>`: small, settings and state | yes; mounted as the user's home | yes; the machine's host-side state | yes; the machine's host-side state, and its shares as directories when it has any |
| 2. the owner's files | the content categories of its scopes, at `~/<category>` | a view of the host system's home (chosen paths hidden) | never |
| 3. the app-data volume of its OS `<pool>/apps/data/<os>` | as its Documents | as a drive | never (it holds the owner's documents) |
| rights of its home's top directory | by kind (`kinds.host`, `kinds.container`) | by kind (`kinds.seat`) | by kind (`kinds.use`) |

The volume of an operating system exists on a host as soon as one system of that OS is declared there.

## How to add a system

One row, nothing else:

```nix
systems."ci/bsd" = { os = "bsd"; kind = "use"; hosts = [ "server" ]; };
```

That row gives the home `tank/homes/ci/bsd`, its parent `tank/homes/ci`, the volume
`tank/apps/data/bsd` (a new operating system needs no other entry), a consumer `ci/bsd` with its
`state` drive, and the rights of `kinds.use`. A seat row (`kind = "seat"`) gets the same three
drives on every OS: `home` (the view), `<os>` (the volume) and `state` (its own home).

Exceptions are values that say so, and the check refuses anything else:

| Exception | When |
|---|---|
| `extraHomes.<name> = { hosts; reason; }` | a home that belongs to no system, such as a category's source |
| `systems.<name>.dirs.<tag>.mode` | a use-case machine whose shares are directories of its own home (each becomes a drive `<tag>`) |
| `systems.<name>.delivered.<host> = reason` | a host or container whose owner's files reach it by other means on that host |
| `os.<os>.appData = "<name>"` | a volume named other than its operating system |
| `os.<os>.letters`, `os.<os>.properties` | drive letters where the OS has them; the volume's dataset properties |
| `os.<os>.aliases` | old names of the volume, kept as links beside it (`<appData>/<alias>` -> `<volume>`) for people and old paths |

## Use

```nix
inputs.nixhomes.url = "git+https://git.corbet.ch/corbet-nix/nixhomes-corbet-ch.git";

# in a host's configuration
homes = inputs.nixhomes.lib.homes.layout (import ./homes-values.nix) "server";
```

A minimal set of facts (placeholder values):

```nix
{
  hosts.server = { pool = "tank"; properties = { acltype = "posixacl"; casesensitivity = "sensitive"; }; };
  categories.music = { source = "/cold/music"; home = "music"; scope = "common"; };
  views.guest = { hidden = [ ".ssh" ".gnupg" ]; };
  seatView = "guest";
  kinds = {
    host.rights = { owner = "root"; group = "root"; mode = "0755"; };
    seat.rights = { owner = "alice"; group = "alice"; mode = "0750"; };
    use.rights = { owner = "builder"; group = "builder"; mode = "0750"; };
  };
  os.win.letters = { home = "h"; win = "w"; };
  systems = {
    host = { os = "linux"; kind = "host"; hosts = [ "server" ]; scopes.server = [ "common" ]; at.server = "/home"; user = "alice"; };
    win = { os = "win"; kind = "seat"; hosts = [ "server" ]; };
    "ci/win" = { os = "win"; kind = "use"; hosts = [ "server" ]; dirs = { home.mode = "0750"; win.mode = "0770"; }; };
  };
}
```

What the host then reads:

```nix
homes.errors                        # [ ] when the facts follow the rule
homes.homes.host.path               # "/tank/homes/host"
homes.homes.host.categories         # the categories delivered into ~/<leaf>
homes.drives.win.home.path          # "/home/alice" (the view of the host system's home, letter h)
homes.drives.win.win.path           # "/tank/apps/data/win" (letter w)
homes.drives.win.state.path         # "/tank/homes/win"
homes.drives."ci/win".home.path     # "/tank/homes/ci/win/home"
homes.catalog                       # dataset rows (name -> { properties }) for a dataset plane
homes.rights                        # owner, group and mode of every declared top directory
```

A complete placeholder set with two hosts is [`examples/values.nix`](examples/values.nix); the full
field list is in the header of [`lib/homes.nix`](lib/homes.nix).

## What it derives

| Output | Content |
|---|---|
| `systems.<name>` | its operating system, its kind on this host, the name of its volume |
| `homes.<name>` | dataset, path, mount point, user directory, scopes, the delivered categories, Documents, rights, directories, the consumers that use it, the system it belongs to |
| `appDataRoot` | parent dataset of all per-OS app-data volumes (`<pool>/<appData>`) |
| `appData.<name>` | dataset, path, `rights` and aliases of every volume on this host |
| `aliases` | one link per old volume name: `path` (the link), `target` (the volume's name, a relative link) |
| `drives.<system>.<tag>` | `kind` (`dir` or `view`), `letter`, `path` and what it came from |
| `catalog` | the tree root, every home, the plain parents of nested homes (`ci` for `ci/win`), the datasets nested in a home, the volumes |
| `rights` | owner, group and mode of every home, share directory and volume that has them |
| `errors` | hand-written homes, volumes or consumers; a system without an OS or with an unknown kind; a host or container that gets none of the owner's files; a seat with share directories or without a host system to view; an exception without its reason; a name that is not lowercase; a fact that names something absent |

### VM systems (`layoutWithVms`)

```nix
lib.homes.layoutWithVms {
  facts;
  host;
  vmDisks ? [ ];
  seatPurposes ? [ "headless" "gpu" ];
  excludePurposes ? [ "golden" ];
}
```

Derives seat and use-case systems from plain `vmDisks` records (`purpose`, `os`, `hosts`, `domains`),
merges optional `facts.systemExceptions` into derived systems (throwing on unknown names), overlays
explicit `facts.systems`, calls `layout`, and exposes per-domain drive lookups at `drives.<domain>`.
Disks with empty `domains` or a purpose in `excludePurposes` are ignored. Collisions between a VM
domain and another system name, or between two systems declaring the same domain on a host, throw.

## Module (`nixosModules.default` / `systemManagerModules.default`)

The shared modules work on both NixOS and system-manager (the same files are exported under
`nixosModules.{default,homes,appDataEnsure}` and `systemManagerModules.{default,homes,appDataEnsure}`):

```nix
{
  imports = [ inputs.nixhomes.nixosModules.default ]; # or systemManagerModules.default

  nixhomes = {
    enable = true;
    host = "server";
    facts = import ./homes-values.nix;
    # optional: derive VM systems and domain-keyed drives via lib.homes.layoutWithVms
    vmDisks = [ ];
    seatPurposes = [ "headless" "gpu" ];
    excludePurposes = [ "golden" ];
    tmpfiles.enable = true;
  };
}
```

| Option | Default | Effect |
|---|---|---|
| `nixhomes.enable` | `false` | Enables layout resolution, rule assertions, and optional tmpfiles rules |
| `nixhomes.host` | (required) | Host key in `nixhomes.facts` to resolve |
| `nixhomes.facts` | `{ }` | Consumer homes facts attrset (same shape as [`examples/values.nix`](examples/values.nix)) |
| `nixhomes.vmDisks` | `[ ]` | Optional VM disk rows passed to `lib.homes.layoutWithVms` |
| `nixhomes.seatPurposes` | `[ "headless" "gpu" ]` | VM disk purposes that collapse into a per-OS seat system |
| `nixhomes.excludePurposes` | `[ "golden" ]` | VM disk purposes excluded from becoming systems |
| `nixhomes.tmpfiles.enable` | `true` | Emit `systemd.tmpfiles.rules` for home rights and volume aliases |
| `nixhomes.resolved` | (read-only) | Resolved layout for `nixhomes.host`, or `{ }` when disabled |

When enabled, the module:

- adds an assertion checking `config.nixhomes.resolved.errors == [ ]` (prefixed with `nixhomes (<host>): `);
- emits `systemd.tmpfiles.rules` when `nixhomes.tmpfiles.enable` is true:
  - `z <path> <mode> <owner> <group> -` for each home with non-null `rights` (adjusts owner and mode of an existing directory and never creates a directory on an unmounted dataset);
  - `L <path> - - - - <target>` for each entry in `resolved.aliases` (creates a relative symlink when the path is free and never replaces an existing directory or file).

### App-data volume ensure (`nixhomes.appDataEnsure`)

`modules/app-data-ensure.nix` (included in `default`, also exported as `.appDataEnsure`) creates a
`systemd` oneshot service (`Type = "oneshot"`, `RemainAfterExit = true`) built from
`lib.appDataEnsure.mkAppDataEnsureScript`. It derives the parent dataset, volumes, rights, and
aliases from `config.nixhomes.resolved`:

```nix
nixhomes.appDataEnsure = {
  enable = true;
  zfsBin = "/usr/bin/zfs"; # or "${config.boot.zfs.package}/bin/zfs" on NixOS
  after = [ "zfs-mount.service" ];
  conditionKernelCommandLine = "root=ZFS=tank/root";
};
```

| Option | Default | Effect |
|---|---|---|
| `nixhomes.appDataEnsure.enable` | `false` | Enables the idempotent ZFS app-data volume ensure unit (requires `nixhomes.enable = true`) |
| `nixhomes.appDataEnsure.serviceName` | `"app-data-ensure"` | Systemd service name for the ensure unit |
| `nixhomes.appDataEnsure.zfsBin` | (required) | Absolute path to the `zfs` executable |
| `nixhomes.appDataEnsure.after` | `[ "zfs-mount.service" ]` | Units after which the ensure service runs |
| `nixhomes.appDataEnsure.wants` | `[ ]` | Units wanted by the ensure service |
| `nixhomes.appDataEnsure.wantedBy` | `[ "multi-user.target" ]` | Targets pulling in the ensure service |
| `nixhomes.appDataEnsure.conditionKernelCommandLine` | `null` | Optional `ConditionKernelCommandLine` guard |

The generated script runs with `set -euo pipefail` and fails closed:

1. Aborts non-zero if `resolved.appDataRoot` is not mounted.
2. Aborts non-zero if an alias dataset `<appDataRoot>/<alias>` exists while its target `<appDataRoot>/<target>` does not (must be renamed first).
3. Creates missing volumes with `zfs create` (no properties, inheriting parent properties), mounts any unmounted volume, and applies `chown`/`chmod` when `rights != null`.
4. Creates relative alias symlinks when the link path is missing or already a symlink; otherwise warns on stderr and leaves the existing entry untouched.

To build the script directly without the module, call:

```nix
inputs.nixhomes.lib.appDataEnsure.mkAppDataEnsureScript {
  inherit lib pkgs resolved;
  zfsBin = "/usr/bin/zfs";
}
```

### Home bind-mount views (`nixhomes.shareViews`)

`modules/share-view.nix` (included in `default`, also exported as `.shareView`) projects a source
home directory into a runtime view with `mount --rbind`, masks each `hiddenPaths` entry with an
empty read-only bind (`ro,nosuid,nodev,noexec`), and serves it as a `systemd` oneshot service
(`Type = "oneshot"`, `RemainAfterExit = true`). It uses only standard tools (`util-linux` mount
and umount, `coreutils` install and realpath); there is no custom daemon. All hidden paths are
supplied by the consumer — no private paths are built in.

```nix
nixhomes.shareViews.vm-share-view = {
  source = "/home/alice";
  hiddenPaths = [ ".ssh" ".gnupg" ".config/example-token" ];
};
```

| Option | Default | Effect |
|---|---|---|
| `nixhomes.shareViews.<name>.enable` | `true` | Declare this view service |
| `nixhomes.shareViews.<name>.serviceName` | `<name>` | Systemd unit name for this view |
| `nixhomes.shareViews.<name>.source` | (required) | Source home directory path to project into the view |
| `nixhomes.shareViews.<name>.hiddenPaths` | `[ ]` | Relative paths below `source` masked with empty read-only nodes inside the view |
| `nixhomes.shareViews.<name>.viewDir` | `"/run/<name>"` | Runtime parent directory holding the view and its empty mask nodes |
| `nixhomes.shareViews.<name>.viewHome` | `"<viewDir>/home"` | Mounted view directory path served to consumers |
| `nixhomes.shareViews.<name>.description` | `"Home view <name> of <source> with hidden paths masked"` | Systemd unit description |
| `nixhomes.shareViews.<name>.after` | `[ "local-fs.target" ]` | Units after which the view is mounted |
| `nixhomes.shareViews.<name>.wantedBy` | `[ "multi-user.target" ]` | Targets pulling in the view service |

The generated up script also clears a stale mount first (`umount -R -l` when the view is already a
mountpoint), makes the rbind slave (`mount --make-rslave`), skips hidden paths the source does not
have, refuses to hide anything resolving outside the view, and fails closed (non-zero, with the
path named) when a hidden path is neither a directory nor a regular file or when the verifying
`findmnt` check fails. Hidden paths must be non-empty relative paths: absolute paths, `""`, `"."`,
and any `".."` segment are rejected by module assertion.

To build the up/down scripts directly without the module, call:

```nix
inputs.nixhomes.lib.view.mkViewScripts {
  inherit lib pkgs;
  source = "/home/alice";
  hiddenPaths = [ ".ssh" ];
  # viewDir ? "/run/vm-share-view"; viewHome ? "${viewDir}/home"; name ? "vm-share-view";
}
```

## Checks

[`checks/homes-eval.nix`](checks/homes-eval.nix) resolves the placeholder facts on two hosts and
asserts that every system has its three pieces, that nothing exists the rule did not produce, that a
new operating system needs only a row, and that every fact breaking the rule is reported.

[`checks/homes-module-eval.nix`](checks/homes-module-eval.nix) evaluates the shared module with
`lib.evalModules` and checks the disabled state, the exact `systemd.tmpfiles.rules` list on
`server` (including omission of `shared/desktop`), `tmpfiles.enable = false`, `vmDisks` domain
keys, and the negative assertion case for broken facts.

[`checks/app-data-ensure.nix`](checks/app-data-ensure.nix) evaluates `nixhomes.appDataEnsure` with
`lib.evalModules`, runs `shellcheck` on the rendered ensure scripts, and exercises all five
behavioral cases (unmounted parent, unrenamed alias dataset, fresh creation/mount/rights/alias,
idempotent rerun, and preserving a real directory at an alias path) with stateful fake `zfs` and
recording `chown` stubs.

[`checks/share-view.nix`](checks/share-view.nix) evaluates `nixhomes.shareViews` with
`lib.evalModules`, runs `shellcheck` on the rendered up/down scripts, and exercises six behavioral
cases (happy path with directory/file/missing hidden paths, stale-mount rebuild, symlink escaping
outside the view, fail-closed on `findmnt` failure, fail-closed on a FIFO, and both `viewDown`
states) with stubbed `mount`, `umount`, `mountpoint`, and `findmnt` binaries.

## Licence

Outbound licence is `MIT OR Apache-2.0`. See `LICENSE-MIT` and `LICENSE-APACHE`; every source file carries `SPDX-License-Identifier: MIT OR Apache-2.0`.
