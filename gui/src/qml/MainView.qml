import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Dialogs

import org.streetpea.chiaking

// Kadence home screen, drawn to the redesign (Pencil document untitled-5, Home frame
// C2KrrD, 1512x982): a 76px icon rail, content starting at x=112, the hero + frame rhythm
// + last stream row, three console cards, and this week's activity with quick actions.
// Every feature, key and binding is the one it always was; only the drawing changed.
Pane {
    padding: 0
    id: consolePane
    StackView.onActivated: {
        forceActiveFocus(Qt.TabFocusReason);
        updateOfferTimer.restart();
        if(!Chiaki.autoConnect && !root.initialAsk && !Chiaki.window.directStream)
        {
            root.initialAsk = true;
        }
    }
    Keys.onUpPressed: {
        if(consolePane.hostsView && consolePane.hostsView.currentItem && consolePane.hostsView.currentItem.visible)
        {
            consolePane.hostsView.decrementCurrentIndex()
            while(!consolePane.hostsView.currentItem.visible)
                consolePane.hostsView.decrementCurrentIndex()
        }
    }
    Keys.onDownPressed: {
        if(consolePane.hostsView && consolePane.hostsView.currentItem && consolePane.hostsView.currentItem.visible)
        {
            consolePane.hostsView.incrementCurrentIndex()
            while(!consolePane.hostsView.currentItem.visible)
                 consolePane.hostsView.incrementCurrentIndex()
        }
    }
    Keys.onMenuPressed: settingsButton.clicked()
    Keys.onReturnPressed: if (consolePane.hostsView && consolePane.hostsView.currentItem) consolePane.hostsView.currentItem.connectToHost()
    Keys.onYesPressed: if (consolePane.hostsView && consolePane.hostsView.currentItem) consolePane.hostsView.currentItem.wakeUpHost()
    Keys.onNoPressed: if (consolePane.hostsView && consolePane.hostsView.currentItem) consolePane.hostsView.currentItem.deleteHost()
    Keys.onEscapePressed: root.showConfirmDialog(qsTr("Quit"), qsTr("Are you sure you want to quit?"), () => Qt.quit())
    Keys.onPressed: (event) => {
        if (event.modifiers)
            return;
        switch (event.key) {
        case Qt.Key_PageUp:
            if (consolePane.hostsView && consolePane.hostsView.currentItem) consolePane.hostsView.currentItem.setConsolePin();
            event.accepted = true;
            break;
        case Qt.Key_PageDown:
            if (Chiaki.settings.psnAuthToken) Chiaki.refreshPsnToken();
            event.accepted = true;
            break;
        case Qt.Key_F1:
            if (typeof Chiaki.createSteamShortcut === "function") root.showSteamShortcutDialog(false);
            event.accepted = true;
            break;
        case Qt.Key_F2:
            root.showManualHostDialog();
            event.accepted = true;
            break;
        }
    }

    // ------------------------------------------------------------------ tokens (from Theme)
    readonly property color cBg: Theme.ink
    readonly property color cSurface: Theme.panel
    readonly property color cInset: Theme.ink2
    readonly property color cBorder: Theme.line
    readonly property color cBorder2: Theme.line2
    readonly property color cText: Theme.txt
    readonly property color cMuted: Theme.dim
    readonly property color cFaint: Theme.faint
    readonly property color cAccent: Theme.accent
    readonly property color cOnAccent: Theme.accentText
    readonly property color cGood: Theme.good
    readonly property color cWarn: Theme.warn
    readonly property string communityUrl: "https://discord.gg/PgGBNkkpNN"

    readonly property bool previewEmpty: Chiaki.uiPreview === "home-empty"
    // the design is 1512 wide; below 1360 the three-card rows fold into two columns
    readonly property bool roomy: width >= 1360
    // content gutter next to the 248px sidebar (Clean Daylight design)
    readonly property int gutter: 40

    property int page: 0
    // leaving the embedded settings page: offer the pending restart, like the dialog did
    onPageChanged: if (page !== 3 && root.restartPending) root.askRestart()
    property var hostsView: null
    property var currentHost: null

    readonly property int visibleHosts: {
        if (previewEmpty)
            return 0;
        let n = 0;
        const hosts = Chiaki.hosts;
        for (let i = 0; i < hosts.length; ++i)
            if (hosts[i].display)
                n++;
        return n;
    }
    readonly property int hostsToSetUp: {
        let n = 0;
        const hosts = Chiaki.hosts;
        for (let i = 0; i < hosts.length; ++i)
            if (hosts[i].display && !hosts[i].registered && !hosts[i].duid)
                n++;
        return n;
    }

    // the round trip shown in the header, when the app knows it
    readonly property int roundTripMs: {
        const h = consolePane.currentHost;
        if (!h)
            return 0;
        const v = h.roundTripMs !== undefined ? h.roundTripMs : h.rtt;
        return v > 0 ? Math.round(v) : 0;
    }

    // the console in focus can actually stream only when it is registered (or linked by
    // PSN); otherwise Connect has to lead to the registration, as it always has
    readonly property bool currentHostUsable: consolePane.currentHost
        ? (consolePane.currentHost.registered || consolePane.currentHost.duid) : false
    // wake up does something only for a registered console that is not on the network
    readonly property bool currentHostWakeable: consolePane.currentHost
        ? (consolePane.currentHost.registered && !consolePane.currentHost.duid && !consolePane.currentHost.discovered) : false

    // last stream figures; the app keeps no history, so these read "—" until a stream runs
    readonly property real lastOneLow: Chiaki.frameGen.lowOneFps > 0 ? Chiaki.frameGen.lowOneFps : 0
    readonly property real lastBitrate: Chiaki.session ? Chiaki.session.measuredBitrate : 0
    readonly property int lastLongGaps: -1
    readonly property string lastDuration: Chiaki.frameGen.enabled
        ? qsTr("%1 → %2 FPS").arg(Math.round(Chiaki.frameGen.sourceFps)).arg(Math.round(Chiaki.frameGen.outputFps))
        : ""

    // frame generation, live, for the hero copy
    readonly property bool generating: Chiaki.settings.frameGenEnabled

    function activeStatus() {
        const h = consolePane.currentHost;
        if (!h)
            return "";
        if (h.duid)
            return h.discovered ? qsTr("Automatic registration available") : qsTr("Remote connection via PSN");
        if (h.state === "ready")
            return h.registered ? qsTr("Ready") : qsTr("On, not set up yet");
        if (h.state === "standby")
            return qsTr("Sleeping");
        return h.registered ? qsTr("Unlinked") : qsTr("Not set up yet");
    }

    function activeStatusColor() {
        const h = consolePane.currentHost;
        if (!h)
            return Theme.faint;
        if (!consolePane.currentHostUsable)
            return Theme.accent;
        if (h.state === "ready")
            return Theme.good;
        if (h.state === "standby")
            return Theme.warn;
        return Theme.faint;
    }

    function railSelect(index) {
        consolePane.page = index;
        if (index === 0)
            consolePane.forceActiveFocus(Qt.TabFocusReason);
    }

    function greeting() {
        const h = new Date().getHours();
        const name = Chiaki.settings.currentProfile && Chiaki.settings.currentProfile.length > 0
                     ? Chiaki.settings.currentProfile : "Dominik";
        if (h < 12)
            return qsTr("Good morning, %1").arg(name);
        if (h < 18)
            return qsTr("Good afternoon, %1").arg(name);
        return qsTr("Good evening, %1").arg(name);
    }

    function pageTitle() {
        if (consolePane.page === 1)
            return qsTr("Jump back in");
        if (consolePane.page === 2)
            return qsTr("Performance");
        if (consolePane.page === 3)
            return qsTr("Settings");
        return consolePane.greeting();
    }

    function pageSubtitle() {
        if (consolePane.page === 3)
            return qsTr("Everything that changes how the stream looks and feels.");
        if (consolePane.page === 1)
            return qsTr("%1 games across your consoles").arg(consolePane.libraryGames().length);
        if (consolePane.page === 2)
            return qsTr("Every session, and how the stream behaved");
        if (consolePane.visibleHosts === 0)
            return Chiaki.discoveryEnabled ? qsTr("Looking for PlayStation consoles on your network…") : qsTr("Console search is switched off.");
        // the console's own state decides: a found-but-unregistered console is not ready
        if (consolePane.currentHost && consolePane.currentHost.name)
            return qsTr("%1 linked · %2").arg(consolePane.visibleHosts).arg(consolePane.activeStatus());
        return qsTr("%1 linked").arg(consolePane.visibleHosts);
    }

    // The games the app has seen a console run.
    function libraryGames() {
        const out = [];
        const hosts = Chiaki.hosts;
        for (let i = 0; i < hosts.length; ++i) {
            const h = hosts[i];
            if (!h.display || !h.app)
                continue;
            out.push({ name: h.app, titleId: h.titleId, ps5: h.ps5, consoleName: h.name, address: h.address });
        }
        return out;
    }
    function featuredGame() {
        const h = consolePane.currentHost;
        if (h && h.app && h.display)
            return { name: h.app, titleId: h.titleId, ps5: h.ps5, consoleName: h.name, address: h.address };
        return null;
    }

    // ------------------------------------------------------------------ building blocks
    // a small uppercase mono label (section eyebrows, figures)
    component Eyebrow: Label {
        font.family: Theme.mono
        font.pixelSize: 10
        font.letterSpacing: 1.2
        font.capitalization: Font.AllUppercase
        color: Theme.faint
    }

    // a filled pill (the primary action of a card)
    component PillButton: AbstractButton {
        id: pill
        property bool primary: true
        implicitHeight: 42
        focusPolicy: Qt.NoFocus
        hoverEnabled: true
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        background: Rectangle {
            radius: Theme.radiusField
            color: !pill.enabled ? Theme.line2
                : pill.primary ? (pill.hovered ? Theme.accentHover : Theme.accent)
                : (pill.hovered ? Theme.panel2 : Theme.line2)
            border.width: pill.primary ? 0 : 1
            border.color: Theme.line
            Behavior on color { ColorAnimation { duration: 110 } }
        }
        contentItem: Label {
            text: pill.text
            color: !pill.enabled ? Theme.faint : (pill.primary ? Theme.accentText : Theme.txt)
            font.family: Theme.body
            font.pixelSize: 13
            font.weight: Font.DemiBold
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }

    // a quiet outlined action (Wake up / Enter PIN, secondary buttons)
    component GhostButton: AbstractButton {
        id: ghost
        implicitHeight: 42
        focusPolicy: Qt.NoFocus
        hoverEnabled: true
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        background: Rectangle {
            radius: Theme.radiusField
            color: ghost.hovered ? Theme.panel2 : Theme.line2
            border.color: Theme.line
        }
        contentItem: Label {
            text: ghost.text
            color: ghost.enabled ? Theme.dim : Theme.faint
            font.family: Theme.body
            font.pixelSize: 13
            font.weight: Font.DemiBold
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }

    // a small quiet text button (secondary card actions)
    component CardAction: AbstractButton {
        id: cardAction
        implicitHeight: 30
        implicitWidth: cardActionLabel.implicitWidth + 20
        focusPolicy: Qt.NoFocus
        hoverEnabled: true
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        background: Rectangle {
            radius: Theme.radiusSmall
            color: cardAction.hovered ? Theme.ink2 : "transparent"
            border.color: Theme.line
            border.width: 1
        }
        contentItem: Label {
            id: cardActionLabel
            text: cardAction.text
            color: Theme.dim
            font.family: Theme.body
            font.pixelSize: 12
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }

    // on/off switch bound to a setting
    component Toggle: AbstractButton {
        id: toggle
        property bool on: false
        implicitWidth: 46
        implicitHeight: 26
        focusPolicy: Qt.NoFocus
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        background: Rectangle {
            radius: height / 2
            color: toggle.on ? Theme.accent : Theme.line
            Behavior on color { ColorAnimation { duration: 120 } }
            Rectangle {
                width: 20
                height: 20
                radius: 10
                y: 3
                x: toggle.on ? parent.width - width - 3 : 3
                color: toggle.on ? Theme.accentText : Theme.dim
                Behavior on x { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            }
        }
    }

    // segmented choice
    component Segment: AbstractButton {
        id: segment
        property bool active: false
        property string badge: ""
        Layout.fillWidth: true
        implicitHeight: 32
        implicitWidth: Math.max(60, segmentContent.implicitWidth + 20)
        focusPolicy: Qt.NoFocus
        hoverEnabled: true
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        background: Rectangle {
            radius: Theme.radiusSmall
            color: segment.active ? Theme.accent : (segment.hovered ? Theme.panel2 : "transparent")
        }
        contentItem: Item {
            implicitWidth: segmentContent.implicitWidth
            implicitHeight: segmentContent.implicitHeight
            Row {
                id: segmentContent
                anchors.centerIn: parent
                spacing: 6
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: segment.text
                    color: segment.active ? Theme.accentText : Theme.dim
                    font.family: Theme.body
                    font.pixelSize: 13
                    font.weight: segment.active ? Font.DemiBold : Font.Normal
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: segment.badge.length > 0
                    width: segmentBadge.implicitWidth + 12
                    height: 17
                    radius: 9
                    color: segment.active ? "#2E150805" : "transparent"
                    border.width: segment.active ? 0 : 1
                    border.color: Theme.warn
                    Label {
                        id: segmentBadge
                        anchors.centerIn: parent
                        text: segment.badge
                        color: segment.active ? Theme.accentText : Theme.warn
                        font.family: Theme.mono
                        font.pixelSize: 9
                    }
                }
            }
        }
    }
    component SegmentGroup: Rectangle {
        default property alias segments: segmentRow.data
        Layout.fillWidth: true
        implicitWidth: segmentRow.implicitWidth + 6
        implicitHeight: 38
        radius: Theme.radiusField
        color: Theme.ink2
        border.color: Theme.line
        RowLayout {
            id: segmentRow
            anchors { fill: parent; margins: 3 }
            spacing: 2
            uniformCellSizes: true
        }
    }

    // a language flag button
    component FlagButton: AbstractButton {
        id: flag
        property string code: ""
        property bool active: false
        implicitWidth: 44
        implicitHeight: 30
        focusPolicy: Qt.NoFocus
        hoverEnabled: true
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        background: Rectangle {
            radius: Theme.radiusSmall
            color: flag.active ? Theme.panel2 : (flag.hovered ? Theme.panel : "transparent")
            border.width: flag.active ? 2 : 1
            border.color: flag.active ? Theme.accent : Theme.line
        }
        contentItem: Item {
            Image {
                anchors.centerIn: parent
                width: 26
                height: 17
                sourceSize: Qt.size(52, 34)
                source: "qrc:/icons/flag-" + flag.code + ".svg"
                opacity: flag.active ? 1.0 : 0.55
            }
        }
    }

    // a sidebar item: icon + label row, active = soft grey pill (Clean Daylight)
    component RailButton: AbstractButton {
        id: rail
        property string iconSource: ""
        property bool active: false
        implicitWidth: 216
        implicitHeight: 40
        focusPolicy: Qt.NoFocus
        hoverEnabled: true
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        Accessible.name: rail.text
        background: Rectangle {
            radius: 10
            color: rail.active ? Theme.panel2 : (rail.hovered ? Theme.line2 : "transparent")
        }
        contentItem: Item {
            RowLayout {
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 14; rightMargin: 12 }
                spacing: 12
                Item {
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: 16; implicitHeight: 16
                    Image {
                        id: railIcon
                        anchors.fill: parent
                        source: rail.iconSource
                        sourceSize: Qt.size(32, 32)
                        fillMode: Image.PreserveAspectFit
                        visible: false
                    }
                    MultiEffect {
                        anchors.fill: railIcon
                        source: railIcon
                        colorization: 1.0
                        colorizationColor: rail.active ? Theme.txt : Theme.faint
                        visible: railIcon.status === Image.Ready
                    }
                }
                Label {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    text: rail.text
                    color: rail.active ? Theme.txt : Theme.dim
                    font.family: Theme.body
                    font.pixelSize: 14
                    font.weight: rail.active ? Font.DemiBold : Font.Normal
                    elide: Text.ElideRight
                }
            }
        }
    }

    // the week chart bar
    component WeekBar: Item {
        property int value: 0
        property int maxValue: 100
        property string day: ""
        property bool today: false
        Layout.fillWidth: true
        implicitHeight: 110
        ColumnLayout {
            anchors.fill: parent
            spacing: 6
            Label {
                Layout.fillWidth: true
                text: parent.parent.value
                color: parent.parent.today ? Theme.txt : Theme.faint
                font.family: Theme.body
                font.pixelSize: 11
                font.weight: Font.DemiBold
                horizontalAlignment: Text.AlignHCenter
            }
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 46
                    height: Math.max(10, parent.parent.parent.value / parent.parent.parent.maxValue * (parent.height - 8))
                    radius: 6
                    color: parent.parent.parent.today ? Theme.accent : Theme.panel2
                    border.width: parent.parent.parent.today ? 0 : 1
                    border.color: Theme.line
                }
            }
            Label {
                Layout.fillWidth: true
                text: parent.parent.day
                color: parent.parent.today ? Theme.dim : Theme.faint
                font.family: Theme.mono
                font.pixelSize: 9
                font.letterSpacing: 1.2
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }

    // one action row in Quick actions
    component QuickAction: AbstractButton {
        id: action
        property string title: ""
        property string subtitle: ""
        property string glyph: ""
        Layout.fillWidth: true
        implicitHeight: 58
        focusPolicy: Qt.NoFocus
        hoverEnabled: true
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        background: Rectangle {
            radius: 12
            color: action.hovered ? Theme.panel2 : "transparent"
            Rectangle {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 16; rightMargin: 16 }
                height: 1
                color: Theme.line2
                visible: !action.hovered
            }
        }
        contentItem: RowLayout {
            spacing: 12
            Rectangle {
                Layout.leftMargin: 16
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 34
                implicitHeight: 34
                radius: 17
                color: Theme.panel2
                Image {
                    id: actionIcon
                    anchors.centerIn: parent
                    width: 16; height: 16
                    source: action.glyph
                    sourceSize: Qt.size(32, 32)
                    visible: false
                }
                MultiEffect {
                    anchors.fill: actionIcon
                    source: actionIcon
                    colorization: 1.0
                    colorizationColor: Theme.dim
                    visible: actionIcon.status === Image.Ready
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Label {
                    Layout.fillWidth: true
                    text: action.title
                    color: Theme.txt
                    font.family: Theme.body
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: action.subtitle
                    color: Theme.faint
                    font.family: Theme.body
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }
            }
            Label {
                Layout.rightMargin: 18
                Layout.alignment: Qt.AlignVCenter
                text: "›"
                color: Theme.faint
                font.family: Theme.body
                font.pixelSize: 20
            }
        }
    }

    // a stat: small mono label, big value, unit
    component Stat: ColumnLayout {
        property string label: ""
        property string value: ""
        property string unit: ""
        property color valueColor: Theme.txt
        spacing: 2
        Eyebrow { text: parent.label }
        RowLayout {
            spacing: 5
            Label {
                text: parent.parent.value
                color: parent.parent.valueColor
                font.family: Theme.display
                font.weight: Font.Bold
                font.pixelSize: 26
                font.letterSpacing: -0.5
            }
            Label {
                visible: parent.parent.unit.length > 0
                text: parent.parent.unit
                color: Theme.faint
                font.family: Theme.body
                font.pixelSize: 11
                Layout.alignment: Qt.AlignBottom
                Layout.bottomMargin: 3
            }
        }
    }

    // a track of real + generated bars, animated, for the frame rhythm panel
    component RhythmTrack: Item {
        id: track
        property real phase: 0
        Layout.fillWidth: true
        implicitHeight: 100
        clip: true
        Row {
            anchors.bottom: parent.bottom
            spacing: 10
            Repeater {
                // as many real/generated pairs as fit the panel, always starting and
                // ending on a real bar, so the track never spills past the panel edge
                model: {
                    let n = Math.max(9, Math.floor((track.width + 10) / 18));
                    return n % 2 === 0 ? n - 1 : n;
                }
                Item {
                    required property int index
                    width: 8
                    height: track.height
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: 8
                        readonly property bool real: index % 2 === 0
                        height: real ? track.height * 0.64 : track.height * 0.38
                        radius: 4
                        color: real ? Theme.accent : "transparent"
                        border.width: real ? 0 : 1
                        border.color: Theme.accent
                        // the generated bars breathe a little, so the lane reads as live
                        opacity: real ? 1.0 : (0.55 + 0.45 * Math.abs(Math.sin((track.phase + index * 0.18) * Math.PI)))
                        Behavior on opacity { NumberAnimation { duration: 90 } }
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------------ rail + content
    RowLayout {
        anchors.fill: parent
        spacing: 0

        // -------------------------------------------------------------- sidebar (248px text nav)
        Rectangle {
            Layout.fillHeight: true
            Layout.preferredWidth: Theme.sidebarWidth
            Layout.minimumWidth: Theme.sidebarWidth
            Layout.maximumWidth: Theme.sidebarWidth
            color: Theme.sidebar

            Rectangle {
                anchors.right: parent.right
                width: 1
                height: parent.height
                color: Theme.line
            }

            // (the app logo + name live in the titlebar, next to the window controls)

            ColumnLayout {
                anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 16; leftMargin: 16; rightMargin: 16 }
                spacing: 4
                RailButton {
                    Layout.fillWidth: true
                    iconSource: "qrc:/icons/dock/layers.svg"
                    text: qsTr("Consoles")
                    active: consolePane.page === 0
                    onClicked: consolePane.railSelect(0)
                }
                RailButton {
                    Layout.fillWidth: true
                    iconSource: "qrc:/icons/dock/columns-2.svg"
                    text: qsTr("Library")
                    active: consolePane.page === 1
                    onClicked: consolePane.railSelect(1)
                }
                RailButton {
                    Layout.fillWidth: true
                    iconSource: "qrc:/icons/dock/activity.svg"
                    text: qsTr("Performance")
                    active: consolePane.page === 2
                    onClicked: consolePane.railSelect(2)
                }
                RailButton {
                    id: settingsButton
                    Layout.fillWidth: true
                    iconSource: "qrc:/icons/dock/wrench.svg"
                    text: qsTr("Settings")
                    active: consolePane.page === 3
                    onClicked: consolePane.railSelect(3)
                }
                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: 12
                    Layout.bottomMargin: 8
                    Layout.leftMargin: 4
                    Layout.rightMargin: 4
                    implicitHeight: 1
                    color: Theme.line
                }
                RailButton {
                    Layout.fillWidth: true
                    iconSource: "qrc:/icons/discord.svg"
                    text: qsTr("Discord support")
                    onClicked: Qt.openUrlExternally(consolePane.communityUrl)
                }
                // Clean Daylight <-> Clean Dark mirror
                RailButton {
                    Layout.fillWidth: true
                    iconSource: "qrc:/icons/dock/contrast.svg"
                    text: Theme.dark ? qsTr("Light mode") : qsTr("Dark mode")
                    onClicked: Theme.dark = !Theme.dark
                }
            }

            // account footer: avatar + profile + version
            RowLayout {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: 18; leftMargin: 20; rightMargin: 16 }
                spacing: 12
                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: 34; implicitHeight: 34
                    radius: 17
                    color: Theme.panel2
                    border.color: Theme.line
                    Label {
                        anchors.centerIn: parent
                        text: (Chiaki.settings.currentProfile && Chiaki.settings.currentProfile.length > 0
                               ? Chiaki.settings.currentProfile.charAt(0) : "D").toUpperCase()
                        color: Theme.dim
                        font.family: Theme.body
                        font.weight: Font.Bold
                        font.pixelSize: 12
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Label {
                        Layout.fillWidth: true
                        text: Chiaki.settings.currentProfile && Chiaki.settings.currentProfile.length > 0
                              ? Chiaki.settings.currentProfile : "Dominik"
                        color: Theme.txt
                        font.family: Theme.body
                        font.weight: Font.DemiBold
                        font.pixelSize: 13
                        elide: Text.ElideRight
                    }
                    Label {
                        Layout.fillWidth: true
                        text: qsTr("PlayStation Network")
                        color: Theme.faint
                        font.family: Theme.body
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                    Label {
                        Layout.topMargin: 6
                        text: qsTr("KADENCE %1").arg(Qt.application.version)
                        color: Theme.faint
                        font.family: Theme.mono
                        font.pixelSize: 8
                        font.letterSpacing: 1.2
                    }
                }
            }
        }

        // -------------------------------------------------------------- content
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            // --- fixed header (title, search, add console, status) at y = 32
            Item {
                id: header
                anchors { left: parent.left; right: parent.right; top: parent.top }
                anchors.leftMargin: consolePane.gutter
                anchors.rightMargin: consolePane.gutter
                height: 80

                Label {
                    x: 0; y: 22
                    text: consolePane.pageTitle()
                    color: Theme.txt
                    font.family: Theme.display
                    font.weight: Font.Bold
                    font.pixelSize: 30
                    font.letterSpacing: -0.9
                }
                Label {
                    x: 0; y: 60
                    text: consolePane.pageSubtitle()
                    color: Theme.faint
                    font.family: Theme.body
                    font.pixelSize: 13
                    elide: Text.ElideRight
                    width: Math.max(200, header.width - 700)
                }

                // search (only on the consoles page)
                Rectangle {
                    id: searchBox
                    visible: consolePane.page === 0
                    anchors.right: addButton.left
                    anchors.rightMargin: 12
                    y: 18
                    width: 272
                    height: 36
                    radius: Theme.radiusField
                    color: Theme.ink2
                    border.width: 1
                    border.color: searchField.activeFocus ? Theme.accent : Theme.line2
                    RowLayout {
                        anchors { fill: parent; leftMargin: 16; rightMargin: 8 }
                        spacing: 8
                        Item {
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: 14; implicitHeight: 14
                            Image {
                                id: searchIcon
                                anchors.fill: parent
                                source: "qrc:/icons/dock/focus.svg"
                                sourceSize: Qt.size(28, 28)
                                visible: false
                            }
                            MultiEffect {
                                anchors.fill: searchIcon
                                source: searchIcon
                                colorization: 1.0
                                colorizationColor: Theme.faint
                                visible: searchIcon.status === Image.Ready
                            }
                        }
                        TextField {
                            id: searchField
                            Layout.fillWidth: true
                            placeholderText: qsTr("Find a console")
                            color: Theme.txt
                            placeholderTextColor: Theme.faint
                            font.family: Theme.body
                            font.pixelSize: 13
                            background: Item {}
                            selectByMouse: true
                        }
                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            visible: searchField.text.length === 0
                            implicitWidth: 34; implicitHeight: 20
                            radius: 5
                            color: Theme.panel2
                            Label {
                                anchors.centerIn: parent
                                text: "⌘K"
                                color: Theme.faint
                                font.family: Theme.mono
                                font.pixelSize: 9
                                font.letterSpacing: 1.2
                            }
                        }
                    }
                }

                // add console
                Rectangle {
                    id: addButton
                    visible: consolePane.page === 0
                    anchors.right: statusChip.left
                    anchors.rightMargin: 12
                    y: 18
                    width: 174
                    height: 36
                    radius: Theme.radiusField
                    color: addHover.hovered ? Theme.accentHover : Theme.accent
                    Behavior on color { ColorAnimation { duration: 110 } }
                    HoverHandler { id: addHover; cursorShape: Qt.PointingHandCursor }
                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 8
                        Label { text: "+"; color: Theme.accentText; font.pixelSize: 16; font.weight: Font.Bold }
                        Label {
                            text: qsTr("Add a console")
                            color: Theme.accentText
                            font.family: Theme.body
                            font.pixelSize: 13
                            font.weight: Font.Bold
                        }
                    }
                    TapHandler { onTapped: root.showManualHostDialog() }
                }

                // header status: rtt + wifi
                Rectangle {
                    id: statusChip
                    visible: consolePane.page === 0
                    anchors.right: parent.right
                    y: 18
                    width: 118
                    height: 36
                    radius: Theme.radiusField
                    color: Theme.panel
                    RowLayout {
                        anchors { fill: parent; leftMargin: 14; rightMargin: 12 }
                        spacing: 8
                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: 7; implicitHeight: 7; radius: 3.5
                            color: consolePane.roundTripMs > 0 && consolePane.roundTripMs < 40 ? Theme.good
                                 : consolePane.roundTripMs > 0 && consolePane.roundTripMs < 80 ? Theme.warn
                                 : Theme.faint
                        }
                        Label {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            text: consolePane.roundTripMs > 0 ? consolePane.roundTripMs + qsTr(" ms · Wi-Fi") : qsTr("— ms · Wi-Fi")
                            color: Theme.dim
                            font.family: Theme.body
                            font.pixelSize: 12
                        }
                        Item {
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: 14; implicitHeight: 14
                            Image {
                                id: rttIcon
                                anchors.fill: parent
                                source: "qrc:/icons/dock/activity.svg"
                                sourceSize: Qt.size(28, 28)
                                visible: false
                            }
                            MultiEffect {
                                anchors.fill: rttIcon
                                source: rttIcon
                                colorization: 1.0
                                colorizationColor: Theme.faint
                                visible: rttIcon.status === Image.Ready
                            }
                        }
                    }
                }
            }

            // --- pages take the rest of the height
            Loader {
                anchors { left: parent.left; right: parent.right; top: header.bottom; bottom: footer.top }
                anchors.leftMargin: consolePane.gutter
                anchors.rightMargin: consolePane.gutter
                active: consolePane.page === 0
                visible: active
                sourceComponent: consolesPage
            }
            Loader {
                anchors { left: parent.left; right: parent.right; top: header.bottom; bottom: footer.top }
                anchors.leftMargin: consolePane.gutter
                anchors.rightMargin: consolePane.gutter
                active: consolePane.page === 1
                visible: active
                sourceComponent: libraryPage
            }
            Loader {
                anchors { left: parent.left; right: parent.right; top: header.bottom; bottom: footer.top }
                anchors.leftMargin: consolePane.gutter
                anchors.rightMargin: consolePane.gutter
                active: consolePane.page === 2
                visible: active
                sourceComponent: activityPage
            }
            Loader {
                anchors { left: parent.left; right: parent.right; top: header.bottom; bottom: footer.top }
                anchors.leftMargin: consolePane.gutter
                anchors.rightMargin: consolePane.gutter
                active: consolePane.page === 3
                visible: active
                sourceComponent: settingsPage
            }

            // --- footer at the very bottom
            Item {
                id: footer
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                anchors.leftMargin: consolePane.gutter
                anchors.rightMargin: consolePane.gutter
                height: 34
                Label {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Wi-Fi Guard %1 · %2 ms to console")
                        .arg(Chiaki.awdlActive ? qsTr("on") : qsTr("off"))
                        .arg(consolePane.roundTripMs > 0 ? consolePane.roundTripMs : "—")
                    color: Theme.faint
                    font.family: Theme.body
                    font.pixelSize: 11
                }
            }
        }
    }

    // ------------------------------------------------------------------ settings page
    // The settings live inside the home shell (page 3): the app sidebar stays open on
    // the left exactly as in the design, the settings content fills the main area.
    Component {
        id: settingsPage

        SettingsDialog {
            anchors.fill: parent
            embedded: true
            // dev preview aid: ROBZPLAY_UI_PREVIEW=home-settings-<tab> opens that settings tab
            startSection: Chiaki.uiPreview.startsWith("home-settings-") ? parseInt(Chiaki.uiPreview.slice(14)) : 0
            onBackRequested: consolePane.page = 0
        }
    }

    // ------------------------------------------------------------------ consoles page
    // Kadence Clean design ("Consoles Dashboard"): hero card for the focused console,
    // one row per console, then Last session + Quick actions. All actions and data are
    // the real ones (hosts, frame generation settings, diagnostics).
    Component {
        id: consolesPage

        ColumnLayout {
            spacing: 16

            // --- hero: the focused console
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 150
                radius: 20
                color: Theme.panel
                border.color: Theme.line

                RowLayout {
                    anchors { fill: parent; margins: 26 }
                    spacing: 22

                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 88; implicitHeight: 88
                        radius: 20
                        color: Theme.ink2
                        Image {
                            id: heroIcon
                            anchors.centerIn: parent
                            width: 40; height: 40
                            fillMode: Image.PreserveAspectFit
                            source: consolePane.currentHost && consolePane.currentHost.ps5 ? "qrc:/icons/dock/monitor.svg" : "qrc:/icons/dock/layers.svg"
                            sourceSize: Qt.size(80, 80)
                            visible: false
                        }
                        MultiEffect {
                            anchors.fill: heroIcon
                            source: heroIcon
                            colorization: 1.0
                            colorizationColor: consolePane.activeStatusColor()
                            visible: heroIcon.status === Image.Ready
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 3
                        RowLayout {
                            spacing: 8
                            Rectangle {
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: 8; implicitHeight: 8; radius: 4
                                color: consolePane.activeStatusColor()
                            }
                            Label {
                                Layout.alignment: Qt.AlignVCenter
                                text: consolePane.activeStatus()
                                color: consolePane.activeStatusColor()
                                font.family: Theme.body
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }
                        }
                        Label {
                            Layout.fillWidth: true
                            text: consolePane.currentHost && consolePane.currentHost.name
                                ? consolePane.currentHost.name
                                : (consolePane.currentHost && consolePane.currentHost.ps5 ? "PlayStation 5" : "PlayStation 4")
                            color: Theme.txt
                            font.family: Theme.display
                            font.weight: Font.Bold
                            font.pixelSize: 28
                            font.letterSpacing: -0.5
                            elide: Text.ElideRight
                        }
                        Label {
                            Layout.fillWidth: true
                            text: [
                                consolePane.currentHost && consolePane.currentHost.address && !Chiaki.settings.streamerMode ? consolePane.currentHost.address : "",
                                consolePane.roundTripMs > 0 ? consolePane.roundTripMs + " ms" : "",
                                Chiaki.settings.frameGenEnabled ? qsTr("Frame generation on") : qsTr("Frame generation off")
                            ].filter(function(s) { return s.length > 0 }).join(" · ")
                            color: Theme.dim
                            font.family: Theme.body
                            font.pixelSize: 13
                            elide: Text.ElideRight
                        }
                    }

                    ColumnLayout {
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 8
                        PillButton {
                            Layout.alignment: Qt.AlignRight
                            implicitWidth: 172
                            primary: consolePane.currentHostUsable
                            text: consolePane.currentHostUsable ? qsTr("Start session  →") : qsTr("Set up")
                            enabled: consolePane.currentHost !== null
                            onClicked: if (consolePane.hostsView && consolePane.hostsView.currentItem) consolePane.hostsView.currentItem.connectToHost()
                        }
                        Label {
                            Layout.alignment: Qt.AlignRight
                            text: Chiaki.settings.frameGenEnabled ? qsTr("Frame generation on") : qsTr("Frame generation off")
                            color: Theme.faint
                            font.family: Theme.body
                            font.pixelSize: 11
                        }
                        RowLayout {
                            Layout.alignment: Qt.AlignRight
                            spacing: 4
                            Repeater {
                                model: [
                                    { label: qsTr("Stream only"), fps: 0 },
                                    { label: "60 FPS", fps: 60 },
                                    { label: "120 FPS", fps: 120 }
                                ]
                                Rectangle {
                                    id: modeChip
                                    required property var modelData
                                    readonly property bool on: modelData.fps === 0
                                        ? !Chiaki.settings.frameGenEnabled
                                        : (Chiaki.settings.frameGenEnabled && Chiaki.settings.frameGenTargetFps === modelData.fps)
                                    Layout.preferredWidth: 86
                                    implicitHeight: 28
                                    radius: 999
                                    color: modeChip.on ? Theme.accent : Theme.panel2
                                    border.width: 1
                                    border.color: Theme.line
                                    Behavior on color { ColorAnimation { duration: 110 } }
                                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                                    Label {
                                        anchors.centerIn: parent
                                        text: modeChip.modelData.label
                                        color: modeChip.on ? Theme.accentText : Theme.dim
                                        font.family: Theme.body
                                        font.pixelSize: 11
                                        font.weight: modeChip.on ? Font.DemiBold : Font.Normal
                                    }
                                    TapHandler {
                                        onTapped: {
                                            if (modeChip.modelData.fps === 0) {
                                                Chiaki.settings.frameGenEnabled = false;
                                            } else {
                                                Chiaki.settings.frameGenTargetFps = modeChip.modelData.fps;
                                                Chiaki.settings.frameGenEnabled = true;
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // --- consoles label + add link
            RowLayout {
                Layout.fillWidth: true
                Label {
                    text: qsTr("Consoles")
                    color: Theme.txt
                    font.family: Theme.display
                    font.weight: Font.Bold
                    font.pixelSize: 20
                    font.letterSpacing: -0.3
                }
                Item { Layout.fillWidth: true }
                AbstractButton {
                    id: addConsoleLink
                    implicitHeight: 28
                    focusPolicy: Qt.NoFocus
                    hoverEnabled: true
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    background: Item {}
                    contentItem: Label {
                        text: qsTr("Add a console")
                        color: Theme.accentBlue
                        font.family: Theme.body
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        verticalAlignment: Text.AlignVCenter
                    }
                    onClicked: root.showManualHostDialog()
                }
            }

            // --- console rows
            ListView {
                id: hostsView
                Layout.fillWidth: true
                Layout.preferredHeight: consolePane.visibleHosts > 0
                    ? Math.min(consolePane.visibleHosts, 3) * 76 + (Math.min(consolePane.visibleHosts, 3) - 1) * 12
                    : 120
                clip: true
                visible: !consolePane.previewEmpty
                spacing: 12
                model: Chiaki.hosts
                Component.onCompleted: consolePane.hostsView = hostsView
                onCountChanged: {
                    if (!hostsView.currentItem)
                        hostsView.incrementCurrentIndex();
                }
                delegate: Item {
                    id: delegateRow
                    visible: modelData.display
                    width: ListView.view ? ListView.view.width : 800
                    height: visible ? 76 : 0
                    readonly property bool cur: ListView.isCurrentItem
                    onCurChanged: if (cur) consolePane.currentHost = modelData

                    readonly property bool standby: modelData.state == "standby"
                    readonly property bool usable: (modelData.registered || modelData.duid) ? true : false
                    readonly property color stateColor: {
                        if (!usable)
                            return Theme.accent;
                        if (modelData.state == "ready")
                            return Theme.good;
                        return standby ? Theme.warn : Theme.faint;
                    }
                    readonly property string statusText: {
                        if (modelData.duid)
                            return modelData.discovered ? qsTr("Automatic registration") : qsTr("Remote via PSN");
                        if (modelData.state == "ready")
                            return modelData.registered ? qsTr("Ready") : qsTr("Not set up yet");
                        if (standby)
                            return qsTr("Sleeping");
                        return modelData.registered ? qsTr("Unlinked") : qsTr("Not set up yet");
                    }

                    function connectToHost() {
                        if (root.restartPending) { root.askRestart(); return; }
                        if (modelData.discovered)
                            Chiaki.connectToHost(index, modelData.name);
                        else
                            Chiaki.connectToHost(index);
                    }
                    function wakeUpHost() { if (!modelData.discovered && !modelData.duid) Chiaki.wakeUpHost(index); }
                    function deleteHost() {
                        if (modelData.manual)
                            root.showConfirmDialog(qsTr("Delete Console"), qsTr("Are you sure you want to delete this console?"), () => { Chiaki.deleteHost(index); });
                        else if (modelData.discovered && !modelData.registered)
                            root.showConfirmDialog(qsTr("Hide Console"), qsTr("Are you sure you want to hide this console?") + "\n\n" + qsTr("Note: You can unhide from the Consoles section of the Settings under Hidden Consoles"), () => Chiaki.hideHost(modelData.mac, modelData.name));
                    }
                    function setConsolePin() { root.showConsolePinDialog(index); }

                    Rectangle {
                        anchors.fill: parent
                        radius: 16
                        color: Theme.panel
                        border.width: delegateRow.cur ? 1.5 : 1
                        border.color: delegateRow.cur ? Theme.accent : Theme.line2
                    }

                    RowLayout {
                        anchors { fill: parent; leftMargin: 18; rightMargin: 18 }
                        spacing: 14

                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: 44; implicitHeight: 44
                            radius: 12
                            color: Theme.ink2
                            Image {
                                id: rowIcon
                                anchors.centerIn: parent
                                width: 22; height: 22
                                fillMode: Image.PreserveAspectFit
                                source: modelData.ps5 ? "qrc:/icons/dock/monitor.svg" : "qrc:/icons/dock/layers.svg"
                                sourceSize: Qt.size(48, 48)
                                visible: false
                                opacity: delegateRow.standby ? 0.45 : 0.9
                            }
                            MultiEffect {
                                anchors.fill: rowIcon
                                source: rowIcon
                                colorization: 1.0
                                colorizationColor: delegateRow.stateColor
                                opacity: rowIcon.opacity
                                visible: rowIcon.status === Image.Ready
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 1
                            Label {
                                Layout.fillWidth: true
                                text: modelData.name ? modelData.name : (modelData.ps5 ? "PlayStation 5" : "PlayStation 4")
                                color: Theme.txt
                                font.family: Theme.body
                                font.pixelSize: 16
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            Label {
                                Layout.fillWidth: true
                                visible: modelData.address && modelData.address.length > 0 && !Chiaki.settings.streamerMode
                                text: modelData.address
                                color: Theme.faint
                                font.family: Theme.body
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                        }

                        RowLayout {
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 7
                            Rectangle {
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: 7; implicitHeight: 7; radius: 3.5
                                color: delegateRow.stateColor
                            }
                            Label {
                                Layout.alignment: Qt.AlignVCenter
                                text: delegateRow.statusText
                                color: delegateRow.stateColor
                                font.family: Theme.body
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }
                        }

                        GhostButton {
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: 58
                            implicitHeight: 34
                            text: qsTr("PIN")
                            visible: modelData.registered
                            onClicked: delegateRow.setConsolePin()
                        }
                        GhostButton {
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: 72
                            implicitHeight: 34
                            text: modelData.manual ? qsTr("Delete") : qsTr("Hide")
                            visible: modelData.manual || (modelData.discovered && !modelData.registered)
                            onClicked: delegateRow.deleteHost()
                        }
                        PillButton {
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: 108
                            implicitHeight: 36
                            primary: delegateRow.usable
                            text: !delegateRow.usable ? qsTr("Set up")
                                : delegateRow.standby && !modelData.duid ? qsTr("Wake up")
                                : qsTr("Connect")
                            onClicked: delegateRow.connectToHost()
                        }
                    }
                }
            }

            // empty state (no console found yet)
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 120
                visible: consolePane.visibleHosts === 0 && !consolePane.previewEmpty
                radius: 16
                color: "transparent"
                border.width: 1
                border.color: Theme.line2
                ColumnLayout {
                    anchors.centerIn: parent
                    spacing: 10
                    Label {
                        Layout.alignment: Qt.AlignHCenter
                        text: Chiaki.discoveryEnabled ? qsTr("Looking for PlayStation consoles on your network…") : qsTr("Console search is switched off.")
                        color: Theme.dim
                        font.family: Theme.body
                        font.pixelSize: 14
                    }
                    PillButton {
                        Layout.alignment: Qt.AlignHCenter
                        implicitWidth: 150
                        text: qsTr("Add a console")
                        onClicked: root.showManualHostDialog()
                    }
                }
            }

            // --- bottom: last session + quick actions
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 212
                spacing: 16

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 560
                    radius: 20
                    color: Theme.panel
                    border.color: Theme.line

                    ColumnLayout {
                        anchors { fill: parent; margins: 24 }
                        spacing: 0

                        RowLayout {
                            Layout.fillWidth: true
                            Label {
                                Layout.fillWidth: true
                                text: qsTr("Last session")
                                color: Theme.txt
                                font.family: Theme.body
                                font.pixelSize: 16
                                font.weight: Font.DemiBold
                            }
                            Label {
                                visible: consolePane.lastDuration.length > 0
                                text: consolePane.lastDuration
                                color: Theme.faint
                                font.family: Theme.body
                                font.pixelSize: 12
                            }
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 20
                            columns: 4
                            columnSpacing: 20
                            rowSpacing: 4

                            ColumnLayout {
                                spacing: 1
                                RowLayout {
                                    spacing: 4
                                    Label { text: consolePane.lastOneLow > 0 ? String(Math.round(consolePane.lastOneLow)) : "—"; color: Theme.txt; font.family: Theme.display; font.weight: Font.Bold; font.pixelSize: 26 }
                                    Label { text: "fps"; color: Theme.faint; font.pixelSize: 12; Layout.alignment: Qt.AlignBottom; Layout.bottomMargin: 3 }
                                }
                                Label { text: qsTr("1% low"); color: Theme.faint; font.pixelSize: 12 }
                            }
                            ColumnLayout {
                                spacing: 1
                                RowLayout {
                                    spacing: 4
                                    Label { text: consolePane.lastBitrate > 0 ? String(Math.round(consolePane.lastBitrate)) : "—"; color: Theme.txt; font.family: Theme.display; font.weight: Font.Bold; font.pixelSize: 26 }
                                    Label { text: "Mbps"; color: Theme.faint; font.pixelSize: 12; Layout.alignment: Qt.AlignBottom; Layout.bottomMargin: 3 }
                                }
                                Label { text: qsTr("avg bitrate"); color: Theme.faint; font.pixelSize: 12 }
                            }
                            ColumnLayout {
                                spacing: 1
                                RowLayout {
                                    spacing: 4
                                    Label { text: "—"; color: Theme.txt; font.family: Theme.display; font.weight: Font.Bold; font.pixelSize: 26 }
                                    Label { text: "%"; color: Theme.faint; font.pixelSize: 12; Layout.alignment: Qt.AlignBottom; Layout.bottomMargin: 3 }
                                }
                                Label { text: qsTr("late frames"); color: Theme.faint; font.pixelSize: 12 }
                            }
                            ColumnLayout {
                                spacing: 1
                                RowLayout {
                                    spacing: 4
                                    Label { text: consolePane.lastLongGaps >= 0 ? String(consolePane.lastLongGaps) : "—"; color: Theme.warn; font.family: Theme.display; font.weight: Font.Bold; font.pixelSize: 26 }
                                }
                                Label { text: qsTr("long gaps"); color: Theme.faint; font.pixelSize: 12 }
                            }
                        }

                        Item { Layout.fillHeight: true }

                        Canvas {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 36
                            onPaint: {
                                var ctx = getContext("2d");
                                ctx.clearRect(0, 0, width, height);
                                ctx.strokeStyle = Theme.accentBlue;
                                ctx.lineWidth = 2;
                                ctx.beginPath();
                                for (var i = 0; i <= 10; ++i) {
                                    var x = width * i / 10;
                                    var y = height * (0.55 - 0.22 * Math.sin(i * 1.25 + 0.6));
                                    if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
                                }
                                ctx.stroke();
                            }
                            Component.onCompleted: requestPaint()
                            onWidthChanged: requestPaint()
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 460
                    radius: 20
                    color: Theme.panel
                    border.color: Theme.line

                    ColumnLayout {
                        anchors { fill: parent; margins: 20 }
                        spacing: 4
                        Label {
                            Layout.bottomMargin: 8
                            text: qsTr("Quick actions")
                            color: Theme.txt
                            font.family: Theme.body
                            font.pixelSize: 16
                            font.weight: Font.DemiBold
                        }
                        QuickAction {
                            Layout.fillWidth: true
                            title: qsTr("Save diagnostics")
                            subtitle: qsTr("Export network & frame pacing report")
                            glyph: "qrc:/icons/dock/activity.svg"
                            onClicked: Chiaki.saveDiagnostics()
                        }
                        QuickAction {
                            Layout.fillWidth: true
                            title: qsTr("Open log folder")
                            subtitle: qsTr("Inspect raw stream & decoder logs")
                            glyph: "qrc:/icons/dock/layers.svg"
                            onClicked: Chiaki.settings.openLogFolder()
                        }
                        QuickAction {
                            Layout.fillWidth: true
                            title: qsTr("Test frame generation")
                            subtitle: qsTr("Benchmark 30 to 60 FPS interpolation")
                            glyph: "qrc:/icons/dock/gem.svg"
                            onClicked: Chiaki.settings.applyRecommendedSettings()
                        }
                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------------ library page
    Component {
        id: libraryPage

        ColumnLayout {
            spacing: 16

            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Repeater {
                    model: [qsTr("All"), qsTr("Favorites"), qsTr("Recently played"), "PS5", "PS4"]
                    Rectangle {
                        required property int index
                        required property string modelData
                        implicitWidth: chipLabel.implicitWidth + 30
                        implicitHeight: 32
                        radius: 16
                        color: consolePane.libraryFilter === index ? Theme.txt : "transparent"
                        border.width: consolePane.libraryFilter === index ? 0 : 1
                        border.color: Theme.line
                        Label {
                            id: chipLabel
                            anchors.centerIn: parent
                            text: modelData
                            color: consolePane.libraryFilter === index ? Theme.ink : Theme.dim
                            font.family: Theme.body
                            font.pixelSize: 13
                        }
                        TapHandler { onTapped: consolePane.libraryFilter = index }
                    }
                }
                Item { Layout.fillWidth: true }
            }

            // featured game
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 16
                visible: consolePane.featuredGame() !== null

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 3
                    Layout.fillHeight: true
                    radius: 18
                    color: Theme.panel
                    border.color: Theme.line2
                    ColumnLayout {
                        anchors { fill: parent; margins: 24 }
                        spacing: 0
                        RowLayout {
                            Layout.fillWidth: true
                            Rectangle {
                                implicitWidth: gchip.implicitWidth + 22; implicitHeight: 26; radius: 7
                                color: Theme.ink2; border.color: Theme.line
                                Label {
                                    id: gchip
                                    anchors.centerIn: parent
                                    text: (consolePane.featuredGame() && consolePane.featuredGame().ps5 ? "PS5" : "PS4")
                                    color: Theme.dim
                                    font.family: Theme.mono
                                    font.pixelSize: 10
                                }
                            }
                            Item { Layout.fillWidth: true }
                            Label { text: qsTr("Ray tracing · HDR"); color: Theme.faint; font.family: Theme.mono; font.pixelSize: 10 }
                        }
                        Item { Layout.fillHeight: true }
                        AbstractButton {
                            implicitWidth: 64; implicitHeight: 64
                            focusPolicy: Qt.NoFocus
                            hoverEnabled: true
                            HoverHandler { cursorShape: Qt.PointingHandCursor }
                            onClicked: if (consolePane.hostsView && consolePane.hostsView.currentItem) consolePane.hostsView.currentItem.connectToHost()
                            background: Rectangle { radius: 32; color: parent.hovered ? Theme.accentHover : Theme.accent }
                            contentItem: Label { text: "▶"; color: Theme.accentText; font.pixelSize: 20; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
                        }
                        Label {
                            Layout.fillWidth: true
                            Layout.topMargin: 12
                            text: consolePane.featuredGame() ? consolePane.featuredGame().name : ""
                            color: Theme.txt
                            font.family: Theme.display
                            font.weight: Font.Bold
                            font.pixelSize: 40
                            font.letterSpacing: -1
                            elide: Text.ElideRight
                        }
                        Label {
                            Layout.fillWidth: true
                            text: consolePane.featuredGame() && consolePane.featuredGame().consoleName ? consolePane.featuredGame().consoleName : ""
                            color: Theme.dim
                            font.family: Theme.body
                            font.pixelSize: 13
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 2
                    Layout.fillHeight: true
                    radius: 18
                    color: Theme.panel
                    border.color: Theme.line2
                    ColumnLayout {
                        anchors { fill: parent; margins: 24 }
                        spacing: 10
                        Label {
                            Layout.fillWidth: true
                            text: qsTr("CONTINUE PLAYING")
                            color: Theme.accent
                            font.family: Theme.mono
                            font.pixelSize: 10
                            font.letterSpacing: 1.2
                        }
                        Label {
                            Layout.fillWidth: true
                            text: consolePane.featuredGame() ? consolePane.featuredGame().name : ""
                            color: Theme.txt
                            font.family: Theme.display
                            font.weight: Font.Bold
                            font.pixelSize: 28
                            font.letterSpacing: -0.7
                            elide: Text.ElideRight
                        }
                        Label {
                            Layout.fillWidth: true
                            text: consolePane.featuredGame() && consolePane.featuredGame().address ? consolePane.featuredGame().address : ""
                            color: Theme.dim
                            font.family: Theme.mono
                            font.pixelSize: 11
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.topMargin: 6
                            implicitHeight: 3
                            radius: 2
                            color: Theme.line
                            Rectangle { width: parent.width * 0.4; height: parent.height; radius: 2; color: Theme.accent }
                        }
                        Item { Layout.fillHeight: true }
                        PillButton {
                            Layout.fillWidth: true
                            primary: true
                            text: qsTr("Resume stream")
                            onClicked: if (consolePane.hostsView && consolePane.hostsView.currentItem) consolePane.hostsView.currentItem.connectToHost()
                        }
                    }
                }
            }

            // empty state
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: consolePane.featuredGame() === null
                spacing: 10
                Item { Layout.fillHeight: true }
                Label {
                    Layout.alignment: Qt.AlignHCenter
                    text: qsTr("No games to show yet")
                    color: Theme.txt
                    font.family: Theme.display
                    font.weight: Font.Bold
                    font.pixelSize: 22
                }
                Label {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.maximumWidth: 520
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: qsTr("A console that is running a game shows up here. Link and start a console from the Consoles page.")
                    color: Theme.dim
                    font.family: Theme.body
                    font.pixelSize: 13
                }
                Item { Layout.fillHeight: true }
            }
        }
    }

    property int libraryFilter: 0

    // ------------------------------------------------------------------ activity page
    Component {
        id: activityPage

        ColumnLayout {
            spacing: 16

            RowLayout {
                Layout.fillWidth: true
                spacing: 14
                StatCard { Layout.fillWidth: true; eyebrow: qsTr("Sessions"); value: "—"; note: qsTr("recorded while Kadence runs") }
                StatCard { Layout.fillWidth: true; eyebrow: qsTr("Time streamed"); value: consolePane.lastDuration.length > 0 ? consolePane.lastDuration : "—"; note: qsTr("last session") }
                StatCard { Layout.fillWidth: true; eyebrow: qsTr("Avg 1% low"); value: consolePane.lastOneLow > 0 ? String(Math.round(consolePane.lastOneLow)) : "—"; unit: "fps"; note: qsTr("last session") }
                StatCard { Layout.fillWidth: true; eyebrow: qsTr("Long gaps"); value: consolePane.lastLongGaps >= 0 ? String(consolePane.lastLongGaps) : "—"; note: qsTr("last session"); tint: Theme.warn }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 16

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 2
                    Layout.fillHeight: true
                    radius: 18
                    color: Theme.panel
                    border.color: Theme.line2
                    ColumnLayout {
                        anchors { fill: parent; margins: 24 }
                        spacing: 16
                        ColumnLayout {
                            spacing: 2
                            Label { text: qsTr("Stream health"); color: Theme.txt; font.family: Theme.display; font.weight: Font.Bold; font.pixelSize: 18 }
                            Label { text: qsTr("Last session"); color: Theme.faint; font.family: Theme.mono; font.pixelSize: 11 }
                        }
                        HealthBar { Layout.fillWidth: true; label: qsTr("Late frames"); value: "—"; fraction: 0.05; tint: Theme.accent }
                        HealthBar { Layout.fillWidth: true; label: qsTr("Long gaps"); value: consolePane.lastLongGaps >= 0 ? String(consolePane.lastLongGaps) : "—"; fraction: 0.2; tint: Theme.warn }
                        HealthBar { Layout.fillWidth: true; label: qsTr("Avg bitrate"); value: consolePane.lastBitrate > 0 ? Math.round(consolePane.lastBitrate) + " Mbps" : "—"; fraction: consolePane.lastBitrate / 150; tint: Theme.accent }
                        HealthBar { Layout.fillWidth: true; label: qsTr("1% low"); value: consolePane.lastOneLow > 0 ? Math.round(consolePane.lastOneLow) + " fps" : "—"; fraction: consolePane.lastOneLow / 120; tint: Theme.accent }
                        Item { Layout.fillHeight: true }
                        Label {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            text: qsTr("Kadence writes one summary per session, kept with the diagnostics. Open the log folder to attach one to a report.")
                            color: Theme.faint
                            font.family: Theme.body
                            font.pixelSize: 12
                        }
                        CardAction { text: qsTr("Open log folder"); onClicked: Chiaki.settings.openLogFolder() }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 18
                    color: Theme.panel
                    border.color: Theme.line2
                    ColumnLayout {
                        anchors { fill: parent; margins: 24 }
                        spacing: 12
                        Eyebrow { text: qsTr("Quick actions") }
                        QuickAction {
                            Layout.fillWidth: true
                            title: qsTr("Save diagnostics")
                            subtitle: qsTr("One file with logs, settings and system info")
                            glyph: "qrc:/icons/dock/activity.svg"
                            onClicked: Chiaki.saveDiagnostics()
                        }
                        QuickAction {
                            Layout.fillWidth: true
                            title: qsTr("Open log folder")
                            subtitle: qsTr("The last session log, ready to attach")
                            glyph: "qrc:/icons/dock/layers.svg"
                            onClicked: Chiaki.settings.openLogFolder()
                        }
                        QuickAction {
                            Layout.fillWidth: true
                            title: qsTr("Test frame generation")
                            subtitle: qsTr("Run the built-in check on a 60 FPS sample")
                            glyph: "qrc:/icons/dock/gem.svg"
                            onClicked: Chiaki.settings.applyRecommendedSettings()
                        }
                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }

    component StatCard: Rectangle {
        property string eyebrow: ""
        property string value: ""
        property string unit: ""
        property string note: ""
        property color tint: Theme.txt
        implicitHeight: 104
        radius: 13
        color: Theme.panel
        border.color: Theme.line2
        ColumnLayout {
            anchors { fill: parent; margins: 18 }
            spacing: 2
            Eyebrow { text: parent.parent.eyebrow }
            RowLayout {
                spacing: 5
                Label {
                    text: parent.parent.parent.value
                    color: parent.parent.parent.tint
                    font.family: Theme.display
                    font.weight: Font.Bold
                    font.pixelSize: 32
                    font.letterSpacing: -0.8
                }
                Label {
                    visible: parent.parent.parent.unit.length > 0
                    text: parent.parent.parent.unit
                    color: Theme.faint
                    font.family: Theme.body
                    font.pixelSize: 11
                    Layout.alignment: Qt.AlignBottom
                    Layout.bottomMargin: 4
                }
            }
            Label {
                Layout.fillWidth: true
                text: parent.parent.note
                color: Theme.faint
                font.family: Theme.body
                font.pixelSize: 11
                elide: Text.ElideRight
            }
        }
    }

    component HealthBar: ColumnLayout {
        property string label: ""
        property string value: ""
        property real fraction: 0
        property color tint: Theme.accent
        spacing: 6
        Label { Layout.fillWidth: true; text: parent.label; color: Theme.dim; font.family: Theme.body; font.pixelSize: 13 }
        Label { Layout.fillWidth: true; text: parent.value; color: Theme.txt; font.family: Theme.mono; font.pixelSize: 11; horizontalAlignment: Text.AlignRight }
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 5
            radius: 3
            color: Theme.line
            Rectangle {
                width: Math.max(0, Math.min(1, parent.parent.fraction)) * parent.width
                height: parent.height
                radius: 3
                color: parent.parent.tint
            }
        }
    }

    // ------------------------------------------------------------------ update
    function offerUpdate() {
        if (!Chiaki.updater.available || updatePopup.opened || communityPopup.opened)
            return;
        if (root.updateOfferedVersion === Chiaki.updater.latestVersion)
            return;
        if (consolePane.StackView.status !== StackView.Active)
            return;
        root.updateOfferedVersion = Chiaki.updater.latestVersion;
        updatePopup.open();
    }

    Timer {
        id: updateOfferTimer
        interval: 1500
        onTriggered: consolePane.offerUpdate()
    }

    Connections {
        target: Chiaki.updater
        function onOffered() { updateOfferTimer.restart(); }
        function onManualResult(result) {
            if (result === "available") {
                consolePane.updateCheckNote = "";
                root.updateOfferedVersion = Chiaki.updater.latestVersion;
                updatePopup.open();
                return;
            }
            consolePane.updateCheckNote = result;
            updateCheckNoteTimer.restart();
        }
    }

    property string updateCheckNote: ""
    Timer {
        id: updateCheckNoteTimer
        interval: 6000
        onTriggered: consolePane.updateCheckNote = ""
    }

    Popup {
        id: updatePopup
        readonly property bool busy: Chiaki.updater.state === "downloading" || Chiaki.updater.state === "starting"
        parent: Overlay.overlay
        x: Math.round((root.width - width) / 2)
        y: Math.round((root.height - height) / 2)
        width: Math.max(420, Math.min(700, root.width - 64))
        height: Math.max(300, Math.min(updateColumn.implicitHeight + 2 * padding, root.height - 64))
        padding: 30
        modal: true
        focus: true
        closePolicy: busy ? Popup.NoAutoClose : (Popup.CloseOnEscape | Popup.CloseOnPressOutside)
        onOpened: updateColumn.forceActiveFocus(Qt.TabFocusReason)
        onClosed: consolePane.forceActiveFocus(Qt.TabFocusReason)
        Overlay.modal: Rectangle { color: "#A6000000" }
        background: Rectangle { radius: Theme.radiusDialog; color: Theme.panel; border.color: Theme.line }
        contentItem: ColumnLayout {
            id: updateColumn
            spacing: 16
            Keys.onReturnPressed: if (!updatePopup.busy) Chiaki.updater.install()
            Keys.onEscapePressed: {
                if (Chiaki.updater.state === "downloading") Chiaki.updater.cancel();
                else if (!updatePopup.busy) updatePopup.close();
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 16
                Rectangle {
                    implicitWidth: 52; implicitHeight: 52; radius: 14; color: Theme.accent
                    Label { anchors.centerIn: parent; text: "K"; color: Theme.accentText; font.family: Theme.body; font.weight: Font.Bold; font.pixelSize: 26 }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Label {
                        Layout.fillWidth: true
                        text: qsTr("New version: %1").arg(Chiaki.updater.latestVersion)
                        font.family: Theme.display; font.weight: Font.Bold; font.pixelSize: 26; font.letterSpacing: -0.6
                        color: Theme.txt; elide: Text.ElideRight
                    }
                    Label { Layout.fillWidth: true; text: qsTr("You are using %1").arg(Chiaki.updater.currentVersion); font.family: Theme.body; font.pixelSize: 14; color: Theme.dim }
                }
            }
            Label { text: qsTr("What's new"); font.family: Theme.body; font.pixelSize: 14; font.weight: Font.DemiBold; color: Theme.dim }
            Rectangle {
                Layout.fillWidth: true; Layout.fillHeight: true
                Layout.preferredHeight: Math.min(notesText.implicitHeight + 32, 320); Layout.minimumHeight: 80
                radius: Theme.radiusCard; color: Theme.ink2; border.color: Theme.line
                Flickable {
                    id: notesFlick
                    anchors { fill: parent; margins: 16 }
                    clip: true; contentWidth: width; contentHeight: notesText.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar { policy: notesFlick.contentHeight > notesFlick.height ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff }
                    Text {
                        id: notesText
                        width: notesFlick.width - 12
                        text: Chiaki.updater.notes
                        textFormat: Text.MarkdownText
                        wrapMode: Text.Wrap
                        color: Theme.txt; linkColor: Theme.accent
                        font.family: Theme.body; font.pixelSize: 14; lineHeight: 1.2
                        onLinkActivated: (link) => Qt.openUrlExternally(link)
                    }
                }
            }
            ColumnLayout {
                Layout.fillWidth: true; spacing: 6; visible: updatePopup.busy
                Rectangle {
                    Layout.fillWidth: true; implicitHeight: 8; radius: 4; color: Theme.ink2
                    Rectangle { width: parent.width * Math.max(0, Math.min(1, Chiaki.updater.progress)); height: parent.height; radius: 4; color: Theme.accent }
                }
                Label {
                    text: Chiaki.updater.state === "starting" ? qsTr("Starting the installer…")
                        : qsTr("Downloading %1 of %2 MB").arg(Chiaki.updater.downloadedMb.toFixed(0)).arg(Chiaki.updater.sizeMb.toFixed(0))
                    font.family: Theme.body; font.pixelSize: 13; color: Theme.dim
                }
            }
            Label {
                Layout.fillWidth: true; visible: Chiaki.updater.state === "error"
                text: Chiaki.updater.errorText; color: Theme.warn; font.family: Theme.body; font.pixelSize: 13; wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true; Layout.topMargin: 4; spacing: 10
                CardAction { visible: !updatePopup.busy; text: qsTr("Release page"); onClicked: Qt.openUrlExternally(Chiaki.updater.releaseUrl) }
                Item { Layout.fillWidth: true }
                CardAction { visible: !updatePopup.busy; text: qsTr("Skip this version"); onClicked: { Chiaki.updater.skip(); updatePopup.close(); } }
                CardAction { visible: !updatePopup.busy; text: qsTr("Later"); onClicked: updatePopup.close() }
                CardAction { visible: Chiaki.updater.state === "downloading"; text: qsTr("Cancel"); onClicked: Chiaki.updater.cancel() }
                PillButton {
                    implicitWidth: 150
                    enabled: !updatePopup.busy
                    opacity: enabled ? 1.0 : 0.5
                    primary: true
                    text: qsTr("Update now")
                    onClicked: Chiaki.updater.install()
                }
            }
        }
    }

    // ------------------------------------------------------------------ Robz Community
    function offerCommunity() {
        if (Chiaki.settings.communityJoined || root.communityOffered)
            return false;
        if (communityPopup.opened || updatePopup.opened)
            return false;
        if (consolePane.StackView.status !== StackView.Active)
            return false;
        root.communityOffered = true;
        communityPopup.open();
        return true;
    }

    Timer {
        id: communityOfferTimer
        interval: 4000
        repeat: true
        running: !Chiaki.settings.communityJoined && !root.communityOffered
        onTriggered: consolePane.offerCommunity()
    }

    Popup {
        id: communityPopup
        parent: Overlay.overlay
        x: Math.round((root.width - width) / 2)
        y: Math.round((root.height - height) / 2)
        width: Math.max(420, Math.min(620, root.width - 64))
        height: Math.min(communityColumn.implicitHeight + 2 * padding, root.height - 64)
        padding: 30
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        onOpened: communityColumn.forceActiveFocus(Qt.TabFocusReason)
        onClosed: { consolePane.forceActiveFocus(Qt.TabFocusReason); updateOfferTimer.restart(); }
        Overlay.modal: Rectangle { color: "#A6000000" }
        background: Rectangle { radius: Theme.radiusDialog; color: Theme.panel; border.color: Theme.line }
        contentItem: ColumnLayout {
            id: communityColumn
            spacing: 16
            Keys.onReturnPressed: communityJoin.clicked()
            Keys.onEscapePressed: communityPopup.close()
            RowLayout {
                Layout.fillWidth: true
                spacing: 16
                Rectangle {
                    implicitWidth: 56; implicitHeight: 56; radius: 14; color: Theme.ink2; border.width: 2; border.color: "#5865F2"
                    Image { anchors.centerIn: parent; source: "qrc:/icons/discord.svg"; sourceSize: Qt.size(32, 32) }
                }
                ColumnLayout {
                    Layout.fillWidth: true; spacing: 2
                    Label { Layout.fillWidth: true; text: "Robz Community"; font.family: Theme.display; font.weight: Font.Bold; font.pixelSize: 26; font.letterSpacing: -0.6; color: Theme.txt; elide: Text.ElideRight }
                    Label { Layout.fillWidth: true; text: qsTr("Our new Discord server"); font.family: Theme.body; font.pixelSize: 14; color: Theme.dim }
                }
            }
            Label {
                Layout.fillWidth: true
                text: qsTr("Kadence has a new home on Discord: Robz Community. Join us there for:")
                color: Theme.txt; font.family: Theme.body; font.pixelSize: 15; lineHeight: 1.2; wrapMode: Text.Wrap
            }
            ColumnLayout {
                Layout.fillWidth: true; spacing: 8
                Repeater {
                    model: [qsTr("Free technical support"), qsTr("Testing our new free apps")]
                    RowLayout {
                        required property string modelData
                        Layout.fillWidth: true; spacing: 10
                        Rectangle { implicitWidth: 8; implicitHeight: 8; radius: 4; color: Theme.accent }
                        Label { Layout.fillWidth: true; text: modelData; color: Theme.txt; font.family: Theme.body; font.pixelSize: 15; font.weight: Font.DemiBold; wrapMode: Text.Wrap }
                    }
                }
            }
            AbstractButton {
                id: communityLink
                property bool copied: false
                Layout.fillWidth: true; implicitHeight: 52
                focusPolicy: Qt.NoFocus; hoverEnabled: true
                HoverHandler { cursorShape: Qt.PointingHandCursor }
                onClicked: {
                    communityClipboard.text = consolePane.communityUrl;
                    communityClipboard.selectAll();
                    communityClipboard.copy();
                    communityLink.copied = true;
                    communityCopiedTimer.restart();
                }
                background: Rectangle {
                    radius: Theme.radiusField
                    color: communityLink.hovered ? Theme.panel2 : Theme.ink2
                    border.width: 1
                    border.color: communityLink.copied ? Theme.accent : (communityLink.hovered ? "#5865F2" : Theme.line)
                }
                contentItem: RowLayout {
                    spacing: 12
                    Label { Layout.fillWidth: true; Layout.leftMargin: 18; text: consolePane.communityUrl.replace("https://", ""); color: Theme.txt; font.family: Theme.mono; font.pixelSize: 14; elide: Text.ElideRight }
                    Label { Layout.rightMargin: 18; text: communityLink.copied ? qsTr("Copied") : qsTr("Click to copy"); color: communityLink.copied ? Theme.accent : Theme.faint; font.family: Theme.body; font.pixelSize: 12 }
                }
                Timer { id: communityCopiedTimer; interval: 2500; onTriggered: communityLink.copied = false }
                TextEdit { id: communityClipboard; visible: false }
            }
            RowLayout {
                Layout.fillWidth: true; Layout.topMargin: 4; spacing: 10
                Item { Layout.fillWidth: true }
                CardAction { text: qsTr("Not now"); onClicked: communityPopup.close() }
                PillButton {
                    id: communityJoin
                    implicitWidth: 200
                    primary: true
                    text: qsTr("Join the Discord")
                    onClicked: {
                        Chiaki.settings.communityJoined = true;
                        Qt.openUrlExternally(consolePane.communityUrl);
                        communityPopup.close();
                    }
                }
            }
        }
    }

    // cadencePhase drives the frame rhythm bars; it only runs while this page is shown
    property real cadencePhase: 0
    NumberAnimation on cadencePhase {
        from: 0
        to: 1
        duration: 1800
        loops: Animation.Infinite
        running: consolePane.StackView.status === StackView.Active && Qt.application.state === Qt.ApplicationActive
    }
}
