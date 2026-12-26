pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../components"
import "../../services"

FlyoutMenu {
  id: root

  popupName: "hotspot"
  layerNamespace: "nixos-hotspot"
  panelWidth: 360
  centerAnchor: false

  property bool settingsOpen: false
  property bool passwordRevealed: false
  property bool qrCardOpen: false
  property string draftSsid: ""
  property string draftSecurity: "wpa2-psk"
  property string draftPassword: ""
  property string draftBand: "2.4ghz"
  property int draftMaxClients: 8
  property string localError: ""

  function _syncDraftFromService() {
    root.draftSsid = HotspotService.configSsid
    root.draftSecurity = HotspotService.configSecurity || "wpa2-psk"
    root.draftPassword = HotspotService.configPassword
    root.draftBand = HotspotService.configBand || "2.4ghz"
    root.draftMaxClients = HotspotService.configMaxClients || 8
    root.localError = ""
  }

  function _toggleQr() {
    if (!root.draftSsid) return
    if (root.qrCardOpen) {
      root.qrCardOpen = false
      HotspotService.clearQr()
      return
    }
    root.qrCardOpen = true
    HotspotService.generateQr(root.draftSsid, root.draftPassword, root.draftSecurity)
  }

  function _submitSettings() {
    if (HotspotService.configApplying || HotspotService.busy) return
    const candidate = {
      ssid: root.draftSsid,
      security: root.draftSecurity,
      password: root.draftSecurity === "open" ? "" : root.draftPassword,
      band: root.draftBand,
      maxClients: root.draftMaxClients
    }
    const checked = HotspotService.validateConfig(candidate)
    if (!checked.valid) {
      root.localError = checked.error
      return
    }
    root.localError = ""
    if (root.qrCardOpen) {
      root.qrCardOpen = false
      HotspotService.clearQr()
    }
    HotspotService.applyConfig(checked.config)
  }

  Connections {
    target: HotspotService
    function onConfigLoadedChanged() {
      if (HotspotService.configLoaded && !HotspotService.configApplying) {
        root._syncDraftFromService()
      }
    }
    function onConfigApplied() {
      if (root.isOpen) {
        root._syncDraftFromService()
      }
    }
    function onAvailableChanged() {
      if (root.isOpen && HotspotService.available && !HotspotService.configLoaded && !HotspotService.configApplying) {
        HotspotService.refresh()
        HotspotService.loadConfig()
      }
    }
  }

  onOpened: {
    root.passwordRevealed = false
    root.qrCardOpen = false
    root.localError = ""
    // Always re-probe capabilities so uplink/band switches reflect immediately.
    HotspotService.refreshCapabilities()
    if (HotspotService.available) {
      HotspotService.refresh()
      if (!HotspotService.configApplying) {
        HotspotService.loadConfig()
      }
    }
  }

  onMenuClosed: {
    root.passwordRevealed = false
    root.qrCardOpen = false
    root.draftPassword = ""
    root.localError = ""
    HotspotService.clearSensitiveState()
  }

  // Header card with Back button (returns directly to Control Center) + toggle switch
  Rectangle {
    width: parent.width
    implicitHeight: Math.max(54, titleCol.implicitHeight + 20)
    radius: 18
    color: Theme.lucidCardBg

    Item {
      anchors.fill: parent
      anchors.leftMargin: 8
      anchors.rightMargin: 12

      IconButton {
        id: backBtn
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: 30
        height: 30
        horizontalPadding: 0
        iconText: "arrow_back"
        iconPixelSize: 18
        baseColor: "transparent"
        hoverColor: Theme.lucidTileHover
        contentColor: Theme.fgSurfaceVariant
        tooltipTitle: "Back to Control Center"
        tooltipPlacement: "below"
        onClicked: ShellState.openPopup("controlCenter")
      }

      Rectangle {
        id: iconBadge
        anchors.left: backBtn.right
        anchors.leftMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        width: 34
        height: 34
        radius: 17
        color: (HotspotService.active || HotspotService.busy)
          ? Theme.primaryContainer
          : (HotspotService.state === "error" ? Theme.errorContainer : Theme.lucidTileBg)

        MaterialSymbol {
          anchors.centerIn: parent
          text: HotspotService.iconGlyph()
          iconSize: 18
          fill: 1
          color: (HotspotService.active || HotspotService.busy)
            ? Theme.fgPrimaryContainer
            : (HotspotService.state === "error" ? Theme.fgErrorContainer : Theme.fgSurface)
        }
      }

      Column {
        id: titleCol
        anchors.left: iconBadge.right
        anchors.leftMargin: 10
        anchors.right: hotspotSwitch.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 1

        Text {
          width: parent.width
          text: "Hotspot"
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: Theme.fgSurface
          font.family: Style.fontFamily
          font.pixelSize: 15
          font.weight: Font.Bold
        }

        Text {
          width: parent.width
          text: HotspotService.available ? HotspotService.statusText : "Unavailable"
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: HotspotService.state === "error" ? Theme.error : Theme.fgSurfaceVariant
          font.family: Style.fontFamily
          font.pixelSize: 11
        }
      }

      ToggleSwitch {
        id: hotspotSwitch
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        checked: HotspotService.active || HotspotService.state === "starting"
        enabled: HotspotService.available && !HotspotService.busy
        onToggled: HotspotService.toggle()
      }
    }
  }

  // Error banner
  Rectangle {
    visible: HotspotService.error !== ""
    width: parent.width
    implicitHeight: errRow.implicitHeight + 16
    radius: Style.roundingMd
    color: Theme.errorContainer

    RowLayout {
      id: errRow
      anchors.fill: parent
      anchors.margins: 10
      spacing: 8

      MaterialSymbol {
        Layout.alignment: Qt.AlignTop
        text: "error"
        iconSize: 16
        fill: 1
        color: Theme.fgErrorContainer
      }

      Text {
        Layout.fillWidth: true
        text: HotspotService.error
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.fgErrorContainer
        font.family: Style.fontFamily
        font.pixelSize: 11
      }
    }
  }

  // Unavailable notice when nixos-hotspot is absent on this host
  Rectangle {
    visible: !HotspotService.available
    width: parent.width
    implicitHeight: unavailText.implicitHeight + 16
    radius: Style.roundingMd
    color: Theme.surfaceContainerLow

    Text {
      id: unavailText
      anchors.fill: parent
      anchors.margins: 10
      text: "Hotspot controller is not available on this host."
      textFormat: Text.PlainText
      wrapMode: Text.Wrap
      color: Theme.fgSurfaceVariant
      font.family: Style.fontFamily
      font.pixelSize: 12
    }
  }

  // Live status / telemetry summary card
  Rectangle {
    visible: HotspotService.available
    width: parent.width
    implicitHeight: infoGrid.implicitHeight + 20
    radius: Style.roundingMd
    color: Theme.surfaceContainerLow

    GridLayout {
      id: infoGrid
      anchors.fill: parent
      anchors.margins: 12
      columns: 2
      columnSpacing: 12
      rowSpacing: 8

      Text {
        text: "Status"
        color: Theme.fgSurfaceVariant
        font.family: Style.fontFamily
        font.pixelSize: 12
      }
      Text {
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignRight
        text: HotspotService.statusText
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: HotspotService.active ? Theme.primary : (HotspotService.state === "error" ? Theme.error : Theme.fgSurface)
        font.family: Style.fontFamily
        font.pixelSize: 12
        font.weight: Font.DemiBold
      }

      Text {
        text: "SSID"
        color: Theme.fgSurfaceVariant
        font.family: Style.fontFamily
        font.pixelSize: 12
      }
      Text {
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignRight
        text: HotspotService.ssid !== "" ? HotspotService.ssid : "--"
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Theme.fgSurface
        font.family: Style.monoFamily
        font.pixelSize: 12
      }

      Text {
        text: "Devices"
        color: Theme.fgSurfaceVariant
        font.family: Style.fontFamily
        font.pixelSize: 12
      }
      Text {
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignRight
        text: HotspotService.clientCountLabel
        textFormat: Text.PlainText
        color: Theme.fgSurface
        font.family: Style.monoFamily
        font.pixelSize: 12
      }

      Text {
        text: "Band"
        color: Theme.fgSurfaceVariant
        font.family: Style.fontFamily
        font.pixelSize: 12
      }
      Text {
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignRight
        text: HotspotService.bandLabel
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Theme.fgSurface
        font.family: Style.monoFamily
        font.pixelSize: 12
      }

      Text {
        text: "Uplink"
        color: Theme.fgSurfaceVariant
        font.family: Style.fontFamily
        font.pixelSize: 12
      }
      Text {
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignRight
        text: HotspotService.uplinkLabel
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Theme.fgSurface
        font.family: Style.monoFamily
        font.pixelSize: 12
      }
    }
  }

  // Connected devices card
  Rectangle {
    visible: HotspotService.available
    width: parent.width
    implicitHeight: clientsCol.implicitHeight + 20
    radius: Style.roundingMd
    color: Theme.surfaceContainerLow

    ColumnLayout {
      id: clientsCol
      anchors.fill: parent
      anchors.margins: 12
      spacing: 8

      RowLayout {
        Layout.fillWidth: true

        Text {
          Layout.fillWidth: true
          text: "Connected devices"
          color: Theme.fgSurface
          font.family: Style.fontFamily
          font.pixelSize: 12
          font.weight: Font.DemiBold
        }

        Text {
          text: HotspotService.clientCountLabel
          textFormat: Text.PlainText
          color: Theme.fgSurfaceVariant
          font.family: Style.monoFamily
          font.pixelSize: 11
        }
      }

      Text {
        visible: HotspotService.clients.length === 0
        Layout.fillWidth: true
        text: HotspotService.active ? "No devices connected" : "Turn on Hotspot to see devices"
        textFormat: Text.PlainText
        color: Theme.fgSurfaceVariant
        font.family: Style.fontFamily
        font.pixelSize: 11
      }

      Repeater {
        model: HotspotService.clients

        delegate: RowLayout {
          id: clientRow
          required property var modelData
          Layout.fillWidth: true
          spacing: 8

          MaterialSymbol {
            Layout.alignment: Qt.AlignVCenter
            text: "devices"
            iconSize: 16
            color: Theme.fgSurfaceVariant
          }

          ColumnLayout {
            Layout.fillWidth: true
            spacing: 1

            Text {
              Layout.fillWidth: true
              text: HotspotService.formatClientLabel(clientRow.modelData)
              textFormat: Text.PlainText
              elide: Text.ElideRight
              color: Theme.fgSurface
              font.family: Style.fontFamily
              font.pixelSize: 12
            }

            Text {
              readonly property string detail: HotspotService.formatClientDetail(clientRow.modelData)
              visible: detail !== ""
              Layout.fillWidth: true
              text: detail
              textFormat: Text.PlainText
              elide: Text.ElideRight
              color: Theme.fgSurfaceVariant
              font.family: Style.monoFamily
              font.pixelSize: 10
            }
          }
        }
      }
    }
  }

  // Idle auto-off card
  Rectangle {
    visible: HotspotService.available
    width: parent.width
    implicitHeight: Math.max(48, autoOffRow.implicitHeight + 18)
    radius: Style.roundingMd
    color: Theme.surfaceContainerLow

    RowLayout {
      id: autoOffRow
      anchors.fill: parent
      anchors.leftMargin: 12
      anchors.rightMargin: 12
      anchors.topMargin: 9
      anchors.bottomMargin: 9
      spacing: 10

      ColumnLayout {
        Layout.fillWidth: true
        spacing: 2

        Text {
          Layout.fillWidth: true
          text: HotspotService.autoOffSeconds === 300
            ? "Auto-off (5m idle)"
            : ("Auto-off (" + Math.max(1, Math.round(HotspotService.autoOffSeconds / 60)) + "m idle)")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: Theme.fgSurface
          font.family: Style.fontFamily
          font.pixelSize: 12
          font.weight: Font.DemiBold
        }

        Text {
          readonly property bool showCountdown: HotspotService.active
            && HotspotService.autoOffEnabled
            && HotspotService.clientCount === 0
            && HotspotService.idleCountdownLabel !== ""
          Layout.fillWidth: true
          text: showCountdown
            ? ("Stopping in " + HotspotService.idleCountdownLabel)
            : (HotspotService.autoOffEnabled ? "Stops when no devices are connected" : "Stays on until turned off")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: showCountdown ? Theme.primary : Theme.fgSurfaceVariant
          font.family: showCountdown ? Style.monoFamily : Style.fontFamily
          font.pixelSize: 11
        }
      }

      ToggleSwitch {
        checked: HotspotService.autoOffEnabled
        enabled: HotspotService.available
        onToggled: HotspotService.setAutoOff(!HotspotService.autoOffEnabled)
      }
    }
  }
  // Expandable Settings card
  Rectangle {
    visible: HotspotService.available
    width: parent.width
    implicitHeight: settingsCol.implicitHeight + 20
    radius: Style.roundingMd
    color: Theme.surfaceContainerLow

    Column {
      id: settingsCol
      anchors.fill: parent
      anchors.margins: 12
      spacing: 10

      // Toggle header row
      Item {
        width: parent.width
        implicitHeight: 24

        RowLayout {
          anchors.fill: parent
          spacing: 8

          MaterialSymbol {
            text: "tune"
            iconSize: 16
            color: Theme.fgSurfaceVariant
          }

          Text {
            Layout.fillWidth: true
            text: "Settings"
            textFormat: Text.PlainText
            color: Theme.fgSurface
            font.family: Style.fontFamily
            font.pixelSize: 13
            font.weight: Font.DemiBold
          }

          MaterialSymbol {
            text: root.settingsOpen ? "expand_less" : "expand_more"
            iconSize: 18
            color: Theme.fgSurfaceVariant
          }
        }

        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            root.settingsOpen = !root.settingsOpen
            if (!root.settingsOpen) {
              root.passwordRevealed = false
              root.qrCardOpen = false
              HotspotService.clearQr()
            } else if (!HotspotService.configLoaded && !HotspotService.configLoading) {
              HotspotService.loadConfig()
            }
          }
        }
      }

      // Expanded settings body
      Column {
        visible: root.settingsOpen
        width: parent.width
        spacing: 10

        // SSID input
        Column {
          width: parent.width
          spacing: 4

          Text {
            text: "NETWORK NAME (SSID)"
            color: Theme.fgSurfaceVariant
            font.family: Style.fontFamily
            font.pixelSize: 10
            font.weight: Font.Bold
            font.letterSpacing: 0.6
          }

          Rectangle {
            width: parent.width
            height: 34
            radius: Style.roundingSm
            color: Theme.lucidTileBg
            border.width: ssidInput.activeFocus ? 1 : 0
            border.color: Theme.primary

            TextInput {
              id: ssidInput
              anchors.fill: parent
              anchors.leftMargin: 10
              anchors.rightMargin: 10
              verticalAlignment: TextInput.AlignVCenter
              text: root.draftSsid
              color: Theme.fgSurface
              selectionColor: Theme.primaryContainer
              selectedTextColor: Theme.fgPrimaryContainer
              font.family: Style.monoFamily
              font.pixelSize: 12
              clip: true
              onTextEdited: {
                root.draftSsid = text
                root.localError = ""
              }
            }
          }
        }

        // Encryption selector
        Column {
          width: parent.width
          spacing: 4

          Text {
            text: "ENCRYPTION"
            color: Theme.fgSurfaceVariant
            font.family: Style.fontFamily
            font.pixelSize: 10
            font.weight: Font.Bold
            font.letterSpacing: 0.6
          }

          Flow {
            width: parent.width
            spacing: 6

            Repeater {
              model: HotspotService.encryptionOptions()

              delegate: Rectangle {
                id: secPill
                required property var modelData
                readonly property bool selected: root.draftSecurity === modelData.value
                readonly property bool enabledOpt: modelData.available !== false

                implicitWidth: secTxt.implicitWidth + 18
                height: 26
                radius: height / 2
                opacity: enabledOpt ? 1.0 : 0.45
                color: selected
                  ? Theme.primary
                  : (secMouse.containsMouse && enabledOpt ? Theme.lucidTileHover : Theme.lucidTileBg)

                Text {
                  id: secTxt
                  anchors.centerIn: parent
                  text: secPill.modelData.label
                  textFormat: Text.PlainText
                  color: secPill.selected ? Theme.fgPrimary : Theme.fgSurface
                  font.family: Style.fontFamily
                  font.pixelSize: 11
                  font.weight: secPill.selected ? Font.DemiBold : Font.Normal
                }

                MouseArea {
                  id: secMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  enabled: secPill.enabledOpt
                  cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: {
                    root.draftSecurity = secPill.modelData.value
                    root.localError = ""
                    if (root.draftSecurity === "open") {
                      root.passwordRevealed = false
                      root.qrCardOpen = false
                      HotspotService.clearQr()
                    }
                  }
                }
              }
            }
          }

          Text {
            visible: {
              const opts = HotspotService.encryptionOptions()
              for (let i = 0; i < opts.length; i++) {
                if (!opts[i].available && opts[i].reason) return true
              }
              return false
            }
            width: parent.width
            text: {
              const opts = HotspotService.encryptionOptions()
              for (let i = 0; i < opts.length; i++) {
                if (!opts[i].available && opts[i].reason) return opts[i].label + ": " + opts[i].reason
              }
              return ""
            }
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.fgSurfaceVariant
            font.family: Style.fontFamily
            font.pixelSize: 10
          }
        }

        // Password editor + reveal / copy / QR actions
        Column {
          width: parent.width
          spacing: 4

          Text {
            text: "PASSWORD"
            color: Theme.fgSurfaceVariant
            font.family: Style.fontFamily
            font.pixelSize: 10
            font.weight: Font.Bold
            font.letterSpacing: 0.6
          }

          RowLayout {
            width: parent.width
            spacing: 4

            Rectangle {
              Layout.fillWidth: true
              Layout.preferredHeight: 34
              radius: Style.roundingSm
              color: Theme.lucidTileBg
              opacity: root.draftSecurity === "open" ? 0.5 : 1.0
              border.width: pwInput.activeFocus ? 1 : 0
              border.color: Theme.primary

              TextInput {
                id: pwInput
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                verticalAlignment: TextInput.AlignVCenter
                enabled: root.draftSecurity !== "open"
                echoMode: root.passwordRevealed ? TextInput.Normal : TextInput.Password
                text: root.draftSecurity === "open" ? "" : root.draftPassword
                color: Theme.fgSurface
                selectionColor: Theme.primaryContainer
                selectedTextColor: Theme.fgPrimaryContainer
                font.family: Style.monoFamily
                font.pixelSize: 12
                clip: true
                onTextEdited: {
                  root.draftPassword = text
                  root.localError = ""
                }
              }
            }

            IconButton {
              enabled: root.draftSecurity !== "open"
              Layout.preferredWidth: 30
              Layout.preferredHeight: 30
              horizontalPadding: 0
              iconText: root.passwordRevealed ? "visibility_off" : "visibility"
              iconPixelSize: 16
              tooltipTitle: root.passwordRevealed ? "Hide password" : "Show password"
              tooltipPlacement: "above"
              onClicked: root.passwordRevealed = !root.passwordRevealed
            }

            IconButton {
              enabled: root.draftSecurity !== "open" && root.draftPassword !== ""
              Layout.preferredWidth: 30
              Layout.preferredHeight: 30
              horizontalPadding: 0
              iconText: HotspotService.copiedField === "pw" ? "check" : "content_copy"
              iconPixelSize: 15
              active: HotspotService.copiedField === "pw"
              tooltipTitle: HotspotService.copiedField === "pw" ? "Copied" : "Copy password"
              tooltipPlacement: "above"
              onClicked: HotspotService.copyPassword(root.draftPassword)
            }

            IconButton {
              enabled: root.draftSsid !== "" && (root.draftSecurity === "open" || root.draftPassword !== "")
              Layout.preferredWidth: 30
              Layout.preferredHeight: 30
              horizontalPadding: 0
              iconText: "qr_code_2"
              iconPixelSize: 16
              active: root.qrCardOpen
              tooltipTitle: root.qrCardOpen ? "Hide QR code" : "Share QR code"
              tooltipPlacement: "above"
              onClicked: root._toggleQr()
            }
          }

          Text {
            visible: root.draftSecurity === "open"
            width: parent.width
            text: "Open networks do not use a password."
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.fgSurfaceVariant
            font.family: Style.fontFamily
            font.pixelSize: 10
          }
        }

        // QR share display
        Rectangle {
          visible: root.qrCardOpen
          width: parent.width
          implicitHeight: hotspotQrCol.implicitHeight + 20
          radius: Style.roundingSm
          color: Theme.lucidCardBg

          Column {
            id: hotspotQrCol
            anchors.centerIn: parent
            width: parent.width - 20
            spacing: 6

            Rectangle {
              visible: HotspotService.qrImagePath !== ""
              anchors.horizontalCenter: parent.horizontalCenter
              width: 156
              height: 156
              radius: 12
              color: "#ffffff"

              Image {
                anchors.fill: parent
                anchors.margins: 8
                source: HotspotService.qrImagePath !== "" ? ("file://" + HotspotService.qrImagePath) : ""
                fillMode: Image.PreserveAspectFit
                cache: false
                smooth: false
              }
            }

            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              text: HotspotService.qrGenerating
                ? "Generating QR code…"
                : (HotspotService.qrError !== ""
                    ? HotspotService.qrError
                    : ("Scan to join " + (root.draftSsid || "hotspot")))
              textFormat: Text.PlainText
              elide: Text.ElideRight
              color: HotspotService.qrError !== "" ? Theme.error : Theme.fgSurfaceVariant
              font.family: Style.fontFamily
              font.pixelSize: 11
            }
          }
        }

        // Band picker
        Column {
          width: parent.width
          spacing: 4

          Text {
            text: "BAND"
            color: Theme.fgSurfaceVariant
            font.family: Style.fontFamily
            font.pixelSize: 10
            font.weight: Font.Bold
            font.letterSpacing: 0.6
          }

          RowLayout {
            width: parent.width
            spacing: 6

            Repeater {
              model: [
                { value: "2.4ghz", label: "2.4 GHz" },
                { value: "5ghz", label: "5 GHz" }
              ]

              delegate: Rectangle {
                id: bandBtn
                required property var modelData
                readonly property var optState: HotspotService.bandOptionState(modelData.value)
                readonly property bool selected: root.draftBand === modelData.value
                readonly property bool enabledOpt: optState.available

                Layout.fillWidth: true
                Layout.preferredHeight: 28
                radius: Style.roundingSm
                opacity: enabledOpt ? 1.0 : 0.45
                color: selected
                  ? Theme.primary
                  : (bandMouse.containsMouse && enabledOpt ? Theme.lucidTileHover : Theme.lucidTileBg)

                Text {
                  anchors.centerIn: parent
                  text: bandBtn.enabledOpt
                    ? bandBtn.modelData.label
                    : (bandBtn.modelData.label + " (unavailable)")
                  textFormat: Text.PlainText
                  color: bandBtn.selected ? Theme.fgPrimary : Theme.fgSurface
                  font.family: Style.fontFamily
                  font.pixelSize: 11
                  font.weight: bandBtn.selected ? Font.DemiBold : Font.Normal
                }

                MouseArea {
                  id: bandMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  enabled: bandBtn.enabledOpt
                  cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: {
                    root.draftBand = bandBtn.modelData.value
                    root.localError = ""
                  }
                }
              }
            }
          }

          Text {
            visible: !HotspotService.bandOptionState("5ghz").available
              && HotspotService.bandOptionState("5ghz").reason !== ""
            width: parent.width
            text: HotspotService.bandOptionState("5ghz").reason
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.fgSurfaceVariant
            font.family: Style.fontFamily
            font.pixelSize: 10
          }
        }

        // Max devices stepper
        RowLayout {
          width: parent.width
          spacing: 8

          Text {
            Layout.fillWidth: true
            text: "MAX DEVICES"
            color: Theme.fgSurfaceVariant
            font.family: Style.fontFamily
            font.pixelSize: 10
            font.weight: Font.Bold
            font.letterSpacing: 0.6
          }

          IconButton {
            Layout.preferredWidth: 26
            Layout.preferredHeight: 26
            horizontalPadding: 0
            iconText: "remove"
            iconPixelSize: 14
            enabled: root.draftMaxClients > HotspotService.maxClientsRange().min
            onClicked: {
              root.draftMaxClients = Math.max(HotspotService.maxClientsRange().min, root.draftMaxClients - 1)
              root.localError = ""
            }
          }

          Text {
            Layout.preferredWidth: 24
            horizontalAlignment: Text.AlignHCenter
            text: String(root.draftMaxClients)
            textFormat: Text.PlainText
            color: Theme.fgSurface
            font.family: Style.monoFamily
            font.pixelSize: 12
            font.weight: Font.DemiBold
          }

          IconButton {
            Layout.preferredWidth: 26
            Layout.preferredHeight: 26
            horizontalPadding: 0
            iconText: "add"
            iconPixelSize: 14
            enabled: root.draftMaxClients < HotspotService.maxClientsRange().max
            onClicked: {
              root.draftMaxClients = Math.min(HotspotService.maxClientsRange().max, root.draftMaxClients + 1)
              root.localError = ""
            }
          }
        }

        // Inline validation / apply error
        Text {
          visible: root.localError !== "" || HotspotService.configError !== ""
          width: parent.width
          text: root.localError !== "" ? root.localError : HotspotService.configError
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          color: Theme.error
          font.family: Style.fontFamily
          font.pixelSize: 11
        }

        // Apply button
        Rectangle {
          width: parent.width
          height: 32
          radius: Style.roundingSm
          property bool canSubmit: HotspotService.configLoaded && !HotspotService.configApplying && !HotspotService.busy
          color: Theme.primary
          opacity: canSubmit ? (applyMouse.containsMouse ? 0.9 : 1.0) : 0.55

          Text {
            anchors.centerIn: parent
            text: HotspotService.configApplying
              ? "Applying…"
              : (HotspotService.active ? "Apply & Restart" : "Apply")
            textFormat: Text.PlainText
            color: Theme.fgPrimary
            font.family: Style.fontFamily
            font.pixelSize: 12
            font.weight: Font.DemiBold
          }

          MouseArea {
            id: applyMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: parent.canSubmit
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: root._submitSettings()
          }
        }
      }
    }
  }
}
