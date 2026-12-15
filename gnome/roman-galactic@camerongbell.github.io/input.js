// The mouse and keyboard on the empty desktop (port of the Plasma plugin's InputOverlay.qml):
//   wheel / touchpad scroll  zoom around the pointer (scroll-zoom, scroll-modifier)
//   touchpad pinch           zoom
//   drag                     pan (drag-button, drag-modifier); a click without a drag focuses the desktop
//   freeze key               freeze every monitor until pressed again, while the desktop has the focus
// Everything else (right click menu, press and hold, other buttons and modifiers) passes through
// to GNOME Shell. Events are taken in the capture phase of the background group, which holds the
// wallpaper actors the shell's own background menu listens on (made reactive for that).
import Clutter from 'gi://Clutter';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';

const MODS = Clutter.ModifierType.SHIFT_MASK | Clutter.ModifierType.CONTROL_MASK |
    Clutter.ModifierType.MOD1_MASK | Clutter.ModifierType.MOD4_MASK | Clutter.ModifierType.SUPER_MASK;
const MOD_BY_NAME = {
    none: 0,
    shift: Clutter.ModifierType.SHIFT_MASK,
    ctrl: Clutter.ModifierType.CONTROL_MASK,
    alt: Clutter.ModifierType.MOD1_MASK,
};
const BUTTON_BY_NAME = {left: 1, middle: 2, right: 3, off: 0};
const DRAG_THRESHOLD = 4;

function heldExactly(state, wanted) {
    let s = state & MODS;
    if (s & Clutter.ModifierType.SUPER_MASK)    // Super shows up as both bits on some setups
        s = (s & ~Clutter.ModifierType.SUPER_MASK) | Clutter.ModifierType.MOD4_MASK;
    return s === wanted;
}

// "<Control>f", "space", "<Shift><Alt>F5" (GTK accelerator) -> {keys: Set of keyvals, mods}
function parseAccel(accel) {
    if (!accel)
        return null;
    let mods = 0, rest = accel;
    const re = /^<([A-Za-z0-9_]+)>/;
    let m;
    while ((m = re.exec(rest))) {
        const n = m[1].toLowerCase();
        if (n === 'shift')
            mods |= Clutter.ModifierType.SHIFT_MASK;
        else if (n === 'control' || n === 'ctrl' || n === 'primary')
            mods |= Clutter.ModifierType.CONTROL_MASK;
        else if (n === 'alt' || n === 'mod1')
            mods |= Clutter.ModifierType.MOD1_MASK;
        else if (n === 'super' || n === 'mod4' || n === 'meta')
            mods |= Clutter.ModifierType.MOD4_MASK;
        rest = rest.slice(m[0].length);
    }
    const keys = new Set();
    for (const name of [rest, rest.toLowerCase(), rest.toUpperCase()]) {
        const k = Clutter[`KEY_${name}`];
        if (typeof k === 'number')
            keys.add(k);
    }
    return keys.size ? {keys, mods} : null;
}

export class DesktopInput {
    constructor(wp) {
        this.wp = wp;
        this.group = Main.layoutManager._backgroundGroup;
        // Clutter only emits captured-event on reactive actors along the way to the target
        this._wasReactive = this.group.reactive;
        this.group.reactive = true;
        this._press = null;       // {x, y, button} of a press that may become a drag
        this._dragging = false;
        this._grab = null;
        this._pinch = 1;
        this._groupId = this.group.connect('captured-event', (_a, e) => this._onEvent(e));
        this._stageId = global.stage.connect('captured-event', (_a, e) => this._onKey(e));
        this._accel = parseAccel(wp.settings.get_string('freeze-key'));
        this._keyId = wp.settings.connect('changed::freeze-key',
            () => (this._accel = parseAccel(wp.settings.get_string('freeze-key'))));
    }

    destroy() {
        this.cancel();
        this.group.disconnect(this._groupId);
        this.group.reactive = this._wasReactive;
        global.stage.disconnect(this._stageId);
        this.wp.settings.disconnect(this._keyId);
    }

    // drop a drag in progress (lock, disable)
    cancel() {
        this._press = null;
        this._dragging = false;
        if (this._grab) {
            this._grab.dismiss();
            this._grab = null;
            global.stage.set_cursor_type(Clutter.CursorType.DEFAULT);
        }
    }

    get _live() {
        return this.wp.live && !Main.overview.visible;
    }

    _canvasPoint(e) {
        const [x, y] = e.get_coords();
        return [x - this.wp.canvas.x, y - this.wp.canvas.y];
    }

    _onEvent(e) {
        switch (e.type()) {
        case Clutter.EventType.SCROLL:
            return this._onScroll(e);
        case Clutter.EventType.TOUCHPAD_PINCH:
            return this._onPinch(e);
        case Clutter.EventType.BUTTON_PRESS:
            return this._onPress(e);
        case Clutter.EventType.MOTION:
            return this._onMotion(e);
        case Clutter.EventType.BUTTON_RELEASE:
            return this._onRelease(e);
        }
        return Clutter.EVENT_PROPAGATE;
    }

