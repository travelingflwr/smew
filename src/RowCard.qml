import QtQuick
import QtQuick.Controls

// One row of the list: a heading, a thing and its state, a fold of small
// matters, or a single email. It's drawn like the pane in Rex: a thin round
// bracket holds the lines of a thing together, and a pill marks what's pointed
// at. What can be done with it shows over the date, so nothing moves.
Item {
    id: root

    required property var row
    required property bool picked
    required property var look // the window: its words, colors and text size

    readonly property bool heading: row.kind === "heading"
    readonly property bool thing: row.kind === "thing"
    readonly property bool mail: row.kind === "mail"
    readonly property bool fold: row.kind === "fold"
    readonly property bool stands: row.holds.length > 0 // a fold in place of a heading
    readonly property bool on: hover.hovered || picked
    // The more it matters, the more it says. Something brief says the rest once
    // it's picked with the keys, not when pointed at, or the list would jump.
    readonly property bool brief: thing && row.brief && !picked
    // What rests is in the text's own color, so that color stays for the rest.
    readonly property bool calm: fold && row.fold !== "access" && !(stands && row.fold !== "quiet") || mail || heading && look.lookOf(row.state).icon === "○"
    readonly property color tone: calm ? theme.foreground : look.toneOf(row.state)
    readonly property int size: look.textSize

    Accessible.role: heading ? Accessible.Heading : Accessible.Button
    Accessible.name: look.titleOf(row)
    Accessible.onPressAction: if (!heading) opened()

    signal opened()
    signal decided(string verb)
    signal answered(string words) // none: the owner says it in their own
    signal asked() // why it's here

    implicitHeight: heading ? Math.round(size * 2.9) : card.height + (stands ? Math.round(size * 0.9) : 0)

    HoverHandler { id: hover }

    Item {
        id: card
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: root.row.inside ? root.size * 2 : 0
        anchors.top: root.heading || root.stands ? undefined : parent.top
        anchors.bottom: root.heading || root.stands ? parent.bottom : undefined
        height: words.height + Math.round(root.size * 0.3)

        // A click anywhere but on an action, which lies above this, opens it.
        MouseArea {
            anchors.fill: parent
            enabled: !root.heading
            onClicked: root.opened()
        }

        // The bracket: the near side of a round box, from the middle of the first
        // line to the middle of the last.
        Item {
            objectName: "bracket"
            visible: (root.thing || root.fold) && words.height > title.height * 1.5
            anchors.left: parent.left
            anchors.leftMargin: Math.round(root.size * 0.2)
            width: Math.round(root.size * 0.5)
            y: words.y + Math.round(title.height / 2)
            height: words.height - title.height
            clip: true
            Rectangle {
                anchors.left: parent.left
                width: parent.width * 3
                height: parent.height
                radius: Math.round(root.size * 0.4)
                color: "transparent"
                border.color: root.tone
                border.width: 1
            }
        }

        // A fill behind the icon and the title.
        Rectangle {
            objectName: "pill"
            visible: root.on && !root.heading
            anchors.left: root.mail ? words.left : icon.left
            anchors.leftMargin: -Math.round(root.size * 0.5)
            y: words.y
            width: (root.mail ? 0 : icon.width) + title.width + root.size
            height: title.height
            radius: height / 2
            color: root.tone
        }

        Label {
            id: icon
            visible: root.thing || root.fold
            anchors.left: parent.left
            anchors.leftMargin: Math.round(root.size * 1.2)
            y: words.y
            width: Math.round(root.size * 1.4)
            horizontalAlignment: Text.AlignLeft
            text: root.fold ? (root.row.open ? "▾" : root.look.rightToLeft ? "◂" : "▸") : root.look.iconOf(root.row.state)
            color: root.on ? root.look.plumage.chip : root.tone
            font.family: defaultFamily // the shapes differ in size between fonts
            font.pixelSize: root.size
        }

        Column {
            id: words
            anchors.left: root.heading ? parent.left : icon.right
            anchors.right: parent.right
            anchors.leftMargin: root.heading ? Math.round(root.size * 0.4) : 0
            anchors.rightMargin: Math.round(root.size * 0.6)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Math.round(root.size * 0.1)

            Item {
                width: parent.width
                height: title.height

                Label {
                    id: title
                    objectName: "title"
                    anchors.left: parent.left
                    width: Math.min(implicitWidth, parent.width - (root.on ? actions.width : when.width) - root.size)
                    text: root.heading ? root.look.headings[root.row.state] : (root.thing && root.row.unseen ? "• " : "") + root.look.titleOf(root.row)
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: root.heading ? root.tone : root.on ? root.look.plumage.chip : theme.foreground
                    font.pixelSize: root.size
                    font.bold: !root.mail || root.row.unseen
                }
                Label {
                    visible: root.heading
                    anchors.left: title.right
                    anchors.leftMargin: root.size
                    text: root.heading ? root.row.count.toLocaleString(Qt.locale(), 'f', 0) : ""
                    color: root.look.dim
                    font.pixelSize: root.size
                }
                Label {
                    id: when
                    anchors.right: parent.right
                    visible: !root.on
                    text: root.heading || root.fold ? "" : root.row.when || root.look.ago(root.row.at)
                    textFormat: Text.PlainText
                    // A fill means "you", so only what wants a person gets one.
                    readonly property bool pill: root.thing && text !== "" && root.look.lookOf(root.row.state).loud
                    leftPadding: pill ? Math.round(root.size * 0.7) : 0
                    rightPadding: leftPadding
                    color: pill ? root.look.plumage.chip : root.thing ? root.tone : root.look.dim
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
                visible: text !== "" && !root.brief
                text: root.fold ? root.look.foldNote(root.row) : root.look.detailOf(root.row)
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                maximumLineCount: root.thing ? 3 : 1
                elide: Text.ElideRight
                color: root.thing && root.on ? root.look.soft : root.look.dim
                font.italic: root.thing // Claude's words
                font.pixelSize: root.size
            }
            Label {
                width: parent.width
                visible: root.thing && !(root.brief && !(root.row.unsure && root.row.state === "done")) || root.mail
                text: root.row.unsure && root.row.state !== "unknown" ? qsTr("%1 · not sure").arg(root.look.sendersOf(root.row)) : root.look.sendersOf(root.row)
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
                color: root.look.dim
                font.pixelSize: root.size
            }
            // A question comes with its answers. They write a reply to look at;
            // none of them sends anything by itself.
            Flow {
                objectName: "answers"
                width: parent.width
                topPadding: Math.round(root.size * 0.3)
                bottomPadding: Math.round(root.size * 0.4)
                spacing: Math.round(root.size * 0.6)
                visible: root.thing && (root.row.answers.length > 0 || root.row.chase !== "")
                Repeater {
                    model: root.thing ? root.row.answers : []
                    delegate: Chip {
                        required property string modelData
                        required property int index
                        objectName: "answer:" + index
                        text: modelData
                        tone: root.tone
                        font.pixelSize: root.size
                        onClicked: root.answered(modelData)
                    }
                }
                Chip {
                    objectName: "nudge"
                    visible: root.row.chase !== ""
                    text: qsTr("nudge %1").arg(root.row.chase)
                    tone: root.tone
                    font.pixelSize: root.size
                    onClicked: root.answered("nudge")
                }
                Chip {
                    objectName: "ownWords"
                    text: qsTr("say it myself…")
                    tone: root.look.dim
                    font.pixelSize: root.size
                    onClicked: root.answered("")
                }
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
                objectName: "whyAction"
                visible: root.thing && root.row.why !== ""
                text: qsTr("why")
                font.pixelSize: root.size
                onClicked: root.asked()
            }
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
                text: root.heading || root.stands ? qsTr("all seen") : root.row.mine ? qsTr("it was me") : qsTr("seen")
                font.pixelSize: root.size
                onClicked: root.decided("seen")
            }
            WordButton {
                objectName: "deleteAction"
                visible: root.row.canClear && root.row.canDelete
                text: root.look.deleteWords(root.row)
                font.pixelSize: root.size
                onClicked: root.decided("delete")
            }
        }
    }
}
