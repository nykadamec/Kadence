import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Material

import org.streetpea.chiaking

// The shell every full-screen dialog sits in: an ink background, a quiet header bar with the
// title on the left (the subtitle under it is the old header line), a back chip on the left
// and the dialog's own action button on the right. Only the drawing changed.
Item {
    id: dialog
    property alias header: headerLabel.text
    property alias title: titleLabel.text
    property alias buttonText: okButton.text
    property alias buttonEnabled: okButton.enabled
    property alias buttonVisible: okButton.visible
    property Item restoreFocusItem
    // embedded in the home shell (Kadence settings page): no own header bar,
    // closing goes back to the home page instead of popping the stack
    property bool embedded: false
    default property Item mainItem: null

    signal accepted()
    signal rejected()
    signal backRequested()

    function close() {
        if (embedded) {
            backRequested();
            return;
        }
        root.closeDialog();
    }

    Keys.onEscapePressed: close()

    Keys.onMenuPressed: {
        if (okButton.enabled)
            okButton.clicked()
    }

    StackView.onDeactivating: {
        restoreFocusItem = Window.window.activeFocusItem;
    }

    StackView.onActivated: {
        if (!restoreFocusItem) {
            let item = mainItem.nextItemInFocusChain();
            if (item)
                item.forceActiveFocus(Qt.TabFocusReason);
        } else {
            restoreFocusItem.forceActiveFocus(Qt.TabFocusReason);
            restoreFocusItem = null;
        }
    }

    onMainItemChanged: {
        if (mainItem) {
            mainItem.parent = contentItem;
            mainItem.anchors.fill = contentItem;
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.ink
    }

    ToolBar {
        id: toolBar
        visible: !dialog.embedded
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
        }
        height: dialog.embedded ? 0 : 80
        Material.elevation: 0
        background: Rectangle {
            color: Theme.ink2
            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: Theme.line2
            }
        }

        RowLayout {
            anchors {
                fill: parent
                leftMargin: 20
                rightMargin: 20
            }
            spacing: 16

            Button {
                id: backButton
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 44
                Layout.preferredHeight: 44
                flat: true
                text: "‹"
                font.pixelSize: 26
                focusPolicy: Qt.NoFocus
                Material.foreground: Theme.txt
                background: Rectangle {
                    radius: Theme.radiusField
                    color: backButton.hovered ? Theme.panel2 : "transparent"
                    border.width: 1
                    border.color: Theme.line
                }
                onClicked: {
                    dialog.rejected();
                    dialog.close();
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Label {
                    id: titleLabel
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    font.family: Theme.display
                    font.pixelSize: 24
                    font.weight: Font.Bold
                    font.letterSpacing: -0.4
                    color: Theme.txt
                }

                Label {
                    id: headerLabel
                    Layout.fillWidth: true
                    visible: text.length > 0
                    elide: Text.ElideRight
                    font.family: Theme.mono
                    font.pixelSize: 10
                    font.letterSpacing: 1.2
                    color: Theme.faint
                }
            }

            Button {
                id: okButton
                Layout.alignment: Qt.AlignVCenter
                flat: true
                padding: 10
                font.pixelSize: 16
                focusPolicy: Qt.NoFocus
                Material.foreground: Theme.txt
                icon.source: "qrc:/icons/options.svg";
                icon.width: 26
                icon.height: 26
                onClicked: dialog.accepted()
            }
        }
    }

    Item {
        id: contentItem
        anchors {
            top: toolBar.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
    }
}
