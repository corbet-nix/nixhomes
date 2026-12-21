# SPDX-License-Identifier: MIT OR Apache-2.0
# Evaluates the shared nixhomes module via lib.evalModules with stubbed systemd.tmpfiles.rules and
# assertions options (no full NixOS build required).
{
  pkgs,
  lib ? pkgs.lib,
  homesModule,
}:
let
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
        homesModule
        cfg
      ];
    }).config;

  expect = cond: msg: if cond then true else throw "homes-module-eval: ${msg}";
  eq =
    a: b: msg:
    expect (a == b) "${msg}: expected ${builtins.toJSON b}, got ${builtins.toJSON a}";

  disabled = eval {
    nixhomes.enable = false;
  };

  enabled = eval {
    nixhomes = {
      enable = true;
      host = "server";
      inherit facts;
    };
  };

  noTmpfiles = eval {
    nixhomes = {
      enable = true;
      host = "server";
      inherit facts;
      tmpfiles.enable = false;
    };
  };

  vmFacts = facts // {
    systems = builtins.removeAttrs facts.systems [ "win" ];
    systemExceptions."dev-0/win".dirs = {
      home.mode = "0750";
      win.mode = "0770";
    };
  };

  vmDisks = [
    {
      purpose = "headless";
      os = "win";
      hosts = [
        "server"
        "laptop"
      ];
      domains = [ "win" ];
    }
    {
      purpose = "gpu";
      os = "win";
      hosts = [ "server" ];
      domains = [ "win-gpu" ];
    }
    {
      purpose = "golden";
      os = "win";
      hosts = [ "server" ];
      domains = [ "win-golden" ];
    }
    {
      purpose = "dev-0";
      os = "win";
      hosts = [ "server" ];
      domains = [ "win-dev-0" ];
    }
  ];

  withVms = eval {
    nixhomes = {
      enable = true;
      host = "server";
      facts = vmFacts;
      inherit vmDisks;
    };
  };

  broken = eval {
    nixhomes = {
      enable = true;
      host = "server";
      facts = facts // {
        homes.bad = {
          hosts = [ "server" ];
        };
      };
    };
  };

  failed = builtins.filter (a: !a.assertion) broken.assertions;

  results = [
    # 1. Disabled
    (eq disabled.nixhomes.resolved { } "disabled resolved is empty")
    (eq disabled.systemd.tmpfiles.rules [ ] "disabled tmpfiles rules are empty")
    (eq disabled.assertions [ ] "disabled assertions are empty")

    # 2. Enabled with examples/values.nix on server
    (eq enabled.nixhomes.resolved.root "/tank/homes" "enabled resolved root")
    (expect (enabled.assertions != [ ]) "enabled emits assertions")
    (expect (lib.all (a: a.assertion) enabled.assertions) "enabled assertions all pass")
    (eq enabled.systemd.tmpfiles.rules [
      "z /tank/homes/ci/bsd 0750 builder builder -"
      "z /tank/homes/ci/win 0750 builder builder -"
      "z /tank/homes/host 0755 root root -"
      "z /tank/homes/mac 0750 alice alice -"
      "z /tank/homes/seat 0755 root root -"
      "z /tank/homes/win 0750 alice alice -"
      "L /tank/apps/data/lin - - - - linux"
    ] "enabled tmpfiles rules match exact expected list (shared/desktop omitted)")

    # 3. tmpfiles.enable = false
    (eq noTmpfiles.systemd.tmpfiles.rules [ ] "tmpfiles disabled emits no rules")
    (eq noTmpfiles.nixhomes.resolved.root "/tank/homes" "tmpfiles disabled still resolves layout")
    (expect (noTmpfiles.assertions != [ ]) "tmpfiles disabled still emits assertions")
    (expect (lib.all (a: a.assertion) noTmpfiles.assertions) "tmpfiles disabled assertions pass")

    # 4. vmDisks provided
    (expect (withVms.assertions != [ ]) "vmDisks emits assertions")
    (expect (lib.all (a: a.assertion) withVms.assertions) "vmDisks assertions pass")
    (expect (withVms.nixhomes.resolved.drives ? "win-gpu") "vmDisks adds win-gpu drive key")
    (eq withVms.nixhomes.resolved.drives."win-gpu" withVms.nixhomes.resolved.drives.win
      "win-gpu maps to win seat drives"
    )
    (expect (withVms.nixhomes.resolved.drives ? "win-dev-0") "vmDisks adds win-dev-0 drive key")
    (eq withVms.nixhomes.resolved.drives."win-dev-0" withVms.nixhomes.resolved.drives."dev-0/win"
      "win-dev-0 maps to dev-0/win drives"
    )
    (expect (!(withVms.nixhomes.resolved.drives ? "win-golden")) "golden disk is excluded")

    # 5. Negative test: broken facts
    (expect (failed != [ ]) "broken facts produce a failed assertion")
    (expect (lib.any (
      a: lib.hasInfix "nixhomes (server)" a.message
    ) failed) "failed assertion message mentions nixhomes (server)")
  ];
in
pkgs.runCommand "homes-module-eval" { } ''
  echo ${toString (builtins.length (lib.filter (x: x) results))} assertions > $out
''
