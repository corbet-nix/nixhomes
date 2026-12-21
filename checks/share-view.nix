# SPDX-License-Identifier: MIT OR Apache-2.0
# Verifies nixhomes.shareViews module evaluation, shellcheck cleanliness, and runtime behavior
# of lib.view.mkViewScripts using stubbed mount/umount/mountpoint/findmnt binaries.
{
  pkgs,
  lib ? pkgs.lib,
  defaultModule,
}:
let
  viewLib = import ../lib/view.nix;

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

  expect = cond: msg: if cond then true else throw "share-view: ${msg}";
  eq =
    a: b: msg:
    expect (a == b) "${msg}: expected ${builtins.toJSON b}, got ${builtins.toJSON a}";

  empty = eval {
    nixhomes.shareViews = { };
  };

  enabled = eval {
    nixhomes.shareViews.vm-share-view = {
      source = "/home/alice";
      hiddenPaths = [
        ".ssh"
        ".gnupg"
        ".config/example-token"
      ];
    };
  };

  absPath = eval {
    nixhomes.shareViews.vm-share-view = {
      source = "/home/alice";
      hiddenPaths = [ "/etc/shadow" ];
    };
  };
  absFailed = builtins.filter (a: !a.assertion) absPath.assertions;

  dotDot = eval {
    nixhomes.shareViews.vm-share-view = {
      source = "/home/alice";
      hiddenPaths = [ "../escape" ];
    };
  };
  dotDotFailed = builtins.filter (a: !a.assertion) dotDot.assertions;

  innerDotDot = eval {
    nixhomes.shareViews.vm-share-view = {
      source = "/home/alice";
      hiddenPaths = [ "a/../b" ];
    };
  };
  innerDotDotFailed = builtins.filter (a: !a.assertion) innerDotDot.assertions;

  evalResults = [
    (eq empty.systemd.services { } "empty shareViews emits no services")
    (eq empty.assertions [ ] "empty shareViews emits no assertions")
    (eq enabled.nixhomes.shareViews.vm-share-view.viewHome "/run/vm-share-view/home" "viewHome default")
    (eq enabled.systemd.services.vm-share-view.unitConfig.RequiresMountsFor "/home/alice"
      "RequiresMountsFor is source"
    )
    (eq enabled.systemd.services.vm-share-view.serviceConfig.Type "oneshot" "service Type is oneshot")
    (eq enabled.systemd.services.vm-share-view.serviceConfig.RemainAfterExit true
      "service RemainAfterExit is true"
    )
    (expect (lib.all (a: a.assertion) enabled.assertions) "enabled assertions all pass")
    (expect (absFailed != [ ]) "absolute hiddenPath fails assertion")
    (expect (dotDotFailed != [ ]) "leading .. hiddenPath fails assertion")
    (expect (innerDotDotFailed != [ ]) "inner .. hiddenPath fails assertion")
  ];

  moduleUp = enabled.nixhomes.shareViews.vm-share-view.viewUp;
  moduleDown = enabled.nixhomes.shareViews.vm-share-view.viewDown;

  fakeMount = pkgs.writeShellScript "fake-mount" ''
    set -euo pipefail
    printf '%s\n' "$*" >> "$FAKE_MOUNT_LOG"
    case "$1" in
      --rbind)
        mkdir -p "$3"
        cp -a "$2/." "$3/"
        ;;
      --make-rslave)
        ;;
      --bind)
        ;;
      *)
        printf 'fake-mount: unexpected invocation: %s\n' "$*" >&2
        exit 2
        ;;
    esac
  '';

  fakeUmount = pkgs.writeShellScript "fake-umount" ''
    set -euo pipefail
    printf '%s\n' "$*" >> "$FAKE_UMOUNT_LOG"
  '';

  makeMountpoint =
    ok:
    pkgs.writeShellScript "fake-mountpoint" ''
      set -euo pipefail
      printf '%s\n' "$*" >> "$FAKE_MOUNTPOINT_LOG"
      ${if ok then "exit 0" else "exit 1"}
    '';
  fakeMountpointYes = makeMountpoint true;
  fakeMountpointNo = makeMountpoint false;

  makeFindmnt =
    ok:
    pkgs.writeShellScript "fake-findmnt" ''
      set -euo pipefail
      printf '%s\n' "$*" >> "$FAKE_FINDMNT_LOG"
      ${if ok then "exit 0" else "exit 1"}
    '';
  fakeFindmntYes = makeFindmnt true;
  fakeFindmntNo = makeFindmnt false;

  linkPkg =
    name: pkg:
    pkgs.runCommand "stub-${name}" { } ''
      mkdir -p $out/bin
      ln -s ${pkg} $out/bin/${name}
    '';

  # Scripts carry @VIEWDIR@/@SOURCEDIR@ tokens; the test harness copies each
  # script into its case sandbox and substitutes the real absolute paths
  # before running, so `realpath -e` and the view-prefix case check in
  # lib.view execute for real.
  makeScripts =
    {
      mountpointPkg,
      findmntPkg,
      hiddenPaths,
    }:
    viewLib.mkViewScripts {
      inherit lib pkgs;
      source = "@SOURCEDIR@";
      inherit hiddenPaths;
      viewDir = "@VIEWDIR@";
      viewHome = "@VIEWDIR@/home";
      name = "vm-share-view-test";
      # Stubs first so fake mount/umount/mountpoint/findmnt shadow util-linux's.
      runtimePath = lib.makeBinPath [
        (linkPkg "mount" fakeMount)
        (linkPkg "umount" fakeUmount)
        (linkPkg "mountpoint" mountpointPkg)
        (linkPkg "findmnt" findmntPkg)
        pkgs.coreutils
        pkgs.util-linux
      ];
    };

  happyUp =
    (makeScripts {
      mountpointPkg = fakeMountpointNo;
      findmntPkg = fakeFindmntYes;
      hiddenPaths = [
        ".ssh"
        ".config/example-token"
        ".gnupg"
      ];
    }).viewUp;

  staleUp =
    (makeScripts {
      mountpointPkg = fakeMountpointYes;
      findmntPkg = fakeFindmntYes;
      hiddenPaths = [ ".ssh" ];
    }).viewUp;

  escapeUp =
    (makeScripts {
      mountpointPkg = fakeMountpointNo;
      findmntPkg = fakeFindmntYes;
      hiddenPaths = [ ".escape" ];
    }).viewUp;

  findmntFailUp =
    (makeScripts {
      mountpointPkg = fakeMountpointNo;
      findmntPkg = fakeFindmntNo;
      hiddenPaths = [ ".ssh" ];
    }).viewUp;

  fifoUp =
    (makeScripts {
      mountpointPkg = fakeMountpointNo;
      findmntPkg = fakeFindmntYes;
      hiddenPaths = [ "pipe" ];
    }).viewUp;

  downMounted =
    (makeScripts {
      mountpointPkg = fakeMountpointYes;
      findmntPkg = fakeFindmntYes;
      hiddenPaths = [ ];
    }).viewDown;

  downUnmounted =
    (makeScripts {
      mountpointPkg = fakeMountpointNo;
      findmntPkg = fakeFindmntYes;
      hiddenPaths = [ ];
    }).viewDown;
