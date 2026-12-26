pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "internal/HotspotHelpers.js" as HotspotHelpers

QtObject {
  id: root

  readonly property string hotspotBin: {
    const envBin = String(Quickshell.env("NIXOS_HOTSPOT_BIN") || "").trim()
    return envBin !== "" ? envBin : "nixos-hotspot"
  }

  property bool probed: false
  property bool available: false
  property bool supported: false

  property string state: "off" // "off" | "starting" | "on" | "stopping" | "error"
  property bool active: false
  property string mode: ""
  property string iface: ""
  property string uplink: ""
  property string uplinkType: ""
  property string gateway: ""
  property string subnet: ""
  property int frequency: -1
  property string ssid: ""
  property string security: ""
  property string band: ""
  property int maxClients: 0
  property int clientCount: 0
  property var clients: []
  property bool autoOffEnabled: true
  property int autoOffSeconds: 300
  property int idleSecondsRemaining: -1
  property string error: ""

  property var capabilities: null
  property bool _actionInFlight: false
  property string _pendingAction: ""

  readonly property bool busy: _actionInFlight || state === "starting" || state === "stopping"
  readonly property string statusText: HotspotHelpers.statusLabel(state, error)
  readonly property string clientCountLabel: HotspotHelpers.clientCountLabel(clientCount, maxClients)
  readonly property string bandLabel: HotspotHelpers.formatBandLabel(band, frequency)
  readonly property string uplinkLabel: {
    const rawUplink = uplink !== "" ? uplink : (capabilities && capabilities.uplink ? capabilities.uplink.iface : "")
    const rawType = uplinkType !== "" ? uplinkType : (capabilities && capabilities.uplink ? capabilities.uplink.type : "")
    return HotspotHelpers.formatUplinkLabel(rawUplink, rawType)
  }
  readonly property string idleCountdownLabel: HotspotHelpers.formatIdleCountdown(idleSecondsRemaining)

  function iconGlyph() {
    return HotspotHelpers.iconGlyph(state)
  }

  function bandOptionState(targetBand) {
    return HotspotHelpers.bandOptionState(capabilities, targetBand)
  }

  function formatClientLabel(client) {
    return HotspotHelpers.formatClientLabel(client)
  }

  function formatClientDetail(client) {
    return HotspotHelpers.formatClientDetail(client)
  }

  function _applyStatus(raw) {
    const parsed = HotspotHelpers.normalizeStatus(raw)
    if (!parsed) return false
    root.state = parsed.state
    root.active = parsed.active
    root.mode = parsed.mode
    root.iface = parsed.iface
    root.uplink = parsed.uplink
    root.uplinkType = parsed.uplinkType
    root.gateway = parsed.gateway
    root.subnet = parsed.subnet
    root.frequency = parsed.frequency
    root.ssid = parsed.ssid
    root.security = parsed.security
    root.band = parsed.band
    root.maxClients = parsed.maxClients
    root.clientCount = parsed.clientCount
    root.clients = parsed.clients
    root.autoOffEnabled = parsed.autoOffEnabled
    root.autoOffSeconds = parsed.autoOffSeconds
    root.idleSecondsRemaining = parsed.idleSecondsRemaining
    root.error = parsed.error
    return true
  }

  function _applyCapabilities(raw) {
    const parsed = HotspotHelpers.normalizeCapabilities(raw)
    if (!parsed) return false
    root.capabilities = parsed
    root.supported = parsed.supported
    root.available = true
    return true
  }

  function _notifyError(message) {
    NotificationService.pushSynthetic("Hotspot", String(message || "Hotspot action failed."), "Hotspot")
  }

  function refreshCapabilities() {
    if (_capsProc.running) return false
    _capsProc.command = [
      "sh", "-c",
      "command -v \"$1\" >/dev/null 2>&1 || exit 127; exec \"$1\" capabilities",
      "nixos-hotspot-caps", root.hotspotBin
    ]
    _capsProc.running = true
    return true
  }

  function refresh() {
    if (!root.available || _statusProc.running) return false
    _statusProc.command = [root.hotspotBin, "status"]
    _statusProc.running = true
    return true
  }

  function _runAction(action) {
    if (!root.available || _actionInFlight) return false
    if (action !== "start" && action !== "stop" && action !== "toggle") return false
    root._actionInFlight = true
    root._pendingAction = action
    root.error = ""
    if (action === "start" || (action === "toggle" && !root.active)) {
      root.state = "starting"
    } else {
      root.state = "stopping"
    }
    _actionProc.command = [root.hotspotBin, action]
    _actionProc.running = true
    return true
  }

  function start() { return _runAction("start") }
  function stop() { return _runAction("stop") }
  function toggle() { return _runAction("toggle") }

  function setAutoOff(enabled) {
    if (!root.available || _autoOffProc.running) return false
    const flag = enabled ? "on" : "off"
    _autoOffProc.command = [root.hotspotBin, "set-auto-off", flag]
    _autoOffProc.running = true
    return true
  }

  readonly property bool _shouldPoll: root.available
    && (ShellState.hotspotMenuOpen || ShellState.controlCenterOpen || root.active || root.busy)

  readonly property Timer _pollTimer: Timer {
    interval: 3000
    repeat: true
    running: root._shouldPoll
    onTriggered: root.refresh()
  }

  readonly property Process _capsProc: Process {
    stdout: StdioCollector { id: capsOut }
    stderr: StdioCollector { id: capsErr }
    onExited: function(exitCode) {
      root.probed = true
      const out = String(capsOut.text || "").trim()
      if (exitCode === 0 && root._applyCapabilities(out)) {
        root.refresh()
        return
      }
      root.available = false
      root.supported = false
      root.capabilities = null
    }
  }

  readonly property Process _statusProc: Process {
    stdout: StdioCollector { id: statusOut }
    stderr: StdioCollector { id: statusErr }
    onExited: function(exitCode) {
      const out = String(statusOut.text || "").trim()
      const err = String(statusErr.text || "").trim()
      if (root._applyStatus(out)) {
        return
      }
      if (exitCode !== 0 && err !== "") {
        root.state = "error"
        root.error = err
      }
    }
  }

  readonly property Process _actionProc: Process {
    stdout: StdioCollector { id: actionOut }
    stderr: StdioCollector { id: actionErr }
    onExited: function(exitCode) {
      root._actionInFlight = false
      const action = root._pendingAction
      root._pendingAction = ""
      const out = String(actionOut.text || "").trim()
      const err = String(actionErr.text || "").trim()
      const parsed = root._applyStatus(out)
      if (exitCode !== 0) {
        const msg = (parsed && root.error !== "")
          ? root.error
          : (err !== "" ? err : ("Failed to " + (action || "toggle") + " hotspot"))
        root.state = "error"
        root.error = msg
        root._notifyError(msg)
      }
      root.refresh()
    }
  }

  readonly property Process _autoOffProc: Process {
    stdout: StdioCollector { id: autoOffOut }
    stderr: StdioCollector { id: autoOffErr }
    onExited: function(exitCode) {
      const out = String(autoOffOut.text || "").trim()
      const err = String(autoOffErr.text || "").trim()
      const parsed = root._applyStatus(out)
      if (exitCode !== 0) {
        const msg = (parsed && root.error !== "")
          ? root.error
          : (err !== "" ? err : "Failed to update auto-off setting")
        root._notifyError(msg)
      }
      root.refresh()
    }
  }

  readonly property IpcHandler _ipc: IpcHandler {
    target: "hotspot"

    function status(): string {
      return JSON.stringify({
        probed: root.probed,
        available: root.available,
        supported: root.supported,
        state: root.state,
        active: root.active,
        busy: root.busy,
        ssid: root.ssid,
        security: root.security,
        band: root.band,
        frequency: root.frequency,
        uplink: root.uplink,
        uplinkType: root.uplinkType,
        maxClients: root.maxClients,
        clientCount: root.clientCount,
        clientCountLabel: root.clientCountLabel,
        idleSecondsRemaining: root.idleSecondsRemaining,
        error: root.error
      })
    }

    function toggle(): bool { return root.toggle() }
    function start(): bool { return root.start() }
    function stop(): bool { return root.stop() }
    function refresh(): bool { return root.refresh() }
    function refreshCapabilities(): bool { return root.refreshCapabilities() }
  }

  Component.onCompleted: {
    root.refreshCapabilities()
  }
}
