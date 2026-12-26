"""Shared validation, Runtime Layer seeding, schema builders, and IPC helpers."""

from __future__ import annotations

import json
import os
import secrets
import socket
import string
import tempfile
from pathlib import Path
from typing import Any

VALID_SECURITY = ("wpa2-psk", "wpa2-wpa3-mixed", "wpa3-sae", "open")
VALID_BANDS = ("2.4ghz", "5ghz")
CONFIG_KEYS = frozenset(
    {
        "ssid",
        "security",
        "password",
        "band",
        "maxClients",
        "autoOffEnabled",
        "autoOffSeconds",
    }
)
FORBIDDEN_CHARS = frozenset(";`$|&<>\\\"'\r\n")
ALPHANUM = string.ascii_letters + string.digits

DEFAULT_GATEWAY = "10.42.0.1"
DEFAULT_SUBNET = "10.42.0.0/24"
DEFAULT_DHCP_START = "10.42.0.10"
DEFAULT_DHCP_END = "10.42.0.250"
DEFAULT_SOCKET_PATH = "/run/nixos-hotspot/control.sock"
DEFAULT_DEFAULTS_PATH = "/etc/nixos-hotspot/defaults.json"
DEFAULT_STATE_DIR = "/run/nixos-hotspot"
DEFAULT_IP_FORWARD_PATH = "/proc/sys/net/ipv4/ip_forward"


class ValidationError(ValueError):
    """Raised when Hotspot configuration or request payloads are invalid."""


def generate_password(length: int = 12) -> str:
    return "".join(secrets.choice(ALPHANUM) for _ in range(length))


def default_config_path() -> Path:
    xdg = os.environ.get("XDG_STATE_HOME", "").strip()
    base = Path(xdg) if xdg else (Path.home() / ".local" / "state")
    return base / "nixos" / "hotspot.json"


def _has_forbidden_or_control(value: str, *, ascii_only: bool = False) -> bool:
    for ch in value:
        code = ord(ch)
        if ch in FORBIDDEN_CHARS:
            return True
        if code < 0x20 or code == 0x7F:
            return True
        if ascii_only and code > 0x7E:
            return True
    return False


def validate_config(raw: Any) -> dict[str, Any]:
    if not isinstance(raw, dict):
        raise ValidationError("Config must be a JSON object.")

    extra = set(raw.keys()) - CONFIG_KEYS
    if extra:
        raise ValidationError(f"Unknown config keys: {', '.join(sorted(extra))}.")

    missing = CONFIG_KEYS - set(raw.keys())
    if missing:
        raise ValidationError(f"Missing config keys: {', '.join(sorted(missing))}.")

    ssid = raw["ssid"]
    if not isinstance(ssid, str):
        raise ValidationError("SSID must be a string.")
    ssid_bytes = ssid.encode("utf-8")
    if not (1 <= len(ssid_bytes) <= 32):
        raise ValidationError("SSID must be between 1 and 32 UTF-8 bytes.")
    if _has_forbidden_or_control(ssid):
        raise ValidationError("SSID contains forbidden or control characters.")

    security = raw["security"]
    if not isinstance(security, str) or security not in VALID_SECURITY:
        raise ValidationError(f"Invalid security mode: {security!r}.")

    password = raw["password"]
    if not isinstance(password, str):
        raise ValidationError("Password must be a string.")
    if security == "open":
        if password != "":
            raise ValidationError("Password must be empty when security is 'open'.")
    else:
        if not (8 <= len(password) <= 63):
            raise ValidationError("Password must be between 8 and 63 characters.")
        if _has_forbidden_or_control(password, ascii_only=True):
            raise ValidationError("Password contains forbidden, control, or non-ASCII characters.")

    band = raw["band"]
    if not isinstance(band, str) or band not in VALID_BANDS:
        raise ValidationError(f"Invalid band: {band!r}.")

    max_clients = raw["maxClients"]
    if isinstance(max_clients, bool) or not isinstance(max_clients, int):
        raise ValidationError("maxClients must be an integer.")
    if not (1 <= max_clients <= 16):
        raise ValidationError("maxClients must be between 1 and 16.")

    auto_off_enabled = raw["autoOffEnabled"]
    if not isinstance(auto_off_enabled, bool):
        raise ValidationError("autoOffEnabled must be a boolean.")

    auto_off_seconds = raw["autoOffSeconds"]
    if isinstance(auto_off_seconds, bool) or not isinstance(auto_off_seconds, int):
        raise ValidationError("autoOffSeconds must be an integer.")
    if not (60 <= auto_off_seconds <= 3600):
        raise ValidationError("autoOffSeconds must be between 60 and 3600.")

    return {
        "ssid": ssid,
        "security": security,
        "password": password,
        "band": band,
        "maxClients": max_clients,
        "autoOffEnabled": auto_off_enabled,
        "autoOffSeconds": auto_off_seconds,
    }


