.pragma library

var VALID_STATES = ["off", "starting", "on", "stopping", "error"]
var VALID_SECURITY = ["wpa2-psk", "wpa2-wpa3-mixed", "wpa3-sae", "open"]
var VALID_BANDS = ["2.4ghz", "5ghz"]
var FORBIDDEN_CHARS = ";`$|&<>\\\"'\r\n"
var SECURITY_OPTIONS = [
  { value: "wpa2-psk", label: "WPA2-PSK" },
  { value: "wpa2-wpa3-mixed", label: "WPA2/WPA3 mixed" },
  { value: "wpa3-sae", label: "WPA3-SAE" },
  { value: "open", label: "Open" }
]

function _parseObject(raw) {
  if (raw && typeof raw === "object" && !Array.isArray(raw)) return raw
  const text = String(raw === undefined || raw === null ? "" : raw).trim()
  if (text === "") return null
  try {
    const parsed = JSON.parse(text)
    return (parsed && typeof parsed === "object" && !Array.isArray(parsed)) ? parsed : null
  } catch (e) {
    return null
  }
}

function _asNullableString(value) {
  if (value === undefined || value === null || value === "") return ""
  return String(value)
}

function _asNullableInt(value) {
  if (value === undefined || value === null || value === "" || typeof value === "boolean") return -1
  const n = Math.floor(Number(value))
  return isFinite(n) ? n : -1
}

function normalizeClients(rawClients) {
  if (!Array.isArray(rawClients)) return []
  const out = []
  for (let i = 0; i < rawClients.length; i++) {
    const c = rawClients[i]
    if (!c || typeof c !== "object") continue
    out.push({
      mac: _asNullableString(c.mac),
      ip: _asNullableString(c.ip),
      hostname: _asNullableString(c.hostname)
    })
  }
  return out
}

function normalizeStatus(raw) {
  const data = _parseObject(raw)
  if (!data) return null
  const rawState = String(data.state || "off").toLowerCase()
  const state = VALID_STATES.indexOf(rawState) >= 0 ? rawState : "error"
  const clients = normalizeClients(data.clients)
  const rawCount = _asNullableInt(data.clientCount)
  const clientCount = rawCount >= 0 ? rawCount : clients.length
  const maxClients = _asNullableInt(data.maxClients)
  const frequency = _asNullableInt(data.frequency)
  const autoOffSeconds = _asNullableInt(data.autoOffSeconds)
  const idleSecondsRemaining = _asNullableInt(data.idleSecondsRemaining)

  return {
    state: state,
    active: data.active === true || state === "on",
    mode: _asNullableString(data.mode),
    iface: _asNullableString(data.interface),
    uplink: _asNullableString(data.uplink),
    uplinkType: _asNullableString(data.uplinkType),
    gateway: _asNullableString(data.gateway),
    subnet: _asNullableString(data.subnet),
    frequency: frequency,
    ssid: _asNullableString(data.ssid),
    security: _asNullableString(data.security),
    band: _asNullableString(data.band),
    maxClients: maxClients > 0 ? maxClients : 0,
    clientCount: clientCount,
    clients: clients,
    autoOffEnabled: data.autoOffEnabled === true,
    autoOffSeconds: autoOffSeconds >= 0 ? autoOffSeconds : 300,
    idleSecondsRemaining: idleSecondsRemaining >= 0 ? idleSecondsRemaining : -1,
    error: _asNullableString(data.error)
  }
}

function _normalizeBandCap(rawBand) {
  const b = (rawBand && typeof rawBand === "object") ? rawBand : {}
  const freq = _asNullableInt(b.frequency)
  const chan = _asNullableInt(b.channel)
  return {
    available: b.available === true,
    frequency: freq > 0 ? freq : -1,
    channel: chan > 0 ? chan : -1,
    reason: _asNullableString(b.reason)
  }
}

