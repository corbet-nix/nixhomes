# SPDX-License-Identifier: MIT OR Apache-2.0
# Verifies nixhomes.appDataEnsure module evaluation, shellcheck cleanliness, and runtime behavior
# of lib.appDataEnsure.mkAppDataEnsureScript using stateful fake zfs/chown stubs.
{
  pkgs,
  lib ? pkgs.lib,
  defaultModule,
}:
let
  homesLib = import ../lib/homes.nix { };
  appDataEnsureLib = import ../lib/app-data-ensure.nix;
  facts = import ../examples/values.nix;

  stubModule =
    { lib, ... }:
    {
      options = {
        assertions = lib.mkOption {
          type = lib.types.listOf lib.types.unspecified;
          default = [ ];
        };
        systemd.tmpfiles.rules = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        systemd.services = lib.mkOption {
          type = lib.types.attrsOf lib.types.attrs;
          default = { };
        };
      };
    };

  eval =
    cfg:
    (lib.evalModules {
      specialArgs = { inherit pkgs; };
      modules = [
        stubModule
        defaultModule
        cfg
      ];
    }).config;

  expect = cond: msg: if cond then true else throw "app-data-ensure: ${msg}";
  eq =
    a: b: msg:
    expect (a == b) "${msg}: expected ${builtins.toJSON b}, got ${builtins.toJSON a}";

  disabled = eval {
    nixhomes = {
      enable = true;
      host = "laptop";
      inherit facts;
      appDataEnsure.enable = false;
    };
  };

  noHomes = eval {
    nixhomes = {
      enable = false;
      host = "laptop";
      appDataEnsure = {
        enable = true;
        zfsBin = "/usr/bin/zfs";
      };
    };
  };
  noHomesFailed = builtins.filter (a: !a.assertion) noHomes.assertions;

  enabled = eval {
    nixhomes = {
      enable = true;
      host = "laptop";
      inherit facts;
      appDataEnsure = {
        enable = true;
        zfsBin = "/usr/bin/zfs";
        after = [ "zfs-mount.service" ];
        conditionKernelCommandLine = "root=ZFS=tank/root";
      };
    };
  };

  noCondition = eval {
    nixhomes = {
      enable = true;
      host = "laptop";
      inherit facts;
      appDataEnsure = {
        enable = true;
        zfsBin = "/usr/bin/zfs";
      };
    };
  };

  evalResults = [
    # 1. Disabled
    (expect (!(disabled.systemd.services ? "app-data-ensure")) "disabled emits no service")

    # 2. Enabled without nixhomes.enable
    (expect (noHomesFailed != [ ]) "enabled without nixhomes.enable fails assertion")
    (expect (lib.any (
      a: a.message == "nixhomes.appDataEnsure requires nixhomes.enable = true"
    ) noHomesFailed) "missing nixhomes.enable assertion has expected message")
    (expect (
      !(noHomes.systemd.services ? "app-data-ensure")
    ) "enabled without nixhomes.enable emits no service")

    # 3. Enabled with laptop and ConditionKernelCommandLine
    (expect (enabled.assertions != [ ]) "enabled emits assertions")
    (expect (lib.all (a: a.assertion) enabled.assertions) "enabled assertions all pass")
    (expect (enabled.systemd.services ? "app-data-ensure") "enabled emits app-data-ensure service")
    (eq enabled.systemd.services.app-data-ensure.serviceConfig.Type "oneshot" "service Type is oneshot")
    (eq enabled.systemd.services.app-data-ensure.serviceConfig.RemainAfterExit true
      "service RemainAfterExit is true"
    )
    (eq enabled.systemd.services.app-data-ensure.unitConfig.ConditionKernelCommandLine
      "root=ZFS=tank/root"
      "ConditionKernelCommandLine matches configured value"
    )

    # 4. conditionKernelCommandLine = null omits key
    (expect (
      !(noCondition.systemd.services.app-data-ensure.unitConfig ? ConditionKernelCommandLine)
    ) "null conditionKernelCommandLine omits unitConfig key")
  ];

  moduleScript = enabled.systemd.services.app-data-ensure.serviceConfig.ExecStart;

  fakeZfs = pkgs.writeShellScript "fake-zfs" ''
    set -euo pipefail
    printf '%s\n' "$*" >> "$FAKE_ZFS_LOG"

    state_file() {
      printf '%s/%s\n' "$FAKE_ZFS_STATE" "''${1//\//__}"
    }

    cmd="''${1:-}"
    case "$cmd" in
      get)
        if [ "''${2:-}" = "-H" ] && [ "''${3:-}" = "-o" ] && [ "''${4:-}" = "value" ] && [ "''${5:-}" = "mounted" ] && [ "$#" -eq 6 ]; then
          f="$(state_file "$6")"
          if [ -f "$f" ]; then
            cat "$f"
            exit 0
          fi
          printf 'cannot open %s: dataset does not exist\n' "$6" >&2
          exit 1
        fi
        printf 'fake-zfs: unexpected get invocation: %s\n' "$*" >&2
        exit 2
        ;;
      list)
        if [ "''${2:-}" = "-H" ] && [ "''${3:-}" = "-o" ] && [ "''${4:-}" = "name" ] && [ "$#" -eq 5 ]; then
          f="$(state_file "$5")"
          if [ -f "$f" ]; then
            printf '%s\n' "$5"
            exit 0
          fi
          exit 1
        fi
        printf 'fake-zfs: unexpected list invocation: %s\n' "$*" >&2
        exit 2
        ;;
      create)
        if [ "$#" -ne 2 ]; then
          printf 'fake-zfs: create must not pass extra args or properties: %s\n' "$*" >&2
          exit 2
        fi
        f="$(state_file "$2")"
        printf 'no\n' > "$f"
        exit 0
        ;;
      mount)
        if [ "$#" -ne 2 ]; then
          printf 'fake-zfs: unexpected mount invocation: %s\n' "$*" >&2
          exit 2
        fi
        f="$(state_file "$2")"
        if [ ! -f "$f" ]; then
          printf 'fake-zfs: cannot mount missing dataset %s\n' "$2" >&2
          exit 1
        fi
        mkdir -p "./$2"
        printf 'yes\n' > "$f"
        exit 0
        ;;
      *)
        printf 'fake-zfs: unexpected command: %s\n' "$*" >&2
        exit 2
        ;;
    esac
  '';

  fakeChown = pkgs.writeShellScript "fake-chown" ''
    set -euo pipefail
    printf '%s\n' "$*" >> "$FAKE_CHOWN_LOG"
  '';

  fakeChmod = pkgs.writeShellScript "fake-chmod" ''
    set -euo pipefail
    printf '%s\n' "$*" >> "$FAKE_CHMOD_LOG"
    mode="$1"
    path="$2"
    # Nix's Linux build sandbox (filter-syscalls) rejects setgid with EPERM;
    # record the full requested mode and fall back to applying the rwx bits.
    if ! ${pkgs.coreutils}/bin/chmod "$mode" "$path" 2>/dev/null; then
      if [ "''${#mode}" -eq 4 ]; then
        ${pkgs.coreutils}/bin/chmod "''${mode#?}" "$path"
      else
        exit 1
      fi
    fi
  '';

  serverResolved = homesLib.layout facts "server";

  testScript = appDataEnsureLib.mkAppDataEnsureScript {
    inherit lib pkgs;
    resolved = serverResolved;
    zfsBin = "${fakeZfs}";
    name = "app-data-ensure-test";
    mountRoot = ".";
    chownBin = "${fakeChown}";
    chmodBin = "${fakeChmod}";
  };
