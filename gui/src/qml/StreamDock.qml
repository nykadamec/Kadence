pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Material

import org.streetpea.chiaking

// The stream menu: a compact, icon-only dock with every control that applies while a game
// is running. It is shared by the inline overlay (OpenGL) and the separate menu window
// (Vulkan), so both renderers show the same panel.
FocusScope {
    id: dock

    signal closeRequested()
    signal displaySettingsRequested()
    signal translationSettingsRequested()
    signal placeboSettingsRequested()
    signal endStreamRequested()

    // True while the menu holding the dock is open. The dock can be hidden by the menu
    // controller (Escape, menu button, closeRequested) without this item knowing, so the
    // popups — which live in their own overlay window — have to be closed explicitly then.
    property bool menuOpen: true

    function closePopups() {
        if (picturePopup.opened)
            picturePopup.close();
        if (volumePopup.opened)
            volumePopup.close();
    }

    onMenuOpenChanged: {
        if (!menuOpen)
            closePopups();
    }

    // Clean Daylight / Clean Dark tokens (see Theme.qml): white dock in light mode,
    // dark dock in dark mode, active prominent button = inverted primary
    readonly property color cCard: Theme.chip
    readonly property color cBorder: Theme.line
    readonly property color cButton: Theme.panel
    readonly property color cButtonHover: Theme.panel2
    readonly property color cAccent: Theme.accent
    readonly property color cAccentSoft: Theme.accentBlue
    readonly property color cDanger: Theme.bad
    readonly property color cText: Theme.txt
    readonly property color cOnAccent: Theme.accentText

    implicitWidth: card.implicitWidth
    implicitHeight: card.implicitHeight
    width: implicitWidth
    height: implicitHeight

    property Item firstButton: presetDefault

    function focusFirst() {
        firstButton.forceActiveFocus(Qt.TabFocusReason);
    }

    function rowOne() {
        return [presetDefault, presetHighQuality, presetSpatial, presetAdvanced, presetCustom,
                displayButton, translateButton, translateSettingsButton,
                rendererButton, fpsButton, compareButton, sharpenButton, enhanceButton, pictureButton, renderResButton];
    }

    function rowTwo() {
        return [volumeButton, micButton, zoomButton, stretchButton,
                fgButton, targetButton, motionButton, hudButton, dipButton, lock30Button, testButton,
                autoScaleButton, superResButton, latencyButton,
                pipButton, endStreamButton];
    }

    function allButtons() {
        return rowOne().concat(rowTwo()).filter(b => b.visible && b.enabled);
    }

    function moveHorizontal(delta) {
        const list = allButtons();
        if (list.length === 0)
            return;
        let index = list.findIndex(b => b.activeFocus);
        index = index < 0 ? 0 : (index + delta + list.length) % list.length;
        list[index].forceActiveFocus(Qt.TabFocusReason);
    }

    function moveVertical(delta) {
        const current = allButtons().find(b => b.activeFocus);
        if (!current) {
            focusFirst();
            return;
        }
        const targetRow = (delta < 0 ? rowOne() : rowTwo()).filter(b => b.visible && b.enabled);
        if (targetRow.length === 0)
            return;
        const currentRow = (current.rowIndex === 0 ? rowOne() : rowTwo()).filter(b => b.visible && b.enabled);
        const index = Math.max(0, currentRow.indexOf(current));
        targetRow[Math.min(index, targetRow.length - 1)].forceActiveFocus(Qt.TabFocusReason);
    }

    // left/right nudge an adjustable control (volume, zoom) instead of moving the focus
    function adjustFocused(delta) {
        const current = allButtons().find(b => b.activeFocus);
        if (!current || !current.adjustable)
            return false;
        current.adjust(delta);
        return true;
    }

    Keys.onLeftPressed: (event) => {
        if (!dock.adjustFocused(-1))
            dock.moveHorizontal(-1);
        event.accepted = true;
    }
    Keys.onRightPressed: (event) => {
        if (!dock.adjustFocused(1))
            dock.moveHorizontal(1);
        event.accepted = true;
    }
    Keys.onUpPressed: (event) => {
        dock.moveVertical(-1);
        event.accepted = true;
    }
    Keys.onDownPressed: (event) => {
        dock.moveVertical(1);
        event.accepted = true;
    }
    Keys.onEscapePressed: (event) => {
        dock.closeRequested();
        event.accepted = true;
    }

    // ------------------------------------------------------------------ buttons
    component DockButton: AbstractButton {
        id: btn

        property string tip: ""
        property string iconSource: ""
        property string badge: ""
        property bool prominent: false
        property bool danger: false
        property bool adjustable: false
        property bool active: false
        property int rowIndex: 0
        signal adjust(int delta)

        function activate() {
            btn.clicked();
        }

        implicitWidth: 36
        implicitHeight: 36
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        activeFocusOnTab: true

        readonly property color iconColor: btn.danger ? "#FFFFFF"
            : (btn.active && btn.prominent) ? dock.cOnAccent
            : btn.active ? dock.cAccentSoft
            : dock.cText

        Accessible.name: tip

        background: Rectangle {
            radius: 9
            color: btn.danger
                ? (btn.down ? Theme.bad : btn.hovered ? Theme.bad : Theme.bad)
                : (btn.active && btn.prominent)
                    ? (btn.down ? Theme.accentPressed : btn.hovered ? Theme.accentHover : dock.cAccent)
                    : (btn.down ? Theme.panel2 : btn.hovered ? dock.cButtonHover : dock.cButton)
            border.width: 1
            border.color: btn.activeFocus ? dock.cAccent
                : (btn.active && btn.prominent) ? Theme.accentHover
                : btn.active ? Theme.line
                : btn.danger ? Theme.line : Theme.line
        }

        contentItem: Item {
            implicitWidth: 36
            implicitHeight: 36

            Image {
                id: iconImage
                anchors.centerIn: parent
                anchors.verticalCenterOffset: btn.badge.length > 0 ? -4 : 0
                width: 18
                height: 18
                source: btn.iconSource
                sourceSize: Qt.size(48, 48)
                fillMode: Image.PreserveAspectFit
                smooth: true
                visible: false
            }

            MultiEffect {
                anchors.fill: iconImage
                source: iconImage
                colorization: 1.0
                colorizationColor: btn.iconColor
                opacity: btn.enabled ? 1.0 : 0.35
                visible: iconImage.status === Image.Ready
            }

            Label {
                id: badgeLabel
                visible: btn.badge.length > 0
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 1
                text: btn.badge
                color: btn.danger ? dock.cDanger : dock.cAccentSoft
                font.pixelSize: 8
                font.bold: true
            }
        }

        ToolTip {
            visible: btn.hovered && btn.tip.length > 0
            text: btn.tip
            delay: 350
            timeout: -1
            x: Math.round((btn.width - width) / 2)
            y: -height - 8
            padding: 8
            background: Rectangle {
                color: Theme.panel
                radius: 7
                border.width: 1
                border.color: dock.cBorder
            }
            contentItem: Label {
                text: btn.tip
                color: dock.cText
                font.pixelSize: 12
            }
        }

        WheelHandler {
            onWheel: (event) => {
                if (!btn.adjustable)
                    return;
                btn.adjust(event.angleDelta.y > 0 ? 1 : -1);
                event.accepted = true;
            }
        }

        Keys.onReturnPressed: btn.activate()
        Keys.onEnterPressed: btn.activate()
    }

    component DockDivider: Rectangle {
        Layout.alignment: Qt.AlignVCenter
        Layout.leftMargin: 8
        Layout.rightMargin: 8
        implicitWidth: 1
        implicitHeight: 24
        color: dock.cBorder
    }

    // ------------------------------------------------------------------ card
    Rectangle {
        id: card
        anchors.centerIn: parent
        implicitWidth: content.implicitWidth + 28
        implicitHeight: content.implicitHeight + 26
        radius: 18
        color: dock.cCard
        border.width: 1
        border.color: dock.cBorder

        ColumnLayout {
            id: content
            anchors.centerIn: parent
            spacing: 10

            // picture quality and analysis
            RowLayout {
                spacing: 0

                RowLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 10

                    DockButton {
                        id: presetDefault
                        iconSource: "qrc:/icons/dock/monitor.svg"
                        tip: qsTr("Default preset")
                        prominent: true
                        active: Chiaki.window.videoPreset == ChiakiWindow.VideoPreset.Default
                        onClicked: {
                            Chiaki.window.videoPreset = ChiakiWindow.VideoPreset.Default;
                            Chiaki.settings.videoPreset = ChiakiWindow.VideoPreset.Default;
                        }
                    }

                    DockButton {
                        id: presetHighQuality
                        iconSource: "qrc:/icons/dock/star.svg"
                        tip: qsTr("High Quality preset")
                        prominent: true
                        active: Chiaki.window.videoPreset == ChiakiWindow.VideoPreset.HighQuality
                        onClicked: {
                            Chiaki.window.videoPreset = ChiakiWindow.VideoPreset.HighQuality;
                            Chiaki.settings.videoPreset = ChiakiWindow.VideoPreset.HighQuality;
                        }
                    }

                    DockButton {
                        id: presetSpatial
                        iconSource: "qrc:/icons/dock/layers.svg"
                        tip: qsTr("HQ + Spatial preset")
                        prominent: true
                        active: Chiaki.window.videoPreset == ChiakiWindow.VideoPreset.HighQualitySpatial
                        onClicked: {
                            Chiaki.window.videoPreset = ChiakiWindow.VideoPreset.HighQualitySpatial;
                            Chiaki.settings.videoPreset = ChiakiWindow.VideoPreset.HighQualitySpatial;
                        }
                    }

                    DockButton {
                        id: presetAdvanced
                        iconSource: "qrc:/icons/dock/gem.svg"
                        tip: qsTr("HQ + Adv Spatial preset")
                        prominent: true
                        active: Chiaki.window.videoPreset == ChiakiWindow.VideoPreset.HighQualityAdvancedSpatial
                        onClicked: {
                            Chiaki.window.videoPreset = ChiakiWindow.VideoPreset.HighQualityAdvancedSpatial;
                            Chiaki.settings.videoPreset = ChiakiWindow.VideoPreset.HighQualityAdvancedSpatial;
                        }
                    }

                    DockButton {
                        id: presetCustom
                        iconSource: "qrc:/icons/dock/sliders-horizontal.svg"
                        tip: qsTr("Custom preset")
                        prominent: true
                        active: Chiaki.window.videoPreset == ChiakiWindow.VideoPreset.Custom
                        onClicked: {
                            Chiaki.window.videoPreset = ChiakiWindow.VideoPreset.Custom;
                            Chiaki.settings.videoPreset = ChiakiWindow.VideoPreset.Custom;
                        }
                    }
                }

                DockDivider {}

                RowLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 10

                    DockButton {
                        id: displayButton
                        iconSource: "qrc:/icons/dock/monitor-cog.svg"
                        tip: qsTr("Display settings")
                        onClicked: dock.displaySettingsRequested()
                    }

                    // Screen translation: click switches it on and off (Alt+T does the same),
                    // the sliders next to it open the language and timing controls.
                    DockButton {
                        id: translateButton
                        iconSource: "qrc:/icons/dock/languages.svg"
                        readonly property bool supported: Chiaki.window.translation
                            && Chiaki.window.translation.available
                        readonly property string sourceName: Chiaki.settings.translateSource.length > 0
                            ? Theme.translationLanguageName(Chiaki.settings.translateSource)
                            : qsTr("Detect")
                        tip: !supported
                            ? qsTr("Screen translation: pick a Text Reader in the translation settings")
                            : Chiaki.settings.translateEnabled
                                ? qsTr("Screen translation: On (%1 → %2) — Alt+T").arg(sourceName).arg(Theme.translationLanguageName(Chiaki.settings.translateTarget))
                                : qsTr("Screen translation: Off — Alt+T")
                        active: Chiaki.settings.translateEnabled
                        badge: Chiaki.settings.translateEnabled ? Chiaki.settings.translateTarget.toUpperCase() : ""
                        enabled: supported
                        onClicked: {
                            Chiaki.settings.translateEnabled = !Chiaki.settings.translateEnabled;
                            Chiaki.window.requestOverlayUpdate();
                        }
                    }

                    DockButton {
                        id: translateSettingsButton
                        iconSource: "qrc:/icons/dock/sliders-horizontal.svg"
                        tip: qsTr("Translation settings")
                        active: Chiaki.settings.translateEnabled
                        enabled: translateButton.supported
                        onClicked: dock.translationSettingsRequested()
                    }

                    DockButton {
                        id: rendererButton
                        iconSource: "qrc:/icons/dock/wrench.svg"
                        tip: qsTr("Renderer settings (Custom preset)")
                        visible: Chiaki.window.videoPreset == ChiakiWindow.VideoPreset.Custom
                        onClicked: dock.placeboSettingsRequested()
                    }
                }

                DockDivider {}

                RowLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 10

                    DockButton {
                        id: fpsButton
                        iconSource: "qrc:/icons/dock/activity.svg"
                        tip: qsTr("FPS counter: %1").arg(Chiaki.settings.showFpsCounter ? qsTr("On") : qsTr("Off"))
                        active: Chiaki.settings.showFpsCounter
                        onClicked: Chiaki.settings.showFpsCounter = !Chiaki.settings.showFpsCounter
                    }

                    DockButton {
                        id: compareButton
                        iconSource: "qrc:/icons/dock/columns-2.svg"
                        tip: qsTr("30 / 60 comparison: %1").arg(Chiaki.settings.frameGenCompare ? qsTr("On") : qsTr("Off"))
                        active: Chiaki.settings.frameGenCompare
                        onClicked: Chiaki.settings.frameGenCompare = !Chiaki.settings.frameGenCompare
                    }

                    DockButton {
                        id: sharpenButton
                        iconSource: "qrc:/icons/dock/focus.svg"
                        readonly property int level: Math.max(0, Math.min(3, Chiaki.settings.sharpening))
                        tip: qsTr("Sharpening: %1").arg([qsTr("Off"), qsTr("Low"), qsTr("Medium"), qsTr("High")][level])
                        active: level > 0
                        badge: level > 0 ? ["", "L", "M", "H"][level] : ""
                        onClicked: Chiaki.settings.sharpening = (level + 1) % 4
                    }

                    DockButton {
                        id: enhanceButton
                        iconSource: "qrc:/icons/dock/wand-sparkles.svg"
                        readonly property int mode: Math.max(0, Math.min(4, Chiaki.settings.pictureEnhanceMode))
                        tip: qsTr("Enhance: %1").arg([qsTr("Off"), qsTr("Adaptive"), qsTr("AMD CAS"), qsTr("Cinema"), qsTr("Ultra Crisp")][mode])
                        active: mode > 0
                        badge: mode > 0 ? String(mode) : ""
                        onClicked: Chiaki.settings.pictureEnhanceMode = (mode + 1) % 5
                    }

                    DockButton {
                        id: pictureButton
                        iconSource: "qrc:/icons/dock/contrast.svg"
                        readonly property bool adjusted: Chiaki.settings.vibranceLevel > 0
                            || Math.abs(Chiaki.settings.imageBrightness) > 0.001
                            || Math.abs(Chiaki.settings.imageContrast - 1) > 0.001
                            || Math.abs(Chiaki.settings.imageSaturation - 1) > 0.001
                            || Math.abs(Chiaki.settings.imageGamma - 1) > 0.001
                        tip: qsTr("Picture adjustments — vibrance, brightness, contrast, saturation, gamma")
                        active: adjusted
                        onClicked: {
                            if (picturePopup.opened)
                                picturePopup.close();
                            else
                                picturePopup.open();
                        }
                    }

                    DockButton {
                        id: renderResButton
                        iconSource: "qrc:/icons/dock/monitor.svg"
                        readonly property var caps: [0, 1920, 1600, 1280]
                        readonly property int cap: Chiaki.settings.renderMaxDimension
                        tip: qsTr("Stream render resolution: %1 — click to lower for more FPS").arg(cap > 0 ? qsTr("max %1 px").arg(cap) : qsTr("Full Retina"))
                        active: cap > 0
                        badge: cap > 0 ? String(cap) : ""
                        onClicked: {
                            const i = caps.indexOf(cap);
                            Chiaki.settings.renderMaxDimension = caps[(i + 1) % caps.length];
                        }
                    }
                }
            }

            // sound, picture and session
            RowLayout {
                spacing: 0

                RowLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 10

                    DockButton {
                        id: volumeButton
                        iconSource: "qrc:/icons/dock/volume-2.svg"
                        readonly property int percent: Math.round((Chiaki.settings.audioVolume / 128.0) * 100)
                        tip: qsTr("Volume: %1% — scroll or ←/→ to change").arg(percent)
                        badge: String(percent)
                        adjustable: true
                        rowIndex: 1
                        onAdjust: (delta) => Chiaki.settings.audioVolume = Math.max(0, Math.min(128, Chiaki.settings.audioVolume + delta * 4))
                        onClicked: {
                            if (volumePopup.opened)
                                volumePopup.close();
                            else
                                volumePopup.open();
                        }
                    }

                    DockButton {
                        id: micButton
                        iconSource: "qrc:/icons/dock/mic.svg"
                        tip: qsTr("Microphone: %1").arg(Chiaki.session && !Chiaki.session.muted ? qsTr("On") : qsTr("Off"))
                        enabled: Chiaki.session && Chiaki.session.connected
                        active: Chiaki.session && !Chiaki.session.muted
                        rowIndex: 1
                        onClicked: Chiaki.session.muted = !Chiaki.session.muted
                    }

                    DockButton {
                        id: zoomButton
                        iconSource: "qrc:/icons/dock/zoom-in.svg"
                        readonly property bool zoomed: Chiaki.window.videoMode == ChiakiWindow.VideoMode.Zoom
                        tip: zoomed
                            ? qsTr("Zoom: On — scroll or ←/→ to change the factor")
                            : qsTr("Zoom: Off — click to fill the screen")
                        active: zoomed
                        badge: zoomed ? (Chiaki.window.ZoomFactor === -1 ? qsTr("Bars") : (Chiaki.window.ZoomFactor + 1).toFixed(1)) : ""
                        adjustable: zoomed
                        rowIndex: 1
                        onAdjust: (delta) => {
                            const next = Math.max(-1, Math.min(4, Chiaki.window.ZoomFactor + delta * 0.05));
                            Chiaki.window.ZoomFactor = next;
                            Chiaki.settings.sZoomFactor = next;
                        }
                        onClicked: Chiaki.window.videoMode = Chiaki.window.videoMode == ChiakiWindow.VideoMode.Zoom
                            ? ChiakiWindow.VideoMode.Normal : ChiakiWindow.VideoMode.Zoom
                    }

                    DockButton {
                        id: stretchButton
                        iconSource: "qrc:/icons/dock/move-horizontal.svg"
                        tip: qsTr("Stretch to fill: %1").arg(Chiaki.window.videoMode == ChiakiWindow.VideoMode.Stretch ? qsTr("On") : qsTr("Off"))
                        active: Chiaki.window.videoMode == ChiakiWindow.VideoMode.Stretch
                        rowIndex: 1
                        onClicked: Chiaki.window.videoMode = Chiaki.window.videoMode == ChiakiWindow.VideoMode.Stretch
                            ? ChiakiWindow.VideoMode.Normal : ChiakiWindow.VideoMode.Stretch
                    }
                }

                DockDivider {}

                RowLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 10

                    DockButton {
                        id: fgButton
                        iconSource: "qrc:/icons/dock/zap.svg"
                        tip: qsTr("Frame generation: %1").arg(Chiaki.settings.frameGenEnabled ? qsTr("On") : qsTr("Off"))
                        active: Chiaki.settings.frameGenEnabled
                        rowIndex: 1
                        onClicked: Chiaki.settings.frameGenEnabled = !Chiaki.settings.frameGenEnabled
                    }

                    DockButton {
                        id: targetButton
                        iconSource: "qrc:/icons/dock/gauge.svg"
                        // A4: 0 follows the monitor; the toggle walks Auto -> 60 -> 120 -> Auto.
                        readonly property bool isAuto: Chiaki.settings.frameGenTargetFpsRaw === 0
                        tip: isAuto
                            ? qsTr("Target: follows the monitor — click for 60 FPS")
                            : qsTr("Target: %1 FPS — click to switch").arg(Chiaki.settings.frameGenTargetFps)
                        badge: isAuto ? qsTr("Auto") : String(Chiaki.settings.frameGenTargetFps)
                        rowIndex: 1
                        onClicked: {
                            const raw = Chiaki.settings.frameGenTargetFpsRaw;
                            Chiaki.settings.frameGenTargetFpsRaw = raw === 0 ? 60 : (raw === 60 ? 120 : 0);
                        }
                    }

                    DockButton {
                        id: motionButton
                        iconSource: "qrc:/icons/dock/waves.svg"
                        readonly property int mode: Math.max(0, Math.min(4, Chiaki.settings.frameGenFlowDivisor))
                        tip: qsTr("Motion: %1").arg([qsTr("Auto"), qsTr("High"), qsTr("Balanced"), qsTr("Performance"), qsTr("Fast")][mode])
                        active: mode > 0
                        rowIndex: 1
                        onClicked: Chiaki.settings.frameGenFlowDivisor = (mode + 1) % 5
                    }

                    DockButton {
                        id: hudButton
                        iconSource: "qrc:/icons/dock/type.svg"
                        tip: qsTr("HUD protection: %1").arg(Chiaki.settings.frameGenProtectStatic ? qsTr("Steady") : qsTr("Off"))
                        active: Chiaki.settings.frameGenProtectStatic
                        rowIndex: 1
                        onClicked: Chiaki.settings.frameGenProtectStatic = !Chiaki.settings.frameGenProtectStatic
                    }

                    DockButton {
                        id: dipButton
                        iconSource: "qrc:/icons/dock/activity.svg"
                        tip: qsTr("Smooth frame rate dips: %1").arg(Chiaki.settings.frameGenDipSmoothing ? qsTr("On") : qsTr("Off"))
                        active: Chiaki.settings.frameGenDipSmoothing
                        rowIndex: 1
                        onClicked: Chiaki.settings.frameGenDipSmoothing = !Chiaki.settings.frameGenDipSmoothing
                    }

                    DockButton {
                        id: lock30Button
                        iconSource: "qrc:/icons/dock/focus.svg"
                        tip: qsTr("Game is locked at 30 FPS: %1").arg(Chiaki.settings.frameGenForce30Fps ? qsTr("On") : qsTr("Automatic"))
                        active: Chiaki.settings.frameGenForce30Fps
                        rowIndex: 1
                        onClicked: Chiaki.settings.frameGenForce30Fps = !Chiaki.settings.frameGenForce30Fps
                    }

                    DockButton {
                        id: testButton
                        iconSource: "qrc:/icons/dock/gem.svg"
                        tip: qsTr("Frame generation test (60 FPS game): %1").arg(Chiaki.settings.frameGenTestMode ? qsTr("On") : qsTr("Off"))
                        active: Chiaki.settings.frameGenTestMode
                        rowIndex: 1
                        onClicked: Chiaki.settings.frameGenTestMode = !Chiaki.settings.frameGenTestMode
                    }

                    DockButton {
                        id: autoScaleButton
                        iconSource: "qrc:/icons/dock/maximize-2.svg"
                        tip: qsTr("Auto-scale: %1").arg(Chiaki.settings.frameGenAutoScale ? qsTr("On") : qsTr("Off"))
                        active: Chiaki.settings.frameGenAutoScale
                        rowIndex: 1
                        onClicked: Chiaki.settings.frameGenAutoScale = !Chiaki.settings.frameGenAutoScale
                    }

                    DockButton {
                        id: superResButton
                        iconSource: "qrc:/icons/dock/expand.svg"
                        readonly property int mode: Math.max(0, Math.min(4, Chiaki.settings.superResolution))
                        tip: qsTr("Super resolution: %1").arg([qsTr("Off"), qsTr("Auto"), qsTr("1080p"), qsTr("1440p"), qsTr("4K")][mode])
                        badge: ["", qsTr("Auto"), qsTr("FHD"), qsTr("QHD"), qsTr("4K")][mode]
                        active: mode > 0
                        rowIndex: 1
                        onClicked: Chiaki.settings.superResolution = (mode + 1) % 5
                    }
                }

                DockDivider {}

                DockButton {
                    id: latencyButton
                    Layout.alignment: Qt.AlignVCenter
                    iconSource: "qrc:/icons/dock/monitor-cog.svg"
                    tip: qsTr("Measure latency for five seconds")
                    rowIndex: 1
                    onClicked: {
                        if (typeof Chiaki !== "undefined")
                            Chiaki.startLatencyTest();
                    }
                }

                DockDivider {}

                DockButton {
                    id: pipButton
                    Layout.alignment: Qt.AlignVCenter
                    iconSource: "qrc:/icons/dock/picture-in-picture.svg"
                    tip: qsTr("Picture-in-picture")
                    active: Chiaki.window.pictureInPicture
                    rowIndex: 1
                    onClicked: Chiaki.window.enterPictureInPicture()
                }

                DockDivider {}

                DockButton {
                    id: endStreamButton
                    Layout.alignment: Qt.AlignVCenter
                    iconSource: "qrc:/icons/dock/phone-off.svg"
                    tip: qsTr("End stream")
                    danger: true
                    rowIndex: 1
                    onClicked: dock.endStreamRequested()
                }
            }
        }
    }

    // Volume slider: clicking the speaker opens it, and the same value is behind the badge.
    Popup {
        id: volumePopup
        parent: volumeButton
        x: Math.round((volumeButton.width - width) / 2)
        y: -height - 12
        width: 230
        padding: 14
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent

        background: Rectangle {
            color: Theme.panel
            radius: 12
            border.width: 1
            border.color: dock.cBorder
        }

        contentItem: ColumnLayout {
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                Label {
                    Layout.fillWidth: true
                    text: qsTr("Volume")
                    color: dock.cText
                    font.pixelSize: 13
                    font.bold: true
                }
                Label {
                    text: Math.round((volumeSlider.value / 128.0) * 100) + "%"
                    color: dock.cAccentSoft
                    font.pixelSize: 13
                    font.bold: true
                }
            }

            Slider {
                id: volumeSlider
                Layout.fillWidth: true
                from: 0
                to: 128
                stepSize: 1
                value: Chiaki.settings.audioVolume
                onMoved: Chiaki.settings.audioVolume = value
            }
        }
    }

    // Picture adjustments: vibrance, brightness, contrast, saturation and gamma, applied live to
    // the stream on every preset. Opens from the contrast icon in the dock; Reset returns to neutral.
    Popup {
        id: picturePopup
        parent: pictureButton
        x: Math.round((pictureButton.width - width) / 2)
        y: -height - 12
        width: 320
        padding: 14
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent

        background: Rectangle {
            color: Theme.panel
            radius: 12
            border.width: 1
            border.color: dock.cBorder
        }

        contentItem: ColumnLayout {
            spacing: 9

            RowLayout {
                Layout.fillWidth: true
                Label {
                    Layout.fillWidth: true
                    text: qsTr("Picture")
                    color: dock.cText
                    font.pixelSize: 13
                    font.bold: true
                }
                Label {
                    text: qsTr("Reset")
                    color: dock.cAccentSoft
                    font.pixelSize: 12
                    font.bold: true
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Chiaki.settings.vibranceLevel = 0
                            Chiaki.settings.imageBrightness = 0
                            Chiaki.settings.imageContrast = 1
                            Chiaki.settings.imageSaturation = 1
                            Chiaki.settings.imageGamma = 1
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Label {
                    Layout.preferredWidth: 72
                    text: qsTr("Vibrance")
                    color: dock.cText
                    font.pixelSize: 12
                }
                Slider {
                    id: pictureVibranceSlider
                    Layout.fillWidth: true
                    from: 0
                    to: 2
                    stepSize: 1
                    value: Chiaki.settings.vibranceLevel
                    onMoved: Chiaki.settings.vibranceLevel = value
                }
                Label {
                    Layout.preferredWidth: 46
                    horizontalAlignment: Text.AlignRight
                    text: [qsTr("Off"), qsTr("Subtle"), qsTr("Vivid")][Math.round(pictureVibranceSlider.value)]
                    color: dock.cAccentSoft
                    font.pixelSize: 11
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Label {
                    Layout.preferredWidth: 72
                    text: qsTr("Brightness")
                    color: dock.cText
                    font.pixelSize: 12
                }
                Slider {
                    id: pictureBrightnessSlider
                    Layout.fillWidth: true
                    from: -1.0
                    to: 1.0
                    stepSize: 0.01
                    value: Chiaki.settings.imageBrightness
                    onMoved: Chiaki.settings.imageBrightness = value
                }
                Label {
                    Layout.preferredWidth: 46
                    horizontalAlignment: Text.AlignRight
                    text: pictureBrightnessSlider.value.toFixed(2)
                    color: dock.cAccentSoft
                    font.pixelSize: 11
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Label {
                    Layout.preferredWidth: 72
                    text: qsTr("Contrast")
                    color: dock.cText
                    font.pixelSize: 12
                }
                Slider {
                    id: pictureContrastSlider
                    Layout.fillWidth: true
                    from: 0.0
                    to: 2.0
                    stepSize: 0.01
                    value: Chiaki.settings.imageContrast
                    onMoved: Chiaki.settings.imageContrast = value
                }
                Label {
                    Layout.preferredWidth: 46
                    horizontalAlignment: Text.AlignRight
                    text: pictureContrastSlider.value.toFixed(2)
                    color: dock.cAccentSoft
                    font.pixelSize: 11
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Label {
                    Layout.preferredWidth: 72
                    text: qsTr("Saturation")
                    color: dock.cText
                    font.pixelSize: 12
                }
                Slider {
                    id: pictureSaturationSlider
                    Layout.fillWidth: true
                    from: 0.0
                    to: 2.0
                    stepSize: 0.01
                    value: Chiaki.settings.imageSaturation
                    onMoved: Chiaki.settings.imageSaturation = value
                }
                Label {
                    Layout.preferredWidth: 46
                    horizontalAlignment: Text.AlignRight
                    text: pictureSaturationSlider.value.toFixed(2)
                    color: dock.cAccentSoft
                    font.pixelSize: 11
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Label {
                    Layout.preferredWidth: 72
                    text: qsTr("Gamma")
                    color: dock.cText
                    font.pixelSize: 12
                }
                Slider {
                    id: pictureGammaSlider
                    Layout.fillWidth: true
                    from: 0.5
                    to: 2.0
                    stepSize: 0.01
                    value: Chiaki.settings.imageGamma
                    onMoved: Chiaki.settings.imageGamma = value
                }
                Label {
                    Layout.preferredWidth: 46
                    horizontalAlignment: Text.AlignRight
                    text: pictureGammaSlider.value.toFixed(2)
                    color: dock.cAccentSoft
                    font.pixelSize: 11
                }
            }
        }
    }
}
