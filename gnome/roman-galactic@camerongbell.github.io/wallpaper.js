/*
    Roman first-images wallpaper for GNOME Shell (port of the Plasma plugin's main.qml + shared.js).

    One virtual view of the selected Deep Zoom image spans the bounding box of all monitors; each
    monitor's MonitorView shows its own slice. GNOME Shell is one process, so the state the Plasma
    desktops had to share (manual view, resume point, spin, pauses, freeze) simply lives here.

    Timeline: zoom exponentially from the widest frame inside the image's border to the end zoom over
    zoom-hours, ending centred on the image's focus point, then pan slowly on a Lissajous path that
    tours the whole image. Or spin slowly about the image centre, or keep still.

    Tiles come from tile-root/<image id>/ (default ~/.local/share/roman-wallpaper/tiles); missing ones
    stream from the server while contents/code/get_image.py downloads them in the background, in the
    order the timeline shows them.
*/
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';

import {MonitorView} from './view.js';
import {Backgrounds} from './backgrounds.js';
import {DesktopInput} from './input.js';
import {Watchers} from './watchers.js';
import {dropSession} from './tiles.js';

function clamp(v, a, b) {
    return Math.max(a, Math.min(b, v));
}

function q(s) {
    return `'${String(s).replace(/'/g, "'\\''")}'`;
}

const DOWNLOAD_KEYS = ['zoom-hours', 'end-image-px-per-physical-px', 'pan-speed', 'pan-download-hours',
    'idle-mode', 'spin-degrees-per-minute'];

export class Wallpaper {
    constructor(ext) {
        this.ext = ext;
        this.settings = ext.getSettings();
        this.path = ext.path;
        this._timers = new Map();
        this._destroyed = false;

        const [, bytes] = Gio.File.new_for_path(`${this.path}/contents/catalog.json`).load_contents(null);
        this.catalog = JSON.parse(new TextDecoder().decode(bytes)).images;
        for (const e of this.catalog)
            e.topLevel = Math.ceil(Math.log2(Math.max(e.width, e.height)));

        // ---- shared state (shared.js) ----
        this.manual = null;       // {imageId, cx, cy, vw, until}: the mouse's view; null = the timeline
        this.resume = null;       // where the timeline carries on from after the mouse let go
        this.votes = {};          // pause votes: fullscreen, lowpower, steamvr
        this.pauses = [];         // [startMs, endMs or null] of each time the clock was stopped
        this.still = this._b('keep-still');
        this.frozen = false;
        this.spin = {a0: 0, since: Date.now()};
        this.held = null;         // the view when the screen locked
        this.viewTime = -1;       // when the newest view saved or restored so far was saved
        this.pending = null;      // a view restored moments ago, applied again if the screens settle
        this.pendingUntil = 0;

        this.loginMs = Date.now();
        this.resetMs = 0;
        this.locked = false;
        this.moving = false;
        this.revealing = false;
        this.revealStartMs = 0;
        this.shownId = '';
        this.lastTickMs = 0;
        this.canvas = {x: 0, y: 0, width: 1, height: 1};
        this.canvasKey = '';
        this.maxDpr = 1;
        this.mainCx = 0;
        this.mainCy = 0;
        this.views = [];

        this._selectImage();
        this.spinMode = this._spinSetting();
        this._updateClock();       // keep-still stops the clock from the start

        this._driver = new Clutter.Timeline({actor: global.stage, duration: 1000, repeat_count: -1});
        this._driver.connect('new-frame', () => this._onFrame());

        this.backgrounds = new Backgrounds(this);
        this._buildViews();
        this.updateCanvas(false);
        this._run('d=$(loginctl show-session "${XDG_SESSION_ID:-auto}" -p Timestamp --value) && date -d "$d" +%s',
            out => {
                const secs = parseInt(out);
                if (secs > 0 && secs * 1000 <= Date.now())
                    this.loginMs = secs * 1000;
                this.tick();
            });
        this.restoreLastView();
        this.imageSwitched();
        this.backgrounds.enable();

        this._settingsIds = [this.settings.connect('changed', (_s, key) => this._settingChanged(key))];
        this._monitorsId = Main.layoutManager.connect('monitors-changed',
            () => this._restart('screens', 200, () => this._screensChanged()));
        this.watchers = new Watchers(this);
        this.input = new DesktopInput(this);
        this.locked = Main.sessionMode.isLocked;
        this._sessionId = Main.sessionMode.connect('updated', () => {
            if (Main.sessionMode.isLocked && !this.locked)
                this.lockedNow();
            else if (!Main.sessionMode.isLocked && this.locked)
                this.unlocked();
        });
        this._restart('save', 60000, () => {
            if (!this.locked && !this.isPaused() && !this.still)
                this.saveView();
            return GLib.SOURCE_CONTINUE;
        });
        this.ready = true;
        this._updateDriver();
        // monitors can still be settling (login, waking up): measure the span again in a moment
        this._restart('screens', 1000, () => this._screensChanged());
    }

