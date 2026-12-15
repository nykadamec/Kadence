import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

import org.streetpea.chiaking

import "controls" as C

// Kadence's main button: filled like the letters of the icon (see RobzButtonBg).
C.Button {
    id: button
    background: RobzButtonBg {
        implicitHeight: 52
        radius: 12
        active: button.enabled
        hovered: button.hovered
        pressed: button.pressed
        focused: button.visualFocus
    }
    Material.foreground: enabled ? Theme.accentText : Theme.faint
    font.pixelSize: 16
    font.family: Theme.body
    font.weight: Font.Bold
    leftPadding: 28
    rightPadding: 28
    topPadding: 14
    bottomPadding: 14
}
