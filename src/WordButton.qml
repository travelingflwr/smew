import QtQuick
import QtQuick.Controls

// An action, as a word.
Label {
    id: root

    property color tone: theme.accent
    property color surface: "transparent"
    signal clicked()

    leftPadding: Math.round(font.pixelSize * 0.6)
    rightPadding: leftPadding
    topPadding: Math.round(font.pixelSize * 0.25)
    bottomPadding: topPadding
    textFormat: Text.PlainText
    color: mouse.containsMouse ? theme.background : tone
    background: Rectangle {
        color: mouse.containsMouse ? root.tone : root.surface
        radius: Math.min(4, theme.radius)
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