def load_seed_defaults(defaults_path: Path | None = None) -> dict[str, Any]:
    path = defaults_path or Path(os.environ.get("NIXOS_HOTSPOT_DEFAULTS", DEFAULT_DEFAULTS_PATH))
    fallback_host = socket.gethostname().split(".")[0] or "nixos"
    seed = {
        "hostname": fallback_host,
        "ssid": None,
        "security": "wpa2-psk",
        "band": "2.4ghz",
        "maxClients": 8,
        "autoOffEnabled": True,
        "autoOffSeconds": 300,
    }
    if path.is_file():
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            seed.update(data)
    return seed


def _write_json_atomic_0600(path: Path, data: dict[str, Any]) -> None:
    if path.is_symlink():
        raise ValidationError(f"Refusing to write symlink config path: {path}")
    path.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(path.parent, 0o700)
    fd, tmp_name = tempfile.mkstemp(prefix=".hotspot-", suffix=".tmp", dir=str(path.parent))
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2)
            f.write("\n")
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp_name, path)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def ensure_runtime_config(
    config_path: Path | None = None,
    defaults_path: Path | None = None,
) -> dict[str, Any]:
    path = config_path or default_config_path()
    if path.is_symlink():
        raise ValidationError(f"Refusing to use symlink Runtime Layer config: {path}")
    if path.exists():
        raw = json.loads(path.read_text(encoding="utf-8"))
        return validate_config(raw)

    seed = load_seed_defaults(defaults_path)
    hostname = str(seed.get("hostname") or socket.gethostname().split(".")[0] or "nixos")
    ssid = seed.get("ssid") or f"{hostname}-hotspot"
    security = seed.get("security") or "wpa2-psk"
    password = "" if security == "open" else generate_password(12)
    cfg = validate_config(
        {
            "ssid": ssid,
            "security": security,
            "password": password,
            "band": seed.get("band") or "2.4ghz",
            "maxClients": seed.get("maxClients", 8),
            "autoOffEnabled": seed.get("autoOffEnabled", True),
            "autoOffSeconds": seed.get("autoOffSeconds", 300),
        }
    )
    _write_json_atomic_0600(path, cfg)
    return cfg


def update_runtime_config(
    patch: dict[str, Any],
    config_path: Path | None = None,
    defaults_path: Path | None = None,
) -> dict[str, Any]:
    path = config_path or default_config_path()
    current = ensure_runtime_config(config_path=path, defaults_path=defaults_path)
    merged = dict(current)
    merged.update(patch)
    validated = validate_config(merged)
    _write_json_atomic_0600(path, validated)
    return validated


def merge_and_validate_config(current: dict[str, Any], patch: Any) -> dict[str, Any]:
    if not isinstance(patch, dict):
        raise ValidationError("Config patch must be a JSON object.")
    extra = set(patch.keys()) - CONFIG_KEYS
    if extra:
        raise ValidationError(f"Unknown config keys: {', '.join(sorted(extra))}.")
    merged = dict(current)
    merged.update(patch)
    if merged.get("security") == "open" and "password" not in patch:
        merged["password"] = ""
    return validate_config(merged)


def save_runtime_config(
    cfg: dict[str, Any],
    config_path: Path | None = None,
) -> dict[str, Any]:
    validated = validate_config(cfg)
    path = config_path or default_config_path()
    _write_json_atomic_0600(path, validated)
    return validated


def build_status(
    *,
    state: str = "off",
    config: dict[str, Any] | None = None,
    mode: str | None = None,
    interface: str | None = None,
    uplink: str | None = None,
    uplink_type: str | None = None,
    gateway: str = DEFAULT_GATEWAY,
    subnet: str = DEFAULT_SUBNET,
    frequency: int | None = None,
    clients: list[dict[str, Any]] | None = None,
    idle_seconds_remaining: int | None = None,
    error: str | None = None,
) -> dict[str, Any]:
    cfg = config or {}
    client_list = list(clients) if clients is not None else []
    return {
        "state": state,
        "active": state == "on",
        "mode": mode,
        "interface": interface,
        "uplink": uplink,
        "uplinkType": uplink_type,
        "gateway": gateway,
        "subnet": subnet,
        "frequency": frequency,
        "ssid": cfg.get("ssid"),
        "security": cfg.get("security"),
        "band": cfg.get("band"),
        "maxClients": cfg.get("maxClients"),
        "clientCount": len(client_list),
        "clients": client_list,
        "autoOffEnabled": cfg.get("autoOffEnabled"),
        "autoOffSeconds": cfg.get("autoOffSeconds"),
        "idleSecondsRemaining": idle_seconds_remaining,
        "error": error,
    }


def send_daemon_request(socket_path: str, payload: dict[str, Any], timeout: float = 20.0) -> dict[str, Any]:
    raw_req = (json.dumps(payload) + "\n").encode("utf-8")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(timeout)
        sock.connect(socket_path)
        sock.sendall(raw_req)
        chunks: list[bytes] = []
        while True:
            chunk = sock.recv(65536)
            if not chunk:
                break
            chunks.append(chunk)
            if b"\n" in chunk:
                break
    data = b"".join(chunks).split(b"\n", 1)[0]
    if not data:
        raise RuntimeError("Empty response from nixos-hotspotd.")
    return json.loads(data.decode("utf-8"))
