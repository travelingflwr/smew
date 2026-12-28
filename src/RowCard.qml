import QtQuick
import QtQuick.Controls

// One row of the list: a heading, a thing and its state, a fold of small
// matters, or a single email. What can be done with it shows while it's
// pointed at, over the date, so nothing moves.
Item {
    id: root

    required property var row
    required property bool picked
    required property var look // the window: its words, colors and text size

    readonly property bool heading: row.kind === "heading"
    readonly property bool thing: row.kind === "thing"
    readonly property bool mail: row.kind === "mail"
    readonly property bool on: hover.hovered || picked
    readonly property color tone: look.toneOf(row.state)
    readonly property int size: look.textSize
    readonly property color surface: on && !heading ? look.raised : theme.background

    Accessible.role: heading ? Accessible.Heading : Accessible.Button
    Accessible.name: look.titleOf(row)
    Accessible.onPressAction: if (!heading) opened()

    signal opened()
    signal decided(string verb)

    implicitHeight: heading ? Math.round(size * 3.2) : card.height + Math.round(size * (mail ? 0.1 : 0.5))

    HoverHandler { id: hover }

    Rectangle {
        id: card
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: root.row.inside ? root.size * 2 : 0
        anchors.top: root.heading ? undefined : parent.top
        anchors.bottom: root.heading ? parent.bottom : undefined
        height: words.height + Math.round(root.size * (root.heading ? 0.5 : root.mail ? 0.7 : 1.1))
        radius: theme.radius
        color: root.surface

        // A click anywhere but on an action, which lies above this, opens it.
        MouseArea {
            anchors.fill: parent
            enabled: !root.heading
            onClicked: root.opened()
        }

        // The state, as a rule down the side: thick for a thing, hairline for the rest.
        Rectangle {
            visible: !root.heading
            anchors.left: parent.left
            width: root.thing ? 3 : 1
            height: parent.height
            color: root.thing ? root.tone : Qt.alpha(root.tone, 0.45)
        }

        Label {
            id: icon
            visible: root.thing || root.row.kind === "fold"
            x: root.look.rightToLeft ? parent.width - width - root.size : root.size
            y: words.y
            width: Math.round(root.size * 1.4)
            text: root.row.kind === "fold" ? (root.row.open ? "▾" : root.look.rightToLeft ? "◂" : "▸") : root.look.iconOf(root.row.state)
            color: root.tone
            font.pixelSize: root.size
        }

        Column {
            id: words
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: root.heading ? Math.round(root.size * 0.4) : root.size + (root.mail ? 0 : icon.width)
            anchors.rightMargin: root.size
            anchors.verticalCenter: parent.verticalCenter
            spacing: Math.round(root.size * 0.25)

            Item {
                width: parent.width
                height: title.height

                Label {
                    id: title
                    objectName: "title"
                    anchors.left: parent.left
                    width: Math.min(implicitWidth, parent.width - (root.on ? actions.width : when.width) - root.size)
                    text: root.look.titleOf(root.row)
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: root.heading ? root.tone : theme.foreground
                    font.pixelSize: root.size
                    font.bold: root.heading || root.thing && root.row.state !== "done" || root.row.unseen
                }
                Label {
                    id: when
                    anchors.right: parent.right
                    visible: !root.on || root.heading && !actions.visible
                    text: root.heading ? "" : root.row.when || root.look.ago(root.row.at)
                    textFormat: Text.PlainText
                    // A fill means "you", so only what wants a person gets one.
                    readonly property bool pill: root.thing && text !== "" && root.look.lookOf(root.row.state).loud
                    leftPadding: pill ? Math.round(root.size * 0.7) : 0
                    rightPadding: leftPadding
                    color: pill ? root.look.plumage.chip : root.look.dim
                    font.bold: pill
                    background: Rectangle {
                        visible: when.pill
                        color: root.tone
                        radius: height / 2
                    }
                    font.pixelSize: root.size
                }
            }
            Label {
                width: parent.width
                visible: text !== ""
                text: root.row.kind === "fold" ? (root.row.fold === "new" ? root.look.newNote : root.look.sendersOf(root.row)) : root.row.detail
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                maximumLineCount: root.thing ? 3 : 1
                elide: Text.ElideRight
                color: root.thing ? root.look.soft : root.look.dim
                font.italic: root.thing // Claude's words
                font.pixelSize: root.size
            }
            Label {
                width: parent.width
                visible: root.thing || root.mail
                text: root.row.unsure && root.row.state !== "unknown" ? qsTr("%1 · not sure").arg(root.look.sendersOf(root.row)) : root.look.sendersOf(root.row)
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
                color: root.look.dim
                font.pixelSize: Math.round(root.size * 0.9)
            }
        }

        Row {
            id: actions
            objectName: "actions"
            visible: root.on && (!root.heading || root.row.canClear)
            anchors.right: parent.right
            anchors.rightMargin: Math.round(root.size * 0.4)
            y: words.y - Math.round(root.size * 0.25)

            WordButton {
                objectName: "openAction"
                visible: !root.heading
                text: root.row.kind !== "fold" ? qsTr("open") : root.row.open ? qsTr("close") : qsTr("open")
                font.pixelSize: root.size
                onClicked: root.opened()
            }
            WordButton {
                objectName: "seenAction"
                visible: root.row.canClear
                text: root.heading ? qsTr("all seen") : qsTr("seen")
                font.pixelSize: root.size
                onClicked: root.decided("seen")
            }
            WordButton {
                objectName: "deleteAction"
                visible: root.row.canClear
                text: root.look.deleteWords(root.row)
                tone: root.look.toneOf("trouble")
                font.pixelSize: root.size
                onClicked: root.decided("delete")
            }
        }
    }
}
