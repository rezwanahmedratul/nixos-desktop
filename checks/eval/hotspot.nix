{
  lib,
  pkgs,
  checkLib,
}: let
  inherit (checkLib) vmCfg physicalCfg mkHostOverride failedMessages pkgNamesOf hasPkgExactOrPrefix;

  zbookCfg = physicalCfg;
  zbookUser = zbookCfg.nixos.user;
  zbookGroup = zbookCfg.users.users.${zbookUser}.group;

  vmFailed = failedMessages vmCfg;
  zbookFailed = failedMessages zbookCfg;

  vmSysPkgNames = pkgNamesOf vmCfg.environment.systemPackages;
  zbookSysPkgNames = pkgNamesOf zbookCfg.environment.systemPackages;

  customCfg =
    (mkHostOverride [
      {
        nixos.network.hotspot = {
          enable = true;
          defaults = {
            ssid = "lab-hotspot";
            security = "wpa2-wpa3-mixed";
            band = "2.4ghz";
            maxClients = 4;
            autoOffEnabled = false;
            autoOffSeconds = 600;
          };
        };
      }
    ]).config;
  customFailed = failedMessages customCfg;
  customDrv = builtins.unsafeDiscardStringContext customCfg.system.build.toplevel.drvPath;
  vmDrv = builtins.unsafeDiscardStringContext vmCfg.system.build.toplevel.drvPath;
  zbookDrv = builtins.unsafeDiscardStringContext zbookCfg.system.build.toplevel.drvPath;

  hasBroadPasswordlessSudo = cfg:
    lib.any (
      rule:
        lib.any (
          cmd:
            (cmd.command or "")
            == "ALL"
            && lib.elem "NOPASSWD" (cmd.options or [])
        )
        (rule.commands or [])
    ) (cfg.security.sudo.extraRules or []);

  hotspotSocket = zbookCfg.systemd.sockets.nixos-hotspotd or null;
  hotspotService = zbookCfg.systemd.services.nixos-hotspotd or null;
in {
  eval-hotspot =
    assert lib.assertMsg (vmFailed == []) "vm failed assertions: ${lib.concatStringsSep "; " vmFailed}";
    assert lib.assertMsg (zbookFailed == []) "zbook failed assertions: ${lib.concatStringsSep "; " zbookFailed}";
    assert lib.assertMsg (customFailed == []) "custom hotspot failed assertions: ${lib.concatStringsSep "; " customFailed}";
    # Defaults to false on generic/VM hosts with no hotspot units or packages
    assert lib.assertMsg (!vmCfg.nixos.network.hotspot.enable) "hotspot must default to false on vm host";
    assert lib.assertMsg (!(vmCfg.systemd.services ? nixos-hotspotd)) "vm host must not declare nixos-hotspotd service";
    assert lib.assertMsg (!(vmCfg.systemd.sockets ? nixos-hotspotd)) "vm host must not declare nixos-hotspotd socket";
    assert lib.assertMsg (!(hasPkgExactOrPrefix "nixos-hotspot" vmSysPkgNames)) "vm host must not install nixos-hotspot";
    assert lib.assertMsg (!(hasPkgExactOrPrefix "dnsmasq" vmSysPkgNames)) "vm host must not install dnsmasq when hotspot disabled";
    # Enabled on zbook with required runtime packages
    assert lib.assertMsg zbookCfg.nixos.network.hotspot.enable "zbook must enable nixos.network.hotspot";
    assert lib.assertMsg (hasPkgExactOrPrefix "dnsmasq" zbookSysPkgNames) "zbook must install dnsmasq";
    assert lib.assertMsg (hasPkgExactOrPrefix "hostapd" zbookSysPkgNames) "zbook must install hostapd";
    assert lib.assertMsg (hasPkgExactOrPrefix "iptables" zbookSysPkgNames) "zbook must install iptables";
    assert lib.assertMsg (hasPkgExactOrPrefix "iw" zbookSysPkgNames) "zbook must install iw";
    assert lib.assertMsg (hasPkgExactOrPrefix "nixos-hotspot" zbookSysPkgNames) "zbook must install nixos-hotspot CLI";
    # Privileged helper daemon + socket with scoped authorization (no broad passwordless sudo)
    assert lib.assertMsg (hotspotService != null) "zbook must declare systemd.services.nixos-hotspotd";
    assert lib.assertMsg (hotspotSocket != null) "zbook must declare systemd.sockets.nixos-hotspotd";
    assert lib.assertMsg ((hotspotSocket.socketConfig.SocketMode or "") == "0660") "nixos-hotspotd socket mode must be 0660";
    assert lib.assertMsg ((hotspotSocket.socketConfig.SocketUser or "") == "root") "nixos-hotspotd socket user must be root";
    assert lib.assertMsg ((hotspotSocket.socketConfig.SocketGroup or "") == zbookGroup) "nixos-hotspotd socket group must match host user group";
    assert lib.assertMsg ((hotspotService.serviceConfig.User or "root") == "root") "nixos-hotspotd service must run as root";
    assert lib.assertMsg (!(hasBroadPasswordlessSudo zbookCfg)) "zbook must not grant broad passwordless sudo (NOPASSWD ALL)";
    assert lib.assertMsg (!(hasBroadPasswordlessSudo customCfg)) "custom hotspot host must not grant broad passwordless sudo (NOPASSWD ALL)";
    # No top-bar icon keys introduced (ADR-0016 / ADR-0019)
    assert lib.assertMsg (!(zbookCfg.nixos.bar.show ? hotspot)) "nixos.bar.show must not contain hotspot";
    assert lib.assertMsg (!(lib.elem "hotspot" zbookCfg.nixos.bar.clockActions)) "nixos.bar.clockActions must not contain hotspot";
    # Optional declarative seed defaults evaluate cleanly
    assert lib.assertMsg (customCfg.nixos.network.hotspot.defaults.ssid == "lab-hotspot") "custom hotspot default ssid mismatch";
    assert lib.assertMsg (customCfg.nixos.network.hotspot.defaults.security == "wpa2-wpa3-mixed") "custom hotspot default security mismatch";
    assert lib.assertMsg (customCfg.nixos.network.hotspot.defaults.maxClients == 4) "custom hotspot default maxClients mismatch";
    assert lib.assertMsg (!customCfg.nixos.network.hotspot.defaults.autoOffEnabled) "custom hotspot default autoOffEnabled mismatch";
    assert lib.assertMsg (customCfg.nixos.network.hotspot.defaults.autoOffSeconds == 600) "custom hotspot default autoOffSeconds mismatch";
      pkgs.runCommand "eval-hotspot" {} ''
        printf '%s\n%s\n%s\n' \
          ${lib.escapeShellArg vmDrv} \
          ${lib.escapeShellArg zbookDrv} \
          ${lib.escapeShellArg customDrv} > $out
      '';
}
