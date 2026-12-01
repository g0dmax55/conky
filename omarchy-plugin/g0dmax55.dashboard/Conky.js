.pragma library

// A small interpreter for the subset of conky text the ~/conky rc files use.
// render() turns conky.text into lines of parts:
//   {k:"t", s, c}                text run in colour c
//   {k:"bar", w, h, v, c}        bar (value 0..100)
//   {k:"graph", w, h, key, c1, c2, c}  graph over ctx.hist[key]
//   {k:"off", px}                horizontal offset
// Each line: {align: "left"|"right", voff, parts}

// ------------------------------------------------------------ rc parsing
function parseRc(src) {
  src = String(src || "")
  var cfg = {}
  var cm = src.match(/conky\.config\s*=\s*\{([\s\S]*?)\n\}/)
  if (cm) {
    var lines = cm[1].split("\n")
    for (var i = 0; i < lines.length; i++) {
      var m = lines[i].match(/^\s*([A-Za-z0-9_]+)\s*=\s*('([^']*)'|"([^"]*)"|(-?[0-9.]+|[^,\-]+))/)
      if (!m) continue
      var v = m[3] !== undefined ? m[3] : m[4] !== undefined ? m[4] : m[5].trim()
      if (v === "true") v = true
      else if (v === "false") v = false
      else if (m[5] !== undefined && !isNaN(Number(v))) v = Number(v)
      cfg[m[1]] = v
    }
  }
  var tm = src.match(/conky\.text\s*=\s*\[\[\n?([\s\S]*?)\]\]/)
  var text = tm ? tm[1] : ""
  if (text.endsWith("\n")) text = text.slice(0, -1)
  return { cfg: cfg, text: text }
}

function fontPx(cfg) {
  var m = String(cfg.font || "").match(/pixelsize=(\d+(?:\.\d+)?)/)
  return m ? Number(m[1]) : 13
}

// Commands run by execi / execpi / execgraph, with their intervals.
function commands(text, updateInterval) {
  var out = []
  var seen = {}
  var toks = tokenize(text)
  for (var i = 0; i < toks.length; i++) {
    var t = toks[i]
    if (t.k !== "v") continue
    var c = null
    if (t.name === "execi" || t.name === "execpi" || t.name === "texeci") {
      var sp = t.args.match(/^\s*([\d.]+)\s+([\s\S]*)$/)
      if (sp) c = { cmd: sp[2].trim(), interval: Number(sp[1]) }
    } else if (t.name === "exec" || t.name === "execp") {
      c = { cmd: t.args.trim(), interval: updateInterval }
    } else if (t.name === "execgraph" || t.name === "execbar") {
      c = { cmd: graphArgs(t.args).cmd, interval: updateInterval, graph: true }
    }
    if (c && c.cmd && !seen[c.cmd]) { seen[c.cmd] = true; out.push(c) }
  }
  return out
}

// ------------------------------------------------------------ tokenizer
function tokenize(text) {
  var toks = []
  var buf = ""
  var i = 0
  var n = text.length
  function flush() { if (buf) { toks.push({ k: "t", s: buf }); buf = "" } }
  while (i < n) {
    var ch = text[i]
    if (ch === "\n") { flush(); toks.push({ k: "nl" }); i++; continue }
    if (ch === "$" && text[i + 1] === "$") { buf += "$"; i += 2; continue }
    if (ch === "$" && text[i + 1] === "{") {
      var depth = 1, j = i + 2
      while (j < n && depth > 0) {
        if (text[j] === "{") depth++
        else if (text[j] === "}") depth--
        j++
      }
      var inner = text.slice(i + 2, j - 1)
      var sp = inner.search(/\s/)
      flush()
      toks.push({ k: "v", name: sp < 0 ? inner : inner.slice(0, sp), args: sp < 0 ? "" : inner.slice(sp + 1) })
      i = j
      continue
    }
    if (ch === "$") {
      var m = text.slice(i + 1).match(/^[a-z_][a-z0-9_]*/)
      if (m) { flush(); toks.push({ k: "v", name: m[0], args: "" }); i += 1 + m[0].length; continue }
    }
    buf += ch
    i++
  }
  flush()
  return toks
}

// ------------------------------------------------------------ formatting
function human(bytes) {
  var n = Number(bytes) || 0
  var units = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"]
  var u = 0
  while (n >= 1024 && u < units.length - 1) { n /= 1024; u++ }
  if (u === 0) return Math.round(n) + "B"
  var p = n < 9.995 ? 2 : n < 99.95 ? 1 : 0
  return n.toFixed(p) + units[u]
}

function pad(s, w, right) {
  s = String(s)
  while (s.length < w) s = right ? s + " " : " " + s
  return s
}

