const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")

function loadQmlJs(relPath) {
  const abs = path.resolve(__dirname, relPath)
  const src = fs.readFileSync(abs, "utf8").replace(/^\s*\.pragma\s+library\s*\n/, "")
  const ctx = {}
  vm.createContext(ctx)
  vm.runInContext(src, ctx, { filename: abs })
  return ctx
}

const hs = loadQmlJs("../../pkgs/nixos-shell/src/services/internal/HotspotHelpers.js")

// ------------------------------------------------ Status normalization
assert.equal(hs.normalizeStatus(""), null)
assert.equal(hs.normalizeStatus("not-json"), null)

const stOn = hs.normalizeStatus(JSON.stringify({
  state: "on",
  active: true,
  mode: "p2p-go",
  interface: "p2p-wlp0s20-0",
  uplink: "wlp0s20f3",
  uplinkType: "wifi",
  gateway: "10.42.0.1",
  subnet: "10.42.0.0/24",
  frequency: 2437,
  ssid: "zbook-hotspot",
  security: "wpa2-psk",
  band: "2.4ghz",
  maxClients: 8,
  clientCount: 2,
  clients: [
    { mac: "aa:bb:cc:dd:ee:01", ip: "10.42.0.10", hostname: "pixel-9" },
    { mac: "aa:bb:cc:dd:ee:02", ip: "10.42.0.11", hostname: "" }
  ],
  autoOffEnabled: true,
  autoOffSeconds: 300,
  idleSecondsRemaining: null,
  error: null
}))
assert.equal(stOn.state, "on")
assert.equal(stOn.active, true)
assert.equal(stOn.iface, "p2p-wlp0s20-0")
assert.equal(stOn.uplink, "wlp0s20f3")
assert.equal(stOn.uplinkType, "wifi")
assert.equal(stOn.frequency, 2437)
assert.equal(stOn.ssid, "zbook-hotspot")
assert.equal(stOn.maxClients, 8)
assert.equal(stOn.clientCount, 2)
assert.equal(stOn.clients.length, 2)
assert.equal(stOn.clients[0].hostname, "pixel-9")
assert.equal(stOn.idleSecondsRemaining, -1)
assert.equal(stOn.error, "")

const stErr = hs.normalizeStatus({ state: "bogus", error: "boom" })
assert.equal(stErr.state, "error")
assert.equal(stErr.active, false)
assert.equal(stErr.error, "boom")

// ------------------------------------------------ Capabilities normalization & band gating
const caps = hs.normalizeCapabilities({
  supported: true,
  modes: ["p2p-go"],
  bands: {
    "2.4ghz": { available: true, frequency: 2437, channel: 6, reason: null },
    "5ghz": {
      available: false,
      frequency: null,
      channel: null,
      reason: "5 GHz hotspot unavailable: all channels are marked 'no IR' by firmware regulatory policy."
    }
  },
  security: {
    "wpa2-psk": { available: true, reason: null },
    "wpa2-wpa3-mixed": { available: true, reason: null },
    "wpa3-sae": { available: true, reason: null },
    open: { available: true, reason: null }
  },
  uplink: { interface: "wlp0s20f3", type: "wifi", concurrentRequired: true },
  maxClientsRange: { min: 1, max: 16, default: 8 }
})
assert.equal(caps.supported, true)
assert.equal(caps.bands["2.4ghz"].available, true)
assert.equal(caps.bands["2.4ghz"].frequency, 2437)
assert.equal(caps.bands["5ghz"].available, false)
assert.equal(caps.uplink.iface, "wlp0s20f3")
assert.equal(caps.uplink.concurrentRequired, true)
assert.equal(caps.maxClientsRange.defaultValue, 8)

const b24 = hs.bandOptionState(caps, "2.4ghz")
assert.equal(b24.available, true)
const b5 = hs.bandOptionState(caps, "5ghz")
assert.equal(b5.available, false)
assert.ok(b5.reason.includes("no IR"))
const bMissing = hs.bandOptionState(null, "5ghz")
assert.equal(bMissing.available, false)

// ------------------------------------------------ Labels & glyphs
assert.equal(hs.statusLabel("off", ""), "Off")
assert.equal(hs.statusLabel("starting", ""), "Starting…")
assert.equal(hs.statusLabel("on", ""), "On")
assert.equal(hs.statusLabel("stopping", ""), "Stopping…")
assert.equal(hs.statusLabel("error", "boom"), "Error")
assert.equal(hs.statusLabel("error", ""), "Unavailable")

assert.equal(hs.iconGlyph("off"), "wifi_tethering_off")
assert.equal(hs.iconGlyph("on"), "wifi_tethering")
assert.equal(hs.iconGlyph("starting"), "wifi_tethering")
assert.equal(hs.iconGlyph("error"), "wifi_tethering_error")

assert.equal(hs.clientCountLabel(0, 8), "0 / 8")
assert.equal(hs.clientCountLabel(3, 8), "3 / 8")
assert.equal(hs.clientCountLabel(2, 0), "2")