function normalizeCapabilities(raw) {
  const data = _parseObject(raw)
  if (!data) return null
  const bands = (data.bands && typeof data.bands === "object") ? data.bands : {}
  const uplink = (data.uplink && typeof data.uplink === "object") ? data.uplink : {}
  const range = (data.maxClientsRange && typeof data.maxClientsRange === "object") ? data.maxClientsRange : {}
  const modes = Array.isArray(data.modes) ? data.modes.map(String) : []
  const minC = _asNullableInt(range.min)
  const maxC = _asNullableInt(range.max)
  const defC = _asNullableInt(range.default)

  const security = {}
  const rawSec = (data.security && typeof data.security === "object") ? data.security : {}
  for (let i = 0; i < VALID_SECURITY.length; i++) {
    const key = VALID_SECURITY[i]
    const entry = (rawSec[key] && typeof rawSec[key] === "object") ? rawSec[key] : {}
    security[key] = {
      available: entry.available !== false,
      reason: _asNullableString(entry.reason)
    }
  }

  return {
    supported: data.supported === true,
    modes: modes,
    bands: {
      "2.4ghz": _normalizeBandCap(bands["2.4ghz"]),
      "5ghz": _normalizeBandCap(bands["5ghz"])
    },
    security: security,
    uplink: {
      iface: _asNullableString(uplink.interface),
      type: _asNullableString(uplink.type),
      concurrentRequired: uplink.concurrentRequired === true
    },
    maxClientsRange: {
      min: minC > 0 ? minC : 1,
      max: maxC > 0 ? maxC : 16,
      defaultValue: defC > 0 ? defC : 8
    }
  }
}

function statusLabel(state, error) {
  const s = String(state || "off").toLowerCase()
  if (s === "on") return "On"
  if (s === "starting") return "Starting…"
  if (s === "stopping") return "Stopping…"
  if (s === "error") return error ? "Error" : "Unavailable"
  return "Off"
}

function iconGlyph(state) {
  const s = String(state || "off").toLowerCase()
  if (s === "on" || s === "starting" || s === "stopping") return "wifi_tethering"
  if (s === "error") return "wifi_tethering_error"
  return "wifi_tethering_off"
}

function clientCountLabel(clientCount, maxClients) {
  const count = Math.max(0, Math.floor(Number(clientCount) || 0))
  const max = Math.max(0, Math.floor(Number(maxClients) || 0))
  return max > 0 ? (count + " / " + max) : String(count)
}

function formatBandLabel(band, frequency) {
  const freq = _asNullableInt(frequency)
  if (freq >= 2400 && freq < 2500) return "2.4 GHz (" + freq + " MHz)"
  if (freq >= 4900 && freq < 5925) return "5 GHz (" + freq + " MHz)"
  const b = String(band || "").toLowerCase()
  if (b === "2.4ghz") return "2.4 GHz"
  if (b === "5ghz") return "5 GHz"
  return "--"
}

function formatUplinkLabel(uplink, uplinkType) {
  const iface = String(uplink || "").trim()
  const kind = String(uplinkType || "").trim().toLowerCase()
  if (!iface && !kind) return "None"
  let prefix = ""
  if (kind === "wifi") prefix = "Wi-Fi"
  else if (kind === "ethernet") prefix = "Ethernet"
  else if (kind === "warp") prefix = "WARP"
  else if (kind === "vpn") prefix = iface.toLowerCase().indexOf("warp") >= 0 ? "WARP" : "VPN"
  else if (kind) prefix = kind
  if (prefix && iface) return prefix + " (" + iface + ")"
  return prefix || iface
}

function bandOptionState(capabilities, band) {
  const key = String(band || "").toLowerCase()
  const cap = capabilities && capabilities.bands ? capabilities.bands[key] : null
  if (!cap) return { available: false, reason: "Band capability unavailable." }
  return {
    available: cap.available === true,
    reason: _asNullableString(cap.reason)
  }
}

function formatIdleCountdown(secondsRemaining) {
  const sec = _asNullableInt(secondsRemaining)
  if (sec < 0) return ""
  const m = Math.floor(sec / 60)
  const s = sec % 60
  return m + ":" + (s < 10 ? "0" : "") + s
}