    destroy() {
        this._destroyed = true;
        if (this.shownId && !this.locked)
            this.saveView();
        for (const id of this._timers.values())
            GLib.source_remove(id);
        this._timers.clear();
        this._driver.stop();
        this._driver = null;
        for (const id of this._settingsIds)
            this.settings.disconnect(id);
        Main.layoutManager.disconnect(this._monitorsId);
        Main.sessionMode.disconnect(this._sessionId);
        this.input.destroy();
        this.watchers.destroy();
        this.backgrounds.disable();
        for (const v of this.views)
            v.destroy();
        this.views = [];
        if (this.isPaused())   // don't leave the downloader stopped
            this._run("pkill -CONT -f 'contents/code/get_image.py'");
        dropSession();
        this.settings = null;
    }

    // ---- small helpers -----------------------------------------------------------------------------
    _b(k) { return this.settings.get_boolean(k); }
    _d(k) { return this.settings.get_double(k); }
    _i(k) { return this.settings.get_int(k); }
    _str(k) { return this.settings.get_string(k); }

    _restart(name, ms, fn) {
        const old = this._timers.get(name);
        if (old)
            GLib.source_remove(old);
        const id = GLib.timeout_add(GLib.PRIORITY_DEFAULT, Math.max(0, Math.round(ms)), () => {
            const again = fn() === GLib.SOURCE_CONTINUE;
            if (!again && this._timers.get(name) === id)
                this._timers.delete(name);
            return again ? GLib.SOURCE_CONTINUE : GLib.SOURCE_REMOVE;
        });
        this._timers.set(name, id);
    }

    _stop(name) {
        const id = this._timers.get(name);
        if (id) {
            GLib.source_remove(id);
            this._timers.delete(name);
        }
    }

    _run(cmd, cb) {
        try {
            const p = Gio.Subprocess.new(['sh', '-c', cmd],
                Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_SILENCE);
            p.communicate_utf8_async(null, null, (proc, res) => {
                let out = '';
                try {
                    [, out] = proc.communicate_utf8_finish(res);
                } catch {}
                if (!this._destroyed)
                    cb?.(out ?? '', proc.get_exit_status());
            });
        } catch (e) {
            console.warn('roman-galactic:', e.message);
        }
    }

    // ---- selected image ----------------------------------------------------------------------------
    _selectImage() {
        const id = this._str('image-id');
        this.image = this.catalog.find(e => e.id === id) ?? this.catalog[0];
        const img = this.image;
        this.rot = ((img.rotation || 0) % 360 + 360) % 360;
        this.imgW = img.width;
        this.imgH = img.height;
        this.baseLevel = Math.max(0, img.topLevel - Math.ceil(Math.log2(Math.max(img.width, img.height) / 1600)));
        this.maxLevel = img.topLevel;      // the mouse can zoom to full resolution
        this.tileRootPath = this._str('tile-root') || `${GLib.get_user_data_dir()}/roman-wallpaper/tiles`;
    }

    _spinSetting() {
        return this._i('idle-mode') === 1;
    }

    // rotated-space point -> original-space point, and back
    toOrig(x, y) {
        const {rot, imgW, imgH} = this;
        if (rot === 90)
            return [y, imgH - x];
        if (rot === 180)
            return [imgW - x, imgH - y];
        if (rot === 270)
            return [imgW - y, x];
        return [x, y];
    }

    toRot(x, y) {
        const {rot, imgW, imgH} = this;
        if (rot === 90)
            return [imgH - y, x];
        if (rot === 180)
            return [imgW - x, imgH - y];
        if (rot === 270)
            return [y, imgW - x];
        return [x, y];
    }

    // ---- clock and pauses ----------------------------------------------------------------------------
    get clockStartMs() {
        return Math.max(this.loginMs, this.resetMs);
    }

    elapsedSec() {   // animation time: pauses don't count
        const start = Math.max(this.clockStartMs, this._d('started-at') || 0);
        return this.activeSec(start) + this._d('time-offset-hours') * 3600;
    }

    isPaused() {
        return Object.values(this.votes).some(v => v);
    }

