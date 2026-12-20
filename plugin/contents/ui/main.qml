/*
    Roman first-images wallpaper.

    One virtual view of the selected Deep Zoom image spans the bounding box of all screens.
    Each screen's instance computes the same view from the same clock (the later of login
    time and the moment the image was picked) and shows its own slice, so they stay in sync.

    Timeline: zoom exponentially from the widest frame inside the image's border to the end
    zoom over ZoomHours, ending centred on the image's focus point, then pan slowly on a
    Lissajous path that tours the whole image.

    The same plugin can be the lock screen wallpaper: there it reads the desktop's clock and settings
    (copied into kscreenlockerrc by syncLockScreen()), carries on from the desktop's exact view, plays
    the launch reveal, and downloads nothing. The desktop keeps its tiles and follows the same
    timeline while locked, so unlocking just shows it: no second reveal. ResetZoomOnUnlock (when
    ResumeWhereLeft is off) starts the zoom over at lock, so the lock screen shows it start.

    On the empty desktop scrolling / pinching (touchpad or touchscreen) zooms and dragging pans
    (InputOverlay.qml); the view is shared by all screens, and ManualHoldSeconds after the last input
    the timeline carries on from it.

    Tiles come from TileRoot/<image id>/ (default ~/.local/share/roman-wallpaper/tiles); missing
    ones stream from the server while contents/code/get_image.py downloads, in the background, just
    the tiles this screen layout will show, in the order the timeline shows them.
*/
import QtCore
import QtQuick
import QtQuick.Window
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
    readonly property int maxLevel: image.topLevel      // the mouse can zoom to full resolution

    readonly property string tileRootPath: root.configuration.TileRoot
        || decodeURIComponent(StandardPaths.writableLocation(StandardPaths.GenericDataLocation).toString()
                              .replace(/^file:\/\//, "")) + "/roman-wallpaper/tiles"
    readonly property string tileRoot: "file://" + encodeURI(tileRootPath)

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
    function elapsedSec() {   // animation time: pauses (fullscreen windows) don't count
        const start = Math.max(clockStartMs, root.configuration.StartedAt || 0);
        return Shared.activeSec(start) + root.configuration.TimeOffsetHours * 3600;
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
            } else if (source === root.vrCheckCmd) {
                root.voteSteamVR(String(data["stdout"]).trim() === "1");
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
    // restart: stop a running download first (its plan is out of date) and wait for its lock
    function startDownload(restart) {
        if (isGreeter)
            return;
        const script = decodeURIComponent(Qt.resolvedUrl("../code/get_image.py").toString().replace("file://", ""));
        const dir = tileRootPath + "/" + image.id;
        const ss = Qt.application.screens, scr = [];
        for (let i = 0; i < ss.length; i++)
            scr.push([ss[i].virtualX, ss[i].virtualY, ss[i].width, ss[i].height, ss[i].devicePixelRatio]);
        const cfg = root.configuration;
        // Only the selected image downloads: stop the others' downloaders. They pick up where they
        // left off (valid tiles are skipped) whenever their image is selected again.
        shell.run("ps -eo pid,args | awk -v id=" + q(image.id) + " -v all=" + (restart ? 1 : 0)
                  + " '$2 == \"python3\" && /contents\\/code\\/get_image\\.py/ && (all || index($0, id) == 0) "
                  + "{ print $1 }' | xargs -r kill");
        shell.run("d=" + q(dir) + "; mkdir -p \"$d\" && "
                  + "setsid -f flock " + (restart ? "-w 30" : "-n") + " \"$d/.lock\" python3 -I " + q(script) + " " + q(tileRootPath) + " "
                  + q(image.id) + " --screens " + q(JSON.stringify(scr))
                  + " --zoom-hours " + cfg.ZoomHours + " --end-px " + cfg.EndImagePxPerPhysicalPx
                  + " --pan-speed " + cfg.PanSpeed
                  + " --pan-hours " + cfg.PanDownloadHours
                  + " --idle-mode " + (spinMode ? "spin" : "zoom") + " --spin-speed " + cfg.SpinDegreesPerMinute
                  + " >> \"$d/fetch.log\" 2>&1");
    }
    Timer { id: replanDownload; interval: 5000; onTriggered: root.startDownload(true) }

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
    readonly property bool pauseSetting: root.configuration.PauseWhenFullscreen
    onPauseSettingChanged: votePause()
    // Settings that must match on every screen (they drive the one shared picture): a change made in
    // one screen's settings is copied to the others.
    readonly property var sharedKeys: ["IdleMode", "SpinDegreesPerMinute", "IdleFps", "PauseWhenFullscreen",
                                       "ManualHoldSeconds", "ResetZoomOnUnlock", "ZoomHours", "PanSpeed",
                                       "EndImagePxPerPhysicalPx", "ResumeWhereLeft", "PauseOnLowPower", "PauseWhenSteamVR",
                                       "LowBatteryPercent", "SpinStartZoom"]
    readonly property string sharedValues: JSON.stringify(sharedKeys.map(k => root.configuration[k]))
    onSharedValuesChanged: if (ready) { propagate(sharedKeys); replanDownload.restart(); }
    onSpinModeChanged: {
        Shared.setManual(null);
        Shared.setResume(null);
        Shared.setSpin(0, Date.now());
        tick();
    }
    readonly property real zoomHours: root.configuration.ZoomHours
    onZoomHoursChanged: {
        if (!ready)
            return;
        replanDownload.restart();
        lockSync.restart();
        tick();
    }

    // ---- lock screen ----------------------------------------------------------------------------------
    // Copy what the timeline depends on into the lock screen's settings for this plugin, so that if it
    // is the lock screen wallpaper it shows the same image at the same moment. Harmless otherwise.
    //
    // The lock screen carries on from the exact view the desktop shows (LockState: the resume / spin /
    // mouse state and KDE's main screen), and the desktop keeps following the same timeline while
    // locked, so on unlock the desktop is already showing what the lock screen showed: one reveal, at
    // lock. Times are written shifted by the time spent paused, since the lock screen can't see pauses.
    property string lastLockSync: ""
    function eff(t) { return t === null || t === undefined ? t : t + Shared.pausedSince(t); }
    function lockState() {
        const r = Shared.getResume(), sp = Shared.getSpin(), m = Shared.getManual(), ms = Shared.getMainScreen();
        let pausedView = null;
        if (Shared.isPaused() && shownId !== "") {
            const v = liveView();
            pausedView = { cx: v.cx, cy: v.cy, vw: v.vw, vh: v.vh, a: spinAngleNow() };
        }
        return {
            resume: r && r.imageId === image.id ? Object.assign({}, r, { startMs: eff(r.startMs) }) : null,
            spin: { a0: sp.a0, since: eff(sp.since) },
            manual: m && m.imageId === image.id ? m : null,
            main: ms,
            pausedView: pausedView,
            resetOnLock: !root.configuration.ResumeWhereLeft && root.configuration.ResetZoomOnUnlock
        };
    }
    function syncLockScreen() {
        if (isGreeter)
            return;
        const c = root.configuration;
        const v = [["ImageId", c.ImageId], ["StartedAt", 0],
                   ["SessionStartMs", eff(Math.max(clockStartMs, c.StartedAt || 0))],
                   ["LockState", JSON.stringify(lockState())],
                   ["ZoomHours", c.ZoomHours], ["EndImagePxPerPhysicalPx", c.EndImagePxPerPhysicalPx],
                   ["PanSpeed", c.PanSpeed], ["TimeOffsetHours", c.TimeOffsetHours], ["TileRoot", tileRootPath],
                   ["RevealSeconds", c.RevealSeconds], ["TileFadeMs", c.TileFadeMs],
                   ["IdleMode", c.IdleMode], ["SpinDegreesPerMinute", c.SpinDegreesPerMinute],
                   ["IdleFps", c.IdleFps]];
        const key = JSON.stringify(v);
        if (key === lastLockSync)
            return;
        lastLockSync = key;
        shell.run(v.map(kv => "kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper "
                              + "--group roman.galactic --group General --key " + kv[0] + " " + q(kv[1])).join(" && "));
    }
    Timer { id: lockSync; interval: 3000; onTriggered: root.syncLockScreen() }
    // the state moves on its own (the mouse hold ending, pauses): keep the copy at most 5 s old
    Timer {
        interval: 5000; repeat: true
        running: !root.isGreeter && !root.locked && root.onMainScreen
        onTriggered: root.syncLockScreen()
    }
    // The lock screen: take over the desktop's state, once, from the first screen to load.
    function restoreFromDesktop() {
        if (!isGreeter || Shared.getRestored())
            return;
        Shared.setRestored(true);
        let s = null;
        try { s = JSON.parse(root.configuration.LockState || "null"); } catch (e) { s = null; }
        if (!s)
            return;
        if (s.main) { Shared.setMainScreen(s.main); updateMain(); }
        if (s.spin) Shared.setSpin(s.spin.a0 || 0, s.spin.since === null ? null : s.spin.since);
        if (s.resetOnLock) {
            resetMs = Date.now();     // the desktop starts the zoom over at lock too
            if (spinMode && Shared.getSpin().since === null) Shared.setSpin(Shared.getSpin().a0, Date.now());
            return;
        }
        if (s.resume && s.resume.imageId === image.id) Shared.setResume(s.resume);
        if (s.manual && s.manual.imageId === image.id) {
            const now = Date.now(), m = s.manual;
            releaseManual(m, m.until > 0 && now >= m.until ? m.until : now);
        }
        if (s.pausedView) {           // the desktop is paused (a fullscreen game, low power): a still
            const p = s.pausedView;
            frozenView = { v: { cx: p.cx, cy: p.cy, vw: p.vw, vh: p.vh, zooming: false }, a: p.a, rect: canvas };
        }
    }
    // The mouse's hold ends at atMs: the timeline carries on from that view (as the desktop does)
    function releaseManual(m, atMs) {
        Shared.setResume(makeResume(m, atMs));
        Shared.setManual(null);
        if (spinMode && Shared.getSpin().since === null) Shared.setSpin(Shared.getSpin().a0, atMs);
    }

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

    // ResumeWhereLeft across logins and Plasma restarts: the view is saved every minute (and on lock)
    // as its centre, its scale (image px per logical px, so a different span keeps the zoom) and the
    // spin angle; the first screen to load restores it.
    function saveView() {
        if (isGreeter || !root.configuration.ResumeWhereLeft || shownId === "" || canvas.width <= 0)
            return;
        const v = liveView();
        const s = JSON.stringify({ imageId: image.id, cx: Math.round(v.cx), cy: Math.round(v.cy),
                                   s: v.vw / canvas.width, a: +spinAngleNow().toFixed(3),
                                   spin: spinMode });
        if (s !== root.configuration.LastView) {
            root.configuration.LastView = s;
            if (typeof root.configuration.writeConfig === "function")
                root.configuration.writeConfig();    // to disk now, not at Plasma's next save
        }
    }
    Timer {
        interval: 60000; repeat: true
        running: !root.isGreeter && !root.locked && !root.paused
        onTriggered: root.saveView()
    }
    function restoreLastView() {
        if (isGreeter || Shared.getRestored())
            return;
        Shared.setRestored(true);
        if (!root.configuration.ResumeWhereLeft)
            return;
        let s = null;
        try { s = JSON.parse(root.configuration.LastView || "null"); } catch (e) { s = null; }
        if (!s || s.imageId !== image.id || !!s.spin !== spinMode || !(s.s > 0))
            return;
        const [vMin, vMax] = zoomLimits();
        Shared.setManual(null);
        Shared.setResume(makeResume({ imageId: s.imageId, cx: s.cx, cy: s.cy, vw: clamp(s.s * canvas.width, vMin, vMax) }));
        if (spinMode) Shared.setSpin(s.a || 0, Date.now());
        console.log("roman.galactic: carrying on from the saved view");
    }

    // While locked the desktop keeps its tiles and follows the same timeline as the lock screen (a tick
    // every few seconds, unseen), so unlocking shows at once what the lock screen was showing: no
    // second reveal. Pause votes are held while locked, since the lock screen can't follow them.
    property bool locked: false
    function lockedNow() {
        if (locked)
            return;
        locked = true;
        if (shownId === "")
            return;
        // the first screen to see the lock does this for all of them (the others find nothing to do)
        const m = Shared.getManual();
        if (m && m.imageId === image.id) {
            const now = Date.now();
            releaseManual(m, m.until > 0 && now >= m.until ? m.until : now);   // as the lock screen does
        }
        if (!root.configuration.ResumeWhereLeft && root.configuration.ResetZoomOnUnlock) {
            resetMs = Date.now();   // the lock screen starts the zoom over from the whole image
            Shared.setManual(null);
            Shared.setResume(null);
        }
        Shared.notify();
        saveView();
    }
    function unlocked() {
        lockedNow();       // missed the lock signal: same bookkeeping
        locked = false;
        votePause();
        lockSync.restart();
        tick();
    }
    Timer {
        interval: 4000; repeat: true
        running: root.locked && !root.isGreeter
        onTriggered: root.tick()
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
        base.syncAll();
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
    // The mouse moved the view before the wave was done: show everything now.
    function endReveal() {
        revealDone.stop();
        revealing = false;
        baseShown = true;
        layerA.hurry(); layerB.hurry();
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

    // where the centre of a tile at this level is drawn, in canvas px, spin included: without the spin
    // a picture that starts turned (the lock screen, a resumed view) put every tile off the wave
    function tileCanvasPos(level, c, r) {
        const ts = (image.tileSize || 256) * Math.pow(2, image.topLevel - level);
        const p = toRot((c + 0.5) * ts, (r + 0.5) * ts);
        const sx = here.x - canvas.x, sy = here.y - canvas.y;
        let x = (p[0] - viewOx) * k - sx, y = (p[1] - viewOy) * k - sy;     // scene px, unturned
        if (spinMode && spinAngle !== 0) {
            const a = spinAngle * Math.PI / 180, ca = Math.cos(a), sa = Math.sin(a);
            const dx = x - pivotX, dy = y - pivotY;
            x = pivotX + dx * ca - dy * sa;
            y = pivotY + dx * sa + dy * ca;
        }
        return [x + sx, y + sy];
    }
    function waveDist(level, c, r) {
        const q = tileCanvasPos(level, c, r);
        return Math.hypot(q[0] - waveCx, q[1] - waveCy);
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
        const q = tileCanvasPos(level, c, r);
        return Math.hypot(q[0] - (here.x - canvas.x + width / 2), q[1] - (here.y - canvas.y + height / 2));
    }

    // ---- canvas = bounding box of all screens ----------------------------------------------------
    property rect canvas: Qt.rect(0, 0, width, height)
    property real maxDpr: 1
    property real mainCx: width / 2     // centre of the main screen (see updateMain), canvas px
    property real mainCy: height / 2
    property real waveCx: width / 2     // wave centre = centre of the bounding box of all screens
    property real waveCy: height / 2
    property real waveReach: 1
    // The canvas must follow every screen's position, size and scale, not just screens coming and
    // going: a screen that comes back (login, DPMS, a monitor waking up) is often added first and put
    // in place a moment later, and a canvas measured in between made the view too wide for the real
    // span, so the image's black border showed on the outer screens. Each screen's geometry signals
    // and screensChanged restart screenCheck, which re-measures once the burst has settled.
    property string screenKey: ""
    function screensKey() {
        const ss = Qt.application.screens;
        let s = "";
        for (let i = 0; i < ss.length; i++)
            s += ss[i].virtualX + "," + ss[i].virtualY + "," + ss[i].width + "," + ss[i].height + ","
               + ss[i].devicePixelRatio + ";";
        return s;
    }
    Instantiator {
        model: Qt.application.screens
        delegate: Connections {
            required property var modelData
            target: modelData
            function onVirtualXChanged() { screenCheck.restart(); }
            function onVirtualYChanged() { screenCheck.restart(); }
            function onWidthChanged() { screenCheck.restart(); }
            function onHeightChanged() { screenCheck.restart(); }
            function onDevicePixelRatioChanged() { screenCheck.restart(); }
        }
    }
    Timer {
        id: screenCheck
        interval: 200
        onTriggered: {
            const sc = Shared.getCanvas();
            if (root.screensKey() === root.screenKey && sc && sc.key === root.screenKey)
                return;
            root.updateCanvas(true);
            root.tick();
            replanDownload.restart();
        }
    }
    // The view as it would be over span b, keeping its scale and every point of the desktop showing
    // the same part of the image as over span a (so a screen added beside the others just extends
    // the picture). This holds in spin mode too: the turn is about the image centre, which stays put.
    function moveView(v, a, b) {
        const k0 = a.width / v.vw;
        const ox = v.cx - v.vw / 2 + (b.x - a.x) / k0, oy = v.cy - v.vh / 2 + (b.y - a.y) / k0;
        const vw = b.width / k0, vh = b.height / k0;
        return { cx: ox + vw / 2, cy: oy + vh / 2, vw: vw, vh: vh, zooming: v.zooming };
    }
    // The main screen is KDE's (System Settings > Display): Plasma numbers the desktops in KDE's screen
    // order, so it's the one on screen 0. The lock screen can't see that and takes the screen with
    // the most physical pixels.
    readonly property Item containmentItem: {
        let p = root.parent;
        while (p && !("wallpaper" in p && "plasmoid" in p)) p = p.parent;
        return p;
    }
    // This desktop's monitor. Plasma's own geometry: Screen isn't reliable everywhere (inside
    // FullscreenWatch's task model it gave the first monitor on every desktop).
    readonly property rect here: {
        const g = isGreeter ? null : containmentItem?.plasmoid?.screenGeometry;
        return g && g.width > 0 ? Qt.rect(g.x, g.y, g.width, g.height)
                                : Qt.rect(Screen.virtualX, Screen.virtualY, Screen.width, Screen.height);
    }
    onHereChanged: tick()
    readonly property bool onMainScreen: !isGreeter && containmentItem?.plasmoid?.screen === 0
    readonly property string mainPos: onMainScreen ? here.x + "," + here.y : ""
    onMainPosChanged: publishMain()
    function publishMain() {
        if (!onMainScreen) return;
        Shared.setMainScreen({ x: here.x, y: here.y });
        Shared.notify();
    }
    function updateMain() {
        const ss = Qt.application.screens, m = Shared.getMainScreen();
        let best = -1, cx = canvas.width / 2, cy = canvas.height / 2;
        for (let i = 0; i < ss.length; i++) {
            const s = ss[i];
            const score = m && s.virtualX === m.x && s.virtualY === m.y ? Infinity
                        : s.width * s.height * s.devicePixelRatio * s.devicePixelRatio;
            if (score > best) {
                best = score;
                cx = s.virtualX - canvas.x + s.width / 2;
                cy = s.virtualY - canvas.y + s.height / 2;
            }
        }
        mainCx = cx;
        mainCy = cy;
    }
    // carry: when the span changed since the shared view was last expressed in it, carry the view
    // over (moveView) instead of recomputing it for the new span, which made everything jump. The
    // first screen to see the change does it for all of them; only what would show the image's
    // border moves (the view is clamped), and a span too wide for the zoom zooms out.
    function updateCanvas(carry) {
        const key = screensKey();
        screenKey = key;
        const ss = Qt.application.screens;
        let x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9, d = 1;
        for (let i = 0; i < ss.length; i++) {
            const s = ss[i];
            x0 = Math.min(x0, s.virtualX); y0 = Math.min(y0, s.virtualY);
            x1 = Math.max(x1, s.virtualX + s.width); y1 = Math.max(y1, s.virtualY + s.height);
            d = Math.max(d, s.devicePixelRatio);
        }
        if (ss.length === 0) { x0 = 0; y0 = 0; x1 = width; y1 = height; }
        const rect = Qt.rect(x0, y0, x1 - x0, y1 - y0);
        const prev = Shared.getCanvas();
        let carried = null;
        if (carry && prev && prev.key !== key && shownId !== "" && !isGreeter
                && prev.rect.width > 0 && rect.width > 0) {
            canvas = prev.rect;               // the shared view is still in the old span's terms
            carried = moveView(liveView(), prev.rect, rect);
        }
        if (frozenView && frozenView.rect.width > 0 && rect.width > 0
                && (frozenView.rect.x !== rect.x || frozenView.rect.width !== rect.width
                    || frozenView.rect.y !== rect.y || frozenView.rect.height !== rect.height))
            frozenView = { v: moveView(frozenView.v, frozenView.rect, rect), a: frozenView.a, rect: rect };
        canvas = rect;
        if (carry && !isGreeter)
            Shared.setCanvas({ key: key, rect: rect });
        maxDpr = d;
        updateMain();
        waveCx = canvas.width / 2;
        waveCy = canvas.height / 2;
        waveReach = Math.max(1, Math.hypot(canvas.width, canvas.height) / 2);
        if (carried) {
            const [vMin, vMax] = zoomLimits();
            const vw = clamp(carried.vw, vMin, vMax), m = Shared.getManual();
            if (m && m.imageId === image.id && (m.until === 0 || Date.now() < m.until))
                Shared.setManual(Object.assign({}, m, { cx: carried.cx, cy: carried.cy, vw: vw }));
            else
                Shared.setResume(makeResume({ imageId: image.id, cx: carried.cx, cy: carried.cy, vw: vw }));
            console.log("roman.galactic: screens changed; the picture carries on over the new span");
            Shared.notify();
        }
    }
    Connections {
        target: Qt.application
        function onScreensChanged() { screenCheck.restart(); }
    }

    // ---- the shared view at time t -------------------------------------------------------------------
    function clamp(v, a, b) { return Math.max(a, Math.min(b, v)); }

    // Size of the view per unit of its width.
    function padded() {
        return { ex: 1, ey: canvas.height / Math.max(1, canvas.width) };
    }
    // constants of the timeline for the current image, screens and settings
    function frame() {
        const cfg = root.configuration;
        const [sX0, sY0, sX1, sY1] = image.safe;
        const cw = canvas.width, aspect = canvas.height / canvas.width, p = padded();
        const v0 = Math.min((sX1 - sX0) / p.ex, (sY1 - sY0) / p.ey);
        return { sX0: sX0, sY0: sY0, sX1: sX1, sY1: sY1, cw: cw, aspect: aspect, ex: p.ex, ey: p.ey, v0: v0,
                 v1: Math.min(v0, cw * cfg.EndImagePxPerPhysicalPx * maxDpr),
                 T: Math.max(1, cfg.ZoomHours * 3600) };
    }
    function finish(f, cx, cy, vw, zooming) {
        return { cx: clamp(cx, f.sX0 + vw * f.ex / 2, f.sX1 - vw * f.ex / 2),
                 cy: clamp(cy, f.sY0 + vw * f.ey / 2, f.sY1 - vw * f.ey / 2),
                 vw: vw, vh: vw * f.aspect, zooming: zooming };
    }
    // the tour: a Lissajous path over the safe frame at view width vw, starting at (sx, sy)
    function panAt(f, tau, sx, sy, vw) {
        const tau0 = 600;                                   // ease into the pan over ~10 min
        const u = tau - tau0 * (1 - Math.exp(-tau / tau0));
        const mx = (f.sX0 + f.sX1) / 2, my = (f.sY0 + f.sY1) / 2;
        const ax = Math.max(1, (f.sX1 - f.sX0 - vw * f.ex) / 2), ay = Math.max(1, (f.sY1 - f.sY0 - vw * f.ey) / 2);
        const speed = root.configuration.PanSpeed * vw / f.cw;   // image px per second
        const wx = Math.PI * speed / (2 * Math.SQRT2 * ax);
        const wy = Math.PI * speed / (2 * Math.SQRT2 * ay) * 1.1180339887; // irrational ratio: covers everything over time
        return finish(f, mx + ax * Math.sin(wx * u + Math.asin(clamp((sx - mx) / ax, -1, 1))),
                      my + ay * Math.sin(wy * u + Math.asin(clamp((sy - my) / ay, -1, 1))), vw, false);
    }
    // the default timeline, t seconds after login / unlock / a new pick
    function viewAt(t) {
        const f = frame();
        const [fX, fY] = image.focus;
        if (t >= f.T)
            return panAt(f, t - f.T, fX, fY, f.v1);
        const p = Math.max(0, t / f.T);
        const vw = f.v0 * Math.pow(f.v1 / f.v0, p);
        const ox = clamp(fX, f.sX0 + f.v0 * f.ex / 2, f.sX1 - f.v0 * f.ex / 2);
        const oy = clamp(fY, f.sY0 + f.v0 * f.ey / 2, f.sY1 - f.v0 * f.ey / 2);
        // the focus point's position on screen moves linearly to the centre while the scale shrinks
        return finish(f, fX - (1 - p) * (fX - ox) / f.v0 * vw, fY - (1 - p) * (fY - oy) / f.v0 * vw, vw, true);
    }

    // After the mouse lets go, carry on from where it left the view: still zooming in (at the
    // normal rate, towards the point at the centre of the main screen) until the end zoom, then
    // the tour; or, if it left the view at or past the end zoom, the tour straight away.
    function makeResume(m, atMs) {
        const f = frame();
        const r = { imageId: m.imageId, startMs: atMs || Date.now(), cx: m.cx, cy: m.cy, vw: m.vw };
        if (spinMode) {
            r.mode = "spin";
            return r;
        }
        if (m.vw <= f.v1 * (1 + 1e-6) || f.v0 <= f.v1) {
            r.mode = "pan";
            return r;
        }
        r.mode = "zoom";
        r.Tr = f.T * Math.log(m.vw / f.v1) / Math.log(f.v0 / f.v1);   // time left at the normal rate
        r.ccx = mainCx; r.ccy = mainCy;                              // keep this canvas point fixed...
        r.px = m.cx + (mainCx - f.cw / 2) * m.vw / f.cw;             // ...on this image point
        r.py = m.cy + (mainCy - f.cw * f.aspect / 2) * m.vw / f.cw;
        const e = resumeZoom(f, r, r.Tr);
        r.ex = e.cx; r.ey = e.cy;
        return r;
    }
    function resumeZoom(f, r, tau) {
        const vw = r.vw * Math.pow(f.v1 / r.vw, clamp(tau / r.Tr, 0, 1));
        return finish(f, r.px - (r.ccx - f.cw / 2) * vw / f.cw, r.py - (r.ccy - f.cw * f.aspect / 2) * vw / f.cw,
                      vw, true);
    }
    function resumeView(r) {
        const f = frame(), tau = Math.max(0, Shared.activeSec(r.startMs));
        if (r.mode === "pan")
            return panAt(f, tau, r.cx, r.cy, r.vw);
        if (tau < r.Tr)
            return resumeZoom(f, r, tau);
        return panAt(f, tau - r.Tr, r.ex, r.ey, f.v1);
    }


    // ---- manual zoom / pan (mouse on the empty desktop) ----------------------------------------------
    // ---- spin mode: the view turns about the image centre instead of zooming and touring ---------
    readonly property bool spinMode: root.configuration.IdleMode === 1
    function spinGeom() {
        const [sX0, sY0, sX1, sY1] = image.safe;
        const aspect = canvas.height / canvas.width, p = padded();
        const rin = Math.min(sX1 - sX0, sY1 - sY0) / 2;      // circle inside the safe frame
        const diag = Math.hypot(p.ex, p.ey) / 2;              // drawn half-diagonal per unit of view width
        return { Cx: (sX0 + sX1) / 2, Cy: (sY0 + sY1) / 2, rin: rin, diag: diag, aspect: aspect,
                 vMax: rin / diag };
    }
    // keep the view, at every angle, inside the circle inscribed in the safe frame (no black border)
    function spinClamp(cx, cy, vw) {
        const g = spinGeom();
        vw = Math.min(vw, g.vMax);
        const room = Math.max(0, g.rin - vw * g.diag);
        const dx = cx - g.Cx, dy = cy - g.Cy, d = Math.hypot(dx, dy);
        if (d > room && d > 0) { cx = g.Cx + dx * room / d; cy = g.Cy + dy * room / d; }
        return { cx: cx, cy: cy, vw: vw, vh: vw * g.aspect, zooming: false };
    }
    function spinAngleNow() {
        if (!spinMode) return 0;
        const sp = Shared.getSpin();
        return sp.since === null ? sp.a0
             : sp.a0 + root.configuration.SpinDegreesPerMinute * Shared.activeSec(sp.since) / 60;
    }

    function liveView() {
        const now = Date.now(), m = Shared.getManual();
        if (m && m.imageId === image.id) {
            if (m.until === 0 || now < m.until)
                return { cx: m.cx, cy: m.cy, vw: m.vw, vh: m.vw * canvas.height / canvas.width,
                         zooming: false, manual: true };
            // first screen to notice hands over for all of them; the spin carries on
            releaseManual(m, m.until > 0 ? Math.min(now, m.until) : now);
        }
        const r = Shared.getResume();
        if (r && r.imageId === image.id)
            return r.mode === "spin" ? spinClamp(r.cx, r.cy, r.vw) : resumeView(r);
        if (spinMode) {
            // start zoomed in past the widest border-free view, so the turn isn't pinned to the image's edge
            const g = spinGeom();
            return spinClamp(g.Cx, g.Cy, g.vMax / Math.max(1, root.configuration.SpinStartZoom));
        }
        return viewAt(elapsedSec());
    }

    // canvas px of a point in some item on this screen
    function canvasPoint(item, x, y) {
        const p = root.mapFromItem(item, x, y);
        return Qt.point(p.x + here.x - canvas.x, p.y + here.y - canvas.y);
    }
    // view width limits: the whole safe frame .. 1 image px per physical px
    function zoomLimits() {
        const [sX0, sY0, sX1, sY1] = image.safe;
        const p = padded();
        const vMax = spinMode ? spinGeom().vMax : Math.min((sX1 - sX0) / p.ex, (sY1 - sY0) / p.ey);
        return [Math.min(vMax, canvas.width * maxDpr), vMax];
    }
    function setManual(cx, cy, vw) {
        const [vMin, vMax] = zoomLimits();
        vw = clamp(vw, vMin, vMax);
        let c = finish(frame(), cx, cy, vw, false);
        if (spinMode) {
            c = spinClamp(cx, cy, vw);
            const sp = Shared.getSpin();
            if (sp.since !== null) Shared.setSpin(spinAngleNow(), null);   // hold the angle while touched
        }
        const hold = root.configuration.ManualHoldSeconds;
        Shared.setManual({
            imageId: image.id,
            cx: c.cx,
            cy: c.cy,
            vw: c.vw,
            until: hold > 0 ? Date.now() + hold * 1000 : 0     // 0 = hold until the screen locks
        });
        Shared.notify();
    }
    function zoomAt(px, py, factor) {
        // The view is a rectangle in the spun frame (the image turned about its centre), so zooming
        // at a screen point needs no correction for the spin.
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
    // ---- pause while a fullscreen window is open on the main screen (games): every screen freezes,
    // downloads stop. Fullscreen on a side screen (a video) pauses nothing. --------------------------
    // Keyed per desktop, not per monitor: a desktop moves to another monitor when the main one changes.
    readonly property string voteKey: "fullscreen-" + Math.random().toString(36).slice(2)
    onOnMainScreenChanged: votePause()
    readonly property int fullscreenHere: fullscreenWatch.item ? fullscreenWatch.item.fullscreenHere : 0
    onFullscreenHereChanged: votePause()
    function votePause() {
        if (isGreeter || locked) return;
        const v = root.configuration.PauseWhenFullscreen && onMainScreen && fullscreenHere > 0;
        let changed = Shared.setVote(voteKey, v);
        changed = Shared.setVote("lowpower", lowPower) || changed;   // the same on every screen
        if (changed) pauseChanged();
    }
    function pauseChanged() {
        shell.run("pkill -" + (Shared.isPaused() ? "STOP" : "CONT") + " -f 'contents/code/get_image.py'");
        console.log("roman.galactic:", Shared.isPaused() ? (lowPower ? "paused: battery low or power saver on"
                                                                     : Shared.votes["steamvr"] ? "paused: SteamVR is running"
                                                                     : "paused for a fullscreen window on the main screen")
                                                         : "resumed");
        Shared.notify();
        lockSync.restart();     // the lock screen's copy of the clock skips the pause too
    }

    // ---- static while SteamVR runs: its GPU time and VRAM go to the headset ------------------------
    // Only a fresh check sets this vote (not votePause), so screens can't vote with stale answers.
    function voteSteamVR(running) {
        if (!locked && Shared.setVote("steamvr", running && root.configuration.PauseWhenSteamVR)) pauseChanged();
    }
    readonly property string vrCheckCmd: "pgrep -x vrserver >/dev/null && echo 1 || echo 0"
        + " # " + Math.random().toString(36).slice(2)   // unique per screen, so sources aren't shared
    Timer {
        interval: 5000; repeat: true; triggeredOnStart: true
        running: !root.isGreeter
        onTriggered: shell.run(root.vrCheckCmd)
    }

    // ---- static on low power: battery below LowBatteryPercent or the power-saver profile ----------
    P5Support.DataSource {
        id: power
        engine: "powermanagement"
        connectedSources: root.isGreeter ? [] : ["Battery", "Power Profiles"]
    }
    readonly property bool lowPower: {
        if (isGreeter || !root.configuration.PauseOnLowPower)
            return false;
        const b = power.data["Battery"], p = power.data["Power Profiles"];
        const saver = !!p && p["Current Profile"] === "power-saver";
        // "Has Cumulative": a battery that powers the machine (a wireless mouse's counts as "Has Battery",
        // at 0 %, on a desktop)
        const low = !!b && b["Has Cumulative"] === true && Number(b["Percent"]) < root.configuration.LowBatteryPercent;
        return saver || low;
    }
    onLowPowerChanged: votePause()

    // ---- Space on the empty desktop freezes this screen alone, until Space again ----------------------
    property var frozenView: null     // {v: view, a: spin angle, rect: the canvas it was taken in}
    function toggleFreeze() {
        if (frozenView) {
            frozenView = null;
            freezeNote.hide();
            tick();
        } else {
            frozenView = { v: liveView(), a: spinAngleNow(), rect: canvas };
            freezeNote.show("Frozen");
        }
    }
    property bool paused: false

    function onSharedChanged() {
        // another screen saw the layout change first and carried the view over: catch up at once
        const sc = Shared.getCanvas();
        if (sc && sc.key !== screenKey && sc.key === screensKey())
            updateCanvas(false);
        updateMain();
        paused = Shared.isPaused();
        const m = Shared.getManual();
        if (m && m !== lastManual) {
            moving = true;
            settle.restart();
            if (revealing) endReveal();
        }
        lastManual = m;
        if (m && m.until > 0) {
            manualEnd.interval = Math.max(50, m.until - Date.now() + 30);
            manualEnd.restart();
        }
        // A wheel sends many events per frame: the next frame draws them all at once.
        if (!frameDriver.running) tick();
    }
    Timer { id: manualEnd; onTriggered: root.tick() }
    Component.onDestruction: {
        Shared.unlisten(onSharedChanged);
        if (Shared.setVote(voteKey, false)) pauseChanged();   // don't leave the others paused
    }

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

    property real spinAngle: 0   // degrees, clockwise, about the image centre (spin mode)
    property real pivotX: 0      // the image centre in scene coords: the spin's origin
    property real pivotY: 0
    function tick() {
        if (canvas.width <= 0 || width <= 0 || shownId === "")
            return;
        const v = frozenView ? frozenView.v : liveView();
        zooming = v.zooming;
        spinAngle = frozenView ? frozenView.a : spinAngleNow();
        k = canvas.width / v.vw;
        const sx = here.x - canvas.x, sy = here.y - canvas.y;
        viewOx = v.cx - v.vw / 2;
        viewOy = v.cy - v.vh / 2;
        worldX = -viewOx * k - sx;
        worldY = -viewOy * k - sy;
        const g = spinMode ? spinGeom() : null;
        if (g) { pivotX = worldX + g.Cx * k; pivotY = worldY + g.Cy * k; }

        // the screen's corners, turned back by the spin, in original image coords
        const ang = -spinAngle * Math.PI / 180, ca = Math.cos(ang), sa = Math.sin(ang);
        if (g) spinReach = Screen.devicePixelRatio * Math.hypot(Math.max(Math.abs(pivotX), Math.abs(width - pivotX)),
                                                                Math.max(Math.abs(pivotY), Math.abs(height - pivotY)));
        const quad = [[0, 0], [width, 0], [width, height], [0, height]].map(([qx, qy]) => {
            let x = qx, y = qy;
            if (g) { const dx = qx - pivotX, dy = qy - pivotY; x = pivotX + dx * ca - dy * sa; y = pivotY + dx * sa + dy * ca; }
            return toOrig((x - worldX) / k, (y - worldY) / k);
        });

        const imgPerPhys = 1 / (k * Screen.devicePixelRatio);
        let level = clamp(image.topLevel - Math.floor(Math.log2(Math.max(1e-6, imgPerPhys))), baseLevel, maxLevel);
        // While the mouse is zooming, keep the tiles already there if they're at most one level short,
        // and otherwise load one level short (a quarter of the tiles, good for twice the distance);
        // the sharp level loads once the mouse rests.
        const cur = layers[front].level;
        if (moving && cur >= 0 && level !== cur)
            level = level - cur === 1 ? cur : Math.max(baseLevel, level - 1);
        setLevel(level);
        // spinning brings new tiles in at the corners all the time: keep one ring ready around the view
        layers[front].sync(quad, g ? 1 : 0);
    }

    // two detail layers: the new level fades in on top, the old one is dropped once it's loaded
    property var layers: [layerA, layerB]
    property int front: 0
    function setLevel(level) {
        if (layers[front].level === level)
            return;
        // Passing through levels quickly: the one in front never finished loading, so replace that and
        // keep the finished one behind it on show.
        if (!layers[front].allReady && layers[1 - front].allReady) {
            layers[front].clear();
            layers[front].level = level;
            return;
        }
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

    // Every frame while the mouse is moving the view. On its own at most IdleFps, and in spin mode only
    // as often as the turn moves this screen's farthest corner about 1/6 of a pixel: a slow turn looks
    // the same at 12 fps as at 30. Nothing runs while locked or paused.
    property real spinReach: 0         // farthest corner from the spin's centre, physical px
    readonly property real idleFps: {
        const top = Math.max(1, root.configuration.IdleFps);
        if (!spinMode) return top;
        const speed = spinReach * Math.abs(root.configuration.SpinDegreesPerMinute) * Math.PI / 180 / 60;
        return clamp(speed * 6, Math.min(5, top), top);
    }
    property real lastTickMs: 0
    FrameAnimation {
        id: frameDriver
        running: !root.locked && !root.frozenView && root.shownId !== "" && (root.moving || !root.paused)
        onTriggered: {
            const now = Date.now();
            if (root.moving || now - root.lastTickMs >= 1000 / root.idleFps - 4) {
                root.lastTickMs = now;
                root.tick();
            }
        }
    }
    property bool moving: false        // the mouse moved the view within the last moment
    property var lastManual: null
    Timer { id: settle; interval: 180; onTriggered: { root.moving = false; root.tick(); } }


    // ---- fullscreen windows on this screen (not on the lock screen) -----------------------------------
    Loader {
        id: fullscreenWatch
        active: !root.isGreeter
        source: "FullscreenWatch.qml"
        onLoaded: item.screenRect = Qt.binding(() => root.here)
    }

    // ---- scene -------------------------------------------------------------------------------------------
    Rectangle { anchors.fill: parent; color: "black" }

    Item {
        id: scene
        width: root.width; height: root.height
        clip: true

        Item {
            id: spinner
            width: scene.width; height: scene.height
            transform: Rotation { origin.x: root.pivotX; origin.y: root.pivotY; angle: root.spinAngle }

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
                    fadeMs: root.revealing ? root.configuration.TileFadeMs : 200
                    revealDelay: root.revealDelay
                    priority: root.tilePriority
                }
                TileLayer {
                    id: layerB
                    image: root.image; tileRoot: root.tileRoot; z: 1
                    fadeMs: root.revealing ? root.configuration.TileFadeMs : 200
                    revealDelay: root.revealDelay
                    priority: root.tilePriority
                }
            }
        }
        }
    }

    // brief "Frozen" note when Space freezes this screen (nothing when it moves again)
    Rectangle {
        id: freezeNote
        function show(t) { noteText.text = t; noteAnim.restart(); }
        function hide() { noteAnim.stop(); opacity = 0; }
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height * 0.12
        width: noteText.implicitWidth + 40; height: noteText.implicitHeight + 20
        radius: height / 2
        color: Qt.rgba(0, 0, 0, 0.55)
        opacity: 0
        Text { id: noteText; anchors.centerIn: parent; color: "white"; font.pixelSize: 20 }
        SequentialAnimation {
            id: noteAnim
            NumberAnimation { target: freezeNote; property: "opacity"; to: 1; duration: 150 }
            NumberAnimation { target: freezeNote; property: "opacity"; to: 0; duration: 600 }
        }
    }

    onWidthChanged: tick()
    onHeightChanged: tick()
    Component.onCompleted: {
        root.loading = true;
        updateCanvas(false);
        if (Shared.getSpin().since === null && !Shared.getManual())
            Shared.setSpin(0, Date.now());              // spin mode turns from load
        if (!isGreeter || !(root.configuration.SessionStartMs > 0))
            shell.run(loginCmd);
        restoreLastView();
        restoreFromDesktop();
        imageSwitched();
        screenCheck.restart();     // records the span in Shared, or carries the view over to it
        if (!isGreeter) {
            shell.run(lockWatchCmd);
            Shared.listen(onSharedChanged);
            attachInput();
        }
        ready = true;
    }
}
