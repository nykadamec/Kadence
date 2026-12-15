import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import org.streetpea.chiaking

// One row of a Kadence settings card: the title and an optional short note on the
// left, the control pinned to the right edge, a hairline above. This is the layout
// used by the Frame generation card, shared by every settings category.
//
//     C.SettingRow {
//         title: qsTr("Window type")
//         note: qsTr("How the stream window opens.")
//         control: C.ComboBox { ... }
//     }
Item {
    id: row
    property string title
    property string note: ""
    property Item control: null
    // the control sits this far from the right edge (room for a value label that a
    // slider draws after itself)
    property int trailingSpace: 0
    property bool divider: true
    property bool dimmed: false

    Layout.fillWidth: true
    implicitHeight: Math.max(52, left.implicitHeight + 10,
                             control && control.visible ? control.implicitHeight + 10 : 0)

    Rectangle {
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 1
        color: Theme.line
        visible: row.divider
    }

    ColumnLayout {
        id: left
        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
        width: Math.max(120, row.width - slot.width - row.trailingSpace - 28)
        spacing: 3

        Label {
            Layout.fillWidth: true
            text: row.title
            color: row.dimmed ? Theme.dim : Theme.txt
            font.family: Theme.body
            font.pixelSize: 16
            font.weight: Font.DemiBold
            elide: Text.ElideRight
        }

        Label {
            Layout.fillWidth: true
            visible: row.note.length > 0
            text: row.note
            color: Theme.dim
            font.family: Theme.body
            font.pixelSize: 13
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }
    }

    Row {
        id: slot
        anchors {
            right: parent.right
            rightMargin: row.trailingSpace
            verticalCenter: parent.verticalCenter
        }
        spacing: 10
    }

    onControlChanged: placeControl()
    Component.onCompleted: placeControl()

    function placeControl() {
        if (control && control.parent !== slot)
            control.parent = slot;
    }
}
