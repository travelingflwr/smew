import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// The mail behind a row, in a window of its own. It belongs to the list's
// window, so Hyprland floats it over the list instead of tiling it.
ApplicationWindow {
    id: root

    required property var look
    readonly property var letter: backend.letter
    readonly property int size: look.textSize
    readonly property bool shown: letter.id !== undefined
    property string hovered: ""

    objectName: "letter"
    width: Math.max(480, Math.round(size * 48))
    height: Math.min(Math.max(480, Math.round(size * 50)), Math.round(Screen.height * 0.8))
    font.family: look.family
    visible: false
    minimumWidth: 360
    minimumHeight: 300
    title: shown ? look.titleOf(letter) : ""
    color: theme.background
    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground

    onShownChanged: {
        if (shown) { show(); raise(); requestActivate() } else { close() }
    }
    onLetterChanged: hovered = ""
    onClosing: if (shown) backend.closeLetter()

    Shortcut { sequence: "Escape"; onActivated: backend.closeLetter() }
    Shortcut { sequence: "Q"; onActivated: backend.closeLetter() }
    Shortcut { sequence: "S"; enabled: root.letter.canClear === true; onActivated: backend.decide("seen", root.letter.id) }
    Shortcut { sequence: "D"; enabled: root.letter.canClear === true; onActivated: backend.decide("delete", root.letter.id) }
    Shortcut { sequences: ["Down", "J"]; onActivated: root.scroll(root.size * 6) }
    Shortcut { sequences: ["Up", "K"]; onActivated: root.scroll(-root.size * 6) }
    Shortcut { sequences: ["Space", "PgDown"]; onActivated: root.scroll(page.height * 0.9) }
    Shortcut { sequences: ["Shift+Space", "PgUp"]; onActivated: root.scroll(-page.height * 0.9) }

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
                visible: root.shown && root.letter.kind === "thing"
                text: root.look.iconOf(root.letter.state)
                color: root.look.toneOf(root.letter.state)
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
            text: root.letter.detail || ""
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
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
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
                visible: root.letter.canClear === true
                text: qsTr("seen")
                font.pixelSize: root.size
                onClicked: backend.decide("seen", root.letter.id)
            }
            WordButton {
                visible: root.letter.canClear === true
                text: root.shown ? root.look.deleteWords(root.letter) : ""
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
