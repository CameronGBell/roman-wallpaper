.pragma library
// State shared by every screen's wallpaper instance (Plasma runs all desktops in one QML engine),
// so a zoom or drag on one screen moves the whole span.

// Manual view set by the mouse: {imageId, cx, cy, vw, until}; null = follow the timeline.
var manual = null;
var listeners = [];

function getManual() { return manual; }
function setManual(m) { manual = m; }

// Where the timeline carries on from after the mouse let go (see main.qml makeResume); null = the
// default timeline.
var resume = null;
function getResume() { return resume; }
function setResume(r) { resume = r; }

function notify() {
    for (let i = 0; i < listeners.length; i++) {
        try { listeners[i](); } catch (e) { console.warn("roman.galactic:", e); }
    }
}
function listen(f) { listeners.push(f); }
function unlisten(f) {
    const i = listeners.indexOf(f);
    if (i >= 0) listeners.splice(i, 1);
}