function formatClientLabel(client) {
  if (!client || typeof client !== "object") return "Unknown"
  const host = String(client.hostname || "").trim()
  if (host) return host
  const ip = String(client.ip || "").trim()
  if (ip) return ip
  const mac = String(client.mac || "").trim()
  return mac || "Unknown"
}

function formatClientDetail(client) {
  if (!client || typeof client !== "object") return ""
  const host = String(client.hostname || "").trim()
  const ip = String(client.ip || "").trim()
  const mac = String(client.mac || "").trim()
  if (host) {
    if (ip && mac) return ip + " · " + mac
    return ip || mac
  }
  if (ip) return mac
  return ""
}

function mergeClients(stationMacs, leases) {
  if (!Array.isArray(stationMacs) || stationMacs.length === 0) return []
  const leaseMap = {}
  if (Array.isArray(leases)) {
    for (let i = 0; i < leases.length; i++) {
      const entry = leases[i]
      if (!entry || typeof entry !== "object") continue
      const key = String(entry.mac || "").trim().toLowerCase()
      if (!key) continue
      const host = String(entry.hostname || "").trim()
      leaseMap[key] = {
        ip: String(entry.ip || "").trim(),
        hostname: host === "*" ? "" : host
      }
    }
  } else if (leases && typeof leases === "object") {
    const keys = Object.keys(leases)
    for (let i = 0; i < keys.length; i++) {
      const rawKey = keys[i]
      const entry = leases[rawKey]
      if (!entry || typeof entry !== "object") continue
      const key = String(rawKey).trim().toLowerCase()
      if (!key) continue
      const host = String(entry.hostname || "").trim()
      leaseMap[key] = {
        ip: String(entry.ip || "").trim(),
        hostname: host === "*" ? "" : host
      }
    }
  }

  const out = []
  const seen = {}
  for (let i = 0; i < stationMacs.length; i++) {
    const mac = String(stationMacs[i] || "").trim().toLowerCase()
    if (!mac || seen[mac]) continue
    seen[mac] = true
    const lease = leaseMap[mac] || {}
    out.push({
      mac: mac,
      ip: _asNullableString(lease.ip),
      hostname: _asNullableString(lease.hostname)
    })
  }
  return out
}

