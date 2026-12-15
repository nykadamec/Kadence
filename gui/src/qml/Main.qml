import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Material

import org.streetpea.chiaking

Item {
    id: root
    property list<Item> restoreFocusItems
    property bool initialAsk: false
    // the newer release last offered in this run, so it is offered only once
    property string updateOfferedVersion: ""
    // the Robz Community notice was offered in this run (the home screen is made anew after a game)
    property bool communityOffered: false
    readonly property bool preferSeparateStreamSettingsWindows: Chiaki.window.runtimeRendererBackend === 1 && Chiaki.session
    property bool useSeparateStreamSettingsWindows: false
    // custom titlebar (frameless window): shown whenever no stream is running
    readonly property bool isMacOS: Qt.platform.os === "osx" || Qt.platform.os === "macos"
    readonly property bool showTitleBar: !Chiaki.session && !Chiaki.window.windowFullscreen
    // matches the native macOS titlebar height, so content is not pushed down twice
    readonly property int titleBarHeight: 28

    // A few settings (renderer backend, frame delivery, vertical sync on OpenGL) only take
    // effect in a fresh start. Changing one does not restart the application on the spot any
    // more - whoever is in the settings is still busy there. Instead the change is noted
    // here, the restart is offered on leaving the settings, and no stream starts on the old
    // values in between.
    property int startRendererBackend: 0
    property bool startDirectFrameMapping: true
    property bool startVSync: false
    readonly property bool restartPending: Chiaki.settings.rendererBackend !== startRendererBackend
        || Chiaki.settings.directFrameMapping !== startDirectFrameMapping
        || (Chiaki.window.runtimeRendererBackend === 1 && Chiaki.settings.vSyncEnabled !== startVSync)
    readonly property bool quickOverlayVisible:
        backgroundPane.visible ||
        stack.depth !== 1 ||
        stack.busy ||
        !stack.currentItem ||
        stack.currentItem.hasVisibleStreamOverlay === undefined ||
        stack.currentItem.hasVisibleStreamOverlay ||
        placeboSettingsRect.visible ||
        displaySettingsRect.visible ||
        translationSettingsRect.visible ||
        colorMappingSettingsRect.visible ||
        errorToastRect.opacity > 0.0 ||
        infoDialog.visible ||
        confirmDialog.visible ||
        remindDialog.visible
    onQuickOverlayVisibleChanged: if (Chiaki.window) Chiaki.window.setQuickOverlayVisible(quickOverlayVisible)

    function askRestart() {
        showConfirmDialog(qsTr("Restart needed"),
            qsTr("The settings you changed take effect after Kadence restarts.\nRestart now?"),
            () => {
                if (Chiaki.settings.restartApplication())
                    Qt.quit();
            });
    }

    Material.theme: Theme.dark ? Material.Dark : Material.Light
    Material.background: Theme.ink
    Material.foreground: Theme.txt
    Material.accent: Theme.accent

    function controllerButton(name) {
        let type = "deck";
        for (let i = 0; i < Chiaki.controllers.length; ++i) {
            if (Chiaki.controllers[i].playStation) {
                type = "ps";
                break;
            }
        }
        return "image://svg/button-%1#%2".arg(type).arg(name);
    }
    function grabInput(item) {
        Chiaki.window.grabInput();
        restoreFocusItems.push(Window.window.activeFocusItem);
        if (item)
            item.forceActiveFocus(Qt.TabFocusReason);
    }

    function releaseInput() {
        Chiaki.window.releaseInput();
        let item = restoreFocusItems.pop();
        if (item && item.visible)
            item.forceActiveFocus(Qt.TabFocusReason);
    }

    function autoRegister(auto, host, ps5) {
        if(auto)
            Chiaki.autoRegister()
        else
            showRegistDialog(host, ps5);
    }

    function openDisplaySettings() {
        useSeparateStreamSettingsWindows = preferSeparateStreamSettingsWindows;
        const loader = useSeparateStreamSettingsWindows ? separateDisplaySettingsLoader : displaySettingsLoader;
        if(loader.status == Loader.Ready)
        {
            if(placeboSettingsRect.opacity || displaySettingsRect.opacity || translationSettingsRect.opacity || colorMappingSettingsRect.opacity)
                closeDialog();
            displaySettingsRect.opacity = 0.8;
            grabInput(loader);
            if (!loader.item.restoreFocusItem) {
                let item = loader.item.mainItem.nextItemInFocusChain();
                if (item)
                    item.forceActiveFocus(Qt.TabFocusReason);
            } else {
                loader.item.restoreFocusItem.forceActiveFocus(Qt.TabFocusReason);
                loader.item.restoreFocusItem = null;
            }
        }
    }
    function openTranslationSettings() {
        useSeparateStreamSettingsWindows = preferSeparateStreamSettingsWindows;
        const loader = useSeparateStreamSettingsWindows ? separateTranslationSettingsLoader : translationSettingsLoader;
        if(loader.status == Loader.Ready)
        {
            if(placeboSettingsRect.opacity || displaySettingsRect.opacity || translationSettingsRect.opacity || colorMappingSettingsRect.opacity)
                closeDialog();
            translationSettingsRect.opacity = 0.8;
            grabInput(loader);
            if (!loader.item.restoreFocusItem) {
                let item = loader.item.mainItem.nextItemInFocusChain();
                if (item)
                    item.forceActiveFocus(Qt.TabFocusReason);
            } else {
                loader.item.restoreFocusItem.forceActiveFocus(Qt.TabFocusReason);
                loader.item.restoreFocusItem = null;
            }
        }
    }
    function openPlaceboSettings() {
        if (!displaySettingsRect.opacity && !translationSettingsRect.opacity && !placeboSettingsRect.opacity && !colorMappingSettingsRect.opacity)
            useSeparateStreamSettingsWindows = preferSeparateStreamSettingsWindows;
        const loader = useSeparateStreamSettingsWindows ? separatePlaceboSettingsLoader : placeboSettingsLoader;
        if(loader.status == Loader.Ready)
        {
            if(placeboSettingsRect.opacity || displaySettingsRect.opacity || translationSettingsRect.opacity || colorMappingSettingsRect.opacity)
                closeDialog();
            placeboSettingsRect.opacity = 0.8;
            grabInput(loader);
            if (!loader.item.restoreFocusItem) {
                let item = loader.item.mainItem.nextItemInFocusChain();
                if (item)
                    item.forceActiveFocus(Qt.TabFocusReason);
            } else {
                loader.item.restoreFocusItem.forceActiveFocus(Qt.TabFocusReason);
                loader.item.restoreFocusItem = null;
            }
        }
    }

    function closeDialog() {
       if(displaySettingsRect.opacity) {
        displaySettingsRect.opacity = 0.0;
        const loader = useSeparateStreamSettingsWindows ? separateDisplaySettingsLoader : displaySettingsLoader;
        loader.item.restoreFocusItem = Window.window.activeFocusItem;
        releaseInput();
        useSeparateStreamSettingsWindows = false;
       }
       else if(translationSettingsRect.opacity) {
        translationSettingsRect.opacity = 0.0;
        const loader = useSeparateStreamSettingsWindows ? separateTranslationSettingsLoader : translationSettingsLoader;
        loader.item.restoreFocusItem = Window.window.activeFocusItem;
        releaseInput();
        useSeparateStreamSettingsWindows = false;
       }
       else if(placeboSettingsRect.opacity) {
        placeboSettingsRect.opacity = 0.0;
        const loader = useSeparateStreamSettingsWindows ? separatePlaceboSettingsLoader : placeboSettingsLoader;
        loader.item.restoreFocusItem = Window.window.activeFocusItem;
        releaseInput();
        useSeparateStreamSettingsWindows = false;
       }
       else if(colorMappingSettingsRect.opacity) {
        releaseInput();
        colorMappingSettingsRect.opacity = 0.0;
        const loader = useSeparateStreamSettingsWindows ? separateColorMappingSettingsLoader : colorMappingSettingsLoader;
        loader.item.restoreFocusItem = Window.window.activeFocusItem;
        root.openPlaceboSettings();
       }
       else
        stack.pop();
    }

    function showMainView() {
        if(displaySettingsRect.opacity) {
            displaySettingsRect.opacity = 0.0;
            const loader = useSeparateStreamSettingsWindows ? separateDisplaySettingsLoader : displaySettingsLoader;
            loader.item.restoreFocusItem = Window.window.activeFocusItem;
            releaseInput();
            useSeparateStreamSettingsWindows = false;
        }
        else if(translationSettingsRect.opacity) {
            translationSettingsRect.opacity = 0.0;
            const loader = useSeparateStreamSettingsWindows ? separateTranslationSettingsLoader : translationSettingsLoader;
            loader.item.restoreFocusItem = Window.window.activeFocusItem;
            releaseInput();
            useSeparateStreamSettingsWindows = false;
        }
        else if(placeboSettingsRect.opacity) {
            placeboSettingsRect.opacity = 0.0;
            const loader = useSeparateStreamSettingsWindows ? separatePlaceboSettingsLoader : placeboSettingsLoader;
            loader.item.restoreFocusItem = Window.window.activeFocusItem;
            releaseInput();
            useSeparateStreamSettingsWindows = false;
        }
        else if(colorMappingSettingsRect.opacity) {
            colorMappingSettingsRect.opacity = 0.0;
            const loader = useSeparateStreamSettingsWindows ? separateColorMappingSettingsLoader : colorMappingSettingsLoader;
            loader.item.restoreFocusItem = Window.window.activeFocusItem;
            releaseInput();
            useSeparateStreamSettingsWindows = false;
        }
        if (stack.depth > 1)
            stack.pop(stack.get(0));
        else
            stack.replace(stack.get(0), mainViewComponent);
    }

    function showStreamView() {
        stack.replace(stack.get(0), streamViewComponent);
    }

    function showPsnView() {
        stack.replace(stack.get(0), psnViewComponent, {}, StackView.Immediate)
    }

    function showManualHostDialog() {
        stack.push(manualHostDialogComponent);
    }

    function showConfirmDialog(title, text, callback, rejectCallback = null) {
        confirmDialog.title = title;
        confirmDialog.text = text;
        confirmDialog.callback = callback;
        confirmDialog.rejectCallback = rejectCallback;
        confirmDialog.restoreFocusItem = Window.window.activeFocusItem;
        confirmDialog.open();
    }

    function showInfoDialog(title, text) {
        infoDialog.title = title;
        infoDialog.text = text;
        infoDialog.restoreFocusItem = Window.window.activeFocusItem;
        infoDialog.open();
    }

    function showRendererFallbackDialog(reason) {
        showInfoDialog(qsTr("Renderer Fallback"),
                       qsTr("Vulkan renderer is unavailable and Kadence switched to OpenGL.\n\nReason: %1").arg(reason));
    }

    function showRemindDialog(title, text, remotePlay, callback) {
        remindDialog.title = title;
        remindDialog.text = text;
        remindDialog.remotePlay = remotePlay;
        remindDialog.callback = callback;
        remindDialog.restoreFocusItem = Window.window.activeFocusItem;
        remindDialog.open();
    }


    function showRegistDialog(host, ps5) {
        stack.push(registDialogComponent, {host: host, ps5: ps5});
    }

    // section: the settings section to open on (see the list in SettingsDialog), or nothing
    function showSettingsDialog(section) {
        stack.push(settingsDialogComponent, section === undefined ? {} : {startSection: section});
    }

    function showDisplaySettingsDialog() {
        stack.push(displaySettingsDialogComponent);
    }

    function showPlaceboSettingsDialog() {
        stack.push(placeboSettingsDialogComponent);
    }

    function showPlaceboColorMappingDialog() {
        if(placeboSettingsRect.opacity)
        {
            root.closeDialog();
            useSeparateStreamSettingsWindows = preferSeparateStreamSettingsWindows;
            const loader = useSeparateStreamSettingsWindows ? separateColorMappingSettingsLoader : colorMappingSettingsLoader;
            if(loader.status == Loader.Ready)
            {
                grabInput(loader);
                colorMappingSettingsRect.opacity = 0.8;
                if (!loader.item.restoreFocusItem) {
                    let item = loader.item.mainItem.nextItemInFocusChain();
                    if (item)
                        item.forceActiveFocus(Qt.TabFocusReason);
                } else {
                    loader.item.restoreFocusItem.forceActiveFocus(Qt.TabFocusReason);
                    loader.item.restoreFocusItem = null;
                }
            }
        }
        else
            stack.push(placeboColorMappingDialogComponent);
    }

    function showProfileDialog() {
        stack.push(profileDialogComponent)
    }

    function showConsolePinDialog(consoleIndex) {
        stack.push(consolePinDialogComponent, {consoleIndex: consoleIndex});
    }

    function showSteamShortcutDialog(fromReminder) {
        stack.push(steamShortcutDialogComponent, {fromReminder: fromReminder});
    }

    function showPSNTokenDialog(psnurl, expired) {
        stack.push(psnTokenDialogComponent, {psnurl: psnurl, expired: expired});
    }

    function showControllerMappingDialog() {
        stack.push(controllerMappingDialogComponent)
    }

    Component.onCompleted: {
        if (Chiaki.uiTheme === "dark")
            Theme.dark = true;
        else if (Chiaki.uiTheme === "light")
            Theme.dark = false;
        startRendererBackend = Chiaki.settings.rendererBackend;
        startDirectFrameMapping = Chiaki.settings.directFrameMapping;
        startVSync = Chiaki.settings.vSyncEnabled;
        if (Chiaki.window)
            Chiaki.window.setQuickOverlayVisible(quickOverlayVisible);
        if (Chiaki.session)
            stack.replace(stack.get(0), streamViewComponent, {}, StackView.Immediate);
        else if (Chiaki.autoConnect)
            stack.replace(stack.get(0), autoConnectViewComponent, {}, StackView.Immediate);
        else if (Chiaki.uiPreview === "stream-loading" || Chiaki.uiPreview === "stream-menu")
            stack.replace(stack.get(0), streamViewComponent, {}, StackView.Immediate);
        else if (Chiaki.uiPreview.startsWith("home-settings"))
            Qt.callLater(() => { if (stack.currentItem) stack.currentItem.page = 3; });
        else if (Chiaki.uiPreview.startsWith("settings-"))
            showSettingsDialog(parseInt(Chiaki.uiPreview.split("-")[1]));
        else if (Chiaki.uiPreview === "psn-token")
            showPSNTokenDialog("", false);
        else if (Chiaki.uiPreview.startsWith("regist")) {
            // regist-1 ... regist-4: the steps of registering a console; 5: done, 6: failed;
            // regist-7: the account step on its second way (finding by online ID)
            const n = parseInt(Chiaki.uiPreview.split("-")[1] || "1");
            stack.push(registDialogComponent, {host: "192.168.1.32", ps5: true, startStep: n === 7 ? 1 : Math.min(n, 4) - 1,
                                               accountWay: n === 7 ? 1 : 0,
                                               previewMode: true, previewState: n === 5 ? "done" : (n === 6 ? "failed" : "")},
                       StackView.Immediate);
        }
    }

    Pane {
        id: backgroundPane
        anchors.fill: parent
        visible: !Chiaki.session || (!Chiaki.window.hasVideo && !Chiaki.window.keepVideo)
    }

    // ------------------------------------------------------------------ custom titlebar
    // Frameless window chrome (see QmlMainWindow::init): traffic lights on macOS,
    // min/max/close on Windows, drag to move, double-click to maximize, resize edges.
    Rectangle {
        id: titleBar
        visible: root.showTitleBar
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: root.titleBarHeight
        // No surface of its own: the bar is one piece with the window. On the right it
        // is transparent over the canvas colour; on the left a sidebar-coloured block
        // continues the sidebar below seamlessly (same width, same colour, no line).
        color: "transparent"
        z: 900

        Rectangle {
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
            width: Theme.sidebarWidth
            color: Theme.sidebar
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.SizeAllCursor
            onPressed: (mouse) => { if (mouse.button === Qt.LeftButton) Chiaki.window.startWindowMove(); }
            onDoubleClicked: Chiaki.window.toggleWindowMaximized()
        }

        // macOS keeps its native traffic lights (transparent native titlebar, see
        // QmlMainWindow::applyMacTransparentTitlebar); the custom ones draw only off-macOS
        Row {
            visible: false
            anchors { left: parent.left; verticalCenter: parent.verticalCenter; leftMargin: 14 }
            spacing: 8

            component TrafficLight: Rectangle {
                property string glyph: ""
                property color normalColor: "#FFFFFF"
                property var onTap: null
                implicitWidth: 12; implicitHeight: 12
                radius: 6
                color: normalColor
                border.width: 1
                border.color: Qt.darker(normalColor, 1.25)
                Label {
                    anchors.centerIn: parent
                    text: parent.glyph
                    visible: lightHover.hovered
                    color: "#8A5A00"
                    font.pixelSize: 9
                    font.bold: true
                }
                HoverHandler { id: lightHover }
                TapHandler { onTapped: if (parent.onTap) parent.onTap() }
            }
            TrafficLight { glyph: "×"; normalColor: "#FF5F57"; onTap: () => Chiaki.window.closeWindow() }
            TrafficLight { glyph: "−"; normalColor: "#FEBC2E"; onTap: () => Chiaki.window.minimizeWindow() }
            TrafficLight { glyph: "+"; normalColor: "#28C840"; onTap: () => Chiaki.window.toggleWindowMaximized() }
        }

        // App identity in the titlebar, right after the native window controls.
        // Nudged a touch below centre so it lines up with the traffic lights.
        Row {
            anchors { left: parent.left; verticalCenter: parent.verticalCenter; verticalCenterOffset: 2; leftMargin: root.isMacOS ? 86 : 92 }
            spacing: 8
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                implicitWidth: 18; implicitHeight: 18
                radius: 5
                color: Theme.accent
                Label {
                    anchors.centerIn: parent
                    text: "K"
                    color: Theme.accentText
                    font.family: Theme.display
                    font.weight: Font.ExtraBold
                    font.pixelSize: 10
                }
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: "Kadence"
                color: Theme.txt
                font.family: Theme.display
                font.weight: Font.Bold
                font.pixelSize: 13
                font.letterSpacing: -0.2
            }
        }

        Row {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter; rightMargin: root.isMacOS ? 10 : 0 }
            spacing: 0

            // Clean Daylight <-> Clean Dark, stays on the right
            Item {
                id: themeToggle
                implicitWidth: 26; implicitHeight: 26
                anchors.verticalCenter: parent.verticalCenter
                Image {
                    id: themeIcon
                    anchors.centerIn: parent
                    width: 15; height: 15
                    source: "qrc:/icons/dock/contrast.svg"
                    sourceSize: Qt.size(30, 30)
                    visible: false
                }
                MultiEffect {
                    anchors.fill: themeIcon
                    source: themeIcon
                    colorization: 1.0
                    colorizationColor: themeHover.hovered ? Theme.txt : Theme.dim
                    visible: themeIcon.status === Image.Ready
                }
                HoverHandler { id: themeHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: Theme.dark = !Theme.dark }
                ToolTip.visible: themeHover.hovered
                ToolTip.text: Theme.dark ? qsTr("Light mode") : qsTr("Dark mode")
                ToolTip.delay: 400
            }

            // Windows min / max / close (top-right, like the native caption buttons)
            component CaptionButton: AbstractButton {
                id: caption
                property bool danger: false
                visible: !root.isMacOS
                implicitWidth: 46
                implicitHeight: root.titleBarHeight
                focusPolicy: Qt.NoFocus
                hoverEnabled: true
                HoverHandler { cursorShape: Qt.PointingHandCursor }
                background: Rectangle {
                    color: caption.danger && caption.hovered ? "#E81123"
                          : caption.hovered ? Theme.panel2 : "transparent"
                }
                contentItem: Label {
                    text: caption.text
                    color: caption.danger && caption.hovered ? "#FFFFFF" : Theme.dim
                    font.family: Theme.body
                    font.pixelSize: caption.text === "□" ? 11 : 15
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }
            CaptionButton { text: "−"; onClicked: Chiaki.window.minimizeWindow() }
            CaptionButton { text: Chiaki.window.windowMaximized ? "❐" : "□"; font.pixelSize: 11; onClicked: Chiaki.window.toggleWindowMaximized() }
            CaptionButton { text: "×"; danger: true; onClicked: Chiaki.window.closeWindow() }
        }
    }

    // resize edges of the frameless window (hidden while maximized/fullscreen/streaming)
    Item {
        visible: root.showTitleBar && !Chiaki.window.windowMaximized
        anchors.fill: parent
        z: 950

        component ResizeHandle: MouseArea {
            property int edges: 0
            cursorShape: Qt.SizeAllCursor
            onPressed: Chiaki.window.startWindowResize(edges)
        }
        ResizeHandle { edges: 1; anchors { left: parent.left; top: parent.top; bottom: parent.bottom } width: 6; cursorShape: Qt.SizeHorCursor }
        ResizeHandle { edges: 8; anchors { right: parent.right; top: parent.top; bottom: parent.bottom } width: 6; cursorShape: Qt.SizeHorCursor }
        ResizeHandle { edges: 2; anchors { top: parent.top; left: parent.left; right: parent.right } height: 6; cursorShape: Qt.SizeVerCursor }
        ResizeHandle { edges: 4; anchors { bottom: parent.bottom; left: parent.left; right: parent.right } height: 6; cursorShape: Qt.SizeVerCursor }
        ResizeHandle { edges: 3; anchors { left: parent.left; top: parent.top } width: 10; height: 10; cursorShape: Qt.SizeFDiagCursor }
        ResizeHandle { edges: 6; anchors { right: parent.right; top: parent.top } width: 10; height: 10; cursorShape: Qt.SizeBDiagCursor }
        ResizeHandle { edges: 9; anchors { left: parent.left; bottom: parent.bottom } width: 10; height: 10; cursorShape: Qt.SizeBDiagCursor }
        ResizeHandle { edges: 12; anchors { right: parent.right; bottom: parent.bottom } width: 10; height: 10; cursorShape: Qt.SizeFDiagCursor }
    }

    StackView {
        id: stack
        anchors.fill: parent
        anchors.topMargin: root.showTitleBar ? root.titleBarHeight : 0
        hoverEnabled: false
        initialItem: mainViewComponent
        font.pixelSize: 20

        replaceEnter: Transition {
            PropertyAnimation {
                property: "opacity"
                from: 0.01
                to: 1.0
                duration: 200
            }
        }

        replaceExit: Transition {
            PropertyAnimation {
                property: "opacity"
                from: 1.0
                to: 0.0
                duration: 200
            }
        }
    }

    Rectangle {
        id: placeboSettingsRect
        opacity: 0.0
        visible: opacity && !useSeparateStreamSettingsWindows
        height: 650
        width: 1200
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        color: Material.background
        Loader {
            anchors.fill: parent
            id: placeboSettingsLoader
            sourceComponent: placeboSettingsDialogComponent
        }
    }
    Rectangle {
        id: displaySettingsRect
        opacity: 0.0
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        height: 500
        width: 1200
        visible: opacity && !useSeparateStreamSettingsWindows
        color: Material.background
        Loader {
            anchors.fill: parent
            id: displaySettingsLoader
            sourceComponent: displaySettingsDialogComponent
        }
    }
    Rectangle {
        id: translationSettingsRect
        opacity: 0.0
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        height: 430
        width: 1200
        visible: opacity && !useSeparateStreamSettingsWindows
        color: Material.background
        Loader {
            anchors.fill: parent
            id: translationSettingsLoader
            sourceComponent: translationSettingsDialogComponent
        }
    }
    Rectangle {
        id: colorMappingSettingsRect
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        opacity: 0.0
        height: 600
        width: 1200
        visible: opacity && !useSeparateStreamSettingsWindows
        color: Material.background
        Loader {
            anchors.fill: parent
            id: colorMappingSettingsLoader
            sourceComponent: placeboColorMappingDialogComponent
        }
    }

    Window {
        id: separateDisplaySettingsWindow
        visible: useSeparateStreamSettingsWindows && displaySettingsRect.opacity > 0.0
        transientParent: Chiaki.window
        flags: Qt.Dialog | Qt.FramelessWindowHint
        color: Material.background
        modality: Qt.NonModal
        x: Math.round(root.mapToGlobal(0, 0).x)
        y: Math.round(root.mapToGlobal(0, 0).y)
        width: Math.round(root.width)
        height: separateDisplaySettingsLoader.item ? Math.min(Math.round(root.height), Math.round(separateDisplaySettingsLoader.item.gridHeight + 140)) : 500
        onVisibleChanged: if (visible) requestActivate()

        Shortcut {
            sequence: "Ctrl+O"
            onActivated: root.closeDialog()
        }

        Shortcut {
            sequence: StandardKey.Cancel
            onActivated: root.closeDialog()
        }

        Loader {
            anchors.fill: parent
            id: separateDisplaySettingsLoader
            sourceComponent: displaySettingsDialogComponent
        }
    }

    Window {
        id: separateTranslationSettingsWindow
        visible: useSeparateStreamSettingsWindows && translationSettingsRect.opacity > 0.0
        transientParent: Chiaki.window
        flags: Qt.Dialog | Qt.FramelessWindowHint
        color: Material.background
        modality: Qt.NonModal
        x: Math.round(root.mapToGlobal(0, 0).x)
        y: Math.round(root.mapToGlobal(0, 0).y)
        width: Math.round(root.width)
        height: separateTranslationSettingsLoader.item ? Math.min(Math.round(root.height), separateTranslationSettingsLoader.item.gridHeight + 180) : 430
        onVisibleChanged: if (visible) requestActivate()

        Shortcut {
            sequence: "Ctrl+O"
            onActivated: root.closeDialog()
        }

        Shortcut {
            sequence: StandardKey.Cancel
            onActivated: root.closeDialog()
        }

        Loader {
            anchors.fill: parent
            id: separateTranslationSettingsLoader
            sourceComponent: translationSettingsDialogComponent
        }
    }

    Window {
        id: separatePlaceboSettingsWindow
        visible: useSeparateStreamSettingsWindows && placeboSettingsRect.opacity > 0.0
        transientParent: Chiaki.window
        flags: Qt.Dialog | Qt.FramelessWindowHint
        color: Material.background
        modality: Qt.NonModal
        x: Math.round(root.mapToGlobal(0, 0).x)
        y: Math.round(root.mapToGlobal(0, 0).y)
        width: Math.round(root.width)
        height: Math.min(Math.round(root.height), 650)
        onVisibleChanged: if (visible) requestActivate()

        Shortcut {
            sequence: "Ctrl+O"
            onActivated: root.closeDialog()
        }

        Shortcut {
            sequence: StandardKey.Cancel
            onActivated: root.closeDialog()
        }

        Loader {
            anchors.fill: parent
            id: separatePlaceboSettingsLoader
            sourceComponent: placeboSettingsDialogComponent
        }
    }

    Window {
        id: separateColorMappingSettingsWindow
        visible: useSeparateStreamSettingsWindows && colorMappingSettingsRect.opacity > 0.0
        transientParent: Chiaki.window
        flags: Qt.Dialog | Qt.FramelessWindowHint
        color: Material.background
        modality: Qt.NonModal
        x: Math.round(root.mapToGlobal(0, 0).x)
        y: Math.round(root.mapToGlobal(0, 0).y)
        width: Math.round(root.width)
        height: Math.min(Math.round(root.height), 600)
        onVisibleChanged: if (visible) requestActivate()

        Shortcut {
            sequence: "Ctrl+O"
            onActivated: root.closeDialog()
        }

        Shortcut {
            sequence: StandardKey.Cancel
            onActivated: root.closeDialog()
        }

        Loader {
            anchors.fill: parent
            id: separateColorMappingSettingsLoader
            sourceComponent: placeboColorMappingDialogComponent
        }
    }
    Rectangle {
        id: errorToastRect
        anchors {
            bottom: parent.bottom
            horizontalCenter: parent.horizontalCenter
            bottomMargin: 30
        }
        color: Material.accent
        width: errorLayout.width + 40
        height: errorLayout.height + 20
        radius: 8
        opacity: errorHideTimer.running ? 0.8 : 0.0

        Behavior on opacity { NumberAnimation { duration: 500 } }

        ColumnLayout {
            id: errorLayout
            anchors.centerIn: parent

            Label {
                id: errorTitleLabel
                Layout.alignment: Qt.AlignCenter
                font.bold: true
                font.pixelSize: 24
            }

            Label {
                id: errorTextLabel
                Layout.alignment: Qt.AlignCenter
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: 20
            }
        }

        Timer {
            id: errorHideTimer
            interval: 2000
        }
    }

    Dialog {
        id: infoDialog
        property alias text: infoDialogLabel.text
        property Item restoreFocusItem
        parent: Overlay.overlay
        x: Math.round((root.width - width) / 2)
        y: Math.round((root.height - height) / 2)
        modal: true
        Material.roundedScale: Material.MediumScale
        onOpened: infoDialogLabel.forceActiveFocus(Qt.TabFocusReason)
        onClosed: {
            if (restoreFocusItem)
                restoreFocusItem.forceActiveFocus(Qt.TabFocusReason);
            infoDialogLabel.focus = false;
        }

        Component.onCompleted: {
            header.horizontalAlignment = Text.AlignHCenter;
            header.background = null;
        }

        ColumnLayout {
            spacing: 20

            Label {
                id: infoDialogLabel
                Keys.onEscapePressed: infoDialog.close()
                Keys.onReturnPressed: infoDialog.close()
            }

            RowLayout {
                Layout.alignment: Qt.AlignCenter

                Button {
                    text: qsTr("OK")
                    Material.background: Material.accent
                    flat: true
                    leftPadding: 50
                    onClicked: infoDialog.close()
                    Material.roundedScale: Material.SmallScale

                    Image {
                        anchors {
                            left: parent.left
                            verticalCenter: parent.verticalCenter
                            leftMargin: 12
                        }
                        width: 28
                        height: 28
                        sourceSize: Qt.size(width, height)
                        source: root.controllerButton("cross")
                    }
                }
            }
        }
    }

    ConfirmDialog {
        id: confirmDialog
    }

    RemindDialog {
        id: remindDialog
    }

    Connections {
        target: Chiaki

        function onSessionChanged() {
            if (Chiaki.session)
                root.showStreamView();
        }

        function onShowPsnView() {
            root.showPsnView();
        }

        function onPsnCredsExpired() {
            Chiaki.settings.psnRefreshToken = ""
            Chiaki.settings.psnAuthToken = ""
            Chiaki.settings.psnAuthTokenExpiry = ""
            Chiaki.settings.psnAccountId = ""
            root.showPSNTokenDialog(true);
        }

        function onError(title, text) {
            errorTitleLabel.text = title;
            errorTextLabel.text = text;
            errorHideTimer.start();
        }

        function onRegistDialogRequested(host, ps5, duid) {
            if(!duid)
                showRegistDialog(host, ps5);
            else
            {
                if(ps5)
                    root.showConfirmDialog(qsTr("Registration Type"), qsTr("Would you like to use automatic registration?"), () => root.autoRegister(true, host, ps5), () => root.autoRegister(false, host, ps5))
                else
                    root.showConfirmDialog(qsTr("Registration Type"), qsTr("Would you like to use automatic registration (must be main PS4 console registered to your PSN)?"), () => root.autoRegister(true, host, ps5), () => root.autoRegister(false, host, ps5))
            }
        }

        function onWakeupStartInitiated() {
            stack.replace(stack.get(0), autoConnectViewComponent, {}, StackView.Immediate);
        }
    }

    Component {
        id: mainViewComponent
        MainView { }
    }

    Component {
        id: streamViewComponent
        StreamView { }
    }

    Component {
        id: autoConnectViewComponent
        AutoConnectView { }
    }

    Component {
        id: psnViewComponent
        PsnView {}
    }

    Component {
        id: manualHostDialogComponent
        ManualHostDialog { }
    }

    Component {
        id: settingsDialogComponent
        SettingsDialog { }
    }

    Component {
        id: displaySettingsDialogComponent
        DisplaySettingsDialog { }
    }

    Component {
        id: translationSettingsDialogComponent
        TranslationSettingsDialog { }
    }

    Component {
        id: placeboSettingsDialogComponent
        PlaceboSettingsDialog { }
    }

    Component {
        id: placeboColorMappingDialogComponent
        PlaceboColorMappingDialog { }
    }

    Component {
        id: profileDialogComponent
        ProfileDialog { }
    }

    Component {
        id: consolePinDialogComponent
        ConsolePinDialog { }
    }

    Component {
        id: steamShortcutDialogComponent
        SteamShortcutDialog { }
    }

    Component {
        id: psnTokenDialogComponent
        PSNTokenDialog { }
    }

    Component {
        id: registDialogComponent
        RegistDialog { }
    }

    Component {
        id: controllerMappingDialogComponent
        ControllerMappingDialog { }
    }
}
