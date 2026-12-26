"""Privileged root-owned Hotspot controller daemon (nixos-hotspotd)."""

from __future__ import annotations

import argparse
import json
import os
import pwd
import re
import shutil
import signal
import socket
import struct
import subprocess
import sys
import threading
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

from hotspot_common import (  # noqa: E402
    DEFAULT_DHCP_END,
    DEFAULT_DHCP_START,
    DEFAULT_GATEWAY,
    DEFAULT_IP_FORWARD_PATH,
    DEFAULT_SOCKET_PATH,
    DEFAULT_STATE_DIR,
    DEFAULT_SUBNET,
    ValidationError,
    build_status,
    validate_config,
)

WPA_BUS = "fi.w1.wpa_supplicant1"
WPA_ROOT = "/fi/w1/wpa_supplicant1"
WPA_IFACE = "fi.w1.wpa_supplicant1.Interface"
WPA_P2P = "fi.w1.wpa_supplicant1.Interface.P2PDevice"

CHAIN_IN = "nixos-hotspot-in"
CHAIN_FWD = "nixos-hotspot-fwd"
CHAIN_NAT = "nixos-hotspot-nat"


class HotspotError(RuntimeError):
    """Raised when a Hotspot backend operation fails."""


@dataclass
class HotspotState:
    state: str = "off"
    config: dict[str, Any] = field(default_factory=dict)
    mode: str | None = None
    go_iface: str | None = None
    go_obj_path: str | None = None
    p2p_parent_path: str | None = None
    sta_iface: str | None = None
    pg_path: str | None = None
    uplink: str | None = None
    uplink_type: str | None = None
    frequency: int | None = None
    dnsmasq_proc: subprocess.Popen[str] | None = None
    iptables_applied: bool = False
    saved_ip_forward: str | None = None
    error: str | None = None


