import QtQuick
import QtQuick.Controls.Basic as Basic

// One line to type in. Not Material's: there the hint floats up onto the border.
Basic.TextField {
    id: root

    required property var look // the window: its font, colors and text size

    font.family: look.family
    font.pixelSize: look.textSize
    topPadding: Math.round(look.textSize * 0.5)
    bottomPadding: topPadding
    leftPadding: Math.round(look.textSize * 0.7)
    rightPadding: leftPadding
    color: theme.foreground
    placeholderTextColor: look.dim
    selectionColor: theme.accent
    selectedTextColor: theme.accentForeground
    selectByMouse: true
    background: Rectangle {
        color: "transparent"
        border.color: root.activeFocus ? theme.accent : root.look.line
        radius: Math.min(4, theme.radius)
    }
}
