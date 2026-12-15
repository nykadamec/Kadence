import QtQuick

import org.streetpea.chiaking

// Draws the screen region the translation reads. Drag inside the frame to draw a new
// rectangle, drag it to move it, drag a corner to resize. Enter (or the Save button)
// stores it as the custom region, Esc (or Cancel) leaves the settings untouched.
// Coordinates are normalised to the stream frame, using the same letterboxed area the
// overlay draws the translated lines in, so what is drawn here is what gets read.
Item {
    id: editor

    property var translation: Chiaki.window ? Chiaki.window.translation : null

    readonly property int frameW: translation ? translation.frameWidth : 0
    readonly property int frameH: translation ? translation.frameHeight : 0
    readonly property var area: {
        if (frameW <= 0 || frameH <= 0)
            return Qt.rect(0, 0, width, height);
        if (Chiaki.window.videoMode === ChiakiWindow.VideoMode.Stretch)
            return Qt.rect(0, 0, width, height);
        const scale = Math.min(width / frameW, height / frameH);
        const w = frameW * scale;
        const h = frameH * scale;
        return Qt.rect((width - w) / 2, (height - h) / 2, w, h);
    }

    property string mode: "idle"
    property string corner: ""
    property real startX: 0
    property real startY: 0
    property real moveDX: 0
    property real moveDY: 0

    function clampX(v) { return Math.max(area.x, Math.min(area.x + area.width, v)); }
    function clampY(v) { return Math.max(area.y, Math.min(area.y + area.height, v)); }
    function loadFromSettings() {
        sel.x = area.x + Chiaki.settings.translateRegionX * area.width;
        sel.y = area.y + Chiaki.settings.translateRegionY * area.height;
        sel.width = Chiaki.settings.translateRegionW * area.width;
        sel.height = Chiaki.settings.translateRegionH * area.height;
        mode = "idle";
    }
    function save() {
        const x = Math.max(0, Math.min(1, (sel.x - area.x) / Math.max(1, area.width)));
        const y = Math.max(0, Math.min(1, (sel.y - area.y) / Math.max(1, area.height)));
        const w = Math.max(0.02, Math.min(1 - x, sel.width / Math.max(1, area.width)));
        const h = Math.max(0.02, Math.min(1 - y, sel.height / Math.max(1, area.height)));
        Chiaki.settings.setTranslateRegion(x, y, w, h);
        if (translation)
            translation.regionEditing = false;
    }
    function cancel() {
        if (translation)
            translation.regionEditing = false;
    }

    onVisibleChanged: {
        if (visible) {
            forceActiveFocus();
            loadFromSettings();
        }
    }
    Component.onCompleted: if (visible) loadFromSettings()

    Keys.onPressed: (event) => {
        if (event.key === Qt.Key_Escape) {
            cancel();
            event.accepted = true;
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            save();
            event.accepted = true;
        }
    }

    // Dim everything outside the chosen region so it is obvious what will be read.
    Rectangle {
        anchors.fill: parent
        color: "#80000000"
        visible: false
    }

    Rectangle {
        id: sel
        z: 5
        color: "#33ffffff"
        border.color: "#ffffff"
        border.width: 2

        function handle(c) {
            if (c === "tl") return Qt.point(x, y);
            if (c === "tr") return Qt.point(x + width, y);
            if (c === "bl") return Qt.point(x, y + height);
            return Qt.point(x + width, y + height);
        }

        Repeater {
            model: ["tl", "tr", "bl", "br"]
            delegate: Rectangle {
                required property string modelData
                readonly property point anchorPt: sel.handle(modelData)
                x: anchorPt.x - width / 2
                y: anchorPt.y - height / 2
                width: 16
                height: 16
                radius: 3
                color: "#ffffff"
                border.color: "#000000"
                border.width: 1
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.SizeAllCursor
                    onPressed: (mouse) => {
                        editor.mode = "resizing";
                        editor.corner = parent.parent.modelData;
                        editor.forceActiveFocus();
                        mouse.accepted = true;
                    }
                    onReleased: editor.mode = "idle"
                }
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.CrossCursor
        onPressed: (mouse) => {
            editor.forceActiveFocus();
            const px = editor.clampX(mouse.x);
            const py = editor.clampY(mouse.y);
            const inside = px >= sel.x && px <= sel.x + sel.width && py >= sel.y && py <= sel.y + sel.height;
            if (inside) {
                editor.mode = "moving";
                editor.moveDX = px - sel.x;
                editor.moveDY = py - sel.y;
            } else {
                editor.mode = "drawing";
                editor.startX = px;
                editor.startY = py;
                sel.x = px;
                sel.y = py;
                sel.width = 0;
                sel.height = 0;
            }
            mouse.accepted = true;
        }
        onPositionChanged: (mouse) => {
            const px = editor.clampX(mouse.x);
            const py = editor.clampY(mouse.y);
            if (editor.mode === "drawing") {
                sel.x = Math.min(editor.startX, px);
                sel.y = Math.min(editor.startY, py);
                sel.width = Math.abs(px - editor.startX);
                sel.height = Math.abs(py - editor.startY);
            } else if (editor.mode === "moving") {
                sel.x = Math.max(area.x, Math.min(area.x + area.width - sel.width, px - editor.moveDX));
                sel.y = Math.max(area.y, Math.min(area.y + area.height - sel.height, py - editor.moveDY));
            } else if (editor.mode === "resizing") {
                const c = editor.corner;
                if (c === "tl") {
                    const nw = Math.max(8, sel.x + sel.width - px);
                    const nh = Math.max(8, sel.y + sel.height - py);
                    sel.x = sel.x + sel.width - nw;
                    sel.y = sel.y + sel.height - nh;
                    sel.width = nw;
                    sel.height = nh;
                } else if (c === "tr") {
                    sel.width = Math.max(8, px - sel.x);
                    const nh = Math.max(8, sel.y + sel.height - py);
                    sel.y = sel.y + sel.height - nh;
                    sel.height = nh;
                } else if (c === "bl") {
                    const nw = Math.max(8, sel.x + sel.width - px);
                    sel.x = sel.x + sel.width - nw;
                    sel.width = nw;
                    sel.height = Math.max(8, py - sel.y);
                } else {
                    sel.width = Math.max(8, px - sel.x);
                    sel.height = Math.max(8, py - sel.y);
                }
            }
        }
        onReleased: {
            if (editor.mode === "drawing" && (sel.width < 8 || sel.height < 8))
                editor.loadFromSettings();
            editor.mode = "idle";
        }
    }

    // Hint + buttons, bottom centre over the stream.
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 16
        width: hintRow.implicitWidth + 24
        height: 40
        radius: 8
        color: "#cc000000"
        z: 10

        Row {
            id: hintRow
            anchors.centerIn: parent
            spacing: 12

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Drag to choose what gets translated — Enter saves, Esc cancels")
                color: "white"
                font.pixelSize: 14
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: saveText.implicitWidth + 18
                height: 28
                radius: 6
                color: "#3366cc"
                Text {
                    id: saveText
                    anchors.centerIn: parent
                    text: qsTr("Save")
                    color: "white"
                    font.pixelSize: 13
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: editor.save()
                }
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: cancelText.implicitWidth + 18
                height: 28
                radius: 6
                color: "#444444"
                Text {
                    id: cancelText
                    anchors.centerIn: parent
                    text: qsTr("Cancel")
                    color: "white"
                    font.pixelSize: 13
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: editor.cancel()
                }
            }
        }
    }
}