assert.equal(hs.formatBandLabel("2.4ghz", 2437), "2.4 GHz (2437 MHz)")
assert.equal(hs.formatBandLabel("5ghz", 5180), "5 GHz (5180 MHz)")
assert.equal(hs.formatBandLabel("2.4ghz", -1), "2.4 GHz")
assert.equal(hs.formatBandLabel("", -1), "--")

assert.equal(hs.formatUplinkLabel("wlp0s20f3", "wifi"), "Wi-Fi (wlp0s20f3)")
assert.equal(hs.formatUplinkLabel("enp0s31f6", "ethernet"), "Ethernet (enp0s31f6)")
assert.equal(hs.formatUplinkLabel("CloudflareWARP", "warp"), "WARP (CloudflareWARP)")
assert.equal(hs.formatUplinkLabel("", ""), "None")

// ------------------------------------------------ #60 & #61 helper contracts
assert.equal(hs.formatIdleCountdown(300), "5:00")
assert.equal(hs.formatIdleCountdown(272), "4:32")
assert.equal(hs.formatIdleCountdown(60), "1:00")
assert.equal(hs.formatIdleCountdown(59), "0:59")
assert.equal(hs.formatIdleCountdown(5), "0:05")
assert.equal(hs.formatIdleCountdown(0), "0:00")
assert.equal(hs.formatIdleCountdown(-1), "")
assert.equal(hs.formatIdleCountdown(null), "")
assert.equal(hs.formatIdleCountdown(undefined), "")
assert.equal(hs.formatIdleCountdown("bad"), "")

assert.equal(hs.formatClientLabel({ hostname: "pixel-9", ip: "10.42.0.10", mac: "aa:bb" }), "pixel-9")
assert.equal(hs.formatClientLabel({ hostname: "", ip: "10.42.0.10", mac: "aa:bb" }), "10.42.0.10")
assert.equal(hs.formatClientLabel({ hostname: "", ip: "", mac: "aa:bb" }), "aa:bb")
assert.equal(hs.formatClientLabel({}), "Unknown")

assert.equal(hs.formatClientDetail({ hostname: "pixel-9", ip: "10.42.0.10", mac: "aa:bb" }), "10.42.0.10 · aa:bb")
assert.equal(hs.formatClientDetail({ hostname: "pixel-9", ip: "", mac: "aa:bb" }), "aa:bb")
assert.equal(hs.formatClientDetail({ hostname: "", ip: "10.42.0.10", mac: "aa:bb" }), "aa:bb")
assert.equal(hs.formatClientDetail({ hostname: "", ip: "", mac: "aa:bb" }), "")
assert.equal(hs.formatClientDetail(null), "")

assert.equal(
  JSON.stringify(hs.mergeClients(
    ["AA:BB:CC:DD:EE:01", "aa:bb:cc:dd:ee:02", "aa:bb:cc:dd:ee:03", "aa:bb:cc:dd:ee:01"],
    [
      { mac: "aa:bb:cc:dd:ee:01", ip: "10.42.0.10", hostname: "pixel-9" },
      { mac: "AA:BB:CC:DD:EE:02", ip: "10.42.0.11", hostname: "*" },
      { mac: "aa:bb:cc:dd:ee:ff", ip: "10.42.0.99", hostname: "stale-laptop" }
    ]
  )),
  JSON.stringify([
    { mac: "aa:bb:cc:dd:ee:01", ip: "10.42.0.10", hostname: "pixel-9" },
    { mac: "aa:bb:cc:dd:ee:02", ip: "10.42.0.11", hostname: "" },
    { mac: "aa:bb:cc:dd:ee:03", ip: "", hostname: "" }
  ])
)
assert.equal(
  JSON.stringify(hs.mergeClients(
    ["aa:bb:cc:dd:ee:01"],
    { "AA:BB:CC:DD:EE:01": { ip: "10.42.0.10", hostname: "tablet" } }
  )),
  JSON.stringify([{ mac: "aa:bb:cc:dd:ee:01", ip: "10.42.0.10", hostname: "tablet" }])
)
assert.equal(JSON.stringify(hs.mergeClients([], [])), "[]")
assert.equal(JSON.stringify(hs.mergeClients(null, [])), "[]")

assert.equal(hs.formatWifiQrPayload("my;net:1", "p\\a\"ss,2", "wpa2-psk"), "WIFI:T:WPA;S:my\\;net\\:1;P:p\\\\a\\\"ss\\,2;;")
assert.equal(hs.formatWifiQrPayload("cafe", "", "open"), "WIFI:T:nopass;S:cafe;;")
assert.equal(hs.formatWifiQrPayload("fast", "supersecret", "wpa3-sae"), "WIFI:T:SAE;S:fast;P:supersecret;;")
assert.equal(hs.formatWifiQrPayload("", "secret", "wpa2-psk"), "")

console.log("test-hotspot.js: all assertions passed")
