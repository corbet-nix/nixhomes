# SPDX-License-Identifier: MIT OR Apache-2.0
{
  config,
  lib,
  pkgs,
  ...
}:
let
  appDataEnsureLib = import ../lib/app-data-ensure.nix;
  cfg = config.nixhomes.appDataEnsure;
in
{
  options.nixhomes.appDataEnsure = {
    enable = lib.mkEnableOption "idempotent creation and rights convergence of per-OS ZFS app-data volumes";

    serviceName = lib.mkOption {
      type = lib.types.str;
      default = "app-data-ensure";
      description = "Systemd service name for the ensure unit.";
    };

    zfsBin = lib.mkOption {
      type = lib.types.str;
      example = "/usr/bin/zfs";
      description = "Absolute path to the zfs executable (e.g. /usr/bin/zfs on system-manager or \${config.boot.zfs.package}/bin/zfs on NixOS).";
    };

    after = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "zfs-mount.service" ];
      description = "Units after which the ensure service runs.";
    };

    wants = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Units wanted by the ensure service.";
    };

    wantedBy = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "multi-user.target" ];
      description = "Targets pulling in the ensure service.";
    };

    conditionKernelCommandLine = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional systemd ConditionKernelCommandLine guard (for example to restrict to ZFS root boots).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.nixhomes.enable;
        message = "nixhomes.appDataEnsure requires nixhomes.enable = true";
      }
    ];

    systemd.services = lib.mkIf config.nixhomes.enable (
      let
        resolved = config.nixhomes.resolved;
        datasets = map (n: resolved.appData.${n}.dataset) (builtins.attrNames resolved.appData);
        ensureScript = appDataEnsureLib.mkAppDataEnsureScript {
          inherit lib pkgs resolved;
          zfsBin = cfg.zfsBin;
          name = cfg.serviceName;
        };
      in
      {
        ${cfg.serviceName} = {
          description = "Create the per-machine app-data volumes (${lib.concatStringsSep ", " datasets}) (idempotent)";
          inherit (cfg) after wants wantedBy;
          unitConfig = lib.optionalAttrs (cfg.conditionKernelCommandLine != null) {
            ConditionKernelCommandLine = cfg.conditionKernelCommandLine;
          };
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${ensureScript}";
          };
        };
      }
    );
  };
}
