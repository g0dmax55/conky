import QtQuick
import QtQml
import Quickshell.Io
import "Conky.js" as Conky

// One conky instance: reads an rc file (live-reloaded on save), runs its
// execi/execpi/execgraph commands at their own intervals, and re-renders
// conky.text every update_interval.
Item {
  id: m

  property string path: ""
  property var source: null          // latest collector sample (root.d)
  property bool active: true

  property var cfg: ({})
  property string text: ""
  property var cmds: []
  property var cmdOut: ({})
  property var hist: ({})
  property var lines: []
  readonly property int historyLength: 800

  readonly property var colors: {
    var c = {}
    for (var i = 0; i <= 9; i++) {
      var v = cfg["color" + i]
      if (v !== undefined) c[i] = Conky.hexColor(v, "#999999")
    }
    return c
  }
  readonly property string defaultColor: Conky.hexColor(cfg.default_color, "#ffffff")
  readonly property real interval: Math.max(0.5, Number(cfg.update_interval) || 1)

  function load(src) {
    var rc = Conky.parseRc(src)
    cfg = rc.cfg
    text = rc.text
    cmds = Conky.commands(rc.text, Number(rc.cfg.update_interval) || 1)
    tick()
  }

  function pushHist(next, key, v) {
    var arr = next[key] || []
    arr = arr.length >= historyLength ? arr.slice(arr.length - historyLength + 1) : arr.slice()
    arr.push(Number(v) || 0)
    next[key] = arr
  }

  function setOut(cmd, out, graph) {
    var next = Object.assign({}, cmdOut)
    next[cmd] = String(out || "").slice(0, 60000)
    cmdOut = next
    if (graph) {
      var h = Object.assign({}, hist)
      pushHist(h, "exec:" + cmd, parseFloat(out) || 0)
      hist = h
    }
  }

  function tick() {
    if (!text) return
    var net = source && source.net ? source.net : {}
    if (text.indexOf("speedgraph") !== -1) {
      var h = Object.assign({}, hist)
      for (var name in net) {
        pushHist(h, "down:" + name, net[name].rx)
        pushHist(h, "up:" + name, net[name].tx)
      }
      hist = h
    }
    lines = Conky.render(text, {
      d: source || {}, now: new Date(), cmd: cmdOut,
      colors: colors, defaultColor: defaultColor
    })
  }

  FileView {
    id: file
    path: m.path
    watchChanges: true
    onFileChanged: reload()
    onLoaded: m.load(text())
  }

  Timer {
    interval: m.interval * 1000
    running: m.active
    repeat: true
    onTriggered: m.tick()
  }

  Instantiator {
    model: m.cmds
    delegate: Item {
      id: runner
      required property var modelData
      Process {
        id: proc
        command: ["bash", "-c", runner.modelData.cmd]
        stdout: StdioCollector {
          onStreamFinished: m.setOut(runner.modelData.cmd, this.text, !!runner.modelData.graph)
        }
      }
      Timer {
        interval: Math.max(1000, runner.modelData.interval * 1000)
        running: m.active
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!proc.running) proc.running = true
      }
    }
  }
}
