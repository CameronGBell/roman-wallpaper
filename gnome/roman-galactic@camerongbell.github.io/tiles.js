// One Deep Zoom level of one image (port of the Plasma plugin's TileLayer.qml), laid out in the
// image's ORIGINAL (unrotated) full-resolution pixel coordinates; the parent rotates and scales it.
// Only the tiles in the requested range exist. Each tile loads from the local cache, falling back
// to the server if it isn't there yet. Loads go in `priority` order (lowest first), a few at a time.
import Clutter from 'gi://Clutter';
import Cogl from 'gi://Cogl';
import GdkPixbuf from 'gi://GdkPixbuf';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Soup from 'gi://Soup?version=3.0';
import St from 'gi://St';

let _session = null;
function session() {
    if (!_session)
        _session = new Soup.Session({user_agent: 'roman-wallpaper-gnome/1.0', max_conns_per_host: 8});
    return _session;
}
export function dropSession() {
    _session?.abort();
    _session = null;
}

function coglContext() {
    return global.stage.context.get_backend().get_cogl_context();
}

function decode(stream, cancellable) {
    return new Promise((resolve, reject) => {
        GdkPixbuf.Pixbuf.new_from_stream_async(stream, cancellable, (_o, res) => {
            try {
                resolve(GdkPixbuf.Pixbuf.new_from_stream_finish(res));
            } catch (e) {
                reject(e);
            }
        });
    });
}

async function loadLocal(path, cancellable) {
    const file = Gio.File.new_for_path(path);
    const stream = await new Promise((resolve, reject) => {
        file.read_async(GLib.PRIORITY_DEFAULT, cancellable, (_f, res) => {
            try {
                resolve(file.read_finish(res));
            } catch (e) {
                reject(e);
            }
        });
    });
    try {
        return await decode(stream, cancellable);
    } finally {
        stream.close_async(GLib.PRIORITY_DEFAULT, null, null);
    }
}

async function loadRemote(url, cancellable) {
    const msg = Soup.Message.new('GET', url);
    const bytes = await new Promise((resolve, reject) => {
        session().send_and_read_async(msg, GLib.PRIORITY_LOW, cancellable, (s, res) => {
            try {
                resolve(s.send_and_read_finish(res));
            } catch (e) {
                reject(e);
            }
        });
    });
    if (msg.get_status() !== Soup.Status.OK)
        throw new Error(`HTTP ${msg.get_status()}`);
    return decode(Gio.MemoryInputStream.new_from_bytes(bytes), cancellable);
}

function contentFor(pixbuf) {
    const content = St.ImageContent.new_with_preferred_size(pixbuf.width, pixbuf.height);
    content.set_bytes(coglContext(), pixbuf.read_pixel_bytes(),
        pixbuf.has_alpha ? Cogl.PixelFormat.RGBA_8888 : Cogl.PixelFormat.RGB_888,
        pixbuf.width, pixbuf.height, pixbuf.rowstride);
    return content;
}

export class TileLayer {
    constructor(params) {
        this.actor = new Clutter.Actor({name: 'roman-tile-layer'});
        this.image = params.image;            // catalog entry
        this.tileRoot = params.tileRoot;      // folder of the local tile cache
        this.revealDelay = params.revealDelay ?? (() => 0);   // ms before a tile fades in
        this.priority = params.priority ?? (() => 0);         // lower loads sooner
        this.fadeMs = () => 200;
        this.onReadyChanged = params.onReadyChanged ?? (() => {});
        this.maxInFlight = 12;
        this.level = -1;
        this._tiles = new Map();      // key -> {actor, ready, cancellable}
        this._pending = [];           // keys still to load, farthest first, so pop() gives the next one
        this._flying = 0;
        this.wantCount = 0;
        this.readyCount = 0;
        this._rangeKey = '';
        this._lastReady = false;
    }

    get tileSize() { return this.image.tileSize || 256; }
    get ext() { return this.image.format || 'jpg'; }
    get s() { return Math.pow(2, this.image.topLevel - this.level); }   // full-res px per level px
    get cols() { return Math.ceil(Math.ceil(this.image.width / this.s) / this.tileSize); }
    get rows() { return Math.ceil(Math.ceil(this.image.height / this.s) / this.tileSize); }
    get allReady() { return this.wantCount > 0 && this.readyCount >= this.wantCount; }

    _checkReady() {
        const r = this.allReady;
        if (r !== this._lastReady) {
            this._lastReady = r;
            this.onReadyChanged(r);
        }
    }

    setLevel(level) {
        this.clear();
        this.level = level;
    }

    clear() {
        for (const t of this._tiles.values()) {
            t.cancellable?.cancel();
            t.actor?.destroy();
        }
        this._tiles.clear();
        this._pending = [];
        this._flying = 0;
        this.wantCount = 0;
        this.readyCount = 0;
        this._rangeKey = '';
        this._checkReady();
    }

    destroy() {
        this.clear();
        this.actor.destroy();
    }

    // show tiles still waiting for the launch wave at once
    hurry() {
        for (const t of this._tiles.values()) {
            if (t.actor && t.actor.opacity < 255) {
                t.actor.remove_all_transitions();
                t.actor.opacity = 255;
            }
        }
    }

