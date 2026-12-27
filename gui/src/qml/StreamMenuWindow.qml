import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Window

import org.streetpea.chiaking

// The stream menu as its own window, used when the picture is rendered on the separate menu
// path. It carries the same icon dock as the inline overlay.
Window {
    id: streamMenuWindow

    property bool open: false
    property bool closing: false

    signal closeRequested()
    signal displaySettingsRequested()
    signal translationSettingsRequested()
    signal placeboSettingsRequested()
    signal mainViewRequested()
    signal closeAnimationFinished()

    visible: (open || closing) && !(Chiaki.window && Chiaki.window.pictureInPicture)
    flags: Qt.Tool | Qt.FramelessWindowHint
    color: "transparent"
    modality: Qt.NonModal

    function focusInitialItem() {
        requestActivate();
        dock.focusFirst();
    }

    onVisibleChanged: {
        if (visible)
            focusTimer.restart();
    }

    onActiveChanged: {
        if (active && visible)
            focusTimer.restart();
    }

    Shortcut {
        sequence: StandardKey.Cancel
        onActivated: streamMenuWindow.closeRequested()
    }

    Shortcut {
        sequence: "Ctrl+O"
        onActivated: {
            if (streamMenuWindow.open)
                streamMenuWindow.closeRequested();
        }
    }

    Behavior on y {
        NumberAnimation {
            id: menuAnimation
            duration: 250
            onRunningChanged: {
                if (!running && !streamMenuWindow.open)
                    streamMenuWindow.closeAnimationFinished();
            }
        }
    }

    Timer {
        id: focusTimer
        interval: 0
        repeat: false
        onTriggered: {
            if (streamMenuWindow.visible)
                streamMenuWindow.focusInitialItem();
        }
    }

    FocusScope {
        anchors.fill: parent
        focus: true
        Keys.onMenuPressed: streamMenuWindow.closeRequested()

        // the same soft shade the inline menu draws, so the dock reads on any picture
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#00000000" }
                GradientStop { position: 1.0; color: Theme.shroud }
            }
        }

        Row {
            anchors {
                right: dock.right
                bottom: dock.top
                bottomMargin: 10
            }
            spacing: 10
            visible: Chiaki.session ? true : false

            Label {
                text: visible && Chiaki.session ? Chiaki.session.measuredBitrate.toFixed(1) + " Mbps" : ""
                color: Theme.txt
                font.pixelSize: 13
                font.bold: true
            }

            Label {
                text: visible && Chiaki.session
                    ? (((Chiaki.session && isFinite(Chiaki.session.averagePacketLoss)) ? Chiaki.session.averagePacketLoss : 0) * 100).toFixed(1) + "% " + qsTr("packet loss")
                    : ""
                color: Theme.dim
                font.pixelSize: 13
            }

            Label {
                visible: Chiaki.window.droppedFrames ? true : false
                text: visible ? Chiaki.window.droppedFrames + " " + qsTr("dropped") : ""
                color: Theme.bad
                font.pixelSize: 13
            }
        }

        StreamDock {
            id: dock
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 18
            menuOpen: streamMenuWindow.open
            onCloseRequested: streamMenuWindow.closeRequested()
            onDisplaySettingsRequested: streamMenuWindow.displaySettingsRequested()
            onTranslationSettingsRequested: streamMenuWindow.translationSettingsRequested()
            onPlaceboSettingsRequested: streamMenuWindow.placeboSettingsRequested()
            onEndStreamRequested: {
                if (Chiaki.session)
                    Chiaki.window.close();
                else
                    streamMenuWindow.mainViewRequested();
            }
        }
    }
}