    _updateClock() {
        const stop = this.isPaused() || this.still || this.frozen;
        const last = this.pauses.length ? this.pauses[this.pauses.length - 1] : null;
        const stopped = !!last && last[1] === null;
        if (stop && !stopped)
            this.pauses.push([Date.now(), null]);
        if (!stop && stopped)
            last[1] = Date.now();
    }

    // ms spent paused after `from` (up to now)
    pausedSince(from) {
        const now = Date.now();
        let t = 0;
        for (const [a, b] of this.pauses) {
            const e = b === null ? now : b;
            if (e > from)
                t += e - Math.max(a, from);
        }
        return t;
    }

    // animation seconds since `from` (real ms), not counting pauses
    activeSec(from) {
        return (Date.now() - from - this.pausedSince(from)) / 1000;
    }

    setVote(key, v) {
        const was = this.isPaused();
        this.votes[key] = v;
        this._updateClock();
        if (this.isPaused() !== was)
            this._pauseChanged();
    }

    _pauseChanged() {
        const p = this.isPaused();
        this._run(`pkill -${p ? 'STOP' : 'CONT'} -f 'contents/code/get_image.py'`);
        console.log('roman-galactic:', !p ? 'resumed'
            : this.votes.lowpower ? 'paused: battery low or power saver on'
                : this.votes.steamvr ? 'paused: SteamVR is running'
                    : 'paused for a fullscreen window on the primary monitor');
        if (p)
            this._restart('saveSoon', 1500, () => this._saveSoon());
        this._updateDriver();
        this.tick();
    }

    // ---- settings ----------------------------------------------------------------------------------
    _settingChanged(key) {
        if (DOWNLOAD_KEYS.includes(key))
            this._restart('replan', 5000, () => this.startDownload(true));
        switch (key) {
        case 'image-id':
        case 'tile-root':
            this._selectImage();
            if (key === 'tile-root')
                this.shownId = '';
            this.imageSwitched();
            return;
        case 'idle-mode':
            this.spinMode = this._spinSetting();
            this.pending = null;
            this.manual = null;
            this.resume = null;
            this.spin = {a0: 0, since: Date.now()};
            break;
        case 'keep-still':
            this.still = this._b('keep-still');
            this._updateClock();
            this._restart('saveSoon', 1500, () => this._saveSoon());
            break;
        case 'pause-when-fullscreen':
        case 'pause-on-low-power':
        case 'low-battery-percent':
            this.watchers.revote();
            break;
        case 'lock-screen':
            this.backgrounds.refresh();
            return;
        case 'last-view':
        case 'started-at':
            break;
        }
        this._updateDriver();
        this.tick();
    }

    // ---- background download of the selected image --------------------------------------------------
    // The downloader replays the timeline for this monitor layout and fetches only the tiles it will
    // show, earliest first. It exits at once if that exact plan already finished; flock keeps it to one
    // copy per image. restart: stop a running download first (its plan is out of date).
    startDownload(restart) {
        const script = `${this.path}/contents/code/get_image.py`;
        const dir = `${this.tileRootPath}/${this.image.id}`;
        const scr = Main.layoutManager.monitors.map(m => [m.x, m.y, m.width, m.height, m.geometry_scale || 1]);
        // Only the selected image downloads: stop the others' downloaders (they resume when picked again).
        this._run(`ps -eo pid,args | awk -v id=${q(this.image.id)} -v all=${restart ? 1 : 0} `
            + '\'$2 == "python3" && /contents\\/code\\/get_image\\.py/ && (all || index($0, id) == 0) '
            + '{ print $1 }\' | xargs -r kill', () => {
            this._run(`d=${q(dir)}; mkdir -p "$d" && `
                + `setsid -f flock ${restart ? '-w 30' : '-n'} "$d/.lock" python3 -I ${q(script)} ${q(this.tileRootPath)} `
                + `${q(this.image.id)} --screens ${q(JSON.stringify(scr))}`
                + ` --zoom-hours ${this._d('zoom-hours')} --end-px ${this._d('end-image-px-per-physical-px')}`
                + ` --pan-speed ${this._d('pan-speed')} --pan-hours ${this._d('pan-download-hours')}`
                + ` --idle-mode ${this.spinMode ? 'spin' : 'zoom'} --spin-speed ${this._d('spin-degrees-per-minute')}`
                + ' >> "$d/fetch.log" 2>&1');
        });
    }

