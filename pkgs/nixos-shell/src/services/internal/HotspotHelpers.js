.pragma library

var VALID_STATES = ["off", "starting", "on", "stopping", "error"]
var VALID_SECURITY = ["wpa2-psk", "wpa2-wpa3-mixed", "wpa3-sae", "open"]
var VALID_BANDS = ["2.4ghz", "5ghz"]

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
