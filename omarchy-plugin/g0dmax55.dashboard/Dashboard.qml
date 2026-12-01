import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import QtQuick
import qs.Commons

// Wayland-native host for the ~/conky dashboard. Interprets the original
// .g0dmax55-conky*rc files (same text, tree, colours, sizes, positions and
// intervals) and draws them on the layer-shell Bottom layer: above the
// wallpaper, below every window, no input, no focus. Started by
// omarchy-shell at login, like the rest of the desktop.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME")
  readonly property string pluginDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "")
  readonly property string conkyDir: home + "/conky/g0dmax55-conky"

  // Same instances, same order as scripts/start_conky.sh.
  readonly property var rcFiles: [
    ".g0dmax55-conkyrc",
    ".g0dmax55-conky-networkrc",
    ".g0dmax55-conky-netstatrc",
    ".g0dmax55-conky-system-updatesrc",
    ".g0dmax55-conky-versionsrc",
    ".g0dmax55-conky-marketsrc",
    ".g0dmax55-conky-snmprc"
  ]

  property var d: null

  // ---- system data for the conky variables --------------------------------
  Process {
    id: collector
    running: true
    command: ["python3", "-I", "-u", root.pluginDir + "scripts/collector.py", "1"]
    stdout: SplitParser {
      onRead: function(line) {
        var s = String(line || "")
        if (!s || s.length > 500000) return
        try { root.d = JSON.parse(s) } catch (e) {}
      }
    }
    onExited: collectorRestart.start()
  }
  Timer { id: collectorRestart; interval: 5000; onTriggered: collector.running = true }

  // ---- SNMP daemon, as start_conky.sh started it -------------------------
  Process {
    id: snmpDaemon
    running: true
    command: ["bash", "-c", "pgrep -f '[s]nmp_remote_daemon.py' >/dev/null && exec sleep 60; exec \"$0\"",
              root.conkyDir + "/scripts/snmp_remote_daemon.sh"]
    onExited: snmpDaemonRestart.start()
  }
  Timer { id: snmpDaemonRestart; interval: 15000; onTriggered: snmpDaemon.running = true }

  // ---- one model per conky instance ----------------------------------------
  property var models: []
  Instantiator {
    model: root.rcFiles
    delegate: ConkyModel {
      required property var modelData
      path: root.conkyDir + "/" + modelData
      source: root.d
    }
    onObjectAdded: function(index, object) {
      var next = root.models.slice()
      next[index] = object
      root.models = next
    }
  }

  // ---- surfaces ---------------------------------------------------------
  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: win
      required property var modelData
      screen: modelData
      color: "transparent"
      anchors { top: true; bottom: true; left: true; right: true }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "g0dmax55-conky"
      WlrLayershell.layer: WlrLayer.Bottom
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
      mask: Region {}

      // conky positions inside the X work area; the Omarchy bar is the strut.
      readonly property real barInset: Style.bar.sizeHorizontal
      readonly property var hyprMonitor: Hyprland.monitorFor(win.modelData)
      // Hyprland's real (fractional) scale; Qt rounds devicePixelRatio.
      readonly property real monitorScale: hyprMonitor && hyprMonitor.scale > 0 ? hyprMonitor.scale : 1

      Repeater {
        model: root.models
        delegate: ConkyView {
          required property var modelData
          model: modelData
          dpr: win.monitorScale
          areaX: 0
          areaY: 0
          areaW: win.width
          areaH: win.height
        }
      }
    }
  }
}