    // ---- views and the span of all monitors -----------------------------------------------------------
    _buildViews() {
        const keyOf = m => `${m.x},${m.y},${m.width},${m.height},${m.geometry_scale || 1}`;
        const old = new Map(this.views.map(v => [v.key, v]));
        const group = Main.layoutManager._backgroundGroup;
        const monitors = Main.layoutManager.monitors;
        // first the monitors that didn't change, then a monitor that moved or changed scale keeps a
        // spare view (its loaded tiles stay valid: they're placed in image coordinates)
        const views = monitors.map(m => {
            const v = old.get(keyOf(m));
            old.delete(keyOf(m));
            return v ?? null;
        });
        const spare = [...old.values()];
        this.views = monitors.map((m, i) => {
            let v = views[i] ?? spare.shift();
            if (v) {
                v.setMonitor(m);
            } else {
                v = new MonitorView(this, m);
                group.add_child(v.actor);
            }
            return v;
        });
        for (const v of spare)
            v.destroy();
        this.backgrounds?.repoint();
    }

    _screensKey() {
        return Main.layoutManager.monitors
            .map(m => `${m.x},${m.y},${m.width},${m.height},${m.geometry_scale || 1}`).join(';');
    }

    _screensChanged() {
        if (this._screensKey() === this.canvasKey && this.views.length === Main.layoutManager.monitors.length)
            return;
        this._buildViews();
        this.updateCanvas(true);
        this._tickedLocked = false;    // new monitors need one frame, even while locked
        this.tick();
        this._restart('replan', 5000, () => this.startDownload(true));
    }

    // The view as it would be over span b, keeping its scale and every point of the desktop showing
    // the same part of the image as over span a (so a monitor added beside the others extends the picture).
    moveView(v, a, b) {
        const k0 = a.width / v.vw;
        const ox = v.cx - v.vw / 2 + (b.x - a.x) / k0, oy = v.cy - v.vh / 2 + (b.y - a.y) / k0;
        const vw = b.width / k0, vh = b.height / k0;
        return {cx: ox + vw / 2, cy: oy + vh / 2, vw, vh, zooming: v.zooming};
    }

    // the main monitor is GNOME's primary monitor
    updateMain() {
        const m = Main.layoutManager.primaryMonitor ?? Main.layoutManager.monitors[0];
        if (!m) {
            this.mainCx = this.canvas.width / 2;
            this.mainCy = this.canvas.height / 2;
            return;
        }
        const cx = m.x - this.canvas.x + m.width / 2, cy = m.y - this.canvas.y + m.height / 2;
        if (cx !== this.mainCx || cy !== this.mainCy) {
            this.mainCx = cx;
            this.mainCy = cy;
            for (const v of this.views)
                v.resortTiles();
        }
    }

    waveReach() {
        const c = this.canvas;
        return Math.max(1, Math.hypot(Math.max(this.mainCx, c.width - this.mainCx),
            Math.max(this.mainCy, c.height - this.mainCy)));
    }

    // carry: when the span changed, carry the view over (moveView) instead of recomputing it for the
    // new span, which made everything jump. Only what would show the image's border moves.
    updateCanvas(carry) {
        const key = this._screensKey();
        const ms = Main.layoutManager.monitors;
        let x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9, d = 1;
        for (const m of ms) {
            x0 = Math.min(x0, m.x);
            y0 = Math.min(y0, m.y);
            x1 = Math.max(x1, m.x + m.width);
            y1 = Math.max(y1, m.y + m.height);
            d = Math.max(d, m.geometry_scale || 1);
        }
        if (ms.length === 0) {
            x0 = 0; y0 = 0; x1 = global.stage.width; y1 = global.stage.height;
        }
        const rect = {x: x0, y: y0, width: Math.max(1, x1 - x0), height: Math.max(1, y1 - y0)};
        const prevKey = this.canvasKey, prev = this.canvas;
        let carried = null;
        if (carry && prevKey && prevKey !== key && this.shownId !== '' && prev.width > 0)
            carried = this.moveView(this.liveView(), prev, rect);
        this.canvas = rect;
        this.canvasKey = key;
        this.maxDpr = d;
        this.updateMain();
        const pending = this.getPending();
        if (carry && pending && pending.imageId === this.image.id && prevKey !== key) {
            this.applyState(pending);
        } else if (carried) {
            const [vMin, vMax] = this.zoomLimits();
            const vw = clamp(carried.vw, vMin, vMax), m = this.manual;
            if (m && m.imageId === this.image.id && (m.until === 0 || Date.now() < m.until))
                this.manual = {...m, cx: carried.cx, cy: carried.cy, vw};
            else
                this.resume = this.makeResume({imageId: this.image.id, cx: carried.cx, cy: carried.cy, vw});
            console.log('roman-galactic: monitors changed; the picture carries on over the new span');
        }
    }