    // the priorities changed: put the tiles still to load in their new order
    resort() {
        const cols = this.cols;
        this._pending = this._pending
            .map(key => [this.priority(this.level, key % cols, Math.floor(key / cols)), key])
            .sort((p, q) => q[0] - p[0]).map(t => t[1]);
    }

    syncAll() {
        const {width: w, height: h} = this.image;
        this.sync([[0, 0], [w, 0], [w, h], [0, h]], 0);
    }

    // Show the tiles a convex quad (full-res image coords) touches, plus `pad` rings around them.
    // Keeps tiles already loaded.
    sync(quad, pad) {
        if (this.level < 0)
            return;
        const ts = this.tileSize * this.s, cols = this.cols, rows = this.rows;
        let y0 = Infinity, y1 = -Infinity;
        for (const p of quad) {
            y0 = Math.min(y0, p[1]);
            y1 = Math.max(y1, p[1]);
        }
        const r0 = Math.max(0, Math.floor(y0 / ts) - pad), r1 = Math.min(rows - 1, Math.floor(y1 / ts) + pad);
        const spans = [];      // per row: first and last column
        for (let r = r0; r <= r1; r++) {
            const a = (r - pad) * ts, b = (r + 1 + pad) * ts;
            let x0 = Infinity, x1 = -Infinity;
            for (let i = 0; i < quad.length; i++) {
                const p = quad[i], q = quad[(i + 1) % quad.length];
                if (Math.max(p[1], q[1]) < a || Math.min(p[1], q[1]) > b)
                    continue;
                const dy = q[1] - p[1];
                let u = 0, v = 1;      // the part of this edge inside a..b
                if (dy !== 0) {
                    const ta = (a - p[1]) / dy, tb = (b - p[1]) / dy;
                    u = Math.max(0, Math.min(ta, tb));
                    v = Math.min(1, Math.max(ta, tb));
                }
                const xu = p[0] + (q[0] - p[0]) * u, xv = p[0] + (q[0] - p[0]) * v;
                x0 = Math.min(x0, xu, xv);
                x1 = Math.max(x1, xu, xv);
            }
            spans.push([Math.max(0, Math.floor(x0 / ts) - pad), Math.min(cols - 1, Math.floor(x1 / ts) + pad)]);
        }
        const rk = `${this.image.id}:${this.level}:${r0}:${spans.join(';')}`;
        if (rk === this._rangeKey)
            return;
        this._rangeKey = rk;

        const want = new Set(), todo = [];
        for (let i = 0; i < spans.length; i++) {
            for (let c = spans[i][0]; c <= spans[i][1]; c++) {
                const key = (r0 + i) * cols + c;
                want.add(key);
                if (!this._tiles.has(key))
                    todo.push([this.priority(this.level, c, r0 + i), key]);
            }
        }
        let ready = 0;
        for (const [key, t] of this._tiles) {
            if (want.has(key)) {
                if (t.ready)
                    ready++;
            } else {
                if (t.cancellable && !t.ready) {
                    t.cancellable.cancel();
                    this._flying--;
                }
                t.actor?.destroy();
                this._tiles.delete(key);
            }
        }
        todo.sort((p, q) => q[0] - p[0]);
        this._pending = todo.map(t => t[1]);
        this.wantCount = want.size;
        this.readyCount = ready;
        this._checkReady();
        this._pump();
    }

    _pump() {
        while (this._flying < this.maxInFlight && this._pending.length > 0) {
            const key = this._pending.pop();
            if (this._tiles.has(key))
                continue;
            this._load(key);
        }
    }

    async _load(key) {
        const cols = this.cols, level = this.level, c = key % cols, r = Math.floor(key / cols);
        const cancellable = new Gio.Cancellable();
        const t = {actor: null, ready: false, cancellable};
        this._tiles.set(key, t);
        this._flying++;
        const name = `${level}/${c}_${r}.${this.ext}`;
        let pixbuf = null;
        try {
            pixbuf = await loadLocal(`${this.tileRoot}/${this.image.id}/${name}`, cancellable);
        } catch (e) {
            if (!cancellable.is_cancelled()) {
                try {   // not cached yet: stream it from the server
                    pixbuf = await loadRemote(`${this.image.base}/manifest_files/${name}`, cancellable);
                } catch {}
            }
        }
        if (cancellable.is_cancelled() || this._tiles.get(key) !== t)
            return;     // dropped (out of range, new level, cleared): already uncounted
        this._flying--;
        t.ready = true;
        t.cancellable = null;
        this.readyCount++;
        if (pixbuf) {   // otherwise give up on this tile; the base layer shows through
            const s = this.s, ts = this.tileSize;
            const actor = new Clutter.Actor({
                x: (c * ts - (c > 0 ? 1 : 0)) * s,
                y: (r * ts - (r > 0 ? 1 : 0)) * s,
                width: pixbuf.width * s,
                height: pixbuf.height * s,
                opacity: 0,
            });
            actor.set_content(contentFor(pixbuf));
            actor.set_content_scaling_filters(Clutter.ScalingFilter.TRILINEAR, Clutter.ScalingFilter.LINEAR);
            this.actor.add_child(actor);
            t.actor = actor;
            actor.ease({
                opacity: 255,
                delay: Math.max(0, this.revealDelay(level, c, r)),
                duration: this.fadeMs(),
                mode: Clutter.AnimationMode.EASE_IN_OUT_QUAD,
            });
        }
        this._checkReady();
        this._pump();
    }
}
