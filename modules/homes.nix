# SPDX-License-Identifier: MIT OR Apache-2.0
{ config, lib, ... }:
let
  homesLib = import ../lib/homes.nix { };
  cfg = config.nixhomes;
  resolved = homesLib.layoutWithVms {
    inherit (cfg)
      facts
      host
      vmDisks
      seatPurposes
      excludePurposes
      ;
  };
  withRights = lib.filterAttrs (_: h: h.rights != null) resolved.homes;
in
{
  options.nixhomes = {
    enable = lib.mkEnableOption "declarative user homes layout, rule assertions, and tmpfiles enforcement";

    host = lib.mkOption {
      type = lib.types.str;
      description = "Host key in nixhomes.facts to resolve for this machine.";
    };

    facts = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Consumer homes facts attrset (same shape as examples/values.nix).";
    };

    vmDisks = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      default = [ ];
      description = "Optional VM disk rows passed to lib.homes.layoutWithVms to derive VM systems and domain-keyed drives.";
    };

    seatPurposes = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "headless"
        "gpu"
      ];
      description = "VM disk purposes that collapse into a per-OS seat system.";
    };

    excludePurposes = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "golden" ];
      description = "VM disk purposes excluded from becoming systems even when they declare domains.";
    };

    resolved = lib.mkOption {
      type = lib.types.attrs;
      readOnly = true;
      description = "Resolved homes layout for nixhomes.host (empty attrset when nixhomes.enable is false).";
    };

    tmpfiles.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Emit systemd-tmpfiles rules for home top-directory rights (z) and volume aliases (L).";
    };
  };

  config = lib.mkMerge [
    {
      nixhomes.resolved = if cfg.enable then resolved else { };
    }
    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = resolved.errors == [ ];
          message = "nixhomes (${cfg.host}): ${lib.concatStringsSep "; " resolved.errors}";
        }
      ];

      # `z` adjusts owner and mode of an existing directory and never creates a directory on an
      # unmounted dataset; `L` creates a relative symlink when the path is free and never replaces
      # an existing directory or file.
      systemd.tmpfiles.rules = lib.mkIf cfg.tmpfiles.enable (
        lib.mapAttrsToList (
          _: h: "z ${h.path} ${h.rights.mode} ${h.rights.owner} ${h.rights.group} -"
        ) withRights
        ++ map (a: "L ${a.path} - - - - ${a.target}") resolved.aliases
      );
    })
  ];
}
