import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "cfarfan.dpmgr"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // The CLI ships inside the plugin folder, so the widget works without
  // anything on PATH.
  readonly property string cli: String(Qt.resolvedUrl("bin/omarchy-dpmgr")).replace(/^file:\/\//, "")

  property bool popupOpen: false
  property bool loaded: false
  property bool failed: false
  property string lastError: ""

  // Every monitor Hyprland knows, as `omarchy-dpmgr state` prints them.
  property var monitors: []
  property string selectedName: ""

  // Arrangement being edited: name -> { x, y } in Hyprland's layout space
  // (logical pixels, after each monitor's scale). Nothing moves until applied.
  property var draft: ({})
  property bool dirty: false
  property string layoutSignature: ""
  property string dragName: ""
  property var dragPos: ({ x: 0, y: 0 })
  property real viewOffX: 0
  property real viewOffY: 0

  // Brightness just set from the slider, shown until the next state read.
  property var brightnessSet: ({})

  property var queue: []
  property bool refreshAfterQueue: false
  property bool refreshAgain: false

  readonly property var arranged: monitors.filter(function(m) { return m.enabled && !m.mirror })
  readonly property var offNames: monitors.filter(function(m) { return !m.enabled && !m.internal }).map(function(m) { return m.name })
  // The built-in laptop display, and whether an external one is running
  // beside it: without one there is nothing to turn it off for or mirror onto.
  readonly property var laptop: {
    for (var i = 0; i < monitors.length; i++) {
      if (monitors[i].internal) return monitors[i]
    }
    return null
  }
  readonly property bool hasExternal: monitors.some(function(m) { return m.enabled && !m.internal })
  readonly property bool laptopControllable: laptop !== null && hasExternal && !laptop.lidClosed
  readonly property var selected: {
    for (var i = 0; i < arranged.length; i++) {
      if (arranged[i].name === selectedName) return arranged[i]
    }
    return arranged.length > 0 ? arranged[0] : null
  }

  readonly property color textColor: Commons.Color.popups.text
  readonly property color subtleBorder: Util.alpha(textColor, 0.22)
  readonly property color hoverFill: Util.alpha(Commons.Color.accent, 0.25)
  readonly property color activeFill: Util.alpha(Commons.Color.accent, 0.4)

  function close() {
    popupOpen = false
  }

  // ---------- geometry ----------

  function logicalSize(m) {
    var w = Math.round(m.width / m.scale)
    var h = Math.round(m.height / m.scale)
    return (m.transform % 2) === 1 ? { w: h, h: w } : { w: w, h: h }
  }

  function draftPos(m) {
    var p = draft[m.name]
    return p ? p : { x: m.x, y: m.y }
  }

  function rects(exceptName) {
    var out = []
    for (var i = 0; i < arranged.length; i++) {
      var m = arranged[i]
      if (m.name === exceptName) continue
      var s = logicalSize(m)
      var p = draftPos(m)
      out.push({ name: m.name, x: p.x, y: p.y, w: s.w, h: s.h })
    }
    return out
  }

  function findArranged(name) {
    for (var i = 0; i < arranged.length; i++) {
      if (arranged[i].name === name) return arranged[i]
    }
    return null
  }

  function overlaps(a, b) {
    return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
  }

  function clamp(v, lo, hi) {
    return Math.max(lo, Math.min(hi, v))
  }

  // Pull v onto the nearest of `targets` when it is within `threshold`.
  function magnet(v, targets, threshold) {
    var best = v
    var bestDistance = threshold
    for (var i = 0; i < targets.length; i++) {
      var d = Math.abs(v - targets[i])
      if (d <= bestDistance) {
        bestDistance = d
        best = targets[i]
      }
    }
    return best
  }

  // Where a monitor dropped at (x, y) should land: flush against the nearest
  // side of another monitor, never overlapping one, with edges and centers
  // lining up when close. Monitors that don't touch can't be crossed with the
  // pointer, so a monitor is never left floating.
  function snap(name, x, y) {
    var m = findArranged(name)
    if (!m) return null
    var me = logicalSize(m)
    var others = rects(name)
    if (others.length === 0) return { x: 0, y: 0 }

    var threshold = Style.space(10) / Math.max(0.0001, viewScale)
    var best = null
    var bestDistance = Infinity

    for (var i = 0; i < others.length; i++) {
      var o = others[i]
      var touch = Math.round(Math.min(me.w, me.h, o.w, o.h) * 0.2)
      var alongY = magnet(clamp(y, o.y - me.h + touch, o.y + o.h - touch),
        [o.y, o.y + o.h - me.h, o.y + (o.h - me.h) / 2], threshold)
      var alongX = magnet(clamp(x, o.x - me.w + touch, o.x + o.w - touch),
        [o.x, o.x + o.w - me.w, o.x + (o.w - me.w) / 2], threshold)
      var candidates = [
        { x: o.x + o.w, y: alongY },
        { x: o.x - me.w, y: alongY },
        { x: alongX, y: o.y + o.h },
        { x: alongX, y: o.y - me.h }
      ]

      for (var c = 0; c < candidates.length; c++) {
        var r = { x: Math.round(candidates[c].x), y: Math.round(candidates[c].y), w: me.w, h: me.h }
        var free = true
        for (var k = 0; k < others.length; k++) {
          if (overlaps(r, others[k])) {
            free = false
            break
          }
        }
        if (!free) continue
        var distance = (r.x - x) * (r.x - x) + (r.y - y) * (r.y - y)
        if (distance < bestDistance) {
          bestDistance = distance
          best = { x: r.x, y: r.y }
        }
      }
    }
    return best
  }

  // The view scale depends only on monitor sizes, so it holds still while one
  // is dragged around.
  readonly property real viewScale: {
    var sumW = 0, sumH = 0, maxW = 0, maxH = 0
    for (var i = 0; i < arranged.length; i++) {
      var s = logicalSize(arranged[i])
      sumW += s.w
      sumH += s.h
      maxW = Math.max(maxW, s.w)
      maxH = Math.max(maxH, s.h)
    }
    if (sumW === 0 || sumH === 0) return 0.1
    // Room for a row of all of them, or the tallest two stacked.
    var needH = arranged.length > 1 ? Math.min(sumH, maxH * 2.2) : maxH
    return Math.min(canvas.width * 0.94 / sumW, canvas.height * 0.94 / needH)
  }

  function recenter() {
    var all = rects("")
    if (all.length === 0) return
    var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity
    for (var i = 0; i < all.length; i++) {
      minX = Math.min(minX, all[i].x)
      minY = Math.min(minY, all[i].y)
      maxX = Math.max(maxX, all[i].x + all[i].w)
      maxY = Math.max(maxY, all[i].y + all[i].h)
    }
    viewOffX = (canvas.width - (maxX - minX) * viewScale) / 2 - minX * viewScale
    viewOffY = (canvas.height - (maxY - minY) * viewScale) / 2 - minY * viewScale
  }

  function resetDraft() {
    var next = {}
    for (var i = 0; i < arranged.length; i++) {
      next[arranged[i].name] = { x: arranged[i].x, y: arranged[i].y }
    }
    draft = next
    dirty = false
    dragName = ""
    recenter()
  }

  function commitDrag() {
    if (dragName === "") return
    var next = {}
    var minX = Infinity, minY = Infinity
    var i, p
    for (i = 0; i < arranged.length; i++) {
      p = arranged[i].name === dragName ? dragPos : draftPos(arranged[i])
      next[arranged[i].name] = { x: p.x, y: p.y }
      minX = Math.min(minX, p.x)
      minY = Math.min(minY, p.y)
    }
    // Keep the top-left corner of the whole arrangement at 0x0.
    var changed = false
    for (i = 0; i < arranged.length; i++) {
      p = next[arranged[i].name]
      p.x -= minX
      p.y -= minY
      if (p.x !== arranged[i].x || p.y !== arranged[i].y) changed = true
    }
    dragName = ""
    draft = next
    dirty = changed
    recenter()
  }

  function applyArrangement() {
    var args = ["arrange"]
    for (var i = 0; i < arranged.length; i++) {
      var p = draftPos(arranged[i])
      args.push(arranged[i].name + "=" + p.x + "x" + p.y)
    }
    dirty = false
    run(args, true)
  }

  // ---------- modes ----------

  function parseModes(m) {
    var out = []
    var list = m.modes || []
    for (var i = 0; i < list.length && i < 400; i++) {
      var match = /^(\d+)x(\d+)@([\d.]+)Hz$/.exec(String(list[i]))
      if (match) out.push({ w: Number(match[1]), h: Number(match[2]), rate: Math.round(Number(match[3]) * 100) / 100 })
    }
    return out
  }

  // Distinct resolutions, largest first. Small legacy ones are left to the
  // command line.
  function sizesFor(m) {
    var seen = {}
    var out = []
    var modes = parseModes(m)
    for (var i = 0; i < modes.length; i++) {
      var key = modes[i].w + "x" + modes[i].h
      var isCurrent = modes[i].w === m.width && modes[i].h === m.height
      if (seen[key] || (!isCurrent && (modes[i].w < 1280 || modes[i].h < 720))) continue
      seen[key] = true
      out.push({ key: key, w: modes[i].w, h: modes[i].h })
    }
    out.sort(function(a, b) { return b.w * b.h - a.w * a.h })
    return out
  }

  function ratesFor(m) {
    var seen = {}
    var out = []
    var modes = parseModes(m)
    for (var i = 0; i < modes.length; i++) {
      if (modes[i].w !== m.width || modes[i].h !== m.height || seen[modes[i].rate]) continue
      seen[modes[i].rate] = true
      out.push(modes[i].rate)
    }
    out.sort(function(a, b) { return b - a })
    return out
  }

  // Hyprland only takes scales that divide the mode into whole logical pixels;
  // offer the presets that are clean for this one.
  function scalesFor(m) {
    function gcd(a, b) {
      while (b) {
        var t = a % b
        a = b
        b = t
      }
      return a
    }
    var g = gcd(m.width * 120, m.height * 120)
    var presets = [1, 1.25, 1.5, 1.6, 2, 2.5, 3]
    var out = []
    for (var i = 0; i < presets.length; i++) {
      if (g % Math.round(presets[i] * 120) === 0) out.push(presets[i])
    }
    var hasCurrent = false
    for (var k = 0; k < out.length; k++) {
      if (Math.abs(out[k] - m.scale) < 0.01) hasCurrent = true
    }
    if (!hasCurrent) {
      out.push(Math.round(m.scale * 100) / 100)
      out.sort(function(a, b) { return a - b })
    }
    return out
  }

  function brightnessOf(m) {
    if (!m) return -1
    if (brightnessSet[m.name] !== undefined) return brightnessSet[m.name]
    return (m.brightness === null || m.brightness === undefined) ? -1 : Number(m.brightness)
  }

  function setBrightness(name, value) {
    var v = Math.max(1, Math.min(100, Math.round(value)))
    var next = {}
    for (var key in brightnessSet) next[key] = brightnessSet[key]
    next[name] = v
    brightnessSet = next
    // Keep only the latest brightness waiting for each monitor.
    queue = queue.filter(function(item) {
      return !(item.args[0] === "brightness" && item.args[1] === name)
    })
    run(["brightness", name, String(v)], false)
  }

  // ---------- commands ----------

  function run(args, refresh) {
    queue = queue.concat([{ args: args, refresh: refresh }])
    pump()
  }

  function pump() {
    if (actionProc.running) return
    if (queue.length === 0) {
      if (refreshAfterQueue) {
        refreshAfterQueue = false
        refresh()
      }
      return
    }
    var item = queue[0]
    queue = queue.slice(1)
    if (item.refresh) refreshAfterQueue = true
    lastError = ""
    actionProc.command = [root.cli].concat(item.args)
    actionProc.running = true
  }

  function refresh() {
    if (stateProc.running) {
      refreshAgain = true
      return
    }
    stateProc.running = true
  }

  function applyState(text) {
    var parsed = null
    try {
      parsed = JSON.parse(String(text || "").trim())
    } catch (e) {
      parsed = null
    }
    if (!Array.isArray(parsed)) {
      failed = !loaded
      return
    }

    var clean = []
    for (var i = 0; i < parsed.length && i < 16; i++) {
      var m = parsed[i]
      if (!m || !/^[A-Za-z0-9._-]+$/.test(String(m.name || ""))) continue
      if (!(Number(m.width) > 0 && Number(m.height) > 0 && Number(m.scale) > 0)) continue
      clean.push({
        name: String(m.name),
        label: String(m.model || m.description || m.name).trim().slice(0, 48),
        enabled: m.enabled === true,
        internal: m.internal === true,
        lidClosed: m.lidClosed === true,
        turnedOff: m.turnedOff === true,
        mirrored: m.mirrored === true,
        mirror: m.mirror === true,
        focused: m.focused === true,
        width: Number(m.width),
        height: Number(m.height),
        refreshRate: Number(m.refreshRate) || 0,
        scale: Number(m.scale),
        x: Math.round(Number(m.x) || 0),
        y: Math.round(Number(m.y) || 0),
        transform: Math.round(Number(m.transform) || 0),
        modes: Array.isArray(m.modes) ? m.modes : [],
        brightness: (m.brightness === null || m.brightness === undefined) ? null : Number(m.brightness)
      })
    }

    monitors = clean
    brightnessSet = ({})
    loaded = true
    failed = false

    if (!findArranged(selectedName)) {
      var pick = ""
      for (var k = 0; k < arranged.length; k++) {
        if (arranged[k].focused) pick = arranged[k].name
      }
      selectedName = pick !== "" ? pick : (arranged.length > 0 ? arranged[0].name : "")
    }

    // An arrangement still being edited survives a refresh, unless a monitor
    // came, went, or changed size under it.
    var signature = arranged.map(function(a) {
      var s = logicalSize(a)
      return a.name + ":" + s.w + "x" + s.h
    }).join(",")
    if (!dirty || signature !== layoutSignature) resetDraft()
    else recenter()
    layoutSignature = signature
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // Turning the laptop display on or off, or mirroring it, reloads Hyprland,
  // which settles a moment after the command returns.
  Timer {
    id: settleTimer
    interval: 1500
    onTriggered: root.refresh()
  }

  function runLaptop(args) {
    run(args, true)
    settleTimer.restart()
  }

  Process {
    id: stateProc
    command: [root.cli, "state"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyState(text)
    }
    onExited: function(exitCode) {
      if (exitCode !== 0 && !root.loaded) root.failed = true
      if (root.refreshAgain) {
        root.refreshAgain = false
        root.refresh()
      }
    }
  }

  Process {
    id: actionProc
    stderr: StdioCollector {
      id: actionErr
      waitForEnd: true
    }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        var message = String(actionErr.text || "").trim().split("\n")[0].slice(0, 160)
        root.lastError = message !== "" ? message : String(exitCode)
        root.refreshAfterQueue = true
      }
      root.pump()
    }
  }

  function toggle() {
    popupOpen = !popupOpen
    if (popupOpen) {
      lastError = ""
      refresh()
    }
  }

  // omarchy-shell cfarfan.dpmgr toggle, for a key binding.
  ShellIpc {
    target: "cfarfan.dpmgr"

    function toggle(): void { root.toggle() }
    function refresh(): void { root.refresh() }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F037A}"
    tooltipText: strings.t("tooltip")
    onPressed: function(mouseButton) { root.toggle() }
  }

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.textColor
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }

  component Chip: Rectangle {
    id: chip
    property string label: ""
    property bool current: false
    signal clicked()

    width: chipText.implicitWidth + Style.space(16)
    height: Style.space(24)
    radius: Style.cornerRadius
    color: chip.current ? root.activeFill : (chipMouse.containsMouse ? root.hoverFill : "transparent")
    border.width: 1
    border.color: chip.current ? Commons.Color.accent : root.subtleBorder

    PlainText {
      id: chipText
      anchors.centerIn: parent
      text: chip.label
      font.pixelSize: Style.font.caption
      font.bold: chip.current
    }

    MouseArea {
      id: chipMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: chip.clicked()
    }
  }

  component Section: Column {
    property string title: ""
    default property alias content: body.data
    width: parent ? parent.width : 0
    spacing: Style.space(4)

    PlainText {
      text: parent.title
      opacity: 0.7
      font.pixelSize: Style.font.caption
    }

    Flow {
      id: body
      width: parent.width
      spacing: Style.space(4)
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(440))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      PlainText {
        text: strings.t("title")
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }

      PlainText {
        visible: !root.loaded
        width: parent.width
        wrapMode: Text.WordWrap
        opacity: 0.72
        text: root.failed ? strings.t("unavailable") : strings.t("loading")
      }

      // ================= ARRANGEMENT =================
      Rectangle {
        id: canvas
        visible: root.loaded
        width: parent.width
        height: Style.space(200)
        radius: Style.cornerRadius
        color: Util.alpha(root.textColor, 0.04)
        border.width: 1
        border.color: root.subtleBorder
        clip: true

        onWidthChanged: root.recenter()

        Repeater {
          model: root.arranged

          Rectangle {
            id: tile
            required property var modelData
            readonly property bool isSelected: root.selected !== null && root.selected.name === modelData.name
            readonly property bool isDragged: root.dragName === modelData.name
            readonly property var size: root.logicalSize(modelData)
            readonly property var pos: isDragged ? root.dragPos : root.draftPos(modelData)

            x: Math.round(root.viewOffX + pos.x * root.viewScale)
            y: Math.round(root.viewOffY + pos.y * root.viewScale)
            z: isDragged ? 2 : (isSelected ? 1 : 0)
            width: Math.max(8, Math.round(size.w * root.viewScale) - 2)
            height: Math.max(8, Math.round(size.h * root.viewScale) - 2)
            radius: Style.cornerRadius
            color: isSelected ? root.activeFill : (tileMouse.containsMouse ? root.hoverFill : Util.alpha(root.textColor, 0.1))
            border.width: isSelected ? 2 : 1
            border.color: isSelected ? Commons.Color.accent : Util.alpha(root.textColor, 0.45)

            Column {
              anchors.centerIn: parent
              width: parent.width - Style.space(8)
              spacing: Style.space(1)

              PlainText {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: tile.modelData.label
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              PlainText {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                opacity: 0.7
                text: tile.modelData.name
                font.pixelSize: Style.font.caption
              }
            }

            MouseArea {
              id: tileMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor

              property real startX: 0
              property real startY: 0
              property var startPos: ({ x: 0, y: 0 })

              onPressed: function(mouse) {
                root.selectedName = tile.modelData.name
                var p = mapToItem(canvas, mouse.x, mouse.y)
                startX = p.x
                startY = p.y
                startPos = root.draftPos(tile.modelData)
              }

              onPositionChanged: function(mouse) {
                if (!pressed || root.arranged.length < 2) return
                var p = mapToItem(canvas, mouse.x, mouse.y)
                var dx = p.x - startX
                var dy = p.y - startY
                if (!tile.isDragged && Math.abs(dx) + Math.abs(dy) < Style.space(4)) return
                var landed = root.snap(tile.modelData.name,
                  startPos.x + dx / root.viewScale, startPos.y + dy / root.viewScale)
                root.dragPos = landed ? landed : startPos
                root.dragName = tile.modelData.name
              }

              onReleased: if (tile.isDragged) root.commitDrag()
              onCanceled: if (tile.isDragged) root.dragName = ""
            }
          }
        }
      }

      Item {
        visible: root.loaded
        width: parent.width
        height: Math.max(hint.implicitHeight, arrangeButtons.height)

        PlainText {
          id: hint
          anchors.left: parent.left
          anchors.right: arrangeButtons.visible ? arrangeButtons.left : parent.right
          anchors.rightMargin: Style.space(8)
          anchors.verticalCenter: parent.verticalCenter
          wrapMode: Text.WordWrap
          opacity: 0.68
          font.pixelSize: Style.font.caption
          text: root.arranged.length < 2 ? strings.t("arrange.single") : strings.t("arrange.hint")
        }

        Row {
          id: arrangeButtons
          visible: root.dirty
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(4)

          Chip {
            label: strings.t("arrange.reset")
            onClicked: root.resetDraft()
          }

          Chip {
            label: strings.t("arrange.apply")
            current: true
            onClicked: root.applyArrangement()
          }
        }
      }

      PlainText {
        visible: root.lastError !== ""
        width: parent.width
        wrapMode: Text.WordWrap
        color: Commons.Color.urgent
        font.pixelSize: Style.font.caption
        text: strings.t("error").arg(root.lastError)
      }

      // ================= SELECTED DISPLAY =================
      Column {
        visible: root.loaded && root.selected !== null
        width: parent.width
        spacing: Style.space(9)

        Rectangle {
          width: parent.width
          height: 1
          color: root.subtleBorder
        }

        Item {
          width: parent.width
          height: selectedTitle.implicitHeight

          PlainText {
            id: selectedTitle
            anchors.left: parent.left
            anchors.right: selectedPort.left
            anchors.rightMargin: Style.space(8)
            elide: Text.ElideRight
            font.bold: true
            text: root.selected ? root.selected.label : ""
          }

          PlainText {
            id: selectedPort
            anchors.right: parent.right
            anchors.baseline: selectedTitle.baseline
            opacity: 0.7
            font.pixelSize: Style.font.caption
            text: root.selected ? root.selected.name : ""
          }
        }

        // Brightness
        Column {
          width: parent.width
          spacing: Style.space(2)

          readonly property int level: root.brightnessOf(root.selected)

          Item {
            width: parent.width
            height: brightnessLabel.implicitHeight

            PlainText {
              id: brightnessLabel
              opacity: 0.7
              font.pixelSize: Style.font.caption
              text: strings.t("label.brightness")
            }

            PlainText {
              anchors.right: parent.right
              opacity: 0.7
              font.pixelSize: Style.font.caption
              text: parent.parent.level < 0
                ? strings.t("brightness.unsupported")
                : strings.t("value.percent").arg(Commons.I18n.formatNumber(Math.round(brightnessSlider.liveValue)))
            }
          }

          PanelSlider {
            id: brightnessSlider
            visible: parent.level >= 0
            width: parent.width
            bar: root.bar
            minimum: 1
            maximum: 100
            integer: true
            value: Math.max(1, parent.level)
            trackColor: Util.alpha(root.textColor, 0.18)
            fillColor: root.textColor
            knobColor: root.textColor
            onReleased: function(value) {
              if (root.selected) root.setBrightness(root.selected.name, value)
            }
          }
        }

        Section {
          title: strings.t("label.resolution")

          Repeater {
            model: root.selected ? root.sizesFor(root.selected) : []

            Chip {
              required property var modelData
              label: modelData.w + " × " + modelData.h
              current: root.selected !== null && modelData.w === root.selected.width && modelData.h === root.selected.height
              onClicked: if (!current) root.run(["mode", root.selected.name, modelData.key], true)
            }
          }
        }

        Section {
          title: strings.t("label.refresh")

          Repeater {
            model: root.selected ? root.ratesFor(root.selected) : []

            Chip {
              required property var modelData
              label: strings.t("value.hz").arg(Commons.I18n.formatNumber(modelData, modelData % 1 === 0 ? 0 : 2))
              current: root.selected !== null && Math.abs(modelData - root.selected.refreshRate) < 0.06
              onClicked: if (!current) root.run(
                ["mode", root.selected.name, root.selected.width + "x" + root.selected.height + "@" + modelData], true)
            }
          }
        }

        Section {
          title: strings.t("label.scale")

          Repeater {
            model: root.selected ? root.scalesFor(root.selected) : []

            Chip {
              required property var modelData
              label: strings.t("value.scale").arg(Commons.I18n.formatNumber(modelData, modelData % 1 === 0 ? 0 : 2))
              current: root.selected !== null && Math.abs(modelData - root.selected.scale) < 0.01
              onClicked: if (!current) root.run(["scale", root.selected.name, String(modelData)], true)
            }
          }
        }

        Section {
          title: strings.t("label.rotation")

          Repeater {
            model: [0, 90, 180, 270]

            Chip {
              required property var modelData
              label: strings.t("value.degrees").arg(Commons.I18n.formatNumber(modelData))
              current: root.selected !== null && root.selected.transform === modelData / 90
              onClicked: if (!current) root.run(["rotate", root.selected.name, String(modelData)], true)
            }
          }
        }
      }

      // ================= LAPTOP DISPLAY =================
      Column {
        visible: root.loaded && root.laptop !== null && (root.hasExternal || !root.laptop.enabled)
        width: parent.width
        spacing: Style.space(9)

        Rectangle {
          width: parent.width
          height: 1
          color: root.subtleBorder
        }

        Item {
          width: parent.width
          height: laptopTitle.implicitHeight

          PlainText {
            id: laptopTitle
            anchors.left: parent.left
            anchors.right: laptopPort.left
            anchors.rightMargin: Style.space(8)
            elide: Text.ElideRight
            font.bold: true
            text: strings.t("laptop.title")
          }

          PlainText {
            id: laptopPort
            anchors.right: parent.right
            anchors.baseline: laptopTitle.baseline
            opacity: 0.7
            font.pixelSize: Style.font.caption
            text: root.laptop ? root.laptop.name : ""
          }
        }

        PlainText {
          visible: root.laptop !== null && root.laptop.lidClosed
          width: parent.width
          wrapMode: Text.WordWrap
          opacity: 0.68
          font.pixelSize: Style.font.caption
          text: strings.t("laptop.lidClosed")
        }

        Row {
          visible: root.laptopControllable
          spacing: Style.space(4)

          Chip {
            label: strings.t("laptop.on")
            current: root.laptop !== null && root.laptop.enabled
            onClicked: if (!current) root.runLaptop(["laptop", "on"])
          }

          Chip {
            label: strings.t("laptop.off")
            current: root.laptop !== null && !root.laptop.enabled
            onClicked: if (!current) root.runLaptop(["laptop", "off"])
          }

          Item {
            width: Style.space(12)
            height: 1
          }

          Chip {
            label: strings.t("laptop.extend")
            current: root.laptop !== null && root.laptop.enabled && !root.laptop.mirrored
            onClicked: if (root.laptop.mirrored) root.runLaptop(["mirror", "off"])
          }

          Chip {
            label: strings.t("laptop.mirror")
            current: root.laptop !== null && root.laptop.mirrored
            onClicked: if (!current) root.runLaptop(["mirror", "on"])
          }
        }
      }

      PlainText {
        visible: root.loaded && root.offNames.length > 0
        width: parent.width
        wrapMode: Text.WordWrap
        opacity: 0.6
        font.pixelSize: Style.font.caption
        text: strings.t("off").arg(root.offNames.join(", "))
      }
    }
  }
}
