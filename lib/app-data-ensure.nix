# SPDX-License-Identifier: MIT OR Apache-2.0
{
  mkAppDataEnsureScript =
    {
      lib,
      pkgs,
      resolved,
      zfsBin,
      name ? "app-data-ensure",
      mountRoot ? "",
      chownBin ? "${pkgs.coreutils}/bin/chown",
      chmodBin ? "${pkgs.coreutils}/bin/chmod",
      lnBin ? "${pkgs.coreutils}/bin/ln",
    }:
    let
      parent = resolved.appDataRoot;
      appData = resolved.appData or { };
      aliases = resolved.aliases or [ ];
      volNames = builtins.attrNames appData;
      datasets = map (vol: "${parent}/${vol}") volNames;
      summary = if datasets == [ ] then "(none)" else lib.concatStringsSep ", " datasets;

      aliasGuards = map (
        a:
        let
          oldDs = "${parent}/${a.name}";
          targetDs = "${parent}/${a.target}";
        in
        ''
          if "$zfs" list -H -o name ${lib.escapeShellArg oldDs} >/dev/null 2>&1 && ! "$zfs" list -H -o name ${lib.escapeShellArg targetDs} >/dev/null 2>&1; then
            printf 'app-data-ensure: old dataset %s exists without %s; rename it first; nothing done\n' ${lib.escapeShellArg oldDs} ${lib.escapeShellArg targetDs} >&2
            exit 1
          fi
        ''
      ) aliases;

      volumeSteps = map (
        vol:
        let
          entry = appData.${vol};
          ds = "${parent}/${vol}";
          mp = "${mountRoot}${entry.path}";
          rights = entry.rights or null;
          rightsLines =
            if rights == null then
              ""
            else
              ''
                ${lib.escapeShellArg chownBin} ${lib.escapeShellArg "${rights.owner}:${rights.group}"} ${lib.escapeShellArg mp}
                ${lib.escapeShellArg chmodBin} ${lib.escapeShellArg rights.mode} ${lib.escapeShellArg mp}
              '';
        in
        ''
          if ! "$zfs" list -H -o name ${lib.escapeShellArg ds} >/dev/null 2>&1; then
            "$zfs" create ${lib.escapeShellArg ds}
            printf 'app-data-ensure: created %s\n' ${lib.escapeShellArg ds}
          fi
          if [ "$("$zfs" get -H -o value mounted ${lib.escapeShellArg ds})" != yes ]; then
            "$zfs" mount ${lib.escapeShellArg ds}
          fi
          ${rightsLines}
        ''
      ) volNames;

      aliasLinks = map (
        a:
        let
          link = "${mountRoot}${a.path}";
        in
        ''
          if [ -L ${lib.escapeShellArg link} ] || [ ! -e ${lib.escapeShellArg link} ]; then
            ${lib.escapeShellArg lnBin} -sfn -- ${lib.escapeShellArg a.target} ${lib.escapeShellArg link}
          else
            printf 'app-data-ensure: %s exists and is no link; left alone\n' ${lib.escapeShellArg link} >&2
          fi
        ''
      ) aliases;
    in
    pkgs.writeShellScript name ''
      set -euo pipefail

      parent=${lib.escapeShellArg parent}
      zfs=${lib.escapeShellArg zfsBin}

      if [ "$("$zfs" get -H -o value mounted "$parent")" != yes ]; then
        printf 'app-data-ensure: parent dataset %s is not mounted; nothing done\n' "$parent" >&2
        exit 1
      fi

      ${lib.concatStringsSep "\n" aliasGuards}
      ${lib.concatStringsSep "\n" volumeSteps}
      ${lib.concatStringsSep "\n" aliasLinks}

      printf 'app-data-ensure: ensured %s\n' ${lib.escapeShellArg summary}
    '';
}