in
pkgs.runCommand "app-data-ensure"
  {
    nativeBuildInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.shellcheck
    ];
  }
  ''
    set -euo pipefail

    eval_count=${toString (builtins.length (lib.filter (x: x) evalResults))}

    # Shellcheck gate on both module-rendered script and behavioral test script.
    shellcheck ${moduleScript}
    shellcheck ${testScript}

    setup_case() {
      case_dir="$TMPDIR/$1"
      mkdir -p "$case_dir/state" "$case_dir/work"
      export FAKE_ZFS_STATE="$case_dir/state"
      export FAKE_ZFS_LOG="$case_dir/zfs.log"
      export FAKE_CHOWN_LOG="$case_dir/chown.log"
      export FAKE_CHMOD_LOG="$case_dir/chmod.log"
      : > "$FAKE_ZFS_LOG"
      : > "$FAKE_CHOWN_LOG"
      : > "$FAKE_CHMOD_LOG"
    }

    assert_no_creates() {
      if grep -q '^create ' "$FAKE_ZFS_LOG"; then
        printf 'unexpected zfs create call:\n' >&2
        cat "$FAKE_ZFS_LOG" >&2
        exit 1
      fi
    }

    # Case 1: parent unmounted -> exits non-zero, zero zfs create calls
    setup_case case1
    printf 'no\n' > "$FAKE_ZFS_STATE/tank__apps__data"
    if (cd "$case_dir/work" && ${testScript}) >"$case_dir/out" 2>"$case_dir/err"; then
      echo "case 1 unexpectedly succeeded" >&2
      exit 1
    fi
    assert_no_creates
    grep -q 'not mounted' "$case_dir/err"

    # Case 2: unrenamed alias dataset tank/apps/data/lin exists while tank/apps/data/linux does not
    setup_case case2
    printf 'yes\n' > "$FAKE_ZFS_STATE/tank__apps__data"
    printf 'yes\n' > "$FAKE_ZFS_STATE/tank__apps__data__lin"
    if (cd "$case_dir/work" && ${testScript}) >"$case_dir/out" 2>"$case_dir/err"; then
      echo "case 2 unexpectedly succeeded" >&2
      exit 1
    fi
    assert_no_creates
    grep -q 'tank/apps/data/lin' "$case_dir/err"
    grep -q 'rename' "$case_dir/err"

    # Case 3: fresh parent mounted -> create, mount, chown, chmod 2750, relative symlink lin -> linux
    setup_case case3
    printf 'yes\n' > "$FAKE_ZFS_STATE/tank__apps__data"
    mkdir -p "$case_dir/work/tank/apps/data"
    if ! (cd "$case_dir/work" && ${testScript}) >"$case_dir/out" 2>"$case_dir/err"; then
      echo "case 3 failed:" >&2
      cat "$case_dir/err" >&2
      exit 1
    fi

    for vol in bsd linux mac win; do
      grep -Fxq "create tank/apps/data/$vol" "$FAKE_ZFS_LOG"
      grep -Fxq "mount tank/apps/data/$vol" "$FAKE_ZFS_LOG"
      grep -Fxq "alice:alice ./tank/apps/data/$vol" "$FAKE_CHOWN_LOG"
      grep -Fxq "2750 ./tank/apps/data/$vol" "$FAKE_CHMOD_LOG"
      mode="$(stat -c '%a' "$case_dir/work/tank/apps/data/$vol")"
      if [ "$mode" != "2750" ] && [ "$mode" != "750" ]; then
        echo "case 3: expected mode 2750 (or 750 in sandbox) for $vol, got $mode" >&2
        exit 1
      fi
      grep -q "tank/apps/data/$vol" "$case_dir/out"
    done
    test -L "$case_dir/work/tank/apps/data/lin"
    [ "$(readlink "$case_dir/work/tank/apps/data/lin")" = "linux" ]

    # Case 4: second run (idempotent) -> exits 0, zero new create/mount calls, symlink stays linux
    : > "$FAKE_ZFS_LOG"
    : > "$FAKE_CHOWN_LOG"
    : > "$FAKE_CHMOD_LOG"
    if ! (cd "$case_dir/work" && ${testScript}) >"$case_dir/out4" 2>"$case_dir/err4"; then
      echo "case 4 failed:" >&2
      cat "$case_dir/err4" >&2
      exit 1
    fi
    assert_no_creates
    if grep -q '^mount ' "$FAKE_ZFS_LOG"; then
      echo "case 4: unexpected zfs mount call" >&2
      cat "$FAKE_ZFS_LOG" >&2
      exit 1
    fi
    test -L "$case_dir/work/tank/apps/data/lin"
    [ "$(readlink "$case_dir/work/tank/apps/data/lin")" = "linux" ]

    # Case 5: real directory with file at alias path -> exits 0, warns on stderr, leaves entry untouched
    setup_case case5
    printf 'yes\n' > "$FAKE_ZFS_STATE/tank__apps__data"
    mkdir -p "$case_dir/work/tank/apps/data/lin"
    printf 'keep\n' > "$case_dir/work/tank/apps/data/lin/keep.txt"
    if ! (cd "$case_dir/work" && ${testScript}) >"$case_dir/out" 2>"$case_dir/err"; then
      echo "case 5 failed:" >&2
      cat "$case_dir/err" >&2
      exit 1
    fi
    grep -q 'exists and is no link; left alone' "$case_dir/err"
    test -d "$case_dir/work/tank/apps/data/lin"
    test ! -L "$case_dir/work/tank/apps/data/lin"
    [ "$(cat "$case_dir/work/tank/apps/data/lin/keep.txt")" = "keep" ]

    printf '%s eval assertions, shellcheck, and 5 behavioral cases passed\n' "$eval_count" > "$out"
  ''
