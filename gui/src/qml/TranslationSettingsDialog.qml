import QtCore
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Material

import org.streetpea.chiaking

import "controls" as C

// The in-stream translation controls, reached from the sliders button next to the language
// button in the Ctrl+O dock. Every value is bound straight to the settings, so a change takes
// effect during the stream without reconnecting.
DialogView {
    id: dialog
    property alias gridHeight: translationGrid.height
    title: qsTr("Screen Translation")
    header: qsTr("Reads the text on the screen while you play and draws the translation over it")
    buttonVisible: false

    Item {
        GridLayout {
            id: translationGrid
            anchors {
                top: parent.top
                horizontalCenter: parent.horizontalCenter
                topMargin: 20
            }
            columns: 3
            rowSpacing: 10
            columnSpacing: 20

            Label {
                Layout.columnSpan: 3
                Layout.maximumWidth: 760
                color: Theme.dim
                font.pixelSize: 15
                wrapMode: Text.Wrap
                text: qsTr("It always starts off: switch it on here, with the language button in the Ctrl+O menu, or with Alt+T during a stream. Currently available on macOS.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Screen Translation Enabled:")
            }

            C.CheckBox {
                firstInFocusChain: true
                checked: Chiaki.settings.translateEnabled
                onToggled: Chiaki.settings.translateEnabled = !Chiaki.settings.translateEnabled
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                text: qsTr("(Off) Never switches on by itself; every app start begins off.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Game Language:")
            }

            C.ComboBox {
                Layout.preferredWidth: 400
                model: [qsTr("Detect language")].concat(Theme.translationLanguages.map(language => language.name))
                currentIndex: {
                    const index = Theme.translationLanguageIndex(Chiaki.settings.translateSource);
                    return index < 0 ? 0 : index + 1;
                }
                onActivated: index => Chiaki.settings.translateSource = index === 0 ? "" : Theme.translationLanguages[index - 1].code
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                text: qsTr("(Detect language) The language of the game's text; Detect lets the reader decide.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Translate Into:")
            }

            C.ComboBox {
                Layout.preferredWidth: 400
                model: Theme.translationLanguages.map(language => language.name)
                currentIndex: Math.max(0, Theme.translationLanguageIndex(Chiaki.settings.translateTarget))
                onActivated: index => Chiaki.settings.translateTarget = Theme.translationLanguages[index].code
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                text: qsTr("(Czech)")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Read Text Every:")
            }

            C.Slider {
                lastInFocusChain: true
                Layout.preferredWidth: 300
                from: 100
                to: 2000
                stepSize: 50
                value: Chiaki.settings.translateInterval
                onMoved: Chiaki.settings.translateInterval = value
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                Layout.minimumWidth: 150
                color: Theme.dim
                font.pixelSize: 14
                text: Chiaki.settings.translateInterval + " ms"
            }

            Label {
                Layout.columnSpan: 3
                Layout.topMargin: 8
                Layout.maximumWidth: 760
                color: Theme.dim
                font.pixelSize: 14
                wrapMode: Text.Wrap
                text: {
                    const hint = qsTr("(350 ms) Shorter reacts faster, longer is gentler on the machine.");
                    const status = Chiaki.window.translation ? Chiaki.window.translation.status : "";
                    return status.length > 0 ? hint + " " + qsTr("Status: %1").arg(status) : hint;
                }
            }
        }
    }
}