    // ---- the shared view at time t ---------------------------------------------------------------------
    padded() {
        return {ex: 1, ey: this.canvas.height / Math.max(1, this.canvas.width)};
    }

    // constants of the timeline for the current image, monitors and settings
    frame() {
        const [sX0, sY0, sX1, sY1] = this.image.safe;
        const cw = this.canvas.width, aspect = this.canvas.height / this.canvas.width, p = this.padded();
        const v0 = Math.min((sX1 - sX0) / p.ex, (sY1 - sY0) / p.ey);
        return {sX0, sY0, sX1, sY1, cw, aspect, ex: p.ex, ey: p.ey, v0,
            v1: Math.min(v0, cw * this._d('end-image-px-per-physical-px') * this.maxDpr),
            T: Math.max(1, this._d('zoom-hours') * 3600)};
    }

    finish(f, cx, cy, vw, zooming) {
        return {cx: clamp(cx, f.sX0 + vw * f.ex / 2, f.sX1 - vw * f.ex / 2),
            cy: clamp(cy, f.sY0 + vw * f.ey / 2, f.sY1 - vw * f.ey / 2),
            vw, vh: vw * f.aspect, zooming};
    }

    // the tour: a Lissajous path over the safe frame at view width vw, starting at (sx, sy)
    panAt(f, tau, sx, sy, vw) {
        const tau0 = 600;                                   // ease into the pan over ~10 min
        const u = tau - tau0 * (1 - Math.exp(-tau / tau0));
        const mx = (f.sX0 + f.sX1) / 2, my = (f.sY0 + f.sY1) / 2;
        const ax = Math.max(1, (f.sX1 - f.sX0 - vw * f.ex) / 2), ay = Math.max(1, (f.sY1 - f.sY0 - vw * f.ey) / 2);
        const speed = this._d('pan-speed') * vw / f.cw;     // image px per second
        const wx = Math.PI * speed / (2 * Math.SQRT2 * ax);
        const wy = Math.PI * speed / (2 * Math.SQRT2 * ay) * 1.1180339887; // irrational ratio: covers everything
        return this.finish(f, mx + ax * Math.sin(wx * u + Math.asin(clamp((sx - mx) / ax, -1, 1))),
            my + ay * Math.sin(wy * u + Math.asin(clamp((sy - my) / ay, -1, 1))), vw, false);
    }

    // the default timeline, t seconds after login / unlock / a new pick
    viewAt(t) {
        const f = this.frame();
        const [fX, fY] = this.image.focus;
        if (t >= f.T)
            return this.panAt(f, t - f.T, fX, fY, f.v1);
        const p = Math.max(0, t / f.T);
        const vw = f.v0 * Math.pow(f.v1 / f.v0, p);
        const ox = clamp(fX, f.sX0 + f.v0 * f.ex / 2, f.sX1 - f.v0 * f.ex / 2);
        const oy = clamp(fY, f.sY0 + f.v0 * f.ey / 2, f.sY1 - f.v0 * f.ey / 2);
        // the focus point's position on screen moves linearly to the centre while the scale shrinks
        return this.finish(f, fX - (1 - p) * (fX - ox) / f.v0 * vw, fY - (1 - p) * (fY - oy) / f.v0 * vw, vw, true);
    }

    // After the mouse lets go, carry on from where it left the view: still zooming in (at the normal
    // rate, towards the point at the centre of the main monitor) until the end zoom, then the tour; or,
    // if it left the view at or past the end zoom, the tour straight away.
    makeResume(m) {
        const f = this.frame();
        const r = {imageId: m.imageId, startMs: Date.now(), cx: m.cx, cy: m.cy, vw: m.vw};
        if (this.spinMode) {
            r.mode = 'spin';
            return r;
        }
        if (m.vw <= f.v1 * (1 + 1e-6) || f.v0 <= f.v1) {
            r.mode = 'pan';
            return r;
        }
        r.mode = 'zoom';
        r.Tr = f.T * Math.log(m.vw / f.v1) / Math.log(f.v0 / f.v1);   // time left at the normal rate
        r.ccx = this.mainCx;
        r.ccy = this.mainCy;                                          // keep this canvas point fixed...
        r.px = m.cx + (this.mainCx - f.cw / 2) * m.vw / f.cw;          // ...on this image point
        r.py = m.cy + (this.mainCy - f.cw * f.aspect / 2) * m.vw / f.cw;
        const e = this.resumeZoom(f, r, r.Tr);
        r.ex = e.cx;
        r.ey = e.cy;
        return r;
    }

