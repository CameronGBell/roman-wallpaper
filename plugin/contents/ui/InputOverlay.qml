// Invisible layer the wallpaper inserts into the desktop containment, inside the folder view's
// loader: above the folder view, below the widgets (so widgets keep all their input).
//   mouse wheel            zoom around the pointer (ScrollZoom, ScrollModifier)
//   touchpad scroll        zoom (same as the wheel)
//   touchpad pinch         zoom
//   left drag on empty     pan (DragButton, DragModifier)
//   Space                  freeze this screen's picture until pressed again (FreezeKey; others carry on)
// Everything else (other buttons, presses on icons, other modifiers) passes through to the desktop,
// so e.g. Shift/Ctrl drag still draws the folder view's selection rectangle. A plain left click
// clears the icon selection, and press-and-hold still enters edit mode.
// A MouseArea is used rather than pointer handlers: handlers are offered every press under the
// pointer, even ones a widget on top will take, and they starve the folder view of presses. The
// one handler (touchpad pinch) sits on a child item, where it doesn't block clicks.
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

    readonly property var cfg: wallpaper ? wallpaper.configuration : null
    readonly property int dragButton: cfg ? cfg.DragButton : Qt.LeftButton
    readonly property int dragModifier: cfg ? cfg.DragModifier : Qt.NoModifier
    readonly property bool plainLeft: dragButton === Qt.LeftButton && dragModifier === Qt.NoModifier
    // exactly this modifier held (the keypad counts as one in Qt, so mask)
    function held(modifiers, wanted) {
        return (modifiers & (Qt.ShiftModifier | Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) === wanted;
    }

    // a plain right press always belongs to the desktop's menu
    acceptedButtons: dragButton === Qt.RightButton && dragModifier === Qt.NoModifier ? Qt.NoButton : dragButton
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
        if (!live || !held(mouse.modifiers, dragModifier) || overIcon() || overWidget(mouse.x, mouse.y)) {
            mouse.accepted = false;      // folder view / desktop handles it
            return;
        }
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
        if (plainLeft && !dragged && folderLoader && folderLoader.model && folderLoader.model.clearSelection)
            folderLoader.model.clearSelection();
    }
    onPressAndHold: mouse => {
        // the desktop's own press-and-hold: enter edit mode when the layout allows it
        const layout = folderLoader ? folderLoader.parent : null;
        if (plainLeft && !dragged && layout && ("editMode" in layout) && layout.editModeCondition === 2 /* AfterPressAndHold */)
            layout.editMode = true;
    }
    onCanceled: cursorShape = Qt.ArrowCursor

    onWheel: wheel => {
        if (!live || !cfg.ScrollZoom || !held(wheel.modifiers, cfg.ScrollModifier) || overWidget(wheel.x, wheel.y)) {
            wheel.accepted = false;
            return;
        }
        // Mice on Wayland report pixelDelta too, so it can't tell a touchpad
        // apart; angleDelta is in 1/8 degree, 120 per notch, fractional for hi-res wheels/touchpads.
        // Qt turns Alt + scroll sideways.
        const side = cfg.ScrollModifier === Qt.AltModifier && wheel.angleDelta.y === 0;
        const angle = side ? wheel.angleDelta.x : wheel.angleDelta.y;
        const steps = angle !== 0 ? angle / 120 : (side ? wheel.pixelDelta.x : wheel.pixelDelta.y) / 60;
        if (steps === 0) { wheel.accepted = false; return; }
        const c = wallpaper.canvasPoint(ov, wheel.x, wheel.y);
        wallpaper.zoomAt(c.x, c.y, Math.pow(1.2, steps));
        wheel.accepted = true;
    }

    // A window shortcut: each screen's desktop is its own window, so it freezes just that screen.
    // Text fields (a widget's, an icon being renamed) take plain keys first, as typing.
    Shortcut {
        sequence: ov.cfg ? ov.cfg.FreezeKey : ""
        context: Qt.WindowShortcut
        enabled: !!ov.wallpaper && ov.cfg.FreezeKey !== "" && !ov.wallpaper.locked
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
    }
}
