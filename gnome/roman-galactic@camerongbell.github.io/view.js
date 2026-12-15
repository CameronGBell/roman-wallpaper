// What one monitor shows: its slice of the shared view (the per-screen half of the Plasma plugin's
// main.qml). The wallpaper controller computes the view once per frame and hands it to update().
import Clutter from 'gi://Clutter';
import St from 'gi://St';

import {TileLayer} from './tiles.js';

function clamp(v, a, b) {
    return Math.max(a, Math.min(b, v));
}

export class MonitorView {
    constructor(wp, monitor) {
        this.wp = wp;
        this.setMonitor(monitor);

        this.actor = new St.Widget({
            name: 'roman-monitor-view',
            reactive: false,
            clip_to_allocation: true,
            style: 'background-color: black;',
        });
        this.spinner = new Clutter.Actor();
        this.world = new Clutter.Actor();
        this.rotor = new Clutter.Actor();     // original-orientation image, turned into rotated space
        this.actor.add_child(this.spinner);
        this.spinner.add_child(this.world);
        this.world.add_child(this.rotor);

        this.note = new St.Label({
            style: 'background-color: rgba(0,0,0,0.55); color: white; font-size: 20px; '
                 + 'padding: 10px 20px; border-radius: 999px;',
            opacity: 0,
        });
        this.actor.add_child(this.note);

        const mk = extra => new TileLayer({
            image: wp.image,
            tileRoot: wp.tileRootPath,
            ...extra,
        });
        this.base = mk({});
        this.base.fadeMs = () => 600;
        this.base.actor.opacity = 0;      // only a fallback; hidden during the launch wave
        this.layers = [
            mk({revealDelay: this.revealDelay.bind(this), priority: this.centreDist.bind(this)}),
            mk({revealDelay: this.revealDelay.bind(this), priority: this.centreDist.bind(this)}),
        ];
        for (const l of this.layers) {
            l.fadeMs = () => wp.revealing ? wp.tileFadeMs : 200;
            l.onReadyChanged = () => this._layerReady(l);
        }
        this.rotor.add_child(this.base.actor);
        for (const l of this.layers)
            this.rotor.add_child(l.actor);
        this.front = 0;
        this.baseShown = false;

        // placement, as last computed
        this.k = 0.05;
        this.worldX = 0;
        this.worldY = 0;
        this.pivotX = 0;
        this.pivotY = 0;
        this.spinAngle = 0;
        this.spinReach = 0;
        this.applyImage();
    }

    setMonitor(m) {
        this.monitor = m;
        this.index = m.index;
        this.here = {x: m.x, y: m.y, width: m.width, height: m.height};
        this.dpr = m.geometry_scale || 1;
        this.key = `${m.x},${m.y},${m.width},${m.height},${this.dpr}`;
        if (this.actor) {
            this.actor.set_position(m.x, m.y);
            this.actor.set_size(m.width, m.height);
            this.spinner.set_size(m.width, m.height);
            this._placeNote();
        }
    }

    _placeNote() {
        const [, nw] = this.note.get_preferred_width(-1);
        this.note.set_position(Math.round((this.here.width - nw) / 2), Math.round(this.here.height * 0.12));
    }

    // a new image (or the first one): start from nothing
    applyImage() {
        const wp = this.wp;
        this.actor.set_position(this.here.x, this.here.y);
        this.actor.set_size(this.here.width, this.here.height);
        this.spinner.set_size(this.here.width, this.here.height);
        for (const l of [this.base, ...this.layers]) {
            l.clear();
            l.image = wp.image;
            l.tileRoot = wp.tileRootPath;
            l.level = -1;
        }
        const rot = wp.rot;
        this.rotor.rotation_angle_z = rot;
        this.rotor.translation_x = rot === 90 ? wp.imgH : rot === 180 ? wp.imgW : 0;
        this.rotor.translation_y = rot === 180 ? wp.imgH : rot === 270 ? wp.imgW : 0;
        this.base.level = wp.baseLevel;
        this.base.syncAll();
        this.hideBase();
    }

    clearDetail() {
        for (const l of this.layers) {
            l.clear();
            l.level = -1;
        }
    }

    hideBase() {
        this.baseShown = false;
        this.base.actor.remove_all_transitions();
        this.base.actor.opacity = 0;
    }

    showBase() {
        if (this.baseShown)
            return;
        this.baseShown = true;
        this.base.actor.ease({opacity: 255, duration: 800, mode: Clutter.AnimationMode.LINEAR});
    }

    // The low-res base layer is only a fallback: it stays hidden until the wave has finished and the
    // detail tiles are in (or 30 s have passed), so it never flashes in ahead of the wave.
    maybeShowBase() {
        if (!this.wp.revealing && !this.baseShown && this.layers[this.front].allReady)
            this.showBase();
    }

    _layerReady(layer) {
        if (layer === this.layers[this.front] && layer.allReady) {
            this.layers[1 - this.front].clear();
            this.layers[1 - this.front].level = -1;
            this.maybeShowBase();
        }
    }

    hurry() {
        for (const l of this.layers)
            l.hurry();
    }

    resortTiles() {
        for (const l of this.layers)
            l.resort();
    }