    resumeZoom(f, r, tau) {
        const vw = r.vw * Math.pow(f.v1 / r.vw, clamp(tau / r.Tr, 0, 1));
        return this.finish(f, r.px - (r.ccx - f.cw / 2) * vw / f.cw,
            r.py - (r.ccy - f.cw * f.aspect / 2) * vw / f.cw, vw, true);
    }

    resumeView(r) {
        const f = this.frame(), tau = Math.max(0, this.activeSec(r.startMs));
        if (r.mode === 'pan')
            return this.panAt(f, tau, r.cx, r.cy, r.vw);
        if (tau < r.Tr)
            return this.resumeZoom(f, r, tau);
        return this.panAt(f, tau - r.Tr, r.ex, r.ey, f.v1);
    }

    // ---- spin mode: the view turns about the image centre instead of zooming and touring ---------------
    spinGeom() {
        const [sX0, sY0, sX1, sY1] = this.image.safe;
        const aspect = this.canvas.height / this.canvas.width, p = this.padded();
        const rin = Math.min(sX1 - sX0, sY1 - sY0) / 2;      // circle inside the safe frame
        const diag = Math.hypot(p.ex, p.ey) / 2;              // drawn half-diagonal per unit of view width
        return {Cx: (sX0 + sX1) / 2, Cy: (sY0 + sY1) / 2, rin, diag, aspect, vMax: rin / diag};
    }

    // keep the view, at every angle, inside the circle inscribed in the safe frame (no black border)
    spinClamp(cx, cy, vw) {
        const g = this.spinGeom();
        vw = Math.min(vw, g.vMax);
        const room = Math.max(0, g.rin - vw * g.diag);
        const dx = cx - g.Cx, dy = cy - g.Cy, d = Math.hypot(dx, dy);
        if (d > room && d > 0) {
            cx = g.Cx + dx * room / d;
            cy = g.Cy + dy * room / d;
        }
        return {cx, cy, vw, vh: vw * g.aspect, zooming: false};
    }

    spinAngleNow() {
        if (!this.spinMode)
            return 0;
        const sp = this.spin;
        return sp.since === null ? sp.a0
            : sp.a0 + this._d('spin-degrees-per-minute') * this.activeSec(sp.since) / 60;
    }

    liveView() {
        const now = Date.now(), m = this.manual;
        if (m && m.imageId === this.image.id) {
            if (m.until === 0 || now < m.until) {
                return {cx: m.cx, cy: m.cy, vw: m.vw, vh: m.vw * this.canvas.height / this.canvas.width,
                    zooming: false, manual: true};
            }
            this.resume = this.makeResume(m);
            this.manual = null;
            if (this.spinMode)
                this.spin = {a0: this.spin.a0, since: Date.now()};   // the spin carries on
        }
        const r = this.resume;
        if (r && r.imageId === this.image.id)
            return r.mode === 'spin' ? this.spinClamp(r.cx, r.cy, r.vw) : this.resumeView(r);
        if (this.spinMode) {
            // start zoomed in past the widest border-free view, so the turn isn't pinned to the image's edge
            const g = this.spinGeom();
            return this.spinClamp(g.Cx, g.Cy, g.vMax / Math.max(1, this._d('spin-start-zoom')));
        }
        return this.viewAt(this.elapsedSec());
    }

    // ---- manual zoom / pan (mouse on the empty desktop) ---------------------------------------------
    // view width limits: the whole safe frame .. 1 image px per physical px
    zoomLimits() {
        const [sX0, sY0, sX1, sY1] = this.image.safe;
        const p = this.padded();
        const vMax = this.spinMode ? this.spinGeom().vMax : Math.min((sX1 - sX0) / p.ex, (sY1 - sY0) / p.ey);
        return [Math.min(vMax, this.canvas.width * this.maxDpr), vMax];
    }

    setManual(cx, cy, vw) {
        const [vMin, vMax] = this.zoomLimits();
        vw = clamp(vw, vMin, vMax);
        let c = this.finish(this.frame(), cx, cy, vw, false);
        if (this.spinMode) {
            c = this.spinClamp(cx, cy, vw);
            if (this.spin.since !== null)
                this.spin = {a0: this.spinAngleNow(), since: null};   // hold the angle while touched
        }
        this.pending = null;
        const hold = this._i('manual-hold-seconds');
        this.manual = {imageId: this.image.id, cx: c.cx, cy: c.cy, vw: c.vw,
            until: hold > 0 ? Date.now() + hold * 1000 : 0};     // 0 = hold until the next unlock
        // A wheel sends many events per frame: the next frame draws them all at once.
        this.moving = true;
        this._restart('settle', 180, () => {
            this.moving = false;
            this._updateDriver();
            this.tick();
        });
        this._restart('saveSoon', 1500, () => this._saveSoon());
        if (this.revealing)
            this.endReveal();
        if (this.manual.until > 0)
            this._restart('manualEnd', Math.max(50, this.manual.until - Date.now() + 30), () => this.tick());
        this._updateDriver();
    }

