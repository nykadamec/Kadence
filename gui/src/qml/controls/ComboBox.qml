import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

import org.streetpea.chiaking

ComboBox {
    id: control
    property bool firstInFocusChain: false
    property bool lastInFocusChain: false
    implicitContentWidthPolicy: ComboBox.WidestText
    // one compact field everywhere (the old Material text-field height dwarfed the rows)
    implicitHeight: 38
    font.family: Theme.body
    font.pixelSize: 14
    leftPadding: 14
    rightPadding: 34

    // a filled, rounded field instead of the outlined one
    background: Rectangle {
        implicitWidth: 120
        implicitHeight: 38
        radius: 12
        color: control.popup.visible ? Theme.panel2 : (control.hovered ? Theme.panel : Theme.ink2)
        border.width: (control.visualFocus || control.popup.visible) ? 2 : 1
        border.color: (control.visualFocus || control.popup.visible) ? Theme.accent : (control.hovered ? Theme.faint : Theme.line)
        opacity: control.enabled ? 1.0 : 0.5
    }

    Keys.onPressed: (event) => {
        switch (event.key) {
        case Qt.Key_Up:
            if (!popup.visible) {
                let item = nextItemInFocusChain(false);
                if (!firstInFocusChain && item)
                    item.forceActiveFocus(Qt.TabFocusReason);
                event.accepted = true;
            }
            break;
        case Qt.Key_Down:
            if (!popup.visible) {
                let item = nextItemInFocusChain();
                if (!lastInFocusChain && item)
                    item.forceActiveFocus(Qt.TabFocusReason);
                event.accepted = true;
            }
            break;
        case Qt.Key_Return:
            if (popup.visible) {
                activated(highlightedIndex);
                popup.close();
            } else {
                popup.open();
            }
            event.accepted = true;
            break;
        }
    }

    Keys.onReleased: (event) => {
        if (event.key == Qt.Key_Return)
            event.accepted = true;
    }
}
