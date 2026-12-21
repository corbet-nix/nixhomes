# SPDX-License-Identifier: MIT OR Apache-2.0
{
  mkViewScripts =
    {
      lib,
      pkgs,
      source,
      hiddenPaths,
      viewDir ? "/run/vm-share-view",
      viewHome ? "${viewDir}/home",
      name ? "vm-share-view",
      runtimePath ? lib.makeBinPath [
        pkgs.coreutils
        pkgs.util-linux
      ],
    }:
    let
      hideCalls = lib.concatStringsSep "\n" (
        map (p: "  hide ${lib.escapeShellArg p} || exit 1") hiddenPaths
      );
    in
    {
      inherit viewDir viewHome;
      viewUp = pkgs.writeShellScript "${name}-up" ''
        set -eu

        export PATH=${lib.escapeShellArg runtimePath}
        view=${lib.escapeShellArg viewHome}
        empty_dir=${lib.escapeShellArg "${viewDir}/empty-dir"}
        empty_file=${lib.escapeShellArg "${viewDir}/empty-file"}

        install -d -m 0755 ${lib.escapeShellArg viewDir} "$view"

        if mountpoint -q "$view"; then
          umount -R -l "$view"
        fi

        install -d -m 0555 "$empty_dir"
        install -m 0444 /dev/null "$empty_file"

        mount --rbind ${lib.escapeShellArg source} "$view"
        mount --make-rslave "$view"

        n=0
        hide() {
          t="$view/$1"
          if [ ! -e "$t" ] && [ ! -L "$t" ]; then
            return 0
          fi
          r=$(realpath -e -- "$t" 2>/dev/null) || return 0
          case "$r" in
            "$view"/*)
              ;;
            *)
              echo "${name}: $1 resolves outside the view: NOT hidden" >&2
              return 0
              ;;
          esac
          if [ -d "$r" ]; then
            mount --bind -o ro,nosuid,nodev,noexec "$empty_dir" "$r"
          elif [ -f "$r" ]; then
            mount --bind -o ro,nosuid,nodev,noexec "$empty_file" "$r"
          else
            echo "${name}: $1 is neither a directory nor a file: NOT hidden" >&2
            return 1
          fi
          if ! findmnt -n -M "$r" > /dev/null; then
            echo "${name}: $1 is not hidden after the bind" >&2
            return 1
          fi
          n=$((n + 1))
        }

        ${hideCalls}

        echo "${name}: ${source} -> $view, $n paths hidden"
      '';
      viewDown = pkgs.writeShellScript "${name}-down" ''
        set -eu

        export PATH=${lib.escapeShellArg runtimePath}

        if mountpoint -q ${lib.escapeShellArg viewHome}; then
          umount -R -l ${lib.escapeShellArg viewHome}
        fi

        exit 0
      '';
    };
}