in
pkgs.runCommand "share-view"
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

    shellcheck ${moduleUp}
    shellcheck ${moduleDown}

    setup_case() {
      case_name="$1"
      case_dir="$TMPDIR/$case_name"
      rm -rf "$case_dir"
      mkdir -p "$case_dir/source/.ssh" "$case_dir/source/.config" "$case_dir/outside"
      printf 'token\n' > "$case_dir/source/.config/example-token"
      printf 'secret\n' > "$case_dir/outside/secret"
      export FAKE_MOUNT_LOG="$case_dir/mount.log"
      export FAKE_UMOUNT_LOG="$case_dir/umount.log"
      export FAKE_MOUNTPOINT_LOG="$case_dir/mountpoint.log"
      export FAKE_FINDMNT_LOG="$case_dir/findmnt.log"
      : > "$FAKE_MOUNT_LOG"
      : > "$FAKE_UMOUNT_LOG"
      : > "$FAKE_MOUNTPOINT_LOG"
      : > "$FAKE_FINDMNT_LOG"
    }

    materialize() {
      script_src="$1"
      script_dst="$2"
      cp "$script_src" "$script_dst"
      sed -i \
        -e "s|@VIEWDIR@|$case_dir/view-run|g" \
        -e "s|@SOURCEDIR@|$case_dir/source|g" \
        "$script_dst"
      chmod +x "$script_dst"
    }

    fail() {
      echo "share-view check failed: $*" >&2
      exit 1
    }

    # Case 1: happy path - directory and file hidden, missing path skipped
    setup_case case1
    materialize ${happyUp} "$case_dir/run-up"
    if ! "$case_dir/run-up" > "$case_dir/out" 2> "$case_dir/err"; then
      echo "case 1 failed:" >&2
      cat "$case_dir/err" >&2
      exit 1
    fi
    grep -Fq -- "--rbind $case_dir/source $case_dir/view-run/home" "$FAKE_MOUNT_LOG" || fail "case 1: mount --rbind not called"
    grep -Fq -- "--make-rslave $case_dir/view-run/home" "$FAKE_MOUNT_LOG" || fail "case 1: mount --make-rslave not called"
    grep -Fq -- "--bind -o ro,nosuid,nodev,noexec $case_dir/view-run/empty-dir $case_dir/view-run/home/.ssh" "$FAKE_MOUNT_LOG" || fail "case 1: empty-dir bind over .ssh missing"
    grep -Fq -- "--bind -o ro,nosuid,nodev,noexec $case_dir/view-run/empty-file $case_dir/view-run/home/.config/example-token" "$FAKE_MOUNT_LOG" || fail "case 1: empty-file bind over token missing"
    if grep -Fq -- ".gnupg" "$FAKE_MOUNT_LOG"; then
      fail "case 1: missing .gnupg must not be bound"
    fi
    grep -Fq -- "-n -M $case_dir/view-run/home/.ssh" "$FAKE_FINDMNT_LOG" || fail "case 1: findmnt not called for .ssh"
    grep -Fq -- "-n -M $case_dir/view-run/home/.config/example-token" "$FAKE_FINDMNT_LOG" || fail "case 1: findmnt not called for token"
    grep -Fq -- ", 2 paths hidden" "$case_dir/out" || fail "case 1: expected 2 paths hidden in output"

    # Case 2: stale prior mount - umount before rbind
    setup_case case2
    materialize ${staleUp} "$case_dir/run-up"
    if ! "$case_dir/run-up" > "$case_dir/out" 2> "$case_dir/err"; then
      echo "case 2 failed:" >&2
      cat "$case_dir/err" >&2
      exit 1
    fi
    grep -Fq -- "-R -l $case_dir/view-run/home" "$FAKE_UMOUNT_LOG" || fail "case 2: umount -R -l not called for stale view"
    grep -Fq -- "--rbind $case_dir/source $case_dir/view-run/home" "$FAKE_MOUNT_LOG" || fail "case 2: mount --rbind not called"

    # Case 3: symlink escaping outside the view - logged, never bound
    setup_case case3
    ln -s "$case_dir/outside/secret" "$case_dir/source/.escape"
    materialize ${escapeUp} "$case_dir/run-up"
    if ! "$case_dir/run-up" > "$case_dir/out" 2> "$case_dir/err"; then
      echo "case 3 failed:" >&2
      cat "$case_dir/err" >&2
      exit 1
    fi
    grep -Fq -- "resolves outside the view" "$case_dir/err" || fail "case 3: escape not logged"
    if grep -Fq -- "--bind" "$FAKE_MOUNT_LOG"; then
      fail "case 3: escaping symlink must not be bind-mounted"
    fi
    if grep -Fq -- "outside/secret" "$FAKE_MOUNT_LOG"; then
      fail "case 3: outside path must not appear in mount log"
    fi

    # Case 4: findmnt failure - fail closed
    setup_case case4
    materialize ${findmntFailUp} "$case_dir/run-up"
    if "$case_dir/run-up" > "$case_dir/out" 2> "$case_dir/err"; then
      fail "case 4: expected non-zero exit when findmnt fails"
    fi
    grep -Fq -- "is not hidden after the bind" "$case_dir/err" || fail "case 4: missing fail-closed message"

    # Case 5: FIFO (neither file nor directory) - fail closed
    setup_case case5
    mkfifo "$case_dir/source/pipe"
    materialize ${fifoUp} "$case_dir/run-up"
    if "$case_dir/run-up" > "$case_dir/out" 2> "$case_dir/err"; then
      fail "case 5: expected non-zero exit for FIFO"
    fi
    grep -Fq -- "neither a directory nor a file" "$case_dir/err" || fail "case 5: missing neither-file-nor-directory message"

    # Case 6a: viewDown when mounted - umount called
    setup_case case6a
    materialize ${downMounted} "$case_dir/run-down"
    "$case_dir/run-down" > "$case_dir/out" 2> "$case_dir/err" || fail "case 6a: viewDown must exit 0 when mounted"
    grep -Fq -- "-R -l $case_dir/view-run/home" "$FAKE_UMOUNT_LOG" || fail "case 6a: umount -R -l not called"

    # Case 6b: viewDown when not mounted - no umount, exit 0
    setup_case case6b
    materialize ${downUnmounted} "$case_dir/run-down"
    "$case_dir/run-down" > "$case_dir/out" 2> "$case_dir/err" || fail "case 6b: viewDown must exit 0 when not mounted"
    if [ -s "$FAKE_UMOUNT_LOG" ]; then
      fail "case 6b: umount must not be called when not mounted"
    fi

    printf '%s eval assertions, shellcheck, and 6 behavioral cases passed\n' "$eval_count" > "$out"
  ''