function escapeWifiQrField(value) {
  return String(value === undefined || value === null ? "" : value).replace(/([\\;,:"])/g, "\\$1")
}

function formatWifiQrPayload(ssid, password, security) {
  const name = String(ssid || "")
  if (!name) return ""
  const sec = String(security || "wpa2-psk").toLowerCase()
  const isOpen = sec === "open"
  const auth = isOpen ? "nopass" : (sec === "wpa3-sae" ? "SAE" : "WPA")
  const parts = ["WIFI:T:" + auth, "S:" + escapeWifiQrField(name)]
  if (!isOpen && password) {
    parts.push("P:" + escapeWifiQrField(password))
  }
  return parts.join(";") + ";;"
}

function utf8ByteLength(value) {
  const s = String(value === undefined || value === null ? "" : value)
  let bytes = 0
  for (let i = 0; i < s.length; i++) {
    const code = s.charCodeAt(i)
    if (code < 0x80) bytes += 1
    else if (code < 0x800) bytes += 2
    else if (code >= 0xD800 && code <= 0xDBFF) {
      bytes += 4
      i += 1
    } else {
      bytes += 3
    }
  }
  return bytes
}

function _hasForbiddenOrControl(value, asciiOnly) {
  const s = String(value || "")
  for (let i = 0; i < s.length; i++) {
    const ch = s.charAt(i)
    const code = s.charCodeAt(i)
    if (FORBIDDEN_CHARS.indexOf(ch) >= 0) return true
    if (code < 0x20 || code === 0x7F) return true
    if (asciiOnly && code > 0x7E) return true
  }
  return false
}

function encryptionOptions(capabilities) {
  const rawSec = capabilities && capabilities.security ? capabilities.security : null
  const out = []
  for (let i = 0; i < SECURITY_OPTIONS.length; i++) {
    const opt = SECURITY_OPTIONS[i]
    const cap = rawSec && rawSec[opt.value] ? rawSec[opt.value] : null
    out.push({
      value: opt.value,
      label: opt.label,
      available: cap ? cap.available !== false : true,
      reason: cap ? _asNullableString(cap.reason) : ""
    })
  }
  return out
}

function maxClientsRange(capabilities) {
  const r = capabilities && capabilities.maxClientsRange ? capabilities.maxClientsRange : null
  const minVal = r && r.min > 0 ? Math.floor(r.min) : 1
  const maxVal = r && r.max >= minVal ? Math.floor(r.max) : 16
  const defVal = r && r.defaultValue >= minVal && r.defaultValue <= maxVal ? Math.floor(r.defaultValue) : 8
  return { min: minVal, max: maxVal, defaultValue: defVal }
}

function normalizeConfig(raw) {
  const data = _parseObject(raw)
  if (!data) return null
  const maxClients = _asNullableInt(data.maxClients)
  const autoOffSeconds = _asNullableInt(data.autoOffSeconds)
  return {
    ssid: data.ssid !== undefined && data.ssid !== null ? String(data.ssid) : "",
    security: _asNullableString(data.security) || "wpa2-psk",
    password: data.password !== undefined && data.password !== null ? String(data.password) : "",
    band: _asNullableString(data.band) || "2.4ghz",
    maxClients: maxClients > 0 ? maxClients : 8,
    autoOffEnabled: data.autoOffEnabled !== false,
    autoOffSeconds: autoOffSeconds >= 60 ? autoOffSeconds : 300
  }
}

function validateConfig(raw, capabilities) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return { valid: false, error: "Config must be an object.", config: null }
  }
  const ssid = typeof raw.ssid === "string" ? raw.ssid : ""
  const ssidLen = utf8ByteLength(ssid)
  if (ssidLen < 1 || ssidLen > 32) {
    return { valid: false, error: "SSID must be between 1 and 32 UTF-8 bytes.", config: null }
  }
  if (_hasForbiddenOrControl(ssid, false)) {
    return { valid: false, error: "SSID contains forbidden or control characters.", config: null }
  }

  const security = typeof raw.security === "string" ? raw.security : ""
  if (VALID_SECURITY.indexOf(security) < 0) {
    return { valid: false, error: "Invalid encryption mode.", config: null }
  }
  if (capabilities && capabilities.security && capabilities.security[security]) {
    const secCap = capabilities.security[security]
    if (secCap.available === false) {
      return {
        valid: false,
        error: secCap.reason || ("Encryption mode '" + security + "' is unavailable."),
        config: null
      }
    }
  }

  const password = typeof raw.password === "string" ? raw.password : ""
  if (security === "open") {
    if (password !== "") {
      return { valid: false, error: "Password must be empty when encryption is Open.", config: null }
    }
  } else {
    if (password.length < 8 || password.length > 63) {
      return { valid: false, error: "Password must be between 8 and 63 characters.", config: null }
    }
    if (_hasForbiddenOrControl(password, true)) {
      return { valid: false, error: "Password contains forbidden, control, or non-ASCII characters.", config: null }
    }
  }

  const band = typeof raw.band === "string" ? raw.band : ""
  if (VALID_BANDS.indexOf(band) < 0) {
    return { valid: false, error: "Invalid band.", config: null }
  }
  if (capabilities) {
    const bState = bandOptionState(capabilities, band)
    if (!bState.available) {
      return {
        valid: false,
        error: bState.reason || ("Band " + band + " is unavailable."),
        config: null
      }
    }
  }

  const range = maxClientsRange(capabilities)
  if (typeof raw.maxClients !== "number" || !isFinite(raw.maxClients) || Math.floor(raw.maxClients) !== raw.maxClients) {
    return { valid: false, error: "Max devices must be an integer.", config: null }
  }
  if (raw.maxClients < range.min || raw.maxClients > range.max) {
    return {
      valid: false,
      error: "Max devices must be between " + range.min + " and " + range.max + ".",
      config: null
    }
  }

  return {
    valid: true,
    error: "",
    config: {
      ssid: ssid,
      security: security,
      password: security === "open" ? "" : password,
      band: band,
      maxClients: raw.maxClients
    }
  }
}
