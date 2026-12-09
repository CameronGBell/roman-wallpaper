/*
    Roman first-images wallpaper.

    One virtual view of the selected Deep Zoom image spans the bounding box of all screens.
    Each screen's instance computes the same view from the same clock (the later of login
    time and the moment the image was picked) and shows its own slice, so they stay in sync.

    Timeline: zoom exponentially from the widest frame inside the image's border to the end
    zoom over ZoomHours, ending centred on the image's focus point, then pan slowly on a
    Lissajous path that tours the whole image.

    The same plugin can be the lock screen wallpaper: there it reads the desktop's clock and settings
    (copied into kscreenlockerrc by syncLockScreen()) and downloads nothing. On the desktop, locking
    pauses the view; unlocking replays the launch reveal and (ResetZoomOnUnlock) restarts the zoom.

    On the empty desktop the mouse wheel / pinch zooms and dragging pans (InputOverlay.qml); the view
    is shared by all screens and glides back to the timeline after ManualHoldSeconds without input.

    Tiles come from TileRoot/<image id>/ (default ~/.local/share/roman-wallpaper/tiles); missing
    ones stream from the server while contents/code/get_image.py downloads, in the background, just
    the tiles this screen layout will show, in the order the timeline shows them.
*/
import QtCore
import QtQuick
import QtQuick.Window
import QtQuick.Effects
import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as P5Support
import "catalog.js" as Catalog
import "shared.js" as Shared

