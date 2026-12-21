# SPDX-License-Identifier: MIT OR Apache-2.0
{
  config,
  lib,
  pkgs,
  ...
}:
let
  viewLib = import ../lib/view.nix;
  cfg = config.nixhomes.shareViews;
  enabledViews = lib.filterAttrs (_: v: v.enable) cfg;

  validHiddenPath =
    p:
    let
      segs = lib.splitString "/" p;
    in
    p != "" && p != "." && !(lib.hasPrefix "/" p) && !(builtins.elem ".." segs);

  viewAssertions = lib.flatten (
    lib.mapAttrsToList (
      n: v:
      map (p: {
        assertion = validHiddenPath p;
        message = "nixhomes.shareViews.${n}.hiddenPaths entry ${lib.escapeShellArg p} must be a non-empty relative path below the view, not \".\" or absolute or containing a \"..\" segment";
      }) v.hiddenPaths
    ) enabledViews
  );
in
{
  options.nixhomes.shareViews = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Whether to declare this home view service.";
            };
            serviceName = lib.mkOption {
              type = lib.types.str;
              default = name;
              description = "Systemd unit name for this view.";
            };
            source = lib.mkOption {
              type = lib.types.str;
              description = "Source home directory path to project into the view.";
            };
            hiddenPaths = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = "Relative paths below source masked with empty read-only nodes inside the view.";
            };
            viewDir = lib.mkOption {
              type = lib.types.str;
              default = "/run/${name}";
              description = "Runtime parent directory holding the view and its empty mask nodes.";
            };
            viewHome = lib.mkOption {
              type = lib.types.str;
              default = "${config.viewDir}/home";
              description = "Mounted view directory path served to consumers.";
            };
            description = lib.mkOption {
              type = lib.types.str;
              default = "Home view ${name} of ${config.source} with hidden paths masked";
              description = "Systemd unit description for this view.";
            };
            after = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ "local-fs.target" ];
              description = "Units after which this view is mounted.";
            };
            wantedBy = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ "multi-user.target" ];
              description = "Targets pulling in this view service.";
            };
            viewUp = lib.mkOption {
              type = lib.types.package;
              readOnly = true;
              description = "Generated ExecStart script for this view.";
            };
            viewDown = lib.mkOption {
              type = lib.types.package;
              readOnly = true;
              description = "Generated ExecStop script for this view.";
            };
          };

          config = {
            viewUp =
              (viewLib.mkViewScripts {
                inherit lib pkgs;
                inherit (config)
                  source
                  hiddenPaths
                  viewDir
                  viewHome
                  ;
                name = config.serviceName;
              }).viewUp;
            viewDown =
              (viewLib.mkViewScripts {
                inherit lib pkgs;
                inherit (config)
                  source
                  hiddenPaths
                  viewDir
                  viewHome
                  ;
                name = config.serviceName;
              }).viewDown;
          };
        }
      )
    );
    default = { };
    description = "Home bind-mount views (shareViews) projected with hidden paths masked.";
  };

  config = {
    assertions = viewAssertions;

    systemd.services = lib.mapAttrs' (
      _: v:
      lib.nameValuePair v.serviceName {
        inherit (v) description wantedBy after;
        unitConfig.RequiresMountsFor = v.source;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${v.viewUp}";
          ExecStop = "${v.viewDown}";
        };
      }
    ) enabledViews;
  };
}