    // zoom by `factor` around canvas point (px, py)
    zoomAt(px, py, factor) {
        const v = this.liveView(), cw = this.canvas.width, aspect = this.canvas.height / this.canvas.width;
        const [vMin, vMax] = this.zoomLimits();
        // clamp first, and do nothing at a limit: zooming further must not move the view
        const vw = clamp(v.vw / factor, vMin, vMax);
        if (Math.abs(vw - v.vw) <= v.vw * 1e-6)
            return;
        const ix = v.cx - v.vw / 2 + px * v.vw / cw, iy = v.cy - v.vh / 2 + py * v.vw / cw;
        this.setManual(ix - px * vw / cw + vw / 2, iy - py * vw / cw + vw * aspect / 2, vw);
    }

    panBy(dx, dy) {
        const v = this.liveView(), s = v.vw / this.canvas.width;
        this.setManual(v.cx - dx * s, v.cy - dy * s, v.vw);
    }

    toggleFreeze() {
        this.frozen = !this.frozen;
        this._updateClock();
        for (const v of this.views) {
            if (this.frozen)
                v.showNote('Frozen');
            else
                v.hideNote();
        }
        this._updateDriver();
        this.tick();
    }

    get live() {
        return !this.locked && !this.frozen && this.shownId !== '';
    }

    // ---- save and restore the view (resume-where-left) ---------------------------------------------
    // The view is saved every minute, on lock, on pause and just after the mouse moved it, as its
    // centre, its scale (image px per logical px), the spin angle, the span it was seen in and the time.
    get resumes() {
        return this._b('resume-where-left') || this.still;
    }

    getPending() {
        return this.pending && Date.now() < this.pendingUntil ? this.pending : null;
    }

    setPending(p) {
        this.pending = p;
        this.pendingUntil = Date.now() + 20000;
    }

    viewState() {
        const v = this.liveView(), c = this.canvas;
        return {imageId: this.image.id, cx: Math.round(v.cx), cy: Math.round(v.cy), s: v.vw / c.width,
            a: +this.spinAngleNow().toFixed(3), spin: this.spinMode, t: Date.now(),
            r: [c.x, c.y, c.width, c.height]};
    }

    _saveSoon() {
        if (!this.locked)
            this.saveView();
    }

    saveView() {
        if (!this.settings || !this.resumes || this.shownId === '' || this.canvas.width <= 0)
            return;
        if (this.getPending() && !this.held)
            return;                     // just restored, and the monitors may still be settling
        const st = this.held || this.viewState();
        this.viewTime = Math.max(this.viewTime, st.t);
        this.settings.set_string('last-view', JSON.stringify(st));
    }

    // Show a saved view in the current span: every point of the desktop gets the part of the image it had.
    applyState(st) {
        const a = st.r && st.r[2] > 0 ? {x: st.r[0], y: st.r[1], width: st.r[2], height: st.r[3]} : this.canvas;
        const v = this.moveView({cx: st.cx, cy: st.cy, vw: st.s * a.width, vh: st.s * a.height}, a, this.canvas);
        const [vMin, vMax] = this.zoomLimits();
        this.manual = null;
        this.resume = this.makeResume({imageId: st.imageId, cx: v.cx, cy: v.cy, vw: clamp(v.vw, vMin, vMax)});
    }

    restoreLastView() {
        if (!this.resumes)
            return;
        let s = null;
        try {
            s = JSON.parse(this._str('last-view') || 'null');
        } catch {
            s = null;
        }
        if (!s || s.imageId !== this.image.id || !!s.spin !== this.spinMode || !(s.s > 0) ||
            (s.t || 0) <= this.viewTime || this.manual)
            return;
        this.viewTime = Math.max(this.viewTime, s.t || 0);
        this.setPending(s);
        this.applyState(s);
        if (this.spinMode)
            this.spin = {a0: s.a || 0, since: Date.now()};
        console.log('roman-galactic: carrying on from the saved view');
    }

