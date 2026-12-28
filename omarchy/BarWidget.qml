import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A quiet smew, until something needs you: then how many things, in the bar's
// urgent color. `smew --watch` says so as it changes, so nothing is polled.
BarWidget {
  id: root
  moduleName: "travelingflwr.smew"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool on: false
  property int needs: 0
  property int trouble: 0
  property int moving: 0
  property int unread: 0
  readonly property int wanting: needs + trouble

  function take(line) {
    let said = null
    try { said = JSON.parse(line) } catch (e) { return }
    const count = n => Math.max(0, Math.min(999, Math.floor(Number(n) || 0)))
    on = said.on === true
    needs = count(said.needs)
    trouble = count(said.trouble)
    moving = count(said.moving)
    unread = count(said["new"])
  }

  function summary() {
    if (!on) return strings.t("off")
    const parts = []
    if (needs) parts.push(strings.tn("needs", needs).arg(Commons.I18n.formatNumber(needs)))
    if (trouble) parts.push(strings.tn("trouble", trouble).arg(Commons.I18n.formatNumber(trouble)))
    if (moving) parts.push(strings.tn("moving", moving).arg(Commons.I18n.formatNumber(moving)))
    if (unread) parts.push(strings.tn("new", unread).arg(Commons.I18n.formatNumber(unread)))
    return parts.length ? parts.join(" · ") : strings.t("quiet")
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: watch
    command: ["smew", "--watch"]
    running: true
    stdout: SplitParser { onRead: line => root.take(line) }
    onExited: { root.on = false; root.needs = root.trouble = root.moving = root.unread = 0; again.start() }
  }
  // Only after it stopped, as when Smew is updated or not installed yet.
  Timer { id: again; interval: 60000; onTriggered: watch.running = true }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // The smew is drawn below, as no icon font has one.
    labelVisible: false
    hasVisualContent: true
    fixedWidth: vertical ? -1 : Math.max(Style.bar.iconSlot, mark.width + Style.space(12))
    fixedHeight: vertical ? Math.max(Style.bar.iconSlot, mark.height + Style.space(8)) : -1
    dimmed: !root.on
    tooltipText: root.summary()
    onPressed: root.bar.run("omarchy-launch-or-focus '^smew$' -- smew")

    readonly property color tint: root.wanting > 0 ? activeColor : foreground

    Grid {
      id: mark
      anchors.centerIn: parent
      columns: button.vertical ? 1 : 2
      spacing: Style.space(4)
      horizontalItemAlignment: Grid.AlignHCenter
      verticalItemAlignment: Grid.AlignVCenter
      scale: button.pressScale

      Image {
        width: Style.bar.iconSize
        height: width
        sourceSize: Qt.size(width * 3, height * 3)
        smooth: true
        mipmap: true
        source: "data:image/svg+xml;utf8," + encodeURIComponent(
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="1 0 24 24"><g fill="' + Qt.rgba(button.tint.r, button.tint.g, button.tint.b, 1).toString() + '" fill-rule="evenodd">'
          + '<path d="M3 23C3 18 7 17.500 7 14.500L1 11C1.500 7.500 4 5.500 6.500 5C9 1.500 15 0.500 18 3.500C20 5.500 20.500 9 19.500 12C18.700 14.500 17 15.500 17 18C17 20.500 19 21 19.500 23Z'
          + 'M20 6C17.500 4 12.500 4.200 11 7C10 9.500 11.500 11.800 14 12.200C16 12.500 18 12.300 20 11.500Z"/>'
          + '<path d="M19 6.300L25 9.200C25 11 22 11.600 18.500 11Z"/></g></svg>')
      }
      Text {
        visible: root.wanting > 0
        textFormat: Text.PlainText
        text: Commons.I18n.formatNumber(root.wanting)
        color: button.tint
        font.family: button.fontFamily
        font.pixelSize: button.fontSize
        renderType: Text.NativeRendering
      }
    }
  }
}
