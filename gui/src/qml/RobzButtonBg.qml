import QtQuick

import org.streetpea.chiaking

// The fill of Kadence's main buttons: flat coral in the redesign palette, as on the home
// screen; a quiet dark fill while the button cannot be pressed. Purely decorative; the
// button that uses it keeps its own input handling.
Item {
    id: bg

    property real radius: 12
    property bool hovered: false
    property bool pressed: false
    // keyboard or controller focus: the rim lights up
    property bool focused: false
    // false: a quiet, dark button that cannot be pressed
    property bool active: true

    // the text colour that reads on this fill
    readonly property color textColor: active ? Theme.accentText : Theme.faint

    Rectangle {
        anchors.fill: parent
        radius: bg.radius
        color: !bg.active ? Theme.panel2 : (bg.pressed ? Theme.accentPressed : (bg.hovered ? Theme.accentHover : Theme.accent))
        border.width: bg.focused && bg.active ? 2 : 1
        border.color: bg.focused && bg.active ? Theme.txt : (bg.active ? Theme.accent : Theme.line)
        Behavior on color { ColorAnimation { duration: 110 } }
    }
}
