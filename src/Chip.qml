import QtQuick
import QtQuick.Controls

// An answer that can be given with a click: an outline until it's pointed at,
// because only what wants a person is filled.
Label {
    id: root

    property color tone: theme.accent
    signal clicked()

    leftPadding: Math.round(font.pixelSize * 0.8)
    rightPadding: leftPadding
    topPadding: Math.round(font.pixelSize * 0.15)
    bottomPadding: topPadding
    textFormat: Text.PlainText
    color: mouse.containsMouse ? theme.background : tone
    background: Rectangle {
        color: mouse.containsMouse ? root.tone : "transparent"
        border.color: root.tone
        border.width: 1
        radius: height / 2
    }
    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.onPressAction: root.clicked()

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