    _onScroll(e) {
        const s = this.wp.settings;
        if (!this._live || !s.get_boolean('scroll-zoom') ||
            !heldExactly(e.get_state(), MOD_BY_NAME[s.get_string('scroll-modifier')] ?? 0))
            return Clutter.EVENT_PROPAGATE;
        if (e.get_flags() & Clutter.EventFlags.FLAG_POINTER_EMULATED)
            return Clutter.EVENT_STOP;      // the smooth twin of this event does the zooming
        let steps = 0;
        const dir = e.get_scroll_direction();
        if (dir === Clutter.ScrollDirection.SMOOTH) {
            const [dx, dy] = e.get_scroll_delta();
            // Alt + scroll can arrive sideways
            steps = -(dy !== 0 ? dy : dx);
        } else if (dir === Clutter.ScrollDirection.UP) {
            steps = 1;
        } else if (dir === Clutter.ScrollDirection.DOWN) {
            steps = -1;
        }
        if (steps === 0)
            return Clutter.EVENT_PROPAGATE;
        const [px, py] = this._canvasPoint(e);
        this.wp.zoomAt(px, py, Math.pow(1.2, steps));
        return Clutter.EVENT_STOP;
    }

    _onPinch(e) {
        if (!this._live || e.get_touchpad_gesture_finger_count() !== 2)
            return Clutter.EVENT_PROPAGATE;
        const phase = e.get_gesture_phase(), scale = e.get_gesture_pinch_scale();
        if (phase === Clutter.TouchpadGesturePhase.BEGIN) {
            this._pinch = 1;
        } else if (phase === Clutter.TouchpadGesturePhase.UPDATE && scale > 0) {
            const [px, py] = this._canvasPoint(e);
            this.wp.zoomAt(px, py, scale / this._pinch);
            this._pinch = scale;
        }
        return Clutter.EVENT_STOP;
    }

    _onPress(e) {
        const s = this.wp.settings, button = e.get_button();
        this._press = null;
        if (button === Clutter.BUTTON_PRIMARY && !this._live)
            return Clutter.EVENT_PROPAGATE;
        const want = BUTTON_BY_NAME[s.get_string('drag-button')] ?? 0;
        const mods = MOD_BY_NAME[s.get_string('drag-modifier')] ?? 0;
        if (want !== 0 && button === want && this._live && heldExactly(e.get_state(), mods)) {
            const [x, y] = e.get_coords();
            this._press = {x, y, button};
            this._dragging = false;
        } else if (button === Clutter.BUTTON_PRIMARY) {
            this._press = {x: 0, y: 0, button, clickOnly: true};
        }
        // Let the press through: the shell's press-and-hold and right-click menu still work, and a
        // drag only takes over once the pointer has moved.
        return Clutter.EVENT_PROPAGATE;
    }

    _onMotion(e) {
        const p = this._press;
        if (!p || p.clickOnly)
            return Clutter.EVENT_PROPAGATE;
        const [x, y] = e.get_coords();
        if (!this._dragging) {
            if (Math.hypot(x - p.x, y - p.y) < DRAG_THRESHOLD)
                return Clutter.EVENT_PROPAGATE;
            if (!this._live) {
                this._press = null;
                return Clutter.EVENT_PROPAGATE;
            }
            this._dragging = true;
            this._grab = global.stage.grab(this.group);
            global.stage.set_cursor_type(Clutter.CursorType.GRABBING);
        }
        this.wp.panBy(x - p.x, y - p.y);
        p.x = x;
        p.y = y;
        return Clutter.EVENT_STOP;
    }

    _onRelease(e) {
        const p = this._press;
        if (!p || e.get_button() !== p.button)
            return Clutter.EVENT_PROPAGATE;
        const dragged = this._dragging;
        this.cancel();
        if (dragged)
            return Clutter.EVENT_STOP;
        // a plain click on the desktop gives it the keyboard focus, as on Plasma (so the freeze key works)
        if (p.button === Clutter.BUTTON_PRIMARY && this._accel && Main.modalCount === 0)
            global.display.unset_input_focus(global.get_current_time());
        return Clutter.EVENT_PROPAGATE;
    }

    // the freeze key, while no window has the focus (the desktop) and nothing modal is open
    _onKey(e) {
        if (e.type() !== Clutter.EventType.KEY_PRESS || !this._accel)
            return Clutter.EVENT_PROPAGATE;
        if (this.wp.locked || this.wp.shownId === '' || Main.modalCount > 0 || Main.overview.visible ||
            global.display.focus_window !== null)
            return Clutter.EVENT_PROPAGATE;
        const focus = global.stage.get_key_focus();
        if (focus && focus !== global.stage)
            return Clutter.EVENT_PROPAGATE;    // a shell text field or menu is taking keys
        if (!this._accel.keys.has(e.get_key_symbol()) || !heldExactly(e.get_state(), this._accel.mods))
            return Clutter.EVENT_PROPAGATE;
        this.wp.toggleFreeze();
        return Clutter.EVENT_STOP;
    }
}
