{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.nixos.network.hotspot;
  hostUser = config.nixos.user;
  hostGroup = config.users.users.${hostUser}.group or "users";
  hotspotPkg = pkgs.nixos-hotspot;
  socketPath = "/run/nixos-hotspot/control.sock";
  stateDir = "/run/nixos-hotspot";

  defaultsJson = pkgs.writeText "nixos-hotspot-defaults.json" (builtins.toJSON {
    hostname = config.nixos.host;
    ssid = cfg.defaults.ssid;
    security = cfg.defaults.security;
    band = cfg.defaults.band;
    maxClients = cfg.defaults.maxClients;
    autoOffEnabled = cfg.defaults.autoOffEnabled;
    autoOffSeconds = cfg.defaults.autoOffSeconds;
  });

  daemonJson = pkgs.writeText "nixos-hotspot-daemon.json" (builtins.toJSON {
    socketPath = socketPath;
    stateDir = stateDir;
    allowedUser = hostUser;
    ipForwardPath = "/proc/sys/net/ipv4/ip_forward";
    subnet = "10.42.0.0/24";
    gateway = "10.42.0.1";
    dhcpStart = "10.42.0.10";
    dhcpEnd = "10.42.0.250";
    defaultBand = cfg.defaults.band;
    defaultMaxClients = cfg.defaults.maxClients;
    defaultAutoOffEnabled = cfg.defaults.autoOffEnabled;
    defaultAutoOffSeconds = cfg.defaults.autoOffSeconds;
  });

  cleanupScript = pkgs.writeShellApplication {
    name = "nixos-hotspot-cleanup";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.iptables
      pkgs.procps
    ];
    text = ''
      set -uo pipefail
      pidfile="${stateDir}/dnsmasq.pid"
      if [ -f "$pidfile" ]; then
        pid="$(cat "$pidfile" 2>/dev/null || true)"
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
          kill -TERM "$pid" 2>/dev/null || true
          sleep 0.2
          kill -KILL "$pid" 2>/dev/null || true
        fi
        rm -f "$pidfile"
      fi
      hpidfile="${stateDir}/hostapd.pid"
      if [ -f "$hpidfile" ]; then
        hpid="$(cat "$hpidfile" 2>/dev/null || true)"
        if [ -n "$hpid" ] && kill -0 "$hpid" 2>/dev/null; then
          kill -TERM "$hpid" 2>/dev/null || true
          sleep 0.2
          kill -KILL "$hpid" 2>/dev/null || true
        fi
        rm -f "$hpidfile"
      fi
      rm -f "${stateDir}/hostapd.conf"
      iptables -D FORWARD -j nixos-hotspot-fwd 2>/dev/null || true
      iptables -F nixos-hotspot-fwd 2>/dev/null || true
      iptables -X nixos-hotspot-fwd 2>/dev/null || true
      iptables -t nat -D POSTROUTING -j nixos-hotspot-nat 2>/dev/null || true
      iptables -t nat -F nixos-hotspot-nat 2>/dev/null || true
      iptables -t nat -X nixos-hotspot-nat 2>/dev/null || true
      iptables -D INPUT -j nixos-hotspot-in 2>/dev/null || true
      iptables -F nixos-hotspot-in 2>/dev/null || true
      iptables -X nixos-hotspot-in 2>/dev/null || true
    '';
  };
in {
  options.nixos.network.hotspot = {
    enable = lib.mkEnableOption "concurrent Wi-Fi / Ethernet Hotspot support (P2P-GO + dnsmasq)";

    defaults = {
      ssid = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional initial SSID seeded into Runtime Layer hotspot.json (null seeds <hostname>-hotspot).";
      };

      security = lib.mkOption {
        type = lib.types.enum [
          "wpa2-psk"
          "wpa2-wpa3-mixed"
          "wpa3-sae"
          "open"
        ];
        default = "wpa2-psk";
        description = "Initial encryption mode seeded into Runtime Layer hotspot.json.";
      };

      band = lib.mkOption {
        type = lib.types.enum [
          "2.4ghz"
          "5ghz"
        ];
        default = "2.4ghz";
        description = "Initial wireless band seeded into Runtime Layer hotspot.json.";
      };

      maxClients = lib.mkOption {
        type = lib.types.ints.between 1 16;
        default = 8;
        description = "Initial maximum concurrent clients seeded into Runtime Layer hotspot.json.";
      };

      autoOffEnabled = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Initial idle auto-off enabled flag seeded into Runtime Layer hotspot.json.";
      };

      autoOffSeconds = lib.mkOption {
        type = lib.types.ints.between 60 3600;
        default = 300;
        description = "Initial idle auto-off timeout in seconds seeded into Runtime Layer hotspot.json.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      pkgs.dnsmasq
      pkgs.hostapd
      pkgs.iptables
      pkgs.iw
      hotspotPkg
    ];

    environment.etc = {
      "nixos-hotspot/defaults.json".source = defaultsJson;
      "nixos-hotspot/daemon.json".source = daemonJson;
    };

    systemd.tmpfiles.rules = [
      "d ${stateDir} 0755 root ${hostGroup} -"
    ];

    systemd.sockets.nixos-hotspotd = {
      description = "Hotspot controller control socket";
      wantedBy = ["sockets.target"];
      socketConfig = {
        ListenStream = socketPath;
        SocketUser = "root";
        SocketGroup = hostGroup;
        SocketMode = "0660";
        DirectoryMode = "0755";
        RemoveOnStop = true;
      };
    };

    systemd.services.nixos-hotspotd = {
      description = "Concurrent P2P-GO Hotspot controller daemon";
      after = [
        "network.target"
        "wpa_supplicant.service"
        "nixos-hotspotd.socket"
      ];
      requires = ["nixos-hotspotd.socket"];
      serviceConfig = {
        Type = "simple";
        User = "root";
        ExecStart = "${hotspotPkg}/bin/nixos-hotspotd --config /etc/nixos-hotspot/daemon.json";
        ExecStopPost = "${cleanupScript}/bin/nixos-hotspot-cleanup";
        KillSignal = "SIGTERM";
        TimeoutStopSec = 10;
        Restart = "on-failure";
        RestartSec = 2;
      };
    };
  };
}