    // ---- lock screen -------------------------------------------------------------------------------
    // Locking holds the view (the lock screen shows that moment); unlocking replays the launch reveal
    // and carries on from it, or (reset-zoom-on-unlock) restarts the zoom.
    lockedNow() {
        if (!this.locked && this.resumes && !this.held && this.shownId !== '') {
            const p = this.getPending(), st = this.viewState();
            // locked again before the monitors settled: keep the view as it was saved
            this.held = p ? {...p, a: st.a, t: st.t} : st;
            this.pending = null;
            this.manual = null;
            if (this.spinMode)
                this.spin = {a0: st.a, since: null};
            this.saveView();
        }
        this.locked = true;
        this._tickedLocked = true;     // keep showing the last frame: the lock screen shows it
        this.input?.cancel();
        this._updateDriver();
    }

    unlocked() {
        if (!this.locked)
            this.lockedNow();   // missed the lock: start from black anyway
        this.locked = false;
        if (this.resumes) {
            const h = this.held;
            if (h) {
                this.held = null;
                if (h.imageId === this.image.id) {
                    this.setPending(h);
                    this.applyState(h);
                    if (this.spinMode)
                        this.spin = {a0: h.a, since: Date.now()};
                }
            }
        } else if (this._b('reset-zoom-on-unlock') && !this.frozen) {
            this.resetMs = Date.now();   // the zoom starts over from the whole image
            this.manual = null;
            this.resume = null;
        }
        for (const v of this.views) {
            v.clearDetail();
            v.hideBase();
        }
        this.startReveal();
        this._updateDriver();
        this.tick();
    }

    // ---- image switching and the launch reveal --------------------------------------------------------
    imageSwitched() {
        if (this.image.id === this.shownId)
            return;
        this.shownId = this.image.id;
        for (const v of this.views)
            v.applyImage();
        this.startReveal();
        this.startDownload(false);
        if (this.still)
            this._restart('saveSoon', 1500, () => this._saveSoon());
        this._updateDriver();
        this.tick();
    }

    get waveMs() {
        return this._d('reveal-seconds') * 1000;
    }

    get tileFadeMs() {
        return this._i('tile-fade-ms');
    }

    // tiles load and fade in on one wave spreading out from the centre of the primary monitor
    startReveal() {
        this.revealStartMs = Date.now() + 300;
        this.revealing = true;
        for (const v of this.views)
            v.hideBase();
        this._restart('revealDone', this.waveMs + this.tileFadeMs + 900, () => {
            this.revealing = false;
            for (const v of this.views)
                v.maybeShowBase();
        });
        this._restart('baseCap', 30000, () => {
            for (const v of this.views)
                v.showBase();
        });
    }

    // the mouse moved the view before the wave was done: show everything now
    endReveal() {
        this._stop('revealDone');
        this.revealing = false;
        for (const v of this.views) {
            v.showBase();
            v.hurry();
        }
    }

    // ---- frames -------------------------------------------------------------------------------------
    // Every frame while the mouse is moving the view. On its own at most idle-fps, and in spin mode only
    // as often as the turn moves the farthest corner about 1/6 of a pixel. Nothing runs while locked,
    // paused, frozen or kept still.
    get idleFps() {
        const top = Math.max(1, this._i('idle-fps'));
        if (!this.spinMode)
            return top;
        const reach = Math.max(0, ...this.views.map(v => v.spinReach));
        const speed = reach * Math.abs(this._d('spin-degrees-per-minute')) * Math.PI / 180 / 60;
        return clamp(speed * 6, Math.min(5, top), top);
    }

    _updateDriver() {
        if (!this._driver)
            return;
        const run = !this.locked && !this.frozen && this.shownId !== '' &&
            (this.moving || !(this.isPaused() || this.still));
        if (run && !this._driver.is_playing())
            this._driver.start();
        else if (!run && this._driver.is_playing())
            this._driver.stop();
    }

    _onFrame() {
        const now = Date.now();
        if (this.moving || now - this.lastTickMs >= 1000 / this.idleFps - 4) {
            this.lastTickMs = now;
            this.tick();
        }
    }

    tick() {
        if (this._destroyed || this.canvas.width <= 0 || this.shownId === '' || this.views.length === 0)
            return;
        if (this.locked && this._tickedLocked)
            return;     // the lock screen shows the moment of locking
        this._tickedLocked = this.locked;
        const h = this.locked ? this.held : null;
        const v = h && h.imageId === this.image.id && h.s > 0
            ? this.moveView({cx: h.cx, cy: h.cy, vw: h.s * h.r[2], vh: h.s * h.r[3]},
                {x: h.r[0], y: h.r[1], width: h.r[2], height: h.r[3]}, this.canvas)
            : this.liveView();
        const ctx = {v, angle: this.spinAngleNow(), g: this.spinMode ? this.spinGeom() : null};
        for (const view of this.views)
            view.update(ctx);
    }
}
