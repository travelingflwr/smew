import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic
import QtQuick.Controls.Material
import QtQuick.Layouts

// The mail behind a row, in a window of its own. It belongs to the list's
// window, so Hyprland floats it over the list instead of tiling it.
ApplicationWindow {
    id: root

    required property var look
    readonly property var letter: backend.letter
    readonly property int size: look.textSize
    readonly property bool making: draft.kind === "new"
    readonly property bool shown: letter.id !== undefined || making
    readonly property var draft: backend.draft
    readonly property bool composing: draft.state !== undefined
    readonly property bool canAnswer: letter.canAnswer === true
    readonly property bool ready: draft.state === "ready"
    // Its lines can be typed in when it isn't known yet who gets it.
    property bool changing: false
    readonly property bool open: draft.kind !== "answer" || changing
    property string hovered: ""
    // Why it can't be sent as it is, once that was tried.
    property string lacking: ""

    // The letter as it's shown.
    function now() {
        return { text: reply.text, subject: subject.text, to: backend.split(to.text), cc: backend.split(cc.text), from: root.draft.from || backend.senders[0] || "" }
    }
    function send() {
        lacking = backend.lacking(now())
        if (!lacking) backend.sendDraft(now())
    }
    function drop() { if (ready) backend.dropDraft(now()); else backend.dropDraft() }
    // What is new is put on the page, and not at every key.
    function take() {
        lacking = ""
        if (draft.state === undefined) { changing = false; return }
        if (ready || making) {
            to.text = draft.to.join(", "); cc.text = draft.cc.join(", "); subject.text = draft.subject; reply.text = draft.text
        }
        if (draft.state === "ask") { words.clear(); words.forceActiveFocus() }
        else if (ready && draft.kind !== "answer" && !draft.to.length) to.forceActiveFocus()
        else if (ready) reply.forceActiveFocus()
    }
    Connections { target: backend; function onDraftChanged() { root.take() } }

    objectName: "letter"
    width: Math.max(480, Math.round(size * 48))
    height: Math.min(Math.max(480, Math.round(size * 50)), Math.round(Screen.height * 0.8))
    font.family: look.family
    visible: false
    minimumWidth: 360
    minimumHeight: 300
    title: making ? qsTr("New email") : shown ? look.titleOf(letter) : ""
    color: theme.background
    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground

    onShownChanged: {
        if (shown) { show(); raise(); requestActivate() } else { close() }
    }
    onLetterChanged: hovered = ""
    onClosing: if (making) drop(); else if (shown) backend.closeLetter()

    // Escape goes back one step, so what was written isn't lost with the window.
    Shortcut { sequence: "Escape"; onActivated: root.composing ? root.drop() : backend.closeLetter() }
    Shortcut { sequence: "A"; enabled: !root.composing && root.canAnswer; onActivated: backend.answer(root.letter.id) }
    Shortcut { sequences: ["Ctrl+Return", "Ctrl+Enter"]; enabled: root.ready; onActivated: root.send() }
    Shortcut { sequence: "F"; enabled: !root.composing && root.letter.canForward === true; onActivated: backend.forward() }
    Shortcut { sequence: "U"; enabled: !root.composing && root.visible; onActivated: backend.undo() }
    Shortcut { sequence: "Q"; enabled: !root.composing; onActivated: backend.closeLetter() }
    Shortcut { sequence: "S"; enabled: !root.composing && root.letter.canClear === true; onActivated: backend.decide("seen", root.letter.id) }
    Shortcut { sequence: "D"; enabled: !root.composing && root.letter.canClear === true; onActivated: backend.decide("delete", root.letter.id) }
    Shortcut { sequences: ["Down", "J"]; enabled: !root.composing; onActivated: root.scroll(root.size * 6) }
    Shortcut { sequences: ["Up", "K"]; enabled: !root.composing; onActivated: root.scroll(-root.size * 6) }
    Shortcut { sequences: ["Space", "PgDown"]; enabled: !root.composing; onActivated: root.scroll(page.height * 0.9) }
    Shortcut { sequences: ["Shift+Space", "PgUp"]; enabled: !root.composing; onActivated: root.scroll(-page.height * 0.9) }

    function scroll(by) {
        page.contentY = Math.max(0, Math.min(page.contentHeight - page.height, page.contentY + by))
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Math.round(root.size * 1.4)
        spacing: Math.round(root.size * 0.8)
        LayoutMirroring.enabled: root.look.rightToLeft
        LayoutMirroring.childrenInherit: true

        RowLayout {
            Layout.fillWidth: true
            spacing: Math.round(root.size * 0.6)
            Label {
                Layout.alignment: Qt.AlignTop
                visible: root.letter.kind === "thing"
                text: root.look.iconOf(root.letter.state)
                color: root.look.toneOf(root.letter.state)
                font.family: defaultFamily
                font.pixelSize: Math.round(root.size * 1.25)
            }
            Label {
                objectName: "letterTitle"
                Layout.fillWidth: true
                text: root.title
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                font.pixelSize: Math.round(root.size * 1.25)
                font.bold: true
            }
        }
        Label {
            Layout.fillWidth: true
            visible: text !== ""
            text: root.letter.id !== undefined ? root.look.detailOf(root.letter) || "" : ""
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: root.look.soft
            font.italic: true // Claude's words
            font.pixelSize: root.size
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: root.look.line }

        Flickable {
            id: page
            objectName: "page"
            visible: !root.making
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: width
            contentHeight: mails.height
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}

            Column {
                id: mails
                width: page.width - Math.round(root.size * 0.8)
                spacing: Math.round(root.size * 1.6)

                Repeater {
                    model: root.letter.mails || []
                    delegate: Column {
                        id: mail
                        required property var modelData
                        width: mails.width
                        spacing: Math.round(root.size * 1.2)

                        Label {
                            width: parent.width
                            text: mail.modelData.title
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            color: theme.accent
                            font.pixelSize: root.size
                            font.bold: true
                        }
                        Label {
                            width: parent.width
                            visible: !mail.modelData.here || mail.modelData.trouble !== ""
                            text: mail.modelData.here ? qsTr("Couldn't get this from HEY.") : qsTr("Getting it from HEY…")
                            color: root.look.dim
                            font.pixelSize: root.size
                        }
                        Repeater {
                            model: mail.modelData.parts
                            delegate: Column {
                                id: part
                                required property var modelData
                                width: mails.width
                                spacing: Math.round(root.size * 0.5)

                                Label {
                                    width: parent.width
                                    text: qsTr("%1 · %2").arg(part.modelData.who).arg(root.look.date(part.modelData.at))
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: root.look.dim
                                    font.pixelSize: Math.round(root.size * 0.9)
                                    HoverHandler { onHoveredChanged: root.hovered = hovered ? part.modelData.email : "" }
                                }
                                // The Backend escapes the text; only its links are markup.
                                TextEdit {
                                    objectName: "body"
                                    width: parent.width
                                    readOnly: true
                                    selectByMouse: true
                                    activeFocusOnPress: false
                                    textFormat: TextEdit.RichText
                                    wrapMode: TextEdit.Wrap
                                    text: "<style>a { color: " + theme.accent + " }</style>" + part.modelData.html
                                    color: theme.foreground
                                    selectionColor: theme.accent
                                    selectedTextColor: theme.accentForeground
                                    font.family: root.look.family
                                    font.pixelSize: root.size
                                    onLinkHovered: link => root.hovered = link
                                    onLinkActivated: link => { if (/^https?:\/\//.test(link)) Qt.openUrlExternally(link) }
                                    HoverHandler { cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.IBeamCursor }
                                }
                            }
                        }
                        // What came with it: a picture as itself, the rest by its name.
                        Repeater {
                            model: mail.modelData.files
                            delegate: Column {
                                id: file
                                required property var modelData
                                width: mails.width
                                spacing: Math.round(root.size * 0.4)
                                Image {
                                    id: picture
                                    objectName: "picture"
                                    visible: status === Image.Ready
                                    source: file.modelData.source
                                    asynchronous: true
                                    fillMode: Image.PreserveAspectFit
                                    horizontalAlignment: Image.AlignLeft
                                    // Never larger than it's shown: a small file can hold a huge picture.
                                    sourceSize.width: 1600
                                    readonly property real shrink: Math.min(1, file.width / Math.max(1, implicitWidth), root.size * 32 / Math.max(1, implicitHeight))
                                    width: implicitWidth * shrink
                                    height: implicitHeight * shrink
                                }
                                Label {
                                    width: parent.width
                                    text: (picture.visible ? "" : "▤ ") + qsTr("%1 · %2").arg(file.modelData.name).arg(Qt.locale().formattedDataSize(file.modelData.size))
                                    textFormat: Text.PlainText
                                    elide: Text.ElideMiddle
                                    color: root.look.dim
                                    font.pixelSize: Math.round(root.size * 0.9)
                                }
                            }
                        }
                    }
                }
            }
        }

        // The answer, under the mail it answers. It says who gets it, and it's
        // only sent from here.
        ColumnLayout {
            objectName: "composer"
            Layout.fillWidth: true
            Layout.fillHeight: root.making
            visible: root.composing
            spacing: Math.round(root.size * 0.5)

            Rectangle { Layout.fillWidth: true; visible: !root.making; implicitHeight: 1; color: root.look.toneOf("needs") }
            People {
                id: to
                objectName: "to"
                look: root.look
                name: qsTr("To")
                visible: root.open && (root.ready || root.making)
                onDone: root.making && !subject.text ? subject.forceActiveFocus() : reply.forceActiveFocus()
            }
            People {
                id: cc
                objectName: "cc"
                look: root.look
                name: qsTr("Cc")
                visible: root.open && (root.ready || root.making) && (root.changing || text !== "")
                onDone: reply.forceActiveFocus()
            }
            RowLayout {
                Layout.fillWidth: true
                visible: root.making
                spacing: 0
                Label { Layout.rightMargin: Math.round(root.size * 0.85); text: qsTr("Subject"); color: root.look.dim; font.pixelSize: root.size }
                Line { id: subject; objectName: "subject"; look: root.look; bare: true; Layout.fillWidth: true; onAccepted: reply.forceActiveFocus() }
            }
            RowLayout {
                Layout.fillWidth: true
                visible: (root.ready || root.making) && !root.changing
                Label {
                    Layout.fillWidth: true
                    text: root.draft.kind === "forward" ? qsTr("Passes on “%1”, with what is attached.").arg(root.draft.subject) : root.making && backend.senders.length > 1 ? qsTr("From %1").arg(root.draft.from || backend.senders[0]) : ""
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: root.look.dim
                    font.pixelSize: root.size
                }
                WordButton {
                    objectName: "change"
                    text: root.draft.kind === "answer" ? qsTr("change who gets it") : qsTr("copy to…")
                    tone: root.look.dim
                    font.pixelSize: root.size
                    onClicked: { root.changing = true; if (root.draft.kind !== "answer") cc.forceActiveFocus() }
                }
            }
            Label {
                objectName: "recipients"
                Layout.fillWidth: true
                visible: root.ready && !root.open
                text: root.draft.state !== "ready" ? "" : (root.draft.cc.length ? qsTr("To %1, copy to %2").arg(root.draft.to.join(", ")).arg(root.draft.cc.join(", ")) : qsTr("To %1").arg(root.draft.to.join(", ")))
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: root.look.toneOf("needs")
                font.pixelSize: root.size
            }
            Label {
                Layout.fillWidth: true
                visible: root.draft.state === "writing" || root.draft.state === "trouble"
                text: root.draft.byHand ? (root.draft.state === "writing" ? qsTr("Asking HEY who it goes to…") : qsTr("HEY didn't say who it goes to. Try again in a moment."))
                    : root.draft.state === "writing" ? qsTr("Claude is writing it: “%1”").arg(root.draft.words) : qsTr("Claude couldn't write it. Try again in a moment.")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: root.look.soft
                font.italic: true
                font.pixelSize: root.size
            }
            ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: root.making
                Layout.preferredHeight: Math.max(root.size * 5, Math.min(reply.implicitHeight, Math.round(root.height * 0.35)))
                visible: root.ready || root.making
                enabled: root.ready
                Basic.TextArea {
                    id: reply
                    objectName: "reply"
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    selectByMouse: true
                    selectionColor: theme.accent
                    selectedTextColor: theme.accentForeground
                    color: theme.foreground
                    font.family: root.look.family
                    font.pixelSize: root.size
                    padding: 0
                    topPadding: Math.round(root.size * 0.5)
                    bottomPadding: topPadding
                    background: Item {
                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: reply.activeFocus ? theme.accent : root.look.line }
                    }
                }
            }
            Label {
                objectName: "lacking"
                Layout.fillWidth: true
                visible: text !== ""
                text: root.lacking === "people" ? qsTr("Who is it to?") : root.lacking === "address" ? qsTr("One of those isn't an address.")
                    : root.lacking === "subject" ? qsTr("It needs a subject.") : root.lacking === "words" ? qsTr("There's nothing in it yet.")
                    : root.draft.failed ? qsTr("Claude couldn't write it. What was here still is.") : ""
                color: root.look.toneOf("trouble")
                font.pixelSize: root.size
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 0
                Line {
                    id: words
                    look: root.look
                    objectName: "words"
                    Layout.fillWidth: true
                    enabled: root.draft.state !== "writing"
                    // Claude writes when asked, and never over what the owner wrote.
                    visible: root.draft.kind === "answer" ? !root.draft.byHand : root.making && (reply.text === "" || reply.text === root.draft.text)
                    placeholderText: root.making && !root.draft.text ? qsTr("Or tell Claude what to say, in a few words") : root.draft.state === "ready" ? qsTr("Or say it differently…") : qsTr("What do you want to say, in a few words?")
                    onAccepted: if (text.trim() !== "") {
                        if (root.making) backend.write(text, root.now()); else backend.answer(root.letter.id, text)
                        clear()
                    }
                }
                Item { Layout.fillWidth: true; visible: !words.visible }
                WordButton {
                    objectName: "byHand"
                    visible: root.draft.state === "ask"
                    text: qsTr("write it myself")
                    font.pixelSize: root.size
                    onClicked: backend.answerByHand()
                }
                WordButton {
                    objectName: "send"
                    visible: root.ready
                    text: root.draft.kind === "forward" ? qsTr("forward") : qsTr("send")
                    tone: root.look.toneOf("needs")
                    font.bold: true
                    font.pixelSize: root.size
                    onClicked: root.send()
                }
                WordButton {
                    objectName: "drop"
                    text: qsTr("never mind")
                    font.pixelSize: root.size
                    onClicked: root.drop()
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: !root.composing
            spacing: 0
            // Where a link really goes, before it's clicked.
            Label {
                Layout.fillWidth: true
                text: root.hovered
                textFormat: Text.PlainText
                elide: Text.ElideMiddle
                color: root.look.dim
                font.pixelSize: Math.round(root.size * 0.9)
            }
            WordButton {
                objectName: "answer"
                visible: root.canAnswer
                text: qsTr("answer")
                font.pixelSize: root.size
                onClicked: backend.answer(root.letter.id)
            }
            WordButton {
                objectName: "forward"
                visible: root.letter.canForward === true
                text: qsTr("forward")
                font.pixelSize: root.size
                onClicked: backend.forward()
            }
            WordButton {
                visible: root.letter.canClear === true
                text: qsTr("seen")
                font.pixelSize: root.size
                onClicked: backend.decide("seen", root.letter.id)
            }
            WordButton {
                visible: root.letter.canClear === true
                text: root.letter.id !== undefined ? root.look.deleteWords(root.letter) : ""
                tone: root.look.toneOf("trouble")
                font.pixelSize: root.size
                onClicked: backend.decide("delete", root.letter.id)
            }
            WordButton {
                text: qsTr("close")
                font.pixelSize: root.size
                onClicked: backend.closeLetter()
            }
        }
    }
}
