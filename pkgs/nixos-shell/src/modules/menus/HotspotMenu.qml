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

  onOpened: {
    if (HotspotService.available) {
      HotspotService.refresh()
    } else if (!HotspotService.probed) {
      HotspotService.refreshCapabilities()
    }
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
}
