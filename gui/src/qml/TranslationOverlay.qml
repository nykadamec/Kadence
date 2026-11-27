import QtQuick

import org.streetpea.chiaking

// Draws the translated lines where the game had them. The backend hands the boxes over
// normalised to the stream frame, so the same numbers land in the right place whatever the
// stream resolution, the window size or the size of the screen.
Item {
    id: overlay

    property var translation: Chiaki.window ? Chiaki.window.translation : null

    readonly property int frameW: translation ? translation.frameWidth : 0
    readonly property int frameH: translation ? translation.frameHeight : 0

    // Where the picture sits inside the window: the same fit libplacebo does for Normal.
    // Zoom crops the picture, so its lines can be a little off; Stretch uses the whole window.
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

    Repeater {
        model: overlay.translation ? overlay.translation.boxes : []

        delegate: Rectangle {
            id: line

            required property var modelData

            // a little room around the box, so the last and first letter of the original
            // are covered too
            readonly property real pad: Math.max(2, modelData.h * overlay.area.height * 0.14)

            x: overlay.area.x + modelData.x * overlay.area.width - pad
            y: overlay.area.y + modelData.y * overlay.area.height - pad
            width: modelData.w * overlay.area.width + 2 * pad
            height: modelData.h * overlay.area.height + 2 * pad
            color: modelData.bg
            radius: Math.min(4, height / 4)
            clip: true

            Text {
                anchors.fill: parent
                anchors.margins: line.pad * 0.5
                text: line.modelData.text
                color: line.modelData.fg
                wrapMode: Text.Wrap
                verticalAlignment: Text.AlignVCenter
                // the box is as tall as the original line was, so the translation keeps
                // roughly the same size as the text it replaces
                font.pixelSize: Math.max(8, Math.min(line.height * 0.62,
                    line.width / Math.max(3, line.modelData.text.length) * 1.75))
            }
        }
    }
}
