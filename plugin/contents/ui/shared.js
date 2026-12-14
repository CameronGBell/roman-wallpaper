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

// ---- pause while a fullscreen window (a game, a video) is open on any screen ----
// Each screen votes; the animation clock stops while any vote is true and resumes where it was.
var votes = {};
var pauses = [];        // [startMs, endMs or null] of each time the clock was stopped
function setVote(screen, v) {
    const was = isPaused();
    votes[screen] = v;
    updateClock();
    return isPaused() !== was;
}
// KeepStill stops the clock too, but isn't a vote: downloads carry on. null = no screen has loaded yet
var still = null;
function getStill() { return still; }
function setStill(s) { still = s; updateClock(); }
// FreezeKey: every screen holds still until it's pressed again; downloads carry on here too
var frozen = false;
function getFrozen() { return frozen; }
function setFrozen(f) { frozen = f; updateClock(); }
function updateClock() {
    const stop = isPaused() || still === true || frozen;
    const last = pauses.length ? pauses[pauses.length - 1] : null;
    const stopped = !!last && last[1] === null;
    if (stop && !stopped) pauses.push([Date.now(), null]);
    if (!stop && stopped) last[1] = Date.now();
}
function isPaused() {
    for (const k in votes) if (votes[k]) return true;
    return false;
}
// ms spent paused after `from` (up to now)
function pausedSince(from) {
    const now = Date.now();
    let t = 0;
    for (const [a, b] of pauses) {
        const e = b === null ? now : b;
        if (e > from) t += e - Math.max(a, from);
    }
    return t;
}
// animation seconds since `from` (real ms), not counting pauses
function activeSec(from) { return (Date.now() - from - pausedSince(from)) / 1000; }

// ---- spin mode: angle (degrees) = a0 + speed * active time since `since` (null = frozen) ----
var spin = { a0: 0, since: null };
function getSpin() { return spin; }
function setSpin(a0, since) { spin = { a0: a0, since: since }; }

// ---- the span the shared view is expressed in: {key, rect} (see main.qml updateCanvas) ----
var canvas = null;
function getCanvas() { return canvas; }
function setCanvas(c) { canvas = c; }

// ---- KDE's main screen {x, y} (its top left corner), published by the desktop on Plasma screen 0 ----
var mainScreen = null;
function getMainScreen() { return mainScreen; }
function setMainScreen(m) { mainScreen = m; }

// ---- ResumeWhereLeft (view states as made by main.qml viewState) ----
// the view when the screen locked, taken on unlock
var held = null;
function getHeld() { return held; }
function setHeld(h) { held = h; }
// when the newest view saved or restored so far was saved; older ones are never restored. -1 = none yet
var viewTime = -1;
function getViewTime() { return viewTime; }
function setViewTime(t) { viewTime = Math.max(viewTime, t); }
// a view restored moments ago, applied again if the screens are still settling
var pending = null, pendingUntil = 0;
function getPending() { return pending && Date.now() < pendingUntil ? pending : null; }
function setPending(p) { pending = p; pendingUntil = Date.now() + 20000; }
