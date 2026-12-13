/*
    One still picture (../images/picture.jpg) scaled to cover the bounding box of all screens; each
    screen shows its own part. Made for the Plasma login screen, which gives every screen the same
    wallpaper plugin and settings. Works with any screen layout.
*/
import QtQuick
import QtQuick.Window
import org.kde.plasma.plasmoid
import "../images/size.js" as Picture

WallpaperItem {
    id: root

    readonly property var span: {
        const ss = Qt.application.screens;
        let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
        for (let i = 0; i < ss.length; i++) {
            const s = ss[i];
            x0 = Math.min(x0, s.virtualX); y0 = Math.min(y0, s.virtualY);
            x1 = Math.max(x1, s.virtualX + s.width); y1 = Math.max(y1, s.virtualY + s.height);
        }
        return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
    }

    // The picture's scale and top left corner in the span, so that it always covers it. Its size comes
    // from a file install.sh writes: the Image below only loads this screen's part, to save video memory.
    readonly property real cover: Math.max(span.w / Picture.width, span.h / Picture.height)
    function offset(size, span, focus) {
        return Math.min(0, Math.max(span - size, span / 2 - size * focus));
    }
    readonly property real picX: offset(Picture.width * cover, span.w, root.configuration.FocusX)
    readonly property real picY: offset(Picture.height * cover, span.h, root.configuration.FocusY)

    Image {
        anchors.fill: parent
        source: root.width > 0 && root.height > 0 ? Qt.resolvedUrl("../images/picture.jpg") : ""   // not before there's a part to load
        sourceClipRect: Qt.rect((root.Screen.virtualX - root.span.x - root.picX) / root.cover,
                                (root.Screen.virtualY - root.span.y - root.picY) / root.cover,
                                root.width / root.cover, root.height / root.cover)
        fillMode: Image.Stretch
        smooth: true
    }
}
