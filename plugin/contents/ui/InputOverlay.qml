// Invisible layer the wallpaper inserts into the desktop containment, inside the folder view's
// loader: above the folder view, below the widgets (so widgets keep all their input).
//   mouse wheel            zoom around the pointer
//   touchpad scroll        zoom (same as the wheel)
//   touchpad pinch         zoom
//   touchscreen pinch      zoom around the fingers, and pan as they move (one finger drags to pan)
//   left drag on empty     pan (Shift/Ctrl drag still draws the folder view's selection rectangle)
//   Space                  freeze this screen's picture until Space again (others carry on)
// Everything else (right/middle click, presses on icons, modified presses) passes through to the
// desktop. A plain left click clears the icon selection, and press-and-hold still enters edit mode.
// A MouseArea is used rather than pointer handlers: handlers are offered every press under the
// pointer, even ones a widget on top will take, and they starve the folder view of presses. The
// pinch handlers sit on a child item, where they don't block clicks.
import QtQuick

MouseArea {
    id: ov
    anchors.fill: parent
    z: 100000

    property var wallpaper: null      // the WallpaperItem: canvasPoint(), zoomAt(), panBy(), locked
    property var folderLoader: null   // gives the grid (to leave icons alone) and the selection model
    readonly property var gridView: folderLoader && folderLoader.view && folderLoader.view.view
                                    ? folderLoader.view.view : null
    readonly property bool live: !!wallpaper && !wallpaper.locked && !wallpaper.frozenView

    acceptedButtons: Qt.LeftButton
    hoverEnabled: false
    preventStealing: true

    property point last
    property bool dragged: false

    // over a widget (applet container) rather than the empty desktop?
    function overWidget(x, y) {
        const layout = folderLoader ? folderLoader.parent : null;
        if (!layout || !layout.childAt)
            return false;
        const p = layout.mapFromItem(ov, x, y);
        const c = layout.childAt(p.x, p.y);
        return !!c && c !== folderLoader;
    }
    function overIcon() {
        const h = gridView ? gridView.hoveredItem : null;
        return !!(h && !h.blank);
    }

    onPressed: mouse => {
        if (!live || mouse.modifiers !== Qt.NoModifier || overIcon() || overWidget(mouse.x, mouse.y)) {
            mouse.accepted = false;      // folder view / desktop handles it
            return;
        }
        // A finger arrives as a mouse press synthesized from touch. Let a second finger's pinch take
        // the grab over from it; a real mouse keeps its drag.
        preventStealing = mouse.source === Qt.MouseEventNotSynthesized;
        last = Qt.point(mouse.x, mouse.y);
        dragged = false;
    }
    onPositionChanged: mouse => {
        if (!dragged && Math.hypot(mouse.x - last.x, mouse.y - last.y) < 4)
            return;
        dragged = true;
        cursorShape = Qt.ClosedHandCursor;
        wallpaper.panBy(mouse.x - last.x, mouse.y - last.y);
        last = Qt.point(mouse.x, mouse.y);
    }
    onReleased: mouse => {
        cursorShape = Qt.ArrowCursor;
        if (!dragged && folderLoader && folderLoader.model && folderLoader.model.clearSelection)
            folderLoader.model.clearSelection();
    }
    onPressAndHold: mouse => {
        // the desktop's own press-and-hold: enter edit mode when the layout allows it
        const layout = folderLoader ? folderLoader.parent : null;
        if (!dragged && layout && ("editMode" in layout) && layout.editModeCondition === 2 /* AfterPressAndHold */)
            layout.editMode = true;
    }
    onCanceled: cursorShape = Qt.ArrowCursor

    onWheel: wheel => {
        if (!live || wheel.modifiers !== Qt.NoModifier || overWidget(wheel.x, wheel.y)) {
            wheel.accepted = false;
            return;
        }
        // Scrolling always zooms. Mice on Wayland report pixelDelta too, so it can't tell a touchpad
        // apart; angleDelta is in 1/8 degree, 120 per notch, fractional for hi-res wheels/touchpads.
        const steps = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y / 120 : wheel.pixelDelta.y / 60;
        if (steps === 0) { wheel.accepted = false; return; }
        const c = wallpaper.canvasPoint(ov, wheel.x, wheel.y);
        wallpaper.zoomAt(c.x, c.y, Math.pow(1.2, steps));
        wheel.accepted = true;
    }

    // A window shortcut: each screen's desktop is its own window, so it freezes just that screen.
    // Text fields (a widget's, an icon being renamed) take Space first, as typing.
    Shortcut {
        sequence: "Space"
        context: Qt.WindowShortcut
        enabled: !!ov.wallpaper && !ov.wallpaper.locked
        onActivated: ov.wallpaper.toggleFreeze()
    }

    Item {
        anchors.fill: parent
        // Touchpad pinch arrives as a native gesture, which only pointer handlers receive. It doesn't
        // involve presses, so it can't starve anything.
        PinchHandler {
            target: null
            enabled: ov.live
            acceptedDevices: PointerDevice.TouchPad
            property real lastScale: 1
            onActiveChanged: lastScale = 1
            onActiveScaleChanged: {
                if (!active) return;
                const c = ov.wallpaper.canvasPoint(ov, centroid.position.x, centroid.position.y);
                ov.wallpaper.zoomAt(c.x, c.y, activeScale / lastScale);
                lastScale = activeScale;
            }
        }
        // Touchscreen pinch: needs two fingers, so a single touch still reaches the MouseArea (pan,
        // icons, press-and-hold). The second finger takes the grab from the MouseArea's drag. Zooms
        // around the point between the fingers and pans with it, so the image stays under them.
        PinchHandler {
            id: touchPinch
            target: null
            enabled: ov.live
            acceptedDevices: PointerDevice.TouchScreen
            minimumPointCount: 2
            maximumPointCount: 2
            property real lastScale: 1
            property point lastCentroid
            property bool skip: false    // started over a widget: leave it alone
            onActiveChanged: {
                if (!active) return;
                lastScale = activeScale;
                lastCentroid = centroid.position;
                skip = ov.overWidget(centroid.position.x, centroid.position.y);
                ov.cursorShape = Qt.ArrowCursor;
            }
            function update() {
                if (!active || skip || !ov.live) return;
                const p = centroid.position;
                if (p.x !== lastCentroid.x || p.y !== lastCentroid.y)
                    ov.wallpaper.panBy(p.x - lastCentroid.x, p.y - lastCentroid.y);
                if (activeScale !== lastScale) {
                    const c = ov.wallpaper.canvasPoint(ov, p.x, p.y);
                    ov.wallpaper.zoomAt(c.x, c.y, activeScale / lastScale);
                }
                lastCentroid = p;
                lastScale = activeScale;
            }
            onActiveScaleChanged: update()
            onCentroidChanged: update()
        }
    }
}
