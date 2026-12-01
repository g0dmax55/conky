import QtQuick

// Draws one ConkyModel the way conky's own window would: transparent,
// positioned by alignment/gap_x/gap_y inside the work area, sized by
// minimum_width/maximum_width, with all conky pixel sizes taken as
// physical pixels (divided by the screen scale).
Item {
  id: v

  property var model: null
  property real dpr: 1
  property real areaX: 0
  property real areaY: 0
  property real areaW: 1280
  property real areaH: 720

  readonly property var cfg: model ? model.cfg : ({})
  readonly property real k: 1 / dpr
  readonly property string family: String(cfg.font || "monospace").split(":")[0] || "monospace"
  // With fill_height every line gets an equal share of gap_y..screen bottom.
  readonly property real fillPitch: fillHeight && rep.count > 0
    ? (areaH - gapY - 2 * margin - voffTotal) / rep.count : 0
  // fill_height keeps the rc font size; only the line pitch changes.
  readonly property real effFontPx: fontPxValue()
  readonly property real pointSize: Math.max(4, effFontPx * k * 0.75)
  readonly property real margin: ((cfg.border_inner_margin !== undefined ? Number(cfg.border_inner_margin) : 3)
    + (Number(cfg.border_outer_margin) || 1) + (Number(cfg.border_width) || 0)) * k
  readonly property real minW: (Number(cfg.minimum_width) || 0) * k
  readonly property real maxW: Number(cfg.maximum_width) ? Number(cfg.maximum_width) * k : 1e9
  property real naturalW: 0
  readonly property real contentW: Math.min(maxW, Math.max(minW, naturalW))
  readonly property real gapX: (cfg.gap_x !== undefined ? Number(cfg.gap_x) : 5) * k
  readonly property real gapY: (cfg.gap_y !== undefined ? Number(cfg.gap_y) : 60) * k
  readonly property string alignment: String(cfg.alignment || "top_left")

  function fontPxValue() {
    var m = String(cfg.font || "").match(/pixelsize=(\d+(?:\.\d+)?)/)
    return m ? Number(m[1]) : 13
  }

  width: contentW + margin * 2
  height: col.implicitHeight + margin * 2
  x: alignment.indexOf("right") !== -1 ? areaX + areaW - width - gapX
    : alignment.indexOf("middle") !== -1 && alignment.indexOf("middle_") !== 0 ? areaX + areaW / 2 - width / 2 - gapX
    : alignment === "middle_middle" ? areaX + areaW / 2 - width / 2 - gapX
    : areaX + gapX
  y: alignment.indexOf("bottom") === 0 ? areaY + areaH - height - gapY
    : alignment.indexOf("middle") === 0 ? areaY + areaH / 2 - height / 2 - gapY
    : areaY + gapY

  FontMetrics { id: fm; font.family: v.family; font.pointSize: v.pointSize }
  // conky's classic line pitch (DejaVu Sans Mono metrics) rather than the
  // much taller JetBrains Mono line box, so the rc layouts fit as designed.
  readonly property real baseLineH: Math.min(fm.height, Math.round(effFontPx * 1.17) * k)
  // Extension (not in conky): `fill_height = true` spreads the lines so the
  // panel spans the screen from gap_y at the top to gap_y at the bottom.
  readonly property bool fillHeight: cfg.fill_height === true
  readonly property real voffTotal: {
    var s = 0
    var ls = model ? model.lines : []
    for (var i = 0; i < ls.length; i++) s += Math.max(0, ls[i].voff || 0)
    return s * k
  }
  readonly property real lineH: fillHeight && fillPitch > 0 ? fillPitch : baseLineH

  function measure() {
    var w = 0
    for (var i = 0; i < rep.count; i++) {
      var it = rep.itemAt(i)
      if (it) w = Math.max(w, it.naturalWidth)
    }
    naturalW = w
  }

  Column {
    id: col
    x: v.margin; y: v.margin
    width: v.contentW

    Repeater {
      id: rep
      model: v.model ? v.model.lines.length : 0
      onCountChanged: Qt.callLater(v.measure)

      delegate: Item {
        id: lineItem
        required property int index
        readonly property var line: (v.model && v.model.lines[index]) || ({ align: "left", voff: 0, split: 0, parts: [] })
        readonly property bool isRight: line.align === "right"
        // conky: text before ${alignr} stays left, the rest is right-aligned.
        readonly property var leftParts: isRight ? line.parts.slice(0, line.split || 0) : line.parts
        readonly property var rightParts: isRight ? line.parts.slice(line.split || 0) : []
        readonly property real naturalWidth: leftRow.implicitWidth + Math.max(0, leftRow.lead)
          + rightRow.implicitWidth + (rightParts.length && leftParts.length ? 8 * v.k : 0)
        onNaturalWidthChanged: Qt.callLater(v.measure)

        width: col.width
        height: Math.max(v.lineH, leftRow.implicitHeight, rightRow.implicitHeight) + Math.max(0, line.voff) * v.k

        PartRow {
          id: leftRow
          parts: lineItem.leftParts
          y: Math.max(0, lineItem.line.voff) * v.k
          x: lineItem.line.align === "center" ? (col.width - implicitWidth) / 2 : Math.max(0, lead)
        }
        PartRow {
          id: rightRow
          parts: lineItem.rightParts
          y: Math.max(0, lineItem.line.voff) * v.k
          x: col.width - implicitWidth + Math.min(0, lead)
        }
      }
    }
  }

  component PartRow: Row {
    id: prow
    property var parts: []
    // Sum of the offsets before the first visible part.
    readonly property real lead: {
      var s = 0
      for (var i = 0; i < parts.length && parts[i].k === "off"; i++) s += parts[i].px
      return s * v.k
    }
    // Model is a count, not the array: delegates survive each tick and only
    // their bindings update, instead of every part being rebuilt.
    Repeater {
      model: prow.parts.length
      delegate: Loader {
        required property int index
        readonly property var part: prow.parts[index] || ({ k: "off", px: 0 })
        readonly property bool leading: {
          for (var i = 0; i <= index; i++) if (prow.parts[i].k !== "off") return false
          return true
        }
        sourceComponent: part.k === "t" ? textPart
          : part.k === "bar" ? barPart
          : part.k === "graph" ? graphPart
          : offPart
      }
    }
  }

  Component {
    id: textPart
    Text {
      textFormat: Text.PlainText
      text: parent.part.s
      color: parent.part.c
      font.family: v.family
      font.pointSize: v.pointSize
      height: v.lineH
      verticalAlignment: Text.AlignVCenter
    }
  }

  Component {
    id: offPart
    Item { width: parent.leading ? 0 : Math.max(0, parent.part.px * v.k); height: 1 }
  }

  Component {
    id: barPart
    Item {
      readonly property var p: parent.part
      width: (p.w > 0 ? p.w : 100) * v.k
      height: v.lineH
      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: Math.max(1, parent.p.h * v.k)
        color: "transparent"
        border.width: 1
        border.color: parent.p.c
        Rectangle {
          height: parent.height
          width: parent.width * Math.max(0, Math.min(100, parent.parent.p.v)) / 100
          color: parent.parent.p.c
        }
      }
    }
  }

  Component {
    id: graphPart
    Canvas {
      id: graph
      readonly property var p: parent.part
      readonly property var values: (v.model && v.model.hist[p.key]) || []
      width: (p.w > 0 ? p.w : v.contentW / v.k) * v.k
      height: Math.max(v.lineH, p.h * v.k)
      renderStrategy: Canvas.Cooperative
      onValuesChanged: requestPaint()
      onWidthChanged: requestPaint()

      onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        var w = width, h = height
        var samples = Math.max(2, Math.round(p.w > 0 ? p.w : w / v.k))
        var vals = values.slice(Math.max(0, values.length - samples))
        var max = 0
        for (var i = 0; i < vals.length; i++) max = Math.max(max, vals[i])
        if (vals.length && max > 0) {
          var grad = ctx.createLinearGradient(0, h, 0, 0)
          grad.addColorStop(0, p.c1 || p.c)
          grad.addColorStop(1, p.c2 || p.c)
          ctx.fillStyle = grad
          var step = w / samples
          var x0 = w - vals.length * step
          for (var j = 0; j < vals.length; j++) {
            var bh = (h - 2) * vals[j] / max
            if (bh > 0) ctx.fillRect(x0 + j * step, h - 1 - bh, Math.max(step, 1), bh)
          }
        }
        if (v.cfg.draw_graph_borders !== false) {
          ctx.strokeStyle = p.c
          ctx.lineWidth = 1
          ctx.strokeRect(0.5, 0.5, w - 1, h - 1)
        }
      }
    }
  }
}
