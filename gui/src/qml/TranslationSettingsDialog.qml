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
    // With the vision reader the picture is read by a model in the cloud instead of the
    // platform one; its endpoint, model and key only matter then.
    readonly property bool visionReader: Chiaki.settings.translateOcrEngine === "vision"

    // The dialog has more rows than a short window can show, so the content scrolls; the
    // grid keeps its own natural size and is only centred horizontally in the view.
    Flickable {
        id: translationFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: translationGrid.y + translationGrid.height + 24
        flickableDirection: Flickable.AutoFlickIfNeeded
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        ScrollBar.vertical: ScrollBar {
            policy: ScrollBar.AlwaysOn
            visible: translationFlick.contentHeight > translationFlick.height
        }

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
                text: qsTr("It always starts off: switch it on here, with the language button in the Ctrl+O menu, or with Alt+T during a stream. The system reader is macOS only; the vision reader works everywhere.")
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
                Layout.alignment: Qt.AlignRight
                text: qsTr("Translation Engine:")
            }

            C.ComboBox {
                Layout.preferredWidth: 400
                model: [qsTr("Online (free)"), qsTr("Offline model"), qsTr("LLM API")]
                currentIndex: Chiaki.settings.translateEngine === "local" ? 1 : (Chiaki.settings.translateEngine === "llm" ? 2 : 0)
                onActivated: index => Chiaki.settings.translateEngine = index === 1 ? "local" : (index === 2 ? "llm" : "google")
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                text: qsTr("(Online (free)) Offline needs a downloaded model; LLM uses your own endpoint and key.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Fall Back Online:")
                visible: Chiaki.settings.translateEngine !== "google"
            }

            C.CheckBox {
                checked: Chiaki.settings.translateFallback
                visible: Chiaki.settings.translateEngine !== "google"
                onToggled: Chiaki.settings.translateFallback = !Chiaki.settings.translateFallback
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                visible: Chiaki.settings.translateEngine !== "google"
                text: qsTr("When the chosen engine fails, use the free online translation instead.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Text Reader:")
            }

            C.ComboBox {
                Layout.preferredWidth: 400
                model: [qsTr("System (fast, local)"), qsTr("Vision model (cloud)")]
                currentIndex: dialog.visionReader ? 1 : 0
                onActivated: index => Chiaki.settings.translateOcrEngine = index === 1 ? "vision" : "system"
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                text: qsTr("System is Apple Vision: quick and local, macOS only. The vision model reads stylised game fonts better, needs a key and takes a second or two per read.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Vision Preset:")
                visible: dialog.visionReader
            }

            C.ComboBox {
                Layout.preferredWidth: 400
                visible: dialog.visionReader
                model: [qsTr("OpenRouter — Nemotron 3.5 Super VL (free)"), qsTr("OpenCode — Nemotron 3.5 Super VL (free)")]
                currentIndex: Chiaki.settings.translateOcrEndpoint.indexOf("opencode.ai") >= 0 ? 1 : 0
                onActivated: index => Chiaki.settings.applyTranslateOcrPreset(index === 1 ? "opencode" : "openrouter")
            }

            Item {
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                visible: dialog.visionReader
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Vision Model:")
                visible: dialog.visionReader
            }

            C.TextField {
                Layout.preferredWidth: 400
                visible: dialog.visionReader
                placeholderText: "nvidia/nemotron-3.5-super-vl:free"
                text: Chiaki.settings.translateOcrModel
                onEditingFinished: Chiaki.settings.translateOcrModel = text
            }

            Item {
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                visible: dialog.visionReader
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Vision Endpoint:")
                visible: dialog.visionReader
            }

            C.TextField {
                Layout.preferredWidth: 400
                visible: dialog.visionReader
                placeholderText: "https://openrouter.ai/api/v1/chat/completions"
                text: Chiaki.settings.translateOcrEndpoint
                onEditingFinished: Chiaki.settings.translateOcrEndpoint = text
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                visible: dialog.visionReader
                text: qsTr("OpenAI-compatible chat completions URL; a server on this machine works too.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Vision API Key:")
                visible: dialog.visionReader
            }

            C.TextField {
                Layout.preferredWidth: 400
                visible: dialog.visionReader
                echoMode: TextInput.Password
                text: Chiaki.settings.translateOcrApiKey
                onEditingFinished: Chiaki.settings.translateOcrApiKey = text
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                visible: dialog.visionReader
                text: qsTr("A free key from openrouter.ai/keys, kept only on this machine. The free tier allows about 20 reads a minute, so the reader spaces its reads out.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("LLM Endpoint:")
                visible: Chiaki.settings.translateEngine === "llm"
            }

            C.TextField {
                Layout.preferredWidth: 400
                visible: Chiaki.settings.translateEngine === "llm"
                text: Chiaki.settings.translateLlmEndpoint
                onEditingFinished: Chiaki.settings.translateLlmEndpoint = text
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                visible: Chiaki.settings.translateEngine === "llm"
                text: qsTr("OpenAI-compatible chat completions URL.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("LLM Model:")
                visible: Chiaki.settings.translateEngine === "llm"
            }

            C.TextField {
                Layout.preferredWidth: 400
                visible: Chiaki.settings.translateEngine === "llm"
                text: Chiaki.settings.translateLlmModel
                onEditingFinished: Chiaki.settings.translateLlmModel = text
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                visible: Chiaki.settings.translateEngine === "llm"
                text: qsTr("Model name sent to the endpoint, e.g. gpt-4o-mini.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("LLM API Key:")
                visible: Chiaki.settings.translateEngine === "llm"
            }

            C.TextField {
                Layout.preferredWidth: 400
                visible: Chiaki.settings.translateEngine === "llm"
                echoMode: TextInput.Password
                text: Chiaki.settings.translateLlmApiKey
                onEditingFinished: Chiaki.settings.translateLlmApiKey = text
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                visible: Chiaki.settings.translateEngine === "llm"
                text: qsTr("Stored only in this app's settings on this machine.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Glossary:")
                visible: Chiaki.settings.translateEngine === "llm"
            }

            C.TextField {
                Layout.preferredWidth: 400
                visible: Chiaki.settings.translateEngine === "llm"
                text: Chiaki.settings.translateGlossary
                onEditingFinished: Chiaki.settings.translateGlossary = text
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                visible: Chiaki.settings.translateEngine === "llm"
                text: qsTr("Names and terms the LLM should keep consistent.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Model Download URL:")
                visible: Chiaki.settings.translateEngine === "local"
            }

            C.TextField {
                Layout.preferredWidth: 400
                visible: Chiaki.settings.translateEngine === "local"
                text: Chiaki.settings.translateModelBaseUrl
                onEditingFinished: Chiaki.settings.translateModelBaseUrl = text
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                visible: Chiaki.settings.translateEngine === "local"
                text: qsTr("Leave empty for the built-in Xenova ONNX models (e.g. en-cs, about 110 MB), or set a base URL holding <pair>/ with the same files.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Offline Model:")
                visible: Chiaki.settings.translateEngine === "local"
            }

            Row {
                spacing: 8
                visible: Chiaki.settings.translateEngine === "local"

                C.Button {
                    text: qsTr("Download %1").arg(((Chiaki.settings.translateSource.length > 0 ? Chiaki.settings.translateSource : "en") + "-" + Chiaki.settings.translateTarget))
                    enabled: !(Chiaki.window.translation && Chiaki.window.translation.downloadingModel)
                    onClicked: {
                        if (Chiaki.window.translation)
                            Chiaki.window.translation.downloadModel((Chiaki.settings.translateSource.length > 0 ? Chiaki.settings.translateSource : "en") + "-" + Chiaki.settings.translateTarget);
                    }
                }

                C.Button {
                    text: qsTr("Cancel")
                    visible: Chiaki.window.translation && Chiaki.window.translation.downloadingModel
                    onClicked: {
                        if (Chiaki.window.translation)
                            Chiaki.window.translation.cancelModelDownload();
                    }
                }

                ProgressBar {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 160
                    visible: Chiaki.window.translation && Chiaki.window.translation.downloadingModel
                    value: Chiaki.window.translation && Chiaki.window.translation.modelDownloadProgress >= 0
                           ? Chiaki.window.translation.modelDownloadProgress / 100 : 0
                }
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                visible: Chiaki.settings.translateEngine === "local"
                text: qsTr("Installed: %1").arg(Chiaki.window.translation && Chiaki.window.translation.installedModels.length > 0
                    ? Chiaki.window.translation.installedModels.join(", ") : qsTr("none"))
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Read Area:")
            }

            C.ComboBox {
                Layout.preferredWidth: 400
                model: [qsTr("Full screen"), qsTr("Subtitles (bottom)"), qsTr("Top bar"), qsTr("Dialogue (centre)"), qsTr("Custom (drawn)")]
                currentIndex: {
                    const preset = Chiaki.settings.translateRegionPreset;
                    return preset === "bottom" ? 1 : preset === "top" ? 2 : preset === "center" ? 3 : preset === "custom" ? 4 : 0;
                }
                onActivated: index => {
                    Chiaki.settings.translateRegionPreset = ["full", "bottom", "top", "center", "custom"][index];
                    // Picking the drawn area only makes sense with a drawing to confirm,
                    // so it opens the editor straight away instead of changing nothing.
                    if (index === 4 && Chiaki.window.translation) {
                        dialog.close();
                        Chiaki.window.translation.regionEditing = true;
                    }
                }
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                text: qsTr("Only this part of the screen is read and translated.")
            }

            Label {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Custom Area:")
            }

            Row {
                spacing: 8

                C.Button {
                    text: qsTr("Draw on Stream")
                    onClicked: {
                        dialog.close();
                        if (Chiaki.window.translation)
                            Chiaki.window.translation.regionEditing = true;
                    }
                }

                C.Button {
                    text: qsTr("Reset Area")
                    onClicked: Chiaki.settings.resetTranslateRegion()
                }
            }

            Label {
                Layout.alignment: Qt.AlignLeft
                color: Theme.dim
                Layout.fillWidth: true
                Layout.maximumWidth: 440
                wrapMode: Text.Wrap
                font.pixelSize: 14
                text: qsTr("Now: X %1%, Y %2%, W %3%, H %4%")
                    .arg(Math.round(Chiaki.settings.translateRegionX * 100))
                    .arg(Math.round(Chiaki.settings.translateRegionY * 100))
                    .arg(Math.round(Chiaki.settings.translateRegionW * 100))
                    .arg(Math.round(Chiaki.settings.translateRegionH * 100))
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
