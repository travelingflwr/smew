import QtQuick

// Plumage, for Qt: how our things look. Calm by default; color means something.
// The rules and the words are Plumage's own (STYLE.md there): a state always has
// the same shape and color, a fill means "you", and an agent's words are italic.
// The colors are the theme's, by name. Nothing here knows about mail.
QtObject {
    id: root

    required property int size // of the text, which everything is measured in

    readonly property var states: ({
        blocked: { icon: "◆", color: "magenta", loud: true },
        error: { icon: "✕", color: "red", loud: true }, // ✖ turns into an emoji here
        done: { icon: "●", color: "green", loud: false },
        working: { icon: "◐", color: "yellow", loud: false },
        idle: { icon: "○", color: "cyan", loud: false }
    })
    function look(state) { return states[state] || states.idle }
    function paint(name) { return theme.colors[name] || theme.accent }

    // Text on a fill takes the background's color, so it reads on any theme.
    readonly property color chip: theme.background
    readonly property color soft: Qt.alpha(theme.foreground, 0.85)
    readonly property color dim: Qt.alpha(theme.foreground, 0.62)
    readonly property color line: Qt.alpha(theme.foreground, 0.18)
    readonly property color raised: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.08))
    readonly property var rainbow: ["red", "yellow", "green", "cyan", "blue", "magenta"]

    // Rare, quiet, and only when nothing needs a person. Quotes stay as they are
    // in every language.
    readonly property var sayings: [
        "These aren't the droids you're looking for.",
        "It is pitch black. You are likely to be eaten by a grue.",
        "None more black.",
        "Great A'Tuin swims on. Nothing else stirs.",
        "Quiet. Too quiet.",
        "The spice must flow. It isn't, just now.",
        "Nobody here but us chickens.",
        "In space, no one can hear you idle."
    ]
    function saying(now) { return sayings[Math.floor(now / 86400000) % sayings.length] }
}