    // distance (logical px) from the centre of the main monitor to the centre of a tile, as drawn
    centreDist(level, c, r) {
        const wp = this.wp, img = wp.image;
        const ts = (img.tileSize || 256) * Math.pow(2, img.topLevel - level);
        const p = wp.toRot((c + 0.5) * ts, (r + 0.5) * ts);
        let x = this.worldX + p[0] * this.k, y = this.worldY + p[1] * this.k;
        if (wp.spinMode) {
            const a = this.spinAngle * Math.PI / 180, dx = x - this.pivotX, dy = y - this.pivotY;
            x = this.pivotX + dx * Math.cos(a) - dy * Math.sin(a);
            y = this.pivotY + dx * Math.sin(a) + dy * Math.cos(a);
        }
        const waveX = wp.mainCx + wp.canvas.x - this.here.x, waveY = wp.mainCy + wp.canvas.y - this.here.y;
        return Math.hypot(x - waveX, y - waveY);
    }

    revealDelay(level, c, r) {
        const wp = this.wp;
        if (!wp.revealing)
            return 0;
        const frac = clamp(this.centreDist(level, c, r) / wp.waveReach(), 0, 1);
        return wp.revealStartMs + frac * wp.waveMs + Math.random() * 250 - Date.now();
    }

    // two detail layers: the new level fades in on top, the old one is dropped once it's loaded
    setLevel(level) {
        const front = this.layers[this.front], back = this.layers[1 - this.front];
        if (front.level === level)
            return;
        // Passing through levels quickly: the one in front never finished loading, so replace that and
        // keep the finished one behind it on show.
        if (!front.allReady && back.allReady) {
            front.setLevel(level);
            return;
        }
        back.setLevel(level);
        this.rotor.set_child_above_sibling(back.actor, null);
        this.front = 1 - this.front;
    }

    // ctx: the shared view of this frame (see Wallpaper.tick)
    update(ctx) {
        const wp = this.wp, {v, g} = ctx;
        const width = this.here.width, height = this.here.height;
        if (width <= 0 || height <= 0)
            return;
        this.spinAngle = ctx.angle;
        const k = this.k = wp.canvas.width / v.vw;
        const sx = this.here.x - wp.canvas.x, sy = this.here.y - wp.canvas.y;
        this.worldX = -(v.cx - v.vw / 2) * k - sx;
        this.worldY = -(v.cy - v.vh / 2) * k - sy;
        if (g) {
            this.pivotX = this.worldX + g.Cx * k;
            this.pivotY = this.worldY + g.Cy * k;
        }
        this.world.set_position(this.worldX, this.worldY);
        this.world.set_scale(k, k);
        if (g) {
            this.spinner.set_pivot_point(this.pivotX / width, this.pivotY / height);
            this.spinner.rotation_angle_z = this.spinAngle;
        } else if (this.spinner.rotation_angle_z !== 0) {
            this.spinner.rotation_angle_z = 0;
        }

        // the screen's corners, turned back by the spin, in original image coords
        const ang = -this.spinAngle * Math.PI / 180, ca = Math.cos(ang), sa = Math.sin(ang);
        if (g) {
            this.spinReach = this.dpr * Math.hypot(Math.max(Math.abs(this.pivotX), Math.abs(width - this.pivotX)),
                Math.max(Math.abs(this.pivotY), Math.abs(height - this.pivotY)));
        }
        const quad = [[0, 0], [width, 0], [width, height], [0, height]].map(([qx, qy]) => {
            let x = qx, y = qy;
            if (g) {
                const dx = qx - this.pivotX, dy = qy - this.pivotY;
                x = this.pivotX + dx * ca - dy * sa;
                y = this.pivotY + dx * sa + dy * ca;
            }
            return wp.toOrig((x - this.worldX) / k, (y - this.worldY) / k);
        });

        const imgPerPhys = 1 / (k * this.dpr);
        let level = clamp(wp.image.topLevel - Math.floor(Math.log2(Math.max(1e-6, imgPerPhys))),
            wp.baseLevel, wp.maxLevel);
        // While the mouse is zooming, keep the tiles already there if they're at most one level short,
        // and otherwise load one level short; the sharp level loads once the mouse rests.
        const cur = this.layers[this.front].level;
        if (wp.moving && cur >= 0 && level !== cur)
            level = level - cur === 1 ? cur : Math.max(wp.baseLevel, level - 1);
        this.setLevel(level);
        // spinning brings new tiles in at the corners all the time: keep one ring ready around the view
        this.layers[this.front].sync(quad, g ? 1 : 0);
    }

    // brief note ("Frozen") over the picture
    showNote(text) {
        this.note.text = text;
        this._placeNote();
        this.note.remove_all_transitions();
        this.note.ease({
            opacity: 255, duration: 150, mode: Clutter.AnimationMode.LINEAR,
            onComplete: () => this.note.ease({
                opacity: 0, delay: 1400, duration: 600, mode: Clutter.AnimationMode.LINEAR,
            }),
        });
    }

    hideNote() {
        this.note.remove_all_transitions();
        this.note.opacity = 0;
    }

    destroy() {
        for (const l of [this.base, ...this.layers])
            l.clear();
        this.actor.destroy();
    }
}
