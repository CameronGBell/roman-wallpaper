// Shows the picture wherever GNOME Shell draws the wallpaper. The desktop gets the MonitorViews
// themselves (they sit in the layout manager's background group, above its wallpaper actors);
// every other wallpaper actor (overview workspaces, the workspace-switch animation, the lock screen)
// gets a Clutter.Clone of its monitor's view, so the picture is only rendered once.
import Clutter from 'gi://Clutter';
import Meta from 'gi://Meta';

import * as Background from 'resource:///org/gnome/shell/ui/background.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

function isLockContainer(c) {
    return !!c && typeof c.has_style_class_name === 'function' &&
        c.has_style_class_name('screen-shield-background');
}

export class Backgrounds {
    constructor(wp) {
        this.wp = wp;
        this._clones = new Set();     // {clone, monitor}
        this._unblurred = new Set();  // lock screen blur effects turned off for "sharp"
        this._orig = null;
    }

    enable() {
        const self = this;
        const proto = Background.BackgroundManager.prototype;
        this._orig = proto._createBackgroundActor;
        const orig = this._orig;
        proto._createBackgroundActor = function (...args) {
            const actor = orig.apply(this, args);
            try {
                self._attach(actor, this._container);
            } catch (e) {
                console.warn('roman-galactic: background:', e.message);
            }
            return actor;
        };
        this._attachExisting();
    }

    disable() {
        if (this._orig)
            Background.BackgroundManager.prototype._createBackgroundActor = this._orig;
        this._orig = null;
        this._detachAll();
    }

    // the lock-screen setting changed: start over
    refresh() {
        this._detachAll();
        this._attachExisting();
    }

    // the views were rebuilt (monitors changed): point each clone at its monitor's view
    repoint() {
        for (const e of this._clones)
            e.clone.source = this.wp.views[e.monitor]?.actor ?? null;
    }

    _detachAll() {
        for (const e of [...this._clones])
            e.clone.destroy();
        this._clones.clear();
        for (const effect of this._unblurred)
            effect.enabled = true;
        this._unblurred.clear();
    }

    _attachExisting() {
        const walk = actor => {
            for (const child of actor.get_children()) {
                if (child instanceof Meta.BackgroundActor)
                    this._attach(child, actor);
                else
                    walk(child);
            }
        };
        walk(global.stage);
    }

    _attach(actor, container) {
        if (container === Main.layoutManager._backgroundGroup)
            return;   // the desktop: the views themselves are there
        if (actor.get_children().some(c => c._romanClone))
            return;
        const lock = isLockContainer(container);
        const mode = this.wp.settings.get_string('lock-screen');
        if (lock && mode === 'off')
            return;
        if (lock && mode === 'sharp') {
            const blur = container.get_effect('blur');
            if (blur) {
                blur.enabled = false;
                this._unblurred.add(blur);
            }
        }
        const monitor = actor.monitor;
        const clone = new Clutter.Clone({source: this.wp.views[monitor]?.actor ?? null});
        clone._romanClone = true;
        clone.add_constraint(new Clutter.BindConstraint({source: actor, coordinate: Clutter.BindCoordinate.SIZE}));
        actor.add_child(clone);
        const entry = {clone, monitor};
        this._clones.add(entry);
        clone.connect('destroy', () => this._clones.delete(entry));
    }
}
