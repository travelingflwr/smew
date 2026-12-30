import QtCore
import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

ApplicationWindow {
    id: win
    width: 760
    height: 900
    minimumWidth: 380
    minimumHeight: 360
    visible: true
    title: "Smew"
    color: theme.background
    font.family: family

    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground

    readonly property bool rightToLeft: Qt.application.layoutDirection === Qt.RightToLeft

    // ------------------------------------------------------- how it looks

    Settings {
        id: saved
        location: StandardPaths.writableLocation(StandardPaths.ConfigLocation) + "/smew.conf"
        category: "text"
        property string family: ""
        property int size: 11
    }
    readonly property string family: saved.family || defaultFamily
    readonly property int textSize: Math.max(6, Math.min(32, saved.size))
    readonly property Plumage plumage: Plumage { size: win.textSize }
    readonly property color soft: plumage.soft
    readonly property color dim: plumage.dim
    readonly property color line: plumage.line
    readonly property color raised: plumage.raised

    // Plumage's name for each state that mail can be in.
    readonly property var states: ({
        needs: "blocked", trouble: "error", moving: "working", done: "done",
        unknown: "idle", "new": "idle", quiet: "idle", all: "idle"
    })
    function lookOf(state) { return plumage.look(states[state]) }
    function iconOf(state) { return lookOf(state).icon }
    function toneOf(state) { return plumage.paint(lookOf(state).color) }

    // -------------------------------------------------------------- words

    readonly property var headings: ({
        needs: qsTr("Needs you"), trouble: qsTr("Trouble"), moving: qsTr("Moving"), unknown: qsTr("Not sure"),
        "new": qsTr("New"), done: qsTr("Done"), quiet: qsTr("Quiet")
    })
    readonly property string newNote: backend.sorting ? qsTr("Claude is reading them…") : qsTr("Not read by Claude yet. Open them here, or check again.")

    function titleOf(row) {
        void translator.language // read again when the language changes
        if (row.kind === "heading") return qsTr("%1  %2").arg(headings[row.state]).arg(row.count.toLocaleString(Qt.locale(), 'f', 0))
        switch (row.fold) {
        case "new": return qsTr("%Ln emails not sorted yet", "", row.count)
        case "old": return qsTr("%Ln emails about things that finished earlier", "", row.count)
        case "quiet": return qsTr("%Ln quiet emails", "", row.count)
        case "done": return qsTr("%Ln things done", "", row.count)
        case "moving": return qsTr("%Ln things under way", "", row.count)
        case "access": return qsTr("%Ln sign-ins and account changes", "", row.count)
        case "offer": return qsTr("%Ln offers", "", row.count)
        case "newsletter": return qsTr("%Ln newsletters", "", row.count)
        case "notice": return qsTr("%Ln notices", "", row.count)
        }
        if (row.chase) return qsTr("%1 still hasn't answered").arg(row.chase)
        return row.title || qsTr("(no subject)")
    }
    function detailOf(row) { return row.chase ? row.title : row.detail }
    function foldNote(row) {
        void translator.language
        if (row.open) return ""
        if (row.fold === "new") return newNote
        if (row.holds.length) return row.holds.map(held => titleOf(held)).join(" · ")
        return row.fold === "access" ? qsTr("Was this you? %1").arg(sendersOf(row)) : sendersOf(row)
    }
    function sendersOf(row) { return row.more ? qsTr("%1 and more").arg(row.who) : row.who }
    // More than one email goes at once: say how many before it's clicked.
    function deleteWords(row) {
        const many = row.marks.filter(mark => !mark.startsWith("x:")).length // only mail can be
        if (many < 2) return qsTr("delete")
        return row.kind === "heading" ? qsTr("delete all %Ln", "", many) : qsTr("delete %Ln", "", many)
    }

    property double now: Date.now()
    Timer { interval: 60000; repeat: true; running: win.active; triggeredOnStart: true; onTriggered: win.now = Date.now() }
    function date(at) {
        void translator.language
        return at ? new Date(at).toLocaleString(Qt.locale(), Locale.ShortFormat) : ""
    }
    function ago(at) {
        if (!at) return ""
        const minutes = Math.max(0, Math.floor((now - at) / 60000))
        if (minutes < 1) return qsTr("now")
        if (minutes < 60) return qsTr("%Lnm", "minutes ago", minutes)
        if (minutes < 60 * 24) return qsTr("%Lnh", "hours ago", Math.floor(minutes / 60))
        return qsTr("%Lnd", "days ago", Math.floor(minutes / 1440))
    }
    function troubleWords(trouble) {
        switch (trouble) {
        case "helper": return qsTr("Smew's mail helper, smewmail, can't be started.")
        case "hey": return qsTr("Couldn't get mail from HEY.")
        case "away": return qsTr("Can't reach your Mac. Is Tailscale on?")
        case "claude": return qsTr("Claude couldn't sort the new mail. Trying again in 10 minutes.")
        case "undone": return qsTr("HEY didn't do that, so it's back on the list.")
        case "unsent": return qsTr("HEY didn't say it was sent. Look in All Mail before you send it again.")
        case "rules": return qsTr("Smew couldn't keep that rule.")
        case "news": return qsTr("Some of it just got new mail, so it stays.")
        }
        return ""
    }
    readonly property bool costsShown: costsTimer.running && backend.costs.known === true
    readonly property string note: {
        void translator.language
        const held = backend.held
        if (held.count && held.verb === "send") return held.kind === "forward" ? qsTr("Forwarding to %1.").arg(held.to) : qsTr("Sending to %1.").arg(held.to)
        if (held.count) return held.verb === "delete" ? qsTr("Deleted %Ln emails.", "", held.count) : qsTr("%Ln emails seen, now in All Mail.", "", held.count)
        if (backend.dropped) return qsTr("Put away, not sent.")
        if (backend.trouble) return troubleWords(backend.trouble)
        if (costsShown) return qsTr("Claude has read %Ln threads, worth $%1 at list price.", "", backend.costs.threads).arg(backend.costs.usd.toLocaleString(Qt.locale(), 'f', 2))
        return ""
    }
    Timer { id: costsTimer; interval: 15000 }

    // ------------------------------------------------- what the keys work on

    // The row picked with the keys, by id, so new mail doesn't move it.
    property string picked: ""
    function pick(by) {
        let at = backend.rows.indexOf(picked)
        if (at < 0) at = by > 0 ? -1 : backend.rows.count
        do { at += by } while (at >= 0 && at < backend.rows.count && backend.rows.get(at).kind === "heading" && !backend.rows.get(at).canClear)
        if (at < 0 || at >= backend.rows.count) return
        picked = backend.rows.get(at).id
        list.positionViewAtIndex(at, ListView.Contain)
        if (at === 1) list.positionViewAtBeginning()
    }
    function openRow(row) {
        if (row.kind === "fold") backend.toggle(row.fold)
        else if (row.kind !== "heading" && row.id) backend.open(row.id)
    }
    function decide(verb, id) {
        // What follows is picked next, so clearing a few takes the same key.
        if (id === picked) {
            const at = backend.rows.indexOf(id)
            const next = backend.rows.get(at + 1)
            picked = next.id && next.kind !== "heading" ? next.id : ""
        }
        backend.decide(verb, id)
    }
    readonly property var pickedRow: { void backend.rows.count; return backend.rows.get(backend.rows.indexOf(picked)) }
    function resize(by) { saved.size = Math.max(6, Math.min(32, textSize + by)) }

    // While mail is open the keys work on it, in either window: Qt gives both of
    // them every key, and one that two shortcuts want does nothing.
    readonly property bool free: !menu.visible && !fonts.visible && !help.visible && !letterWindow.visible && !why.visible && !rulesSheet.visible
    Shortcut { sequences: ["Down", "J"]; enabled: win.free; onActivated: win.pick(1) }
    Shortcut { sequences: ["Up", "K"]; enabled: win.free; onActivated: win.pick(-1) }
    Shortcut { sequences: ["Return", "Enter", "Space"]; enabled: win.free; onActivated: win.openRow(backend.rows.get(backend.rows.indexOf(win.picked))) }
    function answer(n) {
        const row = pickedRow
        if (row.chase && n === 0) backend.answer(row.id, "nudge")
        else if (row.answers && row.answers[n]) backend.answer(row.id, row.answers[n])
    }
    function askWhy(row) { if (row.why) { why.row = row; why.open() } }
    Shortcut { sequence: "1"; enabled: win.free; onActivated: win.answer(0) }
    Shortcut { sequence: "2"; enabled: win.free; onActivated: win.answer(1) }
    Shortcut { sequence: "3"; enabled: win.free; onActivated: win.answer(2) }
    Shortcut { sequence: "W"; enabled: win.free; onActivated: win.askWhy(win.pickedRow) }
    Shortcut { sequence: "S"; enabled: win.free; onActivated: win.decide("seen", win.picked) }
    Shortcut { sequence: "D"; enabled: win.free; onActivated: win.decide("delete", win.picked) }
    Shortcut { sequences: ["U", StandardKey.Undo]; enabled: win.free; onActivated: backend.undo() }
    Shortcut { sequence: "Escape"; enabled: win.free; onActivated: { win.picked = ""; backend.view = "list" } }
    Shortcut { sequence: "A"; enabled: win.free; onActivated: backend.view = backend.view === "all" ? "list" : "all" }
    Shortcut { sequence: "N"; enabled: win.free; onActivated: backend.compose() }
    Shortcut { sequence: "R"; enabled: win.free; onActivated: backend.refresh() }
    Shortcut { sequence: "M"; enabled: win.free; onActivated: menu.open() }
    Shortcut { sequence: "F"; enabled: win.free; onActivated: fonts.open() }
    Shortcut { sequences: ["Ctrl++", "Ctrl+="]; onActivated: win.resize(1) }
    Shortcut { sequence: "Ctrl+-"; onActivated: win.resize(-1) }
    Shortcut { sequence: "Ctrl+0"; onActivated: saved.size = 11 }
    Shortcut { sequence: "?"; enabled: win.free || help.visible; onActivated: help.opened ? help.close() : help.open() }
    Shortcut { sequence: "Q"; enabled: win.free; onActivated: Qt.quit() }

    Component.onCompleted: backend.refresh()
    onClosing: Qt.quit()

    Connections {
        target: backend
        function onWantsUrl(url) { if (/^https:\/\//.test(url)) Qt.openUrlExternally(url) }
    }

    LetterWindow { id: letterWindow; look: win; transientParent: win }

    // ------------------------------------------------------------ the window

    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: win.rightToLeft
        LayoutMirroring.childrenInherit: true

        // One column, even in a wide window, so dates stay near what they're about.
        ColumnLayout {
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.margins: Math.round(win.textSize)
            width: Math.min(parent.width - win.textSize * 2, win.textSize * 62)
            spacing: Math.round(win.textSize * 0.4)

            RowLayout {
                Layout.fillWidth: true
                spacing: Math.round(win.textSize * 0.4)

                WordButton {
                    id: menuButton
                    objectName: "menuButton"
                    text: "☰"
                    font.pixelSize: Math.round(win.textSize * 1.2)
                    Accessible.name: qsTr("Menu")
                    onClicked: menu.open()
                }
                Label {
                    objectName: "heading"
                    text: backend.view === "all" ? qsTr("All Mail") : "Smew"
                    font.pixelSize: Math.round(win.textSize * 1.2)
                    font.bold: true
                }
                WordButton {
                    objectName: "back"
                    visible: backend.view === "all"
                    text: qsTr("back to the list")
                    font.pixelSize: win.textSize
                    onClicked: backend.view = "list"
                }
                Item { Layout.fillWidth: true }
                Label {
                    rightPadding: win.textSize
                    text: backend.sorting ? qsTr("Claude is reading…") : ""
                    color: win.dim
                    font.pixelSize: win.textSize
                }
            }

            // The one place color is only for show: Plumage's thin rainbow.
            Row {
                id: rainbow
                Layout.fillWidth: true
                Repeater {
                    model: win.plumage.rainbow
                    delegate: Rectangle {
                        required property string modelData
                        width: rainbow.width / 6
                        height: 2 // at 1 the colors read as grey
                        color: win.plumage.paint(modelData)
                    }
                }
            }

            // Silence can be trusted when it says what it's listening to. It isn't
            // said while there's mail that nobody has read.
            Column {
                objectName: "calm"
                Layout.fillWidth: true
                Layout.topMargin: Math.round(win.textSize * 0.6)
                Layout.leftMargin: Math.round(win.textSize * 0.4)
                visible: backend.loaded && backend.view === "list" && !backend.trouble
                    && !backend.counts.needs && !backend.counts.trouble && !backend.counts["new"]
                Label {
                    objectName: "calmTitle"
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    text: "● " + qsTr("Nothing needs you")
                    color: win.toneOf("done")
                    font.bold: true
                    font.pixelSize: win.textSize
                }
                Label {
                    objectName: "calmDetail"
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    leftPadding: Math.round(win.textSize * 1.2)
                    text: {
                        void translator.language
                        const said = [backend.following ? qsTr("Listening for mail") : qsTr("Looked at %1").arg(new Date(backend.checked).toLocaleTimeString(Qt.locale(), Locale.ShortFormat))]
                        return backend.watching.length ? qsTr("%1. Keeping an eye on: %2").arg(said[0]).arg(backend.watching.join(" · ")) : said[0]
                    }
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: win.dim
                    font.pixelSize: win.textSize
                }
            }

            // The page the list keeps to: what fits in the window at this text size.
            FontMetrics { id: metrics; font.family: win.family; font.pixelSize: win.textSize }
            ListView {
                id: list
                readonly property int pageLines: Math.floor(height / (metrics.height + win.textSize * 0.1))
                readonly property int pageColumns: Math.max(20, Math.floor((width - win.textSize * 3.2) / metrics.averageCharacterWidth))
                onPageLinesChanged: Qt.callLater(fitPage)
                onPageColumnsChanged: Qt.callLater(fitPage)
                function fitPage() { if (height > 0) backend.setPage(pageLines, pageColumns) }
                objectName: "list"
                Layout.fillWidth: true
                Layout.fillHeight: true
                model: backend.rows
                clip: true
                cacheBuffer: 4000
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar {}
                delegate: RowCard {
                    objectName: "row:" + row.id
                    width: ListView.view.width
                    look: win
                    picked: row.id === win.picked
                    onOpened: win.openRow(row)
                    onDecided: verb => win.decide(verb, row.id)
                    onAnswered: words => backend.answer(row.id, words)
                    onAsked: win.askWhy(row)
                }

                Feather {
                    objectName: "feather"
                    anchors.centerIn: parent
                    height: parent.height - win.textSize * 3
                    plumage: win.plumage
                    visible: list.count === 0 && backend.loaded && backend.view === "list" && !backend.trouble
                }

                Label {
                    objectName: "empty"
                    anchors.centerIn: parent
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    visible: list.count === 0
                    text: backend.view === "all" ? (backend.trouble ? "" : qsTr("Getting all your mail…"))
                        : backend.loaded ? qsTr("There's nothing left to let go of.")
                        : backend.trouble ? "" : qsTr("Getting your mail…")
                    color: win.dim
                    font.pixelSize: win.textSize

                    Label {
                        objectName: "saying"
                        anchors.top: parent.bottom
                        anchors.topMargin: win.textSize
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        visible: backend.loaded && backend.view === "list" && !backend.trouble
                        text: win.plumage.saying(win.now)
                        color: win.dim
                        font.pixelSize: win.textSize
                        font.italic: true
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.round(win.textSize * 1.9)
                spacing: 0
                Label {
                    objectName: "note"
                    Layout.fillWidth: !undoButton.visible
                    leftPadding: Math.round(win.textSize * 0.6)
                    text: win.note
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: backend.trouble && !backend.held.count ? win.toneOf("trouble") : theme.foreground
                    font.pixelSize: win.textSize
                }
                WordButton {
                    id: undoButton
                    objectName: "undo"
                    visible: backend.held.count > 0 || backend.dropped
                    text: backend.held.count > 0 ? qsTr("undo") : qsTr("bring it back")
                    font.pixelSize: win.textSize
                    onClicked: backend.undo()
                }
                Item { Layout.fillWidth: true; visible: undoButton.visible }
            }
        }
    }

    // ------------------------------------------------ over the window

    component Sheet: Popup {
        focus: true
        padding: Math.round(win.textSize * 0.8)
        Overlay.modal: Rectangle { color: Qt.alpha(theme.background, 0.7) }
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: win.raised
            border.color: win.line
            radius: theme.radius
        }
    }

    Sheet {
        id: menu
        objectName: "menu"
        x: win.rightToLeft ? win.width - width - win.textSize : win.textSize
        y: win.textSize * 3.4

        Column {
            Repeater {
                model: [
                    { text: qsTr("The list"), key: "Esc", run: () => backend.view = "list" },
                    { text: qsTr("All Mail"), key: "A", run: () => backend.view = "all" },
                    { text: qsTr("New email"), key: "N", run: () => backend.compose() },
                    { text: qsTr("Check for mail"), key: "R", run: () => backend.refresh() },
                    { text: qsTr("What you taught Smew"), key: "", run: () => { backend.fetchRules(); rulesSheet.open() } },
                    { text: qsTr("What Claude has cost"), key: "", run: () => { backend.fetchCosts(); costsTimer.restart() } },
                    { text: qsTr("Font and size"), key: "F", run: () => fonts.open() },
                    { text: qsTr("Keys"), key: "?", run: () => help.open() }
                ]
                delegate: Item {
                    id: entry
                    required property var modelData
                    objectName: "menu:" + modelData.key
                    width: Math.max(win.textSize * 20, words.implicitWidth + key.implicitWidth + win.textSize * 3)
                    height: Math.round(win.textSize * 2.2)
                    LayoutMirroring.enabled: win.rightToLeft
                    LayoutMirroring.childrenInherit: true

                    Rectangle {
                        anchors.fill: parent
                        visible: entryMouse.containsMouse
                        color: theme.accent
                        radius: Math.min(4, theme.radius)
                    }
                    Label {
                        id: words
                        anchors.left: parent.left
                        anchors.leftMargin: win.textSize * 0.7
                        anchors.verticalCenter: parent.verticalCenter
                        text: entry.modelData.text
                        color: entryMouse.containsMouse ? theme.accentForeground : theme.foreground
                        font.pixelSize: win.textSize
                    }
                    Label {
                        id: key
                        anchors.right: parent.right
                        anchors.rightMargin: win.textSize * 0.7
                        anchors.verticalCenter: parent.verticalCenter
                        text: entry.modelData.key
                        color: entryMouse.containsMouse ? theme.accentForeground : win.dim
                        font.pixelSize: win.textSize
                    }
                    MouseArea {
                        id: entryMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { menu.close(); entry.modelData.run() }
                    }
                }
            }
        }
    }

    Sheet {
        id: fonts
        objectName: "fonts"
        anchors.centerIn: Overlay.overlay
        modal: true
        onOpened: families.positionViewAtIndex(Math.max(0, families.model.indexOf(win.family)), ListView.Center)

        ColumnLayout {
            spacing: Math.round(win.textSize * 0.6)
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true

            RowLayout {
                Label { Layout.fillWidth: true; text: qsTr("Size"); font.pixelSize: win.textSize }
                WordButton { text: "−"; font.pixelSize: win.textSize; onClicked: win.resize(-1) }
                Label { text: win.textSize.toLocaleString(Qt.locale(), 'f', 0); font.pixelSize: win.textSize }
                WordButton { text: "+"; font.pixelSize: win.textSize; onClicked: win.resize(1) }
            }
            ListView {
                id: families
                objectName: "families"
                implicitWidth: Math.min(win.width - 80, win.textSize * 28)
                implicitHeight: Math.min(win.height - 200, win.textSize * 30)
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: Qt.fontFamilies()
                ScrollBar.vertical: ScrollBar {}
                delegate: Label {
                    id: sample
                    required property string modelData
                    width: ListView.view.width
                    padding: Math.round(win.textSize * 0.4)
                    text: modelData
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: modelData
                    font.pixelSize: win.textSize
                    color: modelData === win.family || sampleMouse.containsMouse ? theme.accent : theme.foreground
                    MouseArea {
                        id: sampleMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: saved.family = sample.modelData
                    }
                }
            }
        }
    }

    // Why a row is where it is, and the place to say it should be otherwise.
    Sheet {
        id: why
        property var row: ({})
        objectName: "why"
        anchors.centerIn: Overlay.overlay
        modal: true
        onOpened: { rule.clear(); rule.forceActiveFocus() }

        contentWidth: Math.min(win.width - win.textSize * 5, win.textSize * 40)

        ColumnLayout {
            anchors.fill: parent
            spacing: Math.round(win.textSize * 0.6)
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true
            Label { Layout.fillWidth: true; text: why.row.id ? win.titleOf(why.row) : ""; textFormat: Text.PlainText; wrapMode: Text.Wrap; font.bold: true; font.pixelSize: win.textSize }
            Label { objectName: "whyText"; Layout.fillWidth: true; text: why.row.why || ""; textFormat: Text.PlainText; wrapMode: Text.Wrap; color: win.soft; font.italic: true; font.pixelSize: win.textSize }
            Line {
                look: win
                id: rule
                objectName: "rule"
                Layout.fillWidth: true
                visible: !why.row.source
                placeholderText: qsTr("Not right? Say how it should be, like “receipts are never news”")
                onAccepted: teachButton.clicked()
            }
            RowLayout {
                Item { Layout.fillWidth: true }
                WordButton {
                    id: teachButton
                    objectName: "teach"
                    visible: !why.row.source && rule.text.trim() !== ""
                    text: qsTr("remember this")
                    font.pixelSize: win.textSize
                    onClicked: if (rule.text.trim() !== "") { backend.teach(rule.text, why.row.who); why.close() }
                }
                WordButton { text: qsTr("close"); font.pixelSize: win.textSize; onClicked: why.close() }
            }
        }
    }

    Sheet {
        id: rulesSheet
        objectName: "rules"
        anchors.centerIn: Overlay.overlay
        modal: true

        contentWidth: Math.min(win.width - win.textSize * 5, win.textSize * 40)

        ColumnLayout {
            anchors.fill: parent
            spacing: Math.round(win.textSize * 0.6)
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true
            Label { text: qsTr("What you taught Smew"); font.bold: true; font.pixelSize: win.textSize }
            Repeater {
                model: backend.rules
                delegate: RowLayout {
                    required property string modelData
                    required property int index
                    Label { Layout.fillWidth: true; text: modelData; textFormat: Text.PlainText; wrapMode: Text.Wrap; font.pixelSize: win.textSize }
                    WordButton { objectName: "forget:" + index; text: qsTr("forget"); font.pixelSize: win.textSize; onClicked: backend.forget(index) }
                }
            }
            Line {
                look: win
                id: another
                objectName: "another"
                Layout.fillWidth: true
                placeholderText: qsTr("Another rule, in your own words")
                onAccepted: { backend.teach(text); clear() }
            }
            Label { Layout.fillWidth: true; text: qsTr("Claude reads the list again after each change."); wrapMode: Text.Wrap; color: win.dim; font.pixelSize: win.textSize }
        }
    }

    Sheet {
        id: help
        objectName: "help"
        anchors.centerIn: Overlay.overlay
        modal: true

        ColumnLayout {
            spacing: Math.round(win.textSize * 0.5)
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true

            Repeater {
                model: [
                    { keys: "↑ ↓", action: qsTr("Pick something") },
                    { keys: "Enter", action: qsTr("Open it") },
                    { keys: "1 2 3", action: qsTr("Answer it") },
                    { keys: "W", action: qsTr("Why it's here") },
                    { keys: "S", action: qsTr("Mark it as seen") },
                    { keys: "D", action: qsTr("Delete it") },
                    { keys: "U", action: qsTr("Undo") },
                    { keys: "A", action: qsTr("All Mail, and back") },
                    { keys: "N", action: qsTr("New email") },
                    { keys: "A F", action: qsTr("In a mail: answer it, forward it") },
                    { keys: "Ctrl Enter", action: qsTr("Send it") },
                    { keys: "R", action: qsTr("Check for mail") },
                    { keys: "M", action: qsTr("Menu") },
                    { keys: "F", action: qsTr("Font and size") },
                    { keys: "Ctrl + −", action: qsTr("Bigger or smaller text") },
                    { keys: "?", action: qsTr("Show or hide the keys") },
                    { keys: "Q", action: qsTr("Quit") }
                ]
                delegate: RowLayout {
                    required property var modelData
                    spacing: win.textSize
                    Label {
                        Layout.preferredWidth: win.textSize * 6
                        text: modelData.keys
                        color: theme.accent
                        font.bold: true
                        font.pixelSize: win.textSize
                    }
                    Label { text: modelData.action; font.pixelSize: win.textSize }
                }
            }
        }
    }
}