def _run(
    cmd: list[str],
    *,
    check: bool = True,
    timeout: float = 15.0,
) -> subprocess.CompletedProcess[str]:
    try:
        proc = subprocess.run(
            cmd,
            shell=False,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except OSError as exc:
        if check:
            raise HotspotError(f"Failed to execute {cmd[0]}: {exc}") from exc
        return subprocess.CompletedProcess(cmd, 127, "", str(exc))
    if check and proc.returncode != 0:
        msg = (proc.stderr or proc.stdout or f"exit {proc.returncode}").strip()
        raise HotspotError(f"{cmd[0]} failed: {msg}")
    return proc


def _busctl_json(args: list[str], *, check: bool = True) -> Any:
    proc = _run(["busctl", "--json=short", *args], check=check)
    if proc.returncode != 0:
        return None
    out = proc.stdout.strip()
    if not out:
        return None
    return json.loads(out)


def _parse_iw_dev() -> list[dict[str, str]]:
    proc = _run(["iw", "dev"], check=False)
    if proc.returncode != 0:
        return []
    items: list[dict[str, str]] = []
    cur: dict[str, str] | None = None
    for raw in proc.stdout.splitlines():
        line = raw.strip()
        if line.startswith("Interface "):
            if cur:
                items.append(cur)
            cur = {"ifname": line.split()[1]}
        elif line.startswith("Unnamed/non-netdev interface"):
            if cur:
                items.append(cur)
            cur = {"ifname": ""}
        elif cur is not None:
            if line.startswith("addr "):
                cur["addr"] = line.split()[1]
            elif line.startswith("type "):
                cur["type"] = line.split()[1]
            elif line.startswith("ssid "):
                cur["ssid"] = line[5:].strip()
    if cur:
        items.append(cur)
    return items


def _find_sta_and_p2p_mac(devs: list[dict[str, str]]) -> tuple[str | None, str | None]:
    sta_iface = None
    p2p_mac = None
    sta_mac = None
    for d in devs:
        dtype = d.get("type", "")
        if dtype == "P2P-device" and d.get("addr"):
            p2p_mac = d["addr"]
        elif dtype == "managed" and d.get("ifname"):
            sta_iface = d["ifname"]
            if d.get("addr"):
                sta_mac = d["addr"]
    return sta_iface, (p2p_mac or sta_mac)


def _classify_uplink(ifname: str | None, sta_iface: str | None) -> str | None:
    if not ifname:
        return None
    lower = ifname.lower()
    if lower == "cloudflarewarp" or lower.startswith(("tun", "wg", "warp")):
        return "vpn"
    if (sta_iface and ifname == sta_iface) or lower.startswith("wl"):
        return "wifi"
    if lower.startswith(("en", "eth")):
        return "ethernet"
    return "other"


def detect_uplink(sta_iface: str | None = None) -> tuple[str | None, str | None]:
    proc = _run(["ip", "-j", "route", "get", "1.1.1.1"], check=False)
    if proc.returncode == 0 and proc.stdout.strip():
        try:
            routes = json.loads(proc.stdout)
            if isinstance(routes, list) and routes and routes[0].get("dev"):
                dev = str(routes[0]["dev"])
                return dev, _classify_uplink(dev, sta_iface)
        except json.JSONDecodeError:
            pass
    proc2 = _run(["ip", "-j", "route", "show", "default"], check=False)
    if proc2.returncode == 0 and proc2.stdout.strip():
        try:
            routes = json.loads(proc2.stdout)
            if isinstance(routes, list) and routes and routes[0].get("dev"):
                dev = str(routes[0]["dev"])
                return dev, _classify_uplink(dev, sta_iface)
        except json.JSONDecodeError:
            pass
    return None, None


def probe_capabilities(default_max_clients: int = 8) -> dict[str, Any]:
    devs = _parse_iw_dev()
    sta_iface, _ = _find_sta_and_p2p_mac(devs)
    uplink, uplink_type = detect_uplink(sta_iface)
    concurrent_required = sta_iface is not None and any(d.get("ssid") for d in devs if d.get("ifname") == sta_iface)

    proc = _run(["iw", "list"], check=False)
    iw_text = proc.stdout if proc.returncode == 0 else ""

    band1_freqs: list[tuple[int, int, str]] = []
    band2_freqs: list[tuple[int, int, str]] = []
    current_band = 0
    freq_re = re.compile(r"\*\s+(\d+)(?:\.\d+)?\s+MHz\s+\[(\d+)\](.*)")

    for line in iw_text.splitlines():
        stripped = line.strip()
        if stripped.startswith("Band 1:"):
            current_band = 1
            continue
        if stripped.startswith("Band 2:"):
            current_band = 2
            continue
        if stripped.startswith("valid interface combinations:") or stripped.startswith("Band 4:"):
            current_band = 0
            continue
        m = freq_re.match(stripped)
        if m and current_band in (1, 2):
            freq = int(m.group(1))
            chan = int(m.group(2))
            flags = m.group(3)
            if current_band == 1:
                band1_freqs.append((freq, chan, flags))
            else:
                band2_freqs.append((freq, chan, flags))

    def _pick_usable(entries: list[tuple[int, int, str]], prefer_chan: int) -> tuple[int, int] | None:
        usable = [
            (f, c)
            for (f, c, flags) in entries
            if "disabled" not in flags and "no IR" not in flags and "radar detection" not in flags
        ]
        for f, c in usable:
            if c == prefer_chan:
                return f, c
        return usable[0] if usable else None

    b24 = _pick_usable(band1_freqs, 6)
    b5 = _pick_usable(band2_freqs, 36)

    if b24:
        band24_cap = {"available": True, "frequency": b24[0], "channel": b24[1], "reason": None}
    else:
        band24_cap = {
            "available": False,
            "frequency": None,
            "channel": None,
            "reason": "No usable 2.4 GHz channel available for hotspot operation.",
        }

    if b5:
        band5_cap = {"available": True, "frequency": b5[0], "channel": b5[1], "reason": None}
    elif band2_freqs and all("no IR" in fl or "disabled" in fl for _, _, fl in band2_freqs):
        band5_cap = {
            "available": False,
            "frequency": None,
            "channel": None,
            "reason": "5 GHz hotspot unavailable: all channels are marked 'no IR' by firmware regulatory policy.",
        }
    else:
        band5_cap = {
            "available": False,
            "frequency": None,
            "channel": None,
            "reason": "5 GHz hotspot unavailable on this wireless adapter.",
        }

    modes: list[str] = []
    if "P2P-GO" in iw_text:
        modes.append("p2p-go")
    if not concurrent_required and "* AP\n" in iw_text:
        modes.append("ap")

    supported = bool(modes) and band24_cap["available"]

    return {
        "supported": supported,
        "modes": modes,
        "bands": {
            "2.4ghz": band24_cap,
            "5ghz": band5_cap,
        },
        "security": {
            "wpa2-psk": {"available": True, "reason": None},
            "wpa2-wpa3-mixed": {"available": True, "reason": None},
            "wpa3-sae": {"available": True, "reason": None},
            "open": {"available": True, "reason": None},
        },
        "uplink": {
            "interface": uplink,
            "type": uplink_type,
            "concurrentRequired": concurrent_required,
        },
        "maxClientsRange": {"min": 1, "max": 16, "default": default_max_clients},
    }


def _find_p2p_parent_path(sta_iface: str | None) -> str:
    data = _busctl_json(["get-property", WPA_BUS, WPA_ROOT, WPA_BUS, "Interfaces"])
    ifaces = data.get("data", []) if isinstance(data, dict) else []
    fallback = None
    for obj in ifaces:
        info = _busctl_json(["get-property", WPA_BUS, obj, WPA_IFACE, "Ifname"], check=False)
        ifname = info.get("data", "") if isinstance(info, dict) else ""
        if ifname.startswith("p2p-dev-"):
            return obj
        if sta_iface and ifname == sta_iface:
            fallback = obj
        elif fallback is None and ifname and not ifname.startswith("p2p-"):
            fallback = obj
    if fallback:
        return fallback
    raise HotspotError("No suitable wpa_supplicant P2P interface found.")


def _build_persistent_group_args(cfg: dict[str, Any], bssid: str) -> list[str]:
    entries: list[tuple[str, str, str]] = [
        ("ssid", "s", cfg["ssid"]),
        ("bssid", "s", bssid),
        ("mode", "u", "3"),
    ]
    sec = cfg["security"]
    if sec == "wpa2-psk":
        entries.extend(
            [
                ("key_mgmt", "s", "WPA-PSK"),
                ("proto", "s", "RSN"),
                ("psk", "s", cfg["password"]),
            ]
        )
    elif sec == "wpa2-wpa3-mixed":
        entries.extend(
            [
                ("key_mgmt", "s", "WPA-PSK SAE"),
                ("proto", "s", "RSN"),
                ("ieee80211w", "u", "1"),
                ("psk", "s", cfg["password"]),
            ]
        )
    elif sec == "wpa3-sae":
        entries.extend(
            [
                ("key_mgmt", "s", "SAE"),
                ("proto", "s", "RSN"),
                ("ieee80211w", "u", "2"),
                ("psk", "s", cfg["password"]),
            ]
        )
    elif sec == "open":
        entries.append(("key_mgmt", "s", "NONE"))

    args: list[str] = ["a{sv}", str(len(entries))]
    for key, sig, val in entries:
        args.extend([key, sig, val])
    return args


class HotspotController:
    def __init__(self, daemon_cfg: dict[str, Any]) -> None:
        self.cfg = daemon_cfg
        self.state_dir = Path(daemon_cfg.get("stateDir", DEFAULT_STATE_DIR))
        self.ip_forward_path = Path(daemon_cfg.get("ipForwardPath", DEFAULT_IP_FORWARD_PATH))
        self.subnet = str(daemon_cfg.get("subnet", DEFAULT_SUBNET))
        self.gateway = str(daemon_cfg.get("gateway", DEFAULT_GATEWAY))
        self.dhcp_start = str(daemon_cfg.get("dhcpStart", DEFAULT_DHCP_START))
        self.dhcp_end = str(daemon_cfg.get("dhcpEnd", DEFAULT_DHCP_END))
        self.default_max_clients = int(daemon_cfg.get("defaultMaxClients", 8))
        self.lock = threading.Lock()
        self.rt = HotspotState()
        self.state_dir.mkdir(parents=True, exist_ok=True)

    def _status_dict(self, cfg_override: dict[str, Any] | None = None) -> dict[str, Any]:
        cfg = self.rt.config or cfg_override or {}
        return build_status(
            state=self.rt.state,
            config=cfg,
            mode=self.rt.mode,
            interface=self.rt.go_iface,
            uplink=self.rt.uplink,
            uplink_type=self.rt.uplink_type,
            gateway=self.gateway,
            subnet=self.subnet,
            frequency=self.rt.frequency,
            clients=[],
            idle_seconds_remaining=None,
            error=self.rt.error,
        )

    def _cleanup_iptables(self) -> None:
        # Remove jump rules first, then flush & delete chains (ignore missing).
        for table, parent, chain in (
            ("filter", "INPUT", CHAIN_IN),
            ("filter", "FORWARD", CHAIN_FWD),
            ("nat", "POSTROUTING", CHAIN_NAT),
        ):
            base = ["iptables"] + (["-t", table] if table != "filter" else [])
            _run([*base, "-D", parent, "-j", chain], check=False)
            _run([*base, "-F", chain], check=False)
            _run([*base, "-X", chain], check=False)
        self.rt.iptables_applied = False

    def _apply_iptables(self, go_iface: str, uplink: str) -> None:
        self._cleanup_iptables()
        cmds = [
            ["iptables", "-N", CHAIN_IN],
            ["iptables", "-A", CHAIN_IN, "-i", go_iface, "-p", "udp", "--dport", "67", "-j", "ACCEPT"],
            ["iptables", "-A", CHAIN_IN, "-i", go_iface, "-p", "udp", "--dport", "53", "-j", "ACCEPT"],
            ["iptables", "-A", CHAIN_IN, "-i", go_iface, "-p", "tcp", "--dport", "53", "-j", "ACCEPT"],
            ["iptables", "-I", "INPUT", "1", "-j", CHAIN_IN],
            ["iptables", "-N", CHAIN_FWD],
            ["iptables", "-A", CHAIN_FWD, "-i", go_iface, "-o", uplink, "-j", "ACCEPT"],
            [
                "iptables",
                "-A",
                CHAIN_FWD,
                "-i",
                uplink,
                "-o",
                go_iface,
                "-m",
                "conntrack",
                "--ctstate",
                "ESTABLISHED,RELATED",
                "-j",
                "ACCEPT",
            ],
            ["iptables", "-I", "FORWARD", "1", "-j", CHAIN_FWD],
            ["iptables", "-t", "nat", "-N", CHAIN_NAT],
            [
                "iptables",
                "-t",
                "nat",
                "-A",
                CHAIN_NAT,
                "-s",
                self.subnet,
                "-o",
                uplink,
                "-j",
                "MASQUERADE",
            ],
            ["iptables", "-t", "nat", "-I", "POSTROUTING", "1", "-j", CHAIN_NAT],
        ]
        self.rt.iptables_applied = True
        for cmd in cmds:
            _run(cmd, check=True)

    def _teardown_locked(self) -> None:
        # 1. Stop dnsmasq
        proc = self.rt.dnsmasq_proc
        self.rt.dnsmasq_proc = None
        if proc is not None:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=2)
            if proc.stderr is not None:
                proc.stderr.close()
        (self.state_dir / "dnsmasq.pid").unlink(missing_ok=True)

        # 2. Remove iptables chains
        self._cleanup_iptables()

        # 3. Restore ip_forward
        if self.rt.saved_ip_forward is not None:
            try:
                self.ip_forward_path.write_text(f"{self.rt.saved_ip_forward}\n", encoding="utf-8")
            except OSError:
                pass
            self.rt.saved_ip_forward = None

        # 4. Tear down P2P-GO interface (NEVER touch STA interface!)
        go_iface = self.rt.go_iface
        sta_iface = self.rt.sta_iface
        go_obj = self.rt.go_obj_path
        if go_iface and go_iface != sta_iface and go_iface.startswith("p2p-"):
            if not go_obj:
                res = _busctl_json(
                    ["call", WPA_BUS, WPA_ROOT, WPA_BUS, "GetInterface", "s", go_iface],
                    check=False,
                )
                if isinstance(res, dict) and res.get("data"):
                    go_obj = str(res["data"])
            if go_obj:
                _busctl_json(["call", WPA_BUS, go_obj, WPA_P2P, "Disconnect"], check=False)
                _run(["busctl", "call", WPA_BUS, WPA_ROOT, WPA_BUS, "RemoveInterface", "o", go_obj], check=False)
        self.rt.go_iface = None
        self.rt.go_obj_path = None

        # 5. Remove persistent group we created
        if self.rt.pg_path and self.rt.p2p_parent_path:
            _run(
                [
                    "busctl",
                    "call",
                    WPA_BUS,
                    self.rt.p2p_parent_path,
                    WPA_P2P,
                    "RemovePersistentGroup",
                    "o",
                    self.rt.pg_path,
                ],
                check=False,
            )
        self.rt.pg_path = None
        self.rt.p2p_parent_path = None
        self.rt.mode = None
        self.rt.frequency = None
        self.rt.uplink = None
        self.rt.uplink_type = None

    def _start_locked(self, cfg: dict[str, Any]) -> dict[str, Any]:
        if self.rt.state == "on":
            return {"ok": True, "status": self._status_dict(cfg)}

        self.rt.state = "starting"
        self.rt.error = None
        self.rt.config = cfg

        try:
            caps = probe_capabilities(self.default_max_clients)
            band_info = caps["bands"].get(cfg["band"])
            if not band_info or not band_info["available"]:
                reason = band_info["reason"] if band_info else f"Band {cfg['band']} unavailable."
                raise HotspotError(reason)
            freq = int(band_info["frequency"])

            devs_before = _parse_iw_dev()
            before_ifaces = {d["ifname"] for d in devs_before if d.get("ifname")}
            sta_iface, bssid = _find_sta_and_p2p_mac(devs_before)
            if not bssid:
                raise HotspotError("Unable to determine wireless P2P device MAC address.")
            self.rt.sta_iface = sta_iface

            uplink, uplink_type = detect_uplink(sta_iface)
            if not uplink:
                raise HotspotError("No active uplink route detected.")
            self.rt.uplink = uplink
            self.rt.uplink_type = uplink_type

            parent_path = _find_p2p_parent_path(sta_iface)
            self.rt.p2p_parent_path = parent_path

            pg_args = _build_persistent_group_args(cfg, bssid)
            pg_res = _busctl_json(
                ["call", WPA_BUS, parent_path, WPA_P2P, "AddPersistentGroup", *pg_args],
                check=True,
            )
            pg_path = pg_res.get("data") if isinstance(pg_res, dict) else None
            if not pg_path:
                raise HotspotError("wpa_supplicant AddPersistentGroup returned no object path.")
            self.rt.pg_path = str(pg_path)

            _run(
                [
                    "busctl",
                    "call",
                    WPA_BUS,
                    parent_path,
                    WPA_P2P,
                    "GroupAdd",
                    "a{sv}",
                    "2",
                    "persistent_group_object",
                    "o",
                    self.rt.pg_path,
                    "frequency",
                    "i",
                    str(freq),
                ],
                check=True,
            )

            go_iface = None
            deadline = time.time() + 10.0
            while time.time() < deadline:
                devs_now = _parse_iw_dev()
                for d in devs_now:
                    name = d.get("ifname", "")
                    if name and name not in before_ifaces and d.get("type") == "P2P-GO":
                        go_iface = name
                        break
                if go_iface:
                    break
                time.sleep(0.1)

            if not go_iface:
                raise HotspotError("Timed out waiting for P2P-GO virtual interface.")
            self.rt.go_iface = go_iface
            self.rt.mode = "p2p-go"
            self.rt.frequency = freq

            go_res = _busctl_json(
                ["call", WPA_BUS, WPA_ROOT, WPA_BUS, "GetInterface", "s", go_iface],
                check=False,
            )
            if isinstance(go_res, dict) and go_res.get("data"):
                self.rt.go_obj_path = str(go_res["data"])

            if shutil.which("nmcli"):
                _run(["nmcli", "device", "set", go_iface, "managed", "no"], check=False)

            _run(["ip", "addr", "flush", "dev", go_iface], check=True)
            _run(["ip", "addr", "add", f"{self.gateway}/24", "dev", go_iface], check=True)
            _run(["ip", "link", "set", go_iface, "up"], check=True)

            # Save & enable IPv4 forwarding
            try:
                prev = self.ip_forward_path.read_text(encoding="utf-8").strip()
            except OSError:
                prev = "0"
            self.rt.saved_ip_forward = prev
            self.ip_forward_path.write_text("1\n", encoding="utf-8")

            # Apply firewall + NAT rules
            self._apply_iptables(go_iface, uplink)

            # Start isolated dnsmasq
            lease_file = self.state_dir / "dnsmasq.leases"
            pid_file = self.state_dir / "dnsmasq.pid"
            lease_file.touch(exist_ok=True)
            os.chmod(lease_file, 0o644)

            dm_cmd = [
                "dnsmasq",
                "--keep-in-foreground",
                "--conf-file=/dev/null",
                "--user=root",
                f"--interface={go_iface}",
                "--bind-dynamic",
                "--except-interface=lo",
                f"--listen-address={self.gateway}",
                f"--dhcp-range={self.dhcp_start},{self.dhcp_end},255.255.255.0,12h",
                f"--dhcp-leasefile={lease_file}",
                f"--dhcp-lease-max={cfg['maxClients']}",
                f"--dhcp-option=option:router,{self.gateway}",
                f"--dhcp-option=option:dns-server,{self.gateway}",
                f"--pid-file={pid_file}",
                "--no-hosts",
                "--local-service",
                "--domain=hotspot.local",
                "--log-facility=-",
            ]
            proc = subprocess.Popen(
                dm_cmd,
                shell=False,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.rt.dnsmasq_proc = proc
            time.sleep(0.2)
            if proc.poll() is not None:
                err_txt = (proc.stderr.read() if proc.stderr else "").strip()
                raise HotspotError(f"dnsmasq failed to start: {err_txt or f'exit {proc.returncode}'}")

            self.rt.state = "on"
            self.rt.error = None
            return {"ok": True, "status": self._status_dict(cfg)}
        except Exception as exc:
            self._teardown_locked()
            self.rt.state = "error"
            self.rt.error = str(exc)
            return {"ok": False, "error": str(exc), "status": self._status_dict(cfg)}

    def handle_request(self, req: dict[str, Any]) -> dict[str, Any]:
        action = req.get("action")
        if action not in ("start", "stop", "toggle", "status", "capabilities"):
            return {"ok": False, "error": f"Unknown action: {action!r}"}

        with self.lock:
            if action == "capabilities":
                return {"ok": True, "capabilities": probe_capabilities(self.default_max_clients)}

            cfg_override: dict[str, Any] | None = None
            if "config" in req and req["config"] is not None:
                try:
                    cfg_override = validate_config(req["config"])
                except ValidationError as exc:
                    return {"ok": False, "error": str(exc), "status": self._status_dict()}

            if action == "status":
                return {"ok": True, "status": self._status_dict(cfg_override)}

            if action == "stop":
                self.rt.state = "stopping"
                self._teardown_locked()
                self.rt.state = "off"
                self.rt.error = None
                return {"ok": True, "status": self._status_dict(cfg_override)}

            if action == "toggle":
                if self.rt.state in ("on", "starting"):
                    self.rt.state = "stopping"
                    self._teardown_locked()
                    self.rt.state = "off"
                    self.rt.error = None
                    return {"ok": True, "status": self._status_dict(cfg_override)}
                if cfg_override is None:
                    return {"ok": False, "error": "Missing config for start/toggle."}
                return self._start_locked(cfg_override)

            # action == "start"
            if cfg_override is None:
                return {"ok": False, "error": "Missing config for start."}
            return self._start_locked(cfg_override)

    def shutdown(self) -> None:
        with self.lock:
            self._teardown_locked()
            self.rt.state = "off"
            self.rt.error = None


def _resolve_allowed_uid(daemon_cfg: dict[str, Any]) -> int:
    if "allowedUid" in daemon_cfg and daemon_cfg["allowedUid"] is not None:
        return int(daemon_cfg["allowedUid"])
    user = str(daemon_cfg.get("allowedUser", ""))
    if user:
        return pwd.getpwnam(user).pw_uid
    return 0


def _get_listen_socket(socket_path: Path) -> tuple[socket.socket, bool]:
    listen_fds = int(os.environ.get("LISTEN_FDS", "0"))
    listen_pid = int(os.environ.get("LISTEN_PID", "0"))
    if listen_fds >= 1 and listen_pid == os.getpid():
        sock = socket.socket(fileno=3)
        sock.settimeout(0.5)
        return sock, False

    socket_path.parent.mkdir(parents=True, exist_ok=True)
    socket_path.unlink(missing_ok=True)
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.bind(str(socket_path))
    os.chmod(socket_path, 0o660)
    sock.listen(16)
    sock.settimeout(0.5)
    return sock, True


def _peer_uid(conn: socket.socket) -> int:
    creds = conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i"))
    _pid, uid, _gid = struct.unpack("3i", creds)
    return uid


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="nixos-hotspotd")
    parser.add_argument("--config", required=True, help="Path to daemon JSON config.")
    args = parser.parse_args(argv)

    daemon_cfg = json.loads(Path(args.config).read_text(encoding="utf-8"))
    allowed_uid = _resolve_allowed_uid(daemon_cfg)
    socket_path = Path(daemon_cfg.get("socketPath", DEFAULT_SOCKET_PATH))
    controller = HotspotController(daemon_cfg)

    stop_event = threading.Event()

    def _on_signal(_signum: int, _frame: Any) -> None:
        stop_event.set()

    signal.signal(signal.SIGTERM, _on_signal)
    signal.signal(signal.SIGINT, _on_signal)

    server, owns_socket = _get_listen_socket(socket_path)
    try:
        while not stop_event.is_set():
            try:
                conn, _ = server.accept()
            except socket.timeout:
                continue
            except OSError:
                if stop_event.is_set():
                    break
                raise
            with conn:
                try:
                    uid = _peer_uid(conn)
                    if uid != 0 and uid != allowed_uid:
                        resp = {"ok": False, "error": f"Unauthorized peer UID {uid}."}
                    else:
                        conn.settimeout(5.0)
                        data = b""
                        while b"\n" not in data and len(data) < 65536:
                            chunk = conn.recv(4096)
                            if not chunk:
                                break
                            data += chunk
                        line = data.split(b"\n", 1)[0].decode("utf-8")
                        req = json.loads(line)
                        if not isinstance(req, dict):
                            resp = {"ok": False, "error": "Request must be a JSON object."}
                        else:
                            resp = controller.handle_request(req)
                except Exception as exc:
                    resp = {"ok": False, "error": str(exc)}
                try:
                    conn.sendall((json.dumps(resp) + "\n").encode("utf-8"))
                except OSError:
                    pass
    finally:
        controller.shutdown()
        server.close()
        if owns_socket:
            socket_path.unlink(missing_ok=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
