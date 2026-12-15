import QtQuick

import org.streetpea.chiaking

// Draws the screen region the translation reads. Drag on the picture to draw a new
// rectangle (also when the current one covers everything), drag inside a smaller
// rectangle to move it, drag a corner handle to resize. Enter (or Save) stores it as
// the custom region, Esc (or Cancel) leaves the settings untouched. Coordinates are
// normalised to the stream frame, using the same letterboxed area the overlay draws
// the translated lines in, so what is drawn here is what gets read.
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
    // Rectangle as it was when a corner drag started; resizing always recomputes from it.
    property real origX: 0
    property real origY: 0
    property real origW: 0
    property real origH: 0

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
    function startResize(which) {
        corner = which;
        origX = sel.x;
        origY = sel.y;
        origW = sel.width;
        origH = sel.height;
        mode = "resizing";
    }
    function resizeTo(px, py) {
        const minSize = 12;
        let left = origX;
        let top = origY;
        let right = origX + origW;
        let bottom = origY + origH;
        if (corner === "tl" || corner === "bl")
            left = Math.max(area.x, Math.min(px, right - minSize));
        if (corner === "tr" || corner === "br")
            right = Math.min(area.x + area.width, Math.max(px, left + minSize));
        if (corner === "tl" || corner === "tr")
            top = Math.max(area.y, Math.min(py, bottom - minSize));
        if (corner === "bl" || corner === "br")
            bottom = Math.min(area.y + area.height, Math.max(py, top + minSize));
        sel.x = left;
        sel.y = top;
        sel.width = right - left;
        sel.height = bottom - top;
    }

    // While the window is streaming, every mouse and key event goes to the session unless
    // something asks for them back; without this the editor is painted over a stream that
    // eats the drag and both buttons. Grabbing is counted, so it has to be released exactly
    // once - hence the flag rather than a bare call in each handler.
    property bool grabbed: false
    function setGrabbed(on) {
        if (!Chiaki.window || on === grabbed)
            return;
        grabbed = on;
        if (on)
            Chiaki.window.grabInput();
        else
            Chiaki.window.releaseInput();
    }

    onVisibleChanged: {
        setGrabbed(visible);
        if (visible) {
            forceActiveFocus();
            loadFromSettings();
        }
    }
    Component.onCompleted: {
        if (visible) {
            setGrabbed(true);
            loadFromSettings();
        }
    }

    Keys.onPressed: (event) => {
        if (event.key === Qt.Key_Escape) {
            cancel();
            event.accepted = true;
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            save();
            event.accepted = true;
        }
    }

    readonly property int edgeZone: 20

    // The handles sit on the corners; grabbing the border moves the rectangle and
    // dragging anywhere else draws a new one.
    function nearBorder(px, py) {
        if (sel.width <= 0 || sel.height <= 0)
            return false;
        const inside = px >= sel.x && px <= sel.x + sel.width
            && py >= sel.y && py <= sel.y + sel.height;
        if (!inside)
            return false;
        const zone = Math.min(edgeZone, sel.width / 3, sel.height / 3);
        return px - sel.x <= zone || sel.x + sel.width - px <= zone
            || py - sel.y <= zone || sel.y + sel.height - py <= zone;
    }

    MouseArea {
        id: surface
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: editor.nearBorder(mouseX, mouseY) ? Qt.SizeAllCursor : Qt.CrossCursor
        onPressed: (mouse) => {
            editor.forceActiveFocus();
            const px = editor.clampX(mouse.x);
            const py = editor.clampY(mouse.y);
            // Drawing is the default: a press inside the rectangle used to try to move
            // it, and since a large rectangle has almost no room to move it looked as
            // if dragging did nothing at all.
            if (editor.nearBorder(px, py)) {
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
                editor.resizeTo(px, py);
            }
        }
        onReleased: {
            if (editor.mode === "drawing" && (sel.width < 8 || sel.height < 8))
                editor.loadFromSettings();
            editor.mode = "idle";
        }
    }

    Rectangle {
        id: sel
        z: 5
        color: "#33ffffff"
        border.color: "#ffffff"
        border.width: 2

        // The delegates are children of this rectangle, so their x/y are relative to it;
        // using the rectangle's own position here (as before) pushed every handle off-screen.
        Repeater {
            model: ["tl", "tr", "bl", "br"]
            delegate: Rectangle {
                id: handle
                required property string modelData
                readonly property string cornerName: modelData
                readonly property bool leftSide: cornerName === "tl" || cornerName === "bl"
                readonly property bool topSide: cornerName === "tl" || cornerName === "tr"
                x: leftSide ? -width / 2 : sel.width - width / 2
                y: topSide ? -height / 2 : sel.height - height / 2
                width: 18
                height: 18
                radius: 3
                color: "#ffffff"
                border.color: "#000000"
                border.width: 1
                MouseArea {
                    anchors.fill: parent
                    cursorShape: handle.cornerName === "tl" || handle.cornerName === "br"
                        ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor
                    onPressed: (mouse) => {
                        editor.forceActiveFocus();
                        editor.startResize(handle.cornerName);
                        mouse.accepted = true;
                    }
                    onPositionChanged: (mouse) => {
                        // The grab is on this handle, so its coordinates are local to it;
                        // map back into the editor before resizing.
                        const p = mapToItem(editor, mouse.x, mouse.y);
                        editor.resizeTo(editor.clampX(p.x), editor.clampY(p.y));
                    }
                    onReleased: editor.mode = "idle"
                }
            }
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