WallpaperItem {
    id: root

    // ---- selected image ----------------------------------------------------------------
    readonly property var image: {
        const id = root.configuration.ImageId;
        for (let i = 0; i < Catalog.images.length; i++)
            if (Catalog.images[i].id === id) return Catalog.images[i];
        return Catalog.images[0];
    }
    readonly property int rot: ((image.rotation || 0) % 360 + 360) % 360
    readonly property real imgW: image.width
    readonly property real imgH: image.height
    readonly property real rotW: rot === 90 || rot === 270 ? imgH : imgW   // rotated size
    readonly property real rotH: rot === 90 || rot === 270 ? imgW : imgH
    readonly property int baseLevel: Math.max(0, image.topLevel - Math.ceil(Math.log2(Math.max(imgW, imgH) / 1600)))
    readonly property int maxLevel: image.topLevel - 1   // half resolution is the finest we zoom to

    readonly property string tileRootPath: root.configuration.TileRoot
        || decodeURIComponent(StandardPaths.writableLocation(StandardPaths.GenericDataLocation).toString()
                              .replace(/^file:\/\//, "")) + "/roman-wallpaper/tiles"
    readonly property string tileRoot: "file://" + encodeURI(tileRootPath)
    readonly property int blurRadius: root.configuration.BlurRadius
    readonly property int margin: blurRadius + 8   // render past the edges so blur has no dark fringe

    // rotated-space point -> original-space point, and back
    function toOrig(x, y) {
        if (rot === 90) return [y, imgH - x];
        if (rot === 180) return [imgW - x, imgH - y];
        if (rot === 270) return [imgW - y, x];
        return [x, y];
    }
    function toRot(x, y) {
        if (rot === 90) return [imgH - y, x];
        if (rot === 180) return [imgW - x, imgH - y];
        if (rot === 270) return [y, imgW - x];
        return [x, y];
    }

    // kscreenlocker_greet runs this plugin when it's the lock screen wallpaper
    readonly property bool isGreeter: Qt.application.name === "kscreenlocker_greet"
    property bool ready: false    // set once startup is done, so setting changes made later propagate

    // ---- clock -----------------------------------------------------------------------------
    property real loginMs: isGreeter && root.configuration.SessionStartMs > 0 ? root.configuration.SessionStartMs
                                                                             : Date.now()
    property real resetMs: 0      // last unlock, when ResetZoomOnUnlock is on
    readonly property real clockStartMs: Math.max(loginMs, resetMs)
    function elapsedSec() {
        const start = Math.max(clockStartMs, root.configuration.StartedAt || 0);
        return (Date.now() - start) / 1000 + root.configuration.TimeOffsetHours * 3600;
    }

    P5Support.DataSource {
        id: shell
        engine: "executable"
        onNewData: (source, data) => {
            if (source === root.loginCmd) {
                const secs = parseInt(data["stdout"]);
                if (secs > 0 && secs * 1000 <= Date.now())
                    root.loginMs = secs * 1000;
                root.tick();
                lockSync.restart();
            } else if (source === root.lockWatchCmd) {
                disconnectSource(source);
                const out = String(data["stdout"]);
                if (out.indexOf("unlocked") >= 0) root.unlocked();
                else if (out.indexOf("locked") >= 0) root.lockedNow();
                lockWatchRearm.restart();
                return;
            }
            disconnectSource(source);
        }
        function run(cmd) { connectSource(cmd); }
    }
    readonly property string loginCmd: 'date -d "$(loginctl show-session "$XDG_SESSION_ID" -p Timestamp --value)" +%s'

    // ---- background download of the selected image --------------------------------------------
    function q(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'"; }
    // The downloader replays the timeline for this screen layout and fetches only the tiles it will
    // show, earliest first. It exits at once if that exact plan already finished; flock keeps it to
    // one copy per image however many screens ask.
    function startDownload() {
        if (isGreeter)
            return;
        const script = decodeURIComponent(Qt.resolvedUrl("../code/get_image.py").toString().replace("file://", ""));
        const dir = tileRootPath + "/" + image.id;
        const ss = Qt.application.screens, scr = [];
        for (let i = 0; i < ss.length; i++)
            scr.push([ss[i].virtualX, ss[i].virtualY, ss[i].width, ss[i].height, ss[i].devicePixelRatio]);
        const cfg = root.configuration;
        shell.run("d=" + q(dir) + "; mkdir -p \"$d\" && "
                  + "setsid -f flock -n \"$d/.lock\" python3 -I " + q(script) + " " + q(tileRootPath) + " "
                  + q(image.id) + " --screens " + q(JSON.stringify(scr))
                  + " --zoom-hours " + cfg.ZoomHours + " --end-px " + cfg.EndImagePxPerPhysicalPx
                  + " --pan-speed " + cfg.PanSpeed + " --margin " + margin
                  + " --pan-hours " + cfg.PanDownloadHours + " >> \"$d/fetch.log\" 2>&1");
    }
    Timer { id: replanDownload; interval: 5000; onTriggered: root.startDownload() }

    // A setting changed in one screen's settings (the image, the zoom length) is copied to every
    // desktop, so the span stays one picture on one timeline.
    function propagate(keys) {
        if (isGreeter)
            return;
        const v = {};
        for (const k of keys)
            v[k] = k === "StartedAt" ? (root.configuration.StartedAt || Date.now()) : root.configuration[k];
        const js = "const v = " + JSON.stringify(v) + "; desktops().forEach(d => { "
                 + "if (d.wallpaperPlugin !== 'roman.galactic') return; "
                 + "d.currentConfigGroup = ['Wallpaper', 'roman.galactic', 'General']; let ch = false; "
                 + "for (const k in v) if (String(d.readConfig(k)) !== String(v[k])) { d.writeConfig(k, v[k]); ch = true; } "
                 + "if (ch) d.reloadConfig(); });";
        shell.run("$(command -v qdbus6 || command -v qdbus) org.kde.plasmashell /PlasmaShell "
                  + "org.kde.PlasmaShell.evaluateScript " + q(js));
    }
    readonly property bool resetOnUnlock: root.configuration.ResetZoomOnUnlock
    onResetOnUnlockChanged: if (ready) propagate(["ResetZoomOnUnlock"])
    readonly property real zoomHours: root.configuration.ZoomHours
    onZoomHoursChanged: {
        if (!ready)
            return;
        propagate(["ZoomHours"]);
        replanDownload.restart();
        lockSync.restart();
        tick();
    }

    // ---- lock screen ----------------------------------------------------------------------------------
    // Copy what the timeline depends on into the lock screen's settings for this plugin, so that if it
    // is the lock screen wallpaper it shows the same image at the same moment. Harmless otherwise.
    property string lastLockSync: ""
    function syncLockScreen() {
        if (isGreeter)
            return;
        const c = root.configuration;
        const v = [["ImageId", c.ImageId], ["StartedAt", c.StartedAt || 0], ["SessionStartMs", clockStartMs],
                   ["ZoomHours", c.ZoomHours], ["EndImagePxPerPhysicalPx", c.EndImagePxPerPhysicalPx],
                   ["PanSpeed", c.PanSpeed], ["TimeOffsetHours", c.TimeOffsetHours], ["TileRoot", tileRootPath],
                   ["RevealSeconds", c.RevealSeconds], ["TileFadeMs", c.TileFadeMs]];
        const key = JSON.stringify(v);
        if (key === lastLockSync)
            return;
        lastLockSync = key;
        shell.run(v.map(kv => "kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper "
                              + "--group roman.galactic --group General --key " + kv[0] + " " + q(kv[1])).join(" && "));
    }
    Timer { id: lockSync; interval: 3000; onTriggered: root.syncLockScreen() }

    // Watch org.freedesktop.ScreenSaver.ActiveChanged: the command prints "locked" or "unlocked" at the
    // next change and exits (or gives up after 6 h); it's re-armed each time. Locking pauses the view
    // with the screen black; unlocking replays the launch reveal.
    readonly property string lockWatchCmd: "bash -c " + q(
        "exec 3< <(exec timeout 6h dbus-monitor --session "
        + "\"type='signal',interface='org.freedesktop.ScreenSaver',member='ActiveChanged'\"); p=$!; "
        + "while read -r l <&3; do case $l in *'boolean true'*) echo locked; break;; "
        + "*'boolean false'*) echo unlocked; break;; esac; done; kill $p 2>/dev/null")
        + " # " + Math.random().toString(36).slice(2)   // unique per screen, so sources aren't shared
    Timer { id: lockWatchRearm; interval: 500; onTriggered: if (!root.isGreeter) shell.run(root.lockWatchCmd) }

    property bool locked: false
    function lockedNow() {
        locked = true;
        baseShown = false;
        layerA.clear(); layerB.clear();
        layerA.level = -1; layerB.level = -1;
    }
    function unlocked() {
        if (!locked)
            lockedNow();   // missed the lock signal: start from black anyway
        locked = false;
        if (root.configuration.ResetZoomOnUnlock) {
            resetMs = Date.now();   // the zoom starts over from the whole image
            if (Shared.getManual()) { Shared.setManual(null); Shared.notify(); }
            lockSync.restart();     // the next lock screen shows the same moment
        }
        startReveal();
        tick();
    }

    property string shownId: ""
    onImageChanged: imageSwitched()
    function imageSwitched() {
        if (image.id === shownId)
            return;
        const first = shownId === "";
        shownId = image.id;
        layerA.clear(); layerB.clear(); base.clear();
        layerA.level = -1; layerB.level = -1;
        base.level = baseLevel;
        base.sync(0, 9999, 0, 9999);
        startReveal();
        startDownload();
        if (!first)
            propagate(["ImageId", "StartedAt"]);
        lockSync.restart();
        tick();
    }

    // ---- launch reveal: tiles load and fade in on a wave spreading out from the centre of all screens ----
    property real revealStartMs: 0
    readonly property int waveMs: root.configuration.RevealSeconds * 1000
    property bool revealing: false
    function startReveal() {
        revealStartMs = Date.now() + 300;
        revealing = true;
        baseShown = false;
        revealDone.restart();
        baseCap.restart();
    }
    Timer {
        id: revealDone
        interval: root.waveMs + root.configuration.TileFadeMs + 900
        onTriggered: root.revealing = false
    }
    // The low-res base layer is only a fallback: it stays hidden until the wave has finished and the
    // detail tiles are in (or 30 s have passed), so it never flashes in ahead of the wave.
    property bool baseShown: false
    onRevealingChanged: if (!revealing) Qt.callLater(root.maybeShowBase)
    function maybeShowBase() {
        if (!revealing && !baseShown && layers[front].allReady)
            baseShown = true;
    }
    Timer { id: baseCap; interval: 30000; onTriggered: root.baseShown = true }

    // distance (canvas px) from the wave centre to the centre of a tile at this level
    function waveDist(level, c, r) {
        const ts = (image.tileSize || 256) * Math.pow(2, image.topLevel - level);
        const p = toRot((c + 0.5) * ts, (r + 0.5) * ts);
        return Math.hypot((p[0] - viewOx) * k - waveCx, (p[1] - viewOy) * k - waveCy);
    }
    function revealDelay(level, c, r) {
        if (!revealing)
            return 0;
        const frac = clamp(waveDist(level, c, r) / waveReach, 0, 1);
        return revealStartMs + frac * waveMs + Math.random() * 250 - Date.now();
    }
    // load order: outward from the wave centre during the reveal, from this screen's centre afterwards
    function tilePriority(level, c, r) {
        if (revealing)
            return waveDist(level, c, r);
        const ts = (image.tileSize || 256) * Math.pow(2, image.topLevel - level);
        const p = toRot((c + 0.5) * ts, (r + 0.5) * ts);
        const sx = Screen.virtualX - canvas.x + width / 2, sy = Screen.virtualY - canvas.y + height / 2;
        return Math.hypot((p[0] - viewOx) * k - sx, (p[1] - viewOy) * k - sy);
    }

    // ---- canvas = bounding box of all screens ----------------------------------------------------
    property rect canvas: Qt.rect(0, 0, width, height)
    property real maxDpr: 1
    property real waveCx: width / 2     // wave centre = centre of the bounding box of all screens
    property real waveCy: height / 2
    property real waveReach: 1
    function updateCanvas() {
        const ss = Qt.application.screens;
        let x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9, d = 1;
        for (let i = 0; i < ss.length; i++) {
            const s = ss[i];
            x0 = Math.min(x0, s.virtualX); y0 = Math.min(y0, s.virtualY);
            x1 = Math.max(x1, s.virtualX + s.width); y1 = Math.max(y1, s.virtualY + s.height);
            d = Math.max(d, s.devicePixelRatio);
        }
        if (ss.length === 0) { x0 = 0; y0 = 0; x1 = width; y1 = height; }
        canvas = Qt.rect(x0, y0, x1 - x0, y1 - y0);
        maxDpr = d;
        waveCx = canvas.width / 2;
        waveCy = canvas.height / 2;
        waveReach = Math.max(1, Math.hypot(canvas.width, canvas.height) / 2);
    }
    Connections {
        target: Qt.application
        function onScreensChanged() { root.updateCanvas(); root.tick(); replanDownload.restart(); }
    }

    // ---- the shared view at time t -------------------------------------------------------------------
    function clamp(v, a, b) { return Math.max(a, Math.min(b, v)); }

    function viewAt(t) {
        const cfg = root.configuration;
        const [sX0, sY0, sX1, sY1] = image.safe;
        const [fX, fY] = image.focus;
        const T = Math.max(1, cfg.ZoomHours * 3600);
        const cw = canvas.width, aspect = canvas.height / canvas.width;
        const v0 = Math.min(sX1 - sX0, (sY1 - sY0) / aspect);
        const v1 = Math.min(v0, cw * cfg.EndImagePxPerPhysicalPx * maxDpr);
        let cx, cy, vw;
        if (t < T) {
            const p = Math.max(0, t / T);
            vw = v0 * Math.pow(v1 / v0, p);
            const ox = clamp(fX, sX0 + v0 / 2, sX1 - v0 / 2);
            const oy = clamp(fY, sY0 + v0 * aspect / 2, sY1 - v0 * aspect / 2);
            // the focus point's position on screen moves linearly to the centre while the scale shrinks
            cx = fX - (1 - p) * (fX - ox) / v0 * vw;
            cy = fY - (1 - p) * (fY - oy) / v0 * vw;
        } else {
            const tau = t - T, tau0 = 600;            // ease into the pan over ~10 min
            const u = tau - tau0 * (1 - Math.exp(-tau / tau0));
            vw = v1;
            const vh = v1 * aspect;
            const mx = (sX0 + sX1) / 2, my = (sY0 + sY1) / 2;
            const ax = Math.max(1, (sX1 - sX0 - vw) / 2), ay = Math.max(1, (sY1 - sY0 - vh) / 2);
            const speed = cfg.PanSpeed * vw / cw;   // image px per second
            const wx = Math.PI * speed / (2 * Math.SQRT2 * ax);
            const wy = Math.PI * speed / (2 * Math.SQRT2 * ay) * 1.1180339887; // irrational ratio: covers everything over time
            cx = mx + ax * Math.sin(wx * u + Math.asin(clamp((fX - mx) / ax, -1, 1)));
            cy = my + ay * Math.sin(wy * u + Math.asin(clamp((fY - my) / ay, -1, 1)));
        }
        const vh = vw * aspect;
        cx = clamp(cx, sX0 + vw / 2, sX1 - vw / 2);
        cy = clamp(cy, sY0 + vh / 2, sY1 - vh / 2);
        return { cx: cx, cy: cy, vw: vw, vh: vh, zooming: t < T };
    }

    // ---- manual zoom / pan (mouse on the empty desktop) ----------------------------------------------
    readonly property int blendMs: 4000
    function smoothStep(x) { return x * x * (3 - 2 * x); }
    function liveView() {
        const t = elapsedSec(), v = viewAt(t), m = Shared.getManual();
        if (!m || m.imageId !== image.id)
            return v;
        const now = Date.now();
        if (m.until > 0 && now >= m.until + blendMs) {
            Shared.setManual(null);
            return v;
        }
        const aspect = canvas.height / canvas.width;
        let cx = m.cx, cy = m.cy, vw = m.vw;
        if (m.until > 0 && now > m.until) {   // glide back to the timeline
            const s = smoothStep((now - m.until) / blendMs);
            cx += (v.cx - cx) * s;
            cy += (v.cy - cy) * s;
            vw = Math.exp(Math.log(vw) + (Math.log(v.vw) - Math.log(vw)) * s);
        }
        return { cx: cx, cy: cy, vw: vw, vh: vw * aspect, zooming: false, manual: true };
    }
    // canvas px of a point in some item on this screen
    function canvasPoint(item, x, y) {
        const p = root.mapFromItem(item, x, y);
        return Qt.point(p.x + Screen.virtualX - canvas.x, p.y + Screen.virtualY - canvas.y);
    }
    // view width limits: the whole safe frame .. 1 image px per physical px
    function zoomLimits() {
        const [sX0, sY0, sX1, sY1] = image.safe;
        const aspect = canvas.height / canvas.width;
        const vMax = Math.min(sX1 - sX0, (sY1 - sY0) / aspect);
        return [Math.min(vMax, canvas.width * maxDpr), vMax];
    }
    function setManual(cx, cy, vw) {
        const [sX0, sY0, sX1, sY1] = image.safe;
        const aspect = canvas.height / canvas.width;
        const [vMin, vMax] = zoomLimits();
        vw = clamp(vw, vMin, vMax);
        const vh = vw * aspect;
        const hold = root.configuration.ManualHoldSeconds;
        Shared.setManual({
            imageId: image.id,
            cx: clamp(cx, sX0 + vw / 2, sX1 - vw / 2),
            cy: clamp(cy, sY0 + vh / 2, sY1 - vh / 2),
            vw: vw,
            until: hold > 0 ? Date.now() + hold * 1000 : 0     // 0 = hold until the next unlock
        });
        Shared.notify();
    }
    function zoomAt(px, py, factor) {
        const v = liveView(), cw = canvas.width, aspect = canvas.height / canvas.width;
        const [vMin, vMax] = zoomLimits();
        // clamp first, and do nothing at a limit: zooming further must not move the view
        const vw = clamp(v.vw / factor, vMin, vMax);
        if (Math.abs(vw - v.vw) <= v.vw * 1e-6)
            return;
        const ix = v.cx - v.vw / 2 + px * v.vw / cw, iy = v.cy - v.vh / 2 + py * v.vw / cw;
        setManual(ix - px * vw / cw + vw / 2, iy - py * vw / cw + vw * aspect / 2, vw);
    }
    function panBy(dx, dy) {
        const v = liveView(), s = v.vw / canvas.width;
        setManual(v.cx - dx * s, v.cy - dy * s, v.vw);
    }
    property bool manualLive: false
    function onSharedChanged() {
        const m = Shared.getManual();
        manualLive = !!m;
        if (m && m.until > 0) {
            manualEnd.interval = Math.max(100, m.until + blendMs - Date.now() + 200);
            manualEnd.restart();
        }
        tick();
    }
    Timer { id: manualEnd; onTriggered: { root.manualLive = false; root.tick(); } }
    Component.onDestruction: Shared.unlisten(onSharedChanged)

    // Put InputOverlay into the desktop containment: inside the folder view's loader, so it sits
    // above the folder view and below the widgets. Retries until the desktop has loaded.
    property var inputOverlay: null
    property int attachTries: 0
    function findFolderLoader(item, depth) {
        if (!item || depth > 14) return null;
        if (item !== root && ("view" in item) && ("model" in item) && ("sourceComponent" in item))
            return item;
        const ch = item.children || [];
        for (let i = 0; i < ch.length; i++) {
            if (ch[i] === root) continue;
            const f = findFolderLoader(ch[i], depth + 1);
            if (f) return f;
        }
        return null;
    }
    function attachInput() {
        if (isGreeter || inputOverlay)
            return;
        let top = root.parent;
        while (top && top.parent && !("wallpaperItem" in top) && !("wallpaper" in top)) top = top.parent;
        const loader = findFolderLoader(top || root.parent, 0);
        if (!loader) {
            if (++attachTries < 30) attachRetry.restart();
            else console.warn("roman.galactic: no folder view found; desktop zoom/pan unavailable");
            return;
        }
        const comp = Qt.createComponent("InputOverlay.qml");
        inputOverlay = comp.createObject(loader, { wallpaper: root, folderLoader: loader });
        if (!inputOverlay)
            console.warn("roman.galactic: input overlay failed:", comp.errorString());
        else
            console.log("roman.galactic: desktop zoom/pan ready on", Screen.name, "after", attachTries + 1, "tries");
    }
    Timer { id: attachRetry; interval: 2000; onTriggered: root.attachInput() }

    // ---- per-screen placement ------------------------------------------------------------------------
    property real k: 0.05        // logical px per full-res image px
    property real worldX: 0
    property real worldY: 0
    property real viewOx: 0      // canvas origin in rotated image coords
    property real viewOy: 0
    property bool zooming: true

    function tick() {
        if (locked || canvas.width <= 0 || width <= 0 || shownId === "")
            return;
        const v = liveView();
        zooming = v.zooming;
        k = canvas.width / v.vw;
        const sx = Screen.virtualX - canvas.x, sy = Screen.virtualY - canvas.y;
        viewOx = v.cx - v.vw / 2;
        viewOy = v.cy - v.vh / 2;
        worldX = -viewOx * k - sx + margin;
        worldY = -viewOy * k - sy + margin;

        // visible rect (rotated coords) incl. blur margin -> original-coords bounding box
        const rx0 = viewOx + (sx - margin) / k, rx1 = viewOx + (sx + width + margin) / k;
        const ry0 = viewOy + (sy - margin) / k, ry1 = viewOy + (sy + height + margin) / k;
        const a = toOrig(rx0, ry0), b = toOrig(rx1, ry1);
        const oX0 = Math.min(a[0], b[0]), oX1 = Math.max(a[0], b[0]);
        const oY0 = Math.min(a[1], b[1]), oY1 = Math.max(a[1], b[1]);

        const imgPerPhys = 1 / (k * Screen.devicePixelRatio);
        const level = clamp(image.topLevel - Math.floor(Math.log2(Math.max(1e-6, imgPerPhys))), baseLevel,
                            v.manual ? image.topLevel : maxLevel);   // a mouse zoom may go to full resolution
        setLevel(level);
        const L = layers[front], ts = 256 * Math.pow(2, image.topLevel - level);
        L.sync(Math.floor(oX0 / ts), Math.floor(oX1 / ts), Math.floor(oY0 / ts), Math.floor(oY1 / ts));
    }

    // two detail layers: the new level fades in on top, the old one is dropped once it's loaded
    property var layers: [layerA, layerB]
    property int front: 0
    function setLevel(level) {
        if (layers[front].level === level)
            return;
        const next = layers[1 - front];
        next.clear();
        next.level = level;
        next.z = 2;
        layers[front].z = 1;
        front = 1 - front;
    }
    Connections {
        target: root.layers[root.front]
        function onAllReadyChanged() {
            if (root.layers[root.front].allReady) {
                root.layers[1 - root.front].clear();
                root.maybeShowBase();
            }
        }
    }

    Timer {
        id: ticker
        repeat: true
        running: true
        // keep each step under ~1/4 physical px: slow during the zoom, ~15 fps while panning
        interval: root.manualLive ? 16
                  : root.blurAmount > 0.5 ? 2000
                  : root.zooming ? 2000
                  : root.clamp(250 / Math.max(0.01, root.configuration.PanSpeed * Screen.devicePixelRatio), 66, 2000)
        onTriggered: root.tick()
    }

    // ---- focused-window blur (not on the lock screen) -----------------------------------------------
    Loader {
        id: focusBlur
        active: !root.isGreeter
        source: "FocusBlur.qml"
    }
    readonly property int activeHere: focusBlur.item ? focusBlur.item.activeHere : 0
    property real blurAmount: activeHere > 0 && blurRadius > 0 ? 1 : 0
    Behavior on blurAmount { NumberAnimation { duration: root.configuration.BlurAnimationMs; easing.type: Easing.InOutQuad } }

    // ---- scene -------------------------------------------------------------------------------------------
    Rectangle { anchors.fill: parent; color: "black" }

    Item {
        id: scene
        x: -root.margin; y: -root.margin
        width: root.width + 2 * root.margin
        height: root.height + 2 * root.margin
        visible: !fx.visible
        clip: true

        Item {
            id: world
            x: root.worldX; y: root.worldY
            scale: root.k
            transformOrigin: Item.TopLeft

            // original-orientation image, rotated clockwise into rotated space
            Item {
                transform: [
                    Rotation { angle: root.rot },
                    Translate {
                        x: root.rot === 90 ? root.imgH : root.rot === 180 ? root.imgW : 0
                        y: root.rot === 180 ? root.imgH : root.rot === 270 ? root.imgW : 0
                    }
                ]
                TileLayer {
                    id: base
                    image: root.image
                    tileRoot: root.tileRoot
                    z: 0
                    opacity: root.baseShown ? 1 : 0     // only a fallback; hidden during the launch wave
                    Behavior on opacity { NumberAnimation { duration: 800 } }
                    onAllReadyChanged: if (allReady) root.loading = false
                }
                TileLayer {
                    id: layerA
                    image: root.image; tileRoot: root.tileRoot; z: 1
                    fadeMs: root.configuration.TileFadeMs
                    revealDelay: root.revealDelay
                    priority: root.tilePriority
                }
                TileLayer {
                    id: layerB
                    image: root.image; tileRoot: root.tileRoot; z: 1
                    fadeMs: root.configuration.TileFadeMs
                    revealDelay: root.revealDelay
                    priority: root.tilePriority
                }
            }
        }
    }

    MultiEffect {
        id: fx
        source: scene
        x: scene.x; y: scene.y
        width: scene.width; height: scene.height
        blurEnabled: true
        blurMax: Math.max(1, root.blurRadius)
        blur: root.blurAmount
        autoPaddingEnabled: false
        visible: root.blurAmount > 0.001
    }

    onWidthChanged: tick()
    onHeightChanged: tick()
    Component.onCompleted: {
        root.loading = true;
        updateCanvas();
        if (!isGreeter || !(root.configuration.SessionStartMs > 0))
            shell.run(loginCmd);
        imageSwitched();
        if (!isGreeter) {
            shell.run(lockWatchCmd);
            Shared.listen(onSharedChanged);
            attachInput();
        }
        ready = true;
    }
}
