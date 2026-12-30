import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts

// A line of people, and who could be meant by what is being typed. Enter takes the
// first of them, and goes on when there's nobody left to choose.
ColumnLayout {
    id: root

    required property var look
    property string name: ""
    property alias text: line.text
    signal done()
    readonly property var some: line.activeFocus ? (void backend.senders, backend.suggest(line.text)) : []

    function forceActiveFocus() { line.forceActiveFocus() }
    function take(person) { line.text = backend.complete(line.text, person); line.forceActiveFocus() }

    Layout.fillWidth: true
    spacing: Math.round(look.textSize * 0.4)

    RowLayout {
        Layout.fillWidth: true
        spacing: 0
        Label { Layout.preferredWidth: Math.round(root.look.textSize * 5.6); text: root.name; color: root.look.dim; font.pixelSize: root.look.textSize }
        Line {
            id: line
            objectName: root.objectName + "Line"
            look: root.look
            Layout.fillWidth: true
            color: root.look.toneOf("needs")
            onAccepted: root.some.length && !/@[^@]+\.[^@]+$/.test(text) ? root.take(root.some[0]) : root.done()
        }
    }
    Flow {
        Layout.fillWidth: true
        Layout.leftMargin: Math.round(root.look.textSize * 5.6)
        visible: root.some.length > 0
        spacing: Math.round(root.look.textSize * 0.5)
        Repeater {
            model: root.some
            delegate: Chip {
                required property string modelData
                required property int index
                objectName: root.objectName + ":" + index
                text: modelData
                tone: root.look.toneOf("needs")
                font.pixelSize: root.look.textSize
                onClicked: root.take(modelData)
            }
        }
    }
}
