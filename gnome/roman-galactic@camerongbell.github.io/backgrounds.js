// Shows the picture wherever GNOME Shell draws the wallpaper. The desktop gets the MonitorViews
// themselves (they sit in the layout manager's background group, above its wallpaper actors);
// the overview's workspaces and the workspace-switch animation get a Clutter.Clone of its monitor's
// view, so the picture is only rendered once. The lock screen keeps GNOME's own background.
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

    // the views were rebuilt (monitors changed): point each clone at its monitor's view
    repoint() {
        for (const e of this._clones)
            e.clone.source = this.wp.views[e.monitor]?.actor ?? null;
    }

    _detachAll() {
        for (const e of [...this._clones])
            e.clone.destroy();
        this._clones.clear();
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
        if (isLockContainer(container))
            return;   // the lock screen keeps GNOME's own background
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