function uptime(sec) {
  sec = Math.floor(Number(sec) || 0)
  var d = Math.floor(sec / 86400), h = Math.floor(sec % 86400 / 3600)
  var m = Math.floor(sec % 3600 / 60), s = sec % 60
  return d ? d + "d " + h + "h " + m + "m" : h + "h " + m + "m " + s + "s"
}

var MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
var DAY = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
function strftime(fmt, d) {
  function z(v) { return v < 10 ? "0" + v : "" + v }
  return fmt.replace(/%([a-zA-Z%])/g, function(_, c) {
    switch (c) {
    case "H": return z(d.getHours())
    case "I": return z(d.getHours() % 12 || 12)
    case "M": return z(d.getMinutes())
    case "S": return z(d.getSeconds())
    case "p": return d.getHours() < 12 ? "AM" : "PM"
    case "d": return z(d.getDate())
    case "e": return pad(d.getDate(), 2)
    case "m": return z(d.getMonth() + 1)
    case "b": return MON[d.getMonth()]
    case "a": return DAY[d.getDay()]
    case "y": return z(d.getFullYear() % 100)
    case "Y": return "" + d.getFullYear()
    case "%": return "%"
    }
    return "%" + c
  })
}

function hexColor(v, fallback) {
  var s = String(v || "").replace(/^#/, "")
  return /^[0-9a-fA-F]{6}$/.test(s) ? "#" + s : fallback
}

function size(arg, dh, dw) {
  var m = String(arg || "").match(/^(\d+)\s*,\s*(\d+)$/)
  return m ? { h: Number(m[1]), w: Number(m[2]) } : { h: dh, w: dw }
}

// "cmd ... H,W c1 c2 [scale] [-t]"  /  "iface H,W c1 c2 [-t]"
function graphArgs(args) {
  var toks = String(args || "").trim().split(/\s+/)
  var idx = -1
  for (var i = 0; i < toks.length; i++) if (/^\d+,\d+$/.test(toks[i])) { idx = i; break }
  var head = idx < 0 ? toks : toks.slice(0, idx)
  var rest = idx < 0 ? [] : toks.slice(idx + 1)
  var cols = rest.filter(function(t) { return /^#?[0-9a-fA-F]{6}$/.test(t) })
  var sz = size(idx < 0 ? "" : toks[idx], 25, 0)
  return { cmd: head.join(" "), h: sz.h, w: sz.w, c1: cols[0] ? "#" + cols[0].replace("#", "") : "",
           c2: cols[1] ? "#" + cols[1].replace("#", "") : "" }
}

// ------------------------------------------------------------ evaluation
function hwmonEntry(ctx, dev) {
  var h = (ctx.d && ctx.d.hwmon) || {}
  if (/^\d+$/.test(dev)) return h["hwmon" + dev] || {}
  for (var k in h) if (h[k].name === dev) return h[k]
  return {}
}

function lua(ctx, fn) {
  var d = ctx.d || {}
  var amd = d.amd || {}
  var fans = hwmonEntry(ctx, "asus")
  switch (fn) {
  case "conky_amd_gpu_percent": return amd.busy || 0
  case "conky_amd_vram_percent": return amd.vramPerc || 0
  case "conky_amd_vram_used": return amd.vramUsed || 0
  case "conky_amd_vram_total": return amd.vramTotal || 0
  case "conky_fan_percent_1": return Math.min(100, Math.floor((fans.fan1 || 0) * 100 / 6800))
  case "conky_fan_percent_2": return Math.min(100, Math.floor((fans.fan2 || 0) * 100 / 6800))
  }
  return 0
}

function nvidiaVal(ctx, what) {
  var n = (ctx.d && ctx.d.nvidia) || {}
  if (what === "temp" || what === "gputemp") return n.temp || 0
  if (what === "gpuutil") return n.gpuutil || 0
  if (what === "memused") return n.memused || 0
  if (what === "memmax") return n.memmax || 0
  if (what === "memutil" || what === "memperc") return n.memutil || 0
  return 0
}

function netIf(ctx, name) { return ((ctx.d && ctx.d.net) || {})[String(name).trim()] || {} }

function plain(ctx, s) {
  var lines = evaluate(tokenize(String(s || "")), ctx)
  return lines.map(function(l) {
    return l.parts.filter(function(p) { return p.k === "t" }).map(function(p) { return p.s }).join("")
  }).join("\n")
}

function matchExpr(ctx, args) {
  var expr = plain(ctx, args).trim()
  var m = expr.match(/^(.*?)\s*(==|!=|>=|<=|>|<)\s*(.*)$/)
  if (!m) return expr !== "" && expr !== "0"
  var a = m[1].trim().replace(/^"|"$/g, ""), b = m[3].trim().replace(/^"|"$/g, "")
  var na = Number(a), nb = Number(b)
  var num = a !== "" && b !== "" && !isNaN(na) && !isNaN(nb)
  var x = num ? na : a, y = num ? nb : b
  switch (m[2]) {
  case "==": return x == y
  case "!=": return x != y
  case ">=": return x >= y
  case "<=": return x <= y
  case ">": return x > y
  case "<": return x < y
  }
  return false
}

// Returns a string, a part object, or null.
function value(ctx, name, args) {
  var d = ctx.d || {}
  var a = String(args || "").trim()
  var parts = a ? a.split(/\s+/) : []
  switch (name) {
  case "time": return strftime(a || "%F %T", ctx.now)
  case "nodename": return d.host || ""
  case "machine": return d.machine || ""
  case "uptime": return uptime(d.uptime)
  case "loadavg": return d.load || ""
  case "processes": return String((d.procs || {}).total || 0)
  case "running_processes": return String((d.procs || {}).running || 0)

  case "cpu": {
    var idx = Number((parts[0] || "cpu0").replace("cpu", "")) || 0
    return String(((d.cpu || {}).usage || [])[idx] || 0)
  }
  case "cpubar": {
    var s = size(a, 6, 0)
    return { k: "bar", h: s.h, w: s.w, v: ((d.cpu || {}).usage || [])[0] || 0 }
  }
  case "freq": {
    var core = Math.max(1, Number(parts[0]) || 1)
    return String(((d.cpu || {}).freq || [])[core - 1] || 0)
  }
  case "freq_g": {
    var c1 = Math.max(1, Number(parts[0]) || 1)
    return (((d.cpu || {}).freq || [])[c1 - 1] / 1000 || 0).toFixed(2)
  }

  case "top":
  case "top_mem": {
    var list = name === "top" ? (d.procs || {}).topCpu : (d.procs || {}).topMem
    var row = (list || [])[(Number(parts[1]) || 1) - 1]
    if (parts[0] === "name") return pad(row ? row.name.slice(0, 15) : "", 15, true)
    var pct = row ? row.pct : 0
    if (parts[0] === "cpu" && name === "top") return pad(pct.toFixed(2), 6)
    if (parts[0] === "mem" && name === "top_mem") return pad(pct.toFixed(2), 6)
    return pad(pct.toFixed(2), 6)
  }

  case "mem": return human((d.mem || {}).used)
  case "memmax": return human((d.mem || {}).total)
  case "memperc": return String((d.mem || {}).perc || 0)
  case "membar": { var ms = size(a, 6, 0); return { k: "bar", h: ms.h, w: ms.w, v: (d.mem || {}).perc || 0 } }
  case "swap": return human((d.swap || {}).used)
  case "swapmax": return human((d.swap || {}).total)
  case "swapperc": return String((d.swap || {}).perc || 0)
  case "swapbar": { var ss = size(a, 6, 0); return { k: "bar", h: ss.h, w: ss.w, v: (d.swap || {}).perc || 0 } }

  case "fs_used_perc": return String(((d.fs || {})[(parts[0] || "/").replace(/(.)\/$/, "$1")] || {}).perc || 0)
  case "fs_used": return human(((d.fs || {})[(parts[0] || "/").replace(/(.)\/$/, "$1")] || {}).used)
  case "fs_size": return human(((d.fs || {})[(parts[0] || "/").replace(/(.)\/$/, "$1")] || {}).size)
  case "fs_bar": {
    var fsz = size(parts[0], 6, 0)
    var mount = (/^\d+,\d+$/.test(parts[0] || "") ? parts[1] : parts[0]) || "/"
    return { k: "bar", h: fsz.h, w: fsz.w, v: ((d.fs || {})[mount.replace(/(.)\/$/, "$1")] || {}).perc || 0 }
  }
  case "diskio_read": return human((d.io || {}).read)
  case "diskio_write": return human((d.io || {}).write)

  case "hwmon": {
    var e = hwmonEntry(ctx, parts[0] || "")
    var v = e[(parts[1] || "temp") + (parts[2] || "1")]
    return v === undefined ? "0" : String(v)
  }
  case "nvidia": return String(nvidiaVal(ctx, parts[0]))
  case "nvidiabar": {
    var ns = /^\d+,\d+$/.test(parts[0] || "") ? size(parts[0], 6, 0) : { h: 6, w: 0 }
    var what = /^\d+,\d+$/.test(parts[0] || "") ? parts[1] : parts[0]
    return { k: "bar", h: ns.h, w: ns.w, v: nvidiaVal(ctx, what) }
  }
  case "lua": return String(lua(ctx, parts[0]))
  case "lua_bar": {
    var ls = /^\d+,\d+$/.test(parts[0] || "") ? size(parts[0], 6, 0) : { h: 6, w: 0 }
    var fn = /^\d+,\d+$/.test(parts[0] || "") ? parts[1] : parts[0]
    return { k: "bar", h: ls.h, w: ls.w, v: lua(ctx, fn) }
  }

  case "addr": return netIf(ctx, a).addr || "No Address"
  case "wireless_essid": return netIf(ctx, a).essid || "off/any"
  case "wireless_link_qual_perc": return String(netIf(ctx, a).qual || 0)
  case "wireless_link_bar": {
    var ws = size(parts[0], 6, 0)
    return { k: "bar", h: ws.h, w: ws.w, v: netIf(ctx, parts[parts.length - 1]).qual || 0 }
  }
  case "downspeed": return human(netIf(ctx, a).rx)
  case "upspeed": return human(netIf(ctx, a).tx)
  case "totaldown": return human(netIf(ctx, a).rxTotal)
  case "totalup": return human(netIf(ctx, a).txTotal)
  case "downspeedgraph":
  case "upspeedgraph": {
    var g = graphArgs(a)
    return { k: "graph", h: g.h, w: g.w, c1: g.c1, c2: g.c2,
             key: (name === "downspeedgraph" ? "down:" : "up:") + g.cmd.trim() }
  }
  case "execgraph": {
    var eg = graphArgs(a)
    return { k: "graph", h: eg.h, w: eg.w, c1: eg.c1, c2: eg.c2, key: "exec:" + eg.cmd }
  }
  case "execi":
  case "texeci": {
    var em = a.match(/^([\d.]+)\s+([\s\S]*)$/)
    return em ? String((ctx.cmd || {})[em[2].trim()] || "").replace(/\n+$/, "") : ""
  }
  case "exec": return String((ctx.cmd || {})[a] || "").replace(/\n+$/, "")
  }
  return null
}

function evaluate(toks, ctx, state) {
  var st = state || {
    lines: [], line: { align: "left", voff: 0, split: 0, parts: [] },
    color: ctx.defaultColor || "#999999", conds: []
  }
  function active() {
    for (var i = 0; i < st.conds.length; i++) if (!st.conds[i]) return false
    return true
  }
  function text(s) {
    if (!s) return
    var p = st.line.parts
    if (p.length && p.length !== st.line.split && p[p.length - 1].k === "t" && p[p.length - 1].c === st.color) p[p.length - 1].s += s
    else p.push({ k: "t", s: s, c: st.color })
  }
  for (var i = 0; i < toks.length; i++) {
    var t = toks[i]
    if (t.k === "nl") {
      if (active()) { st.lines.push(st.line); st.line = { align: "left", voff: 0, split: 0, parts: [] } }
      continue
    }
    if (t.k === "t") { if (active()) text(t.s); continue }

    var name = t.name
    if (name === "if_up" || name === "if_match" || name === "if_existing" || name === "if_running") {
      var ok = false
      if (active()) {
        if (name === "if_up") ok = !!netIf(ctx, t.args).up
        else if (name === "if_match") ok = matchExpr(ctx, t.args)
        else ok = true
      }
      st.conds.push(ok)
      continue
    }
    if (name === "else") { if (st.conds.length) st.conds[st.conds.length - 1] = !st.conds[st.conds.length - 1]; continue }
    if (name === "endif") { st.conds.pop(); continue }
    if (!active()) continue

    if (name === "color") {
      var arg = t.args.trim()
      st.color = arg ? hexColor(arg, st.color) : (ctx.defaultColor || "#999999")
      continue
    }
    var cm = name.match(/^color(\d)$/)
    if (cm) { st.color = (ctx.colors || {})[cm[1]] || st.color; continue }
    // Text before ${alignr} stays left; everything after it is right-aligned.
    if (name === "alignr") { st.line.align = "right"; st.line.split = st.line.parts.length; continue }
    if (name === "alignc") { st.line.align = "center"; continue }
    if (name === "offset") { st.line.parts.push({ k: "off", px: Number(t.args) || 0 }); continue }
    if (name === "voffset") { st.line.voff += Number(t.args) || 0; continue }
    if (name === "font" || name === "goto" || name === "hr") continue

    if (name === "execpi" || name === "execp") {
      var cmd = name === "execpi" ? (t.args.match(/^[\d.]+\s+([\s\S]*)$/) || [0, ""])[1].trim() : t.args.trim()
      var out = String((ctx.cmd || {})[cmd] || "").replace(/\n+$/, "")
      evaluate(tokenize(out), ctx, st)
      continue
    }

    var v = value(ctx, name, t.args)
    if (v === null) continue
    if (typeof v === "string") text(v)
    else { v.c = st.color; st.line.parts.push(v) }
  }
  if (!state) st.lines.push(st.line)
  return st.lines
}

function render(text, ctx) {
  return evaluate(tokenize(text), ctx)
}
