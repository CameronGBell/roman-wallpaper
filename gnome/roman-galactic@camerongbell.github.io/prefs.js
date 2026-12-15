// Preferences window: the GNOME counterpart of the Plasma plugin's config.qml.
import Adw from 'gi://Adw';
import Gdk from 'gi://Gdk';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk';

import {ExtensionPreferences} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';

const CSS = `
.roman-thumb { background: black; border-radius: 8px; }
.roman-card { padding: 6px; border-radius: 12px; border: 3px solid transparent; }
.roman-card-chosen { border-color: @accent_bg_color; background: alpha(@accent_bg_color, 0.12); }
.roman-check { color: @accent_fg_color; background: @accent_bg_color; border-radius: 999px; padding: 3px; margin: 6px; }
`;

const MODIFIERS = ['none', 'shift', 'ctrl', 'alt'];
const MODIFIER_LABELS = ['no key', 'Shift', 'Ctrl', 'Alt'];
const BUTTONS = ['left', 'middle', 'right', 'off'];
const BUTTON_LABELS = ['Left button', 'Middle button', 'Right button', 'Off'];
const LOCK_VALUES = ['off', 'blurred', 'sharp'];
const LOCK_LABELS = ["GNOME's own background", 'This picture, blurred', 'This picture, sharp'];

function stringList(labels) {
    return Gtk.StringList.new(labels);
}

function comboRow(title, labels, subtitle = '') {
    const row = new Adw.ComboRow({title, model: stringList(labels)});
    if (subtitle)
        row.subtitle = subtitle;
    return row;
}

function spinRow(title, lower, upper, step, digits, value) {
    return new Adw.SpinRow({
        title,
        digits,
        adjustment: new Gtk.Adjustment({lower, upper, step_increment: step, page_increment: step * 10, value}),
    });
}

// Show "<number><suffix>" in a spin row and parse it back, tolerating the suffix.
function suffixSpin(row, digits, suffix) {
    row.connect('output', () => {
        row.set_text(row.adjustment.value.toFixed(digits) + suffix);
        return true;
    });
    row.connect('input', () => {
        const v = parseFloat(row.get_text());
        return [true, Number.isFinite(v) ? v : row.adjustment.value];
    });
}

function formatHours(h) {
    const total = Math.round(h * 60);
    return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, '0')} h`;
}

function parseHours(text) {   // "2:30" = 2 h 30 min, "2.5" = 2.5 h
    const m = String(text).trim().match(/^(\d+)(?:([:.,])(\d*))?/);
    if (!m)
        return null;
    let h = parseInt(m[1]);
    if (m[3])
        h += m[2] === ':' ? parseInt(m[3]) / 60 : parseFloat('0.' + m[3]);
    return h;
}

export default class RomanGalacticPrefs extends ExtensionPreferences {
    async fillPreferencesWindow(window) {
        const settings = this.getSettings();
        const handlers = [];
        let updating = false;
        const refreshers = [];

        const provider = new Gtk.CssProvider();
        provider.load_from_string(CSS);
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider,
            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);

        // Run a user-driven handler only when it is not the echo of a refresh.
        const user = fn => (...args) => {
            if (updating)
                return undefined;
            return fn(...args);
        };

        // ---------------------------------------------------------------- Picture
        const pagePicture = new Adw.PreferencesPage({title: 'Picture', icon_name: 'image-x-generic-symbolic'});
        window.add(pagePicture);

        const pictureGroup = new Adw.PreferencesGroup({title: 'Picture'});
        pagePicture.add(pictureGroup);

        let images = [];
        try {
            const file = Gio.File.new_for_path(`${this.path}/contents/catalog.json`);
            const [, bytes] = file.load_contents(null);
            images = JSON.parse(new TextDecoder().decode(bytes)).images ?? [];
        } catch (e) {
            console.error(`roman-galactic: cannot read catalog: ${e.message}`);
        }

        const flow = new Gtk.FlowBox({
            selection_mode: Gtk.SelectionMode.NONE,
            homogeneous: true,
            activate_on_single_click: true,
            min_children_per_line: 1,
            max_children_per_line: 6,
            row_spacing: 6,
            column_spacing: 6,
        });
        pictureGroup.add(flow);

        const cards = [];
        for (const entry of images) {
            const picture = Gtk.Picture.new_for_filename(`${this.path}/contents/${entry.thumb}`);
            picture.content_fit = Gtk.ContentFit.COVER;
            picture.can_shrink = true;
            picture.set_size_request(224, 140);

            const thumb = new Gtk.Box({css_classes: ['roman-thumb'], overflow: Gtk.Overflow.HIDDEN});
            thumb.append(picture);
            picture.hexpand = true;
            picture.vexpand = true;

            const check = new Gtk.Image({
                icon_name: 'object-select-symbolic',
                css_classes: ['roman-check'],
                halign: Gtk.Align.END,
                valign: Gtk.Align.START,
                visible: false,
            });
            const overlay = new Gtk.Overlay({child: thumb});
            overlay.add_overlay(check);

            const title = new Gtk.Label({label: entry.title, xalign: 0, ellipsize: 3 /* END */});
            const gp = (entry.width * entry.height / 1e9).toFixed(1);
            const info = new Gtk.Label({
                label: `${gp} gigapixels` + (entry.rotation ? `, rotated ${entry.rotation}°` : ''),
                xalign: 0,
                css_classes: ['dim-label', 'caption'],
                ellipsize: 3,
            });

            const box = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 4, css_classes: ['roman-card']});
            box.append(overlay);
            box.append(title);
            box.append(info);
            const child = new Gtk.FlowBoxChild({child: box});
            child._imageId = entry.id;
            flow.append(child);
            cards.push({entry, box, check, title});
        }

        const flowHandler = flow.connect('child-activated', user((_flow, child) => {
            const id = child._imageId;
            if (id === settings.get_string('image-id'))
                return;
            settings.set_string('image-id', id);
            settings.set_double('started-at', Date.now());
        }));
        handlers.push([flow, flowHandler]);

        refreshers.push(() => {
            const chosen = settings.get_string('image-id');
            for (const c of cards) {
                const on = c.entry.id === chosen;
                if (on)
                    c.box.add_css_class('roman-card-chosen');
                else
                    c.box.remove_css_class('roman-card-chosen');
                c.check.visible = on;
                c.title.use_markup = true;
                c.title.label = on ? `<b>${GLib.markup_escape_text(c.entry.title, -1)}</b>`
                    : GLib.markup_escape_text(c.entry.title, -1);
            }
        });

        // -------------------------------------------------------------- Behaviour
        const behaviour = new Adw.PreferencesGroup({title: 'Behaviour'});
        pagePicture.add(behaviour);

        const modeRow = comboRow('When idle', ['Zoom in, then tour', 'Spin', 'Keep still']);
        behaviour.add(modeRow);
        modeRow.connect('notify::selected', user(() => {
            const i = modeRow.selected;
            settings.set_boolean('keep-still', i === 2);
            if (i !== 2)
                settings.set_int('idle-mode', i);
        }));

        const spinSpeed = spinRow('Spin speed', 0.1, 60, 0.1, 1, 3);
        suffixSpin(spinSpeed, 1, '°/min');
        behaviour.add(spinSpeed);
        spinSpeed.connect('notify::value', user(() =>
            settings.set_double('spin-degrees-per-minute', Math.round(spinSpeed.value * 10) / 10)));

        const startZoom = spinRow('Start zoomed in', 1, 8, 0.1, 1, 1.5);
        suffixSpin(startZoom, 1, '×');
        behaviour.add(startZoom);
        startZoom.connect('notify::value', user(() =>
            settings.set_double('spin-start-zoom', Math.round(startZoom.value * 10) / 10)));

        const stillHint = new Adw.ActionRow({
            title: 'Scroll or drag the desktop to choose the view.',
            css_classes: ['dim-label'],
        });
        behaviour.add(stillHint);

        const zoomHours = spinRow('Zoom in over', 0.5, 168, 0.5, 1, 10);
        behaviour.add(zoomHours);
        zoomHours.connect('output', () => {
            zoomHours.set_text(formatHours(zoomHours.adjustment.value));
            return true;
        });
        zoomHours.connect('input', () => {
            const h = parseHours(zoomHours.get_text());
            const v = h === null ? zoomHours.adjustment.value : Math.max(0.5, Math.min(168, Math.round(h * 2) / 2));
            return [true, v];
        });
        zoomHours.connect('notify::value', user(() =>
            settings.set_double('zoom-hours', Math.round(zoomHours.value * 2) / 2)));

        const fpsRow = comboRow('Frame rate', ['15 fps', '30 fps']);
        behaviour.add(fpsRow);
        fpsRow.connect('notify::selected', user(() =>
            settings.set_int('idle-fps', fpsRow.selected === 0 ? 15 : 30)));

        const pauseFullscreen = new Adw.SwitchRow({title: 'Pause during fullscreen or games'});
        behaviour.add(pauseFullscreen);
        pauseFullscreen.connect('notify::active', user(() =>
            settings.set_boolean('pause-when-fullscreen', pauseFullscreen.active)));

        const pauseLowPower = new Adw.SwitchRow({title: 'Pause when power saver is on or battery is below'});
        behaviour.add(pauseLowPower);
        pauseLowPower.connect('notify::active', user(() => {
            settings.set_boolean('pause-on-low-power', pauseLowPower.active);
            refreshAll();
        }));

        const lowBattery = spinRow('Battery level', 1, 100, 5, 0, 20);
        lowBattery.title = 'Battery level';
        suffixSpin(lowBattery, 0, '%');
        behaviour.add(lowBattery);
        lowBattery.connect('notify::value', user(() =>
            settings.set_int('low-battery-percent', Math.round(lowBattery.value))));

        const resumeRow = new Adw.SwitchRow({title: 'Save position when locked or logged out'});
        behaviour.add(resumeRow);
        resumeRow.connect('notify::active', user(() => {
            settings.set_boolean('resume-where-left', resumeRow.active);
            refreshAll();
        }));

        const resetRow = new Adw.SwitchRow({title: 'Restart zoom after unlocking'});
        behaviour.add(resetRow);
        resetRow.connect('notify::active', user(() =>
            settings.set_boolean('reset-zoom-on-unlock', resetRow.active)));

        const lockRow = comboRow('Lock screen', LOCK_LABELS);
        behaviour.add(lockRow);
        lockRow.connect('notify::selected', user(() =>
            settings.set_string('lock-screen', LOCK_VALUES[lockRow.selected])));

        refreshers.push(() => {
            const still = settings.get_boolean('keep-still');
            const mode = settings.get_int('idle-mode');
            const spinning = mode === 1 && !still;

            modeRow.selected = still ? 2 : mode;

            spinSpeed.visible = spinning;
            spinSpeed.value = settings.get_double('spin-degrees-per-minute');
            startZoom.visible = spinning;
            startZoom.value = settings.get_double('spin-start-zoom');

            stillHint.visible = still;

            zoomHours.visible = !still;
            zoomHours.sensitive = mode === 0;
            zoomHours.value = settings.get_double('zoom-hours');

            fpsRow.visible = !still;
            fpsRow.selected = settings.get_int('idle-fps') <= 15 ? 0 : 1;

            pauseFullscreen.active = settings.get_boolean('pause-when-fullscreen');

            const lowPower = settings.get_boolean('pause-on-low-power');
            pauseLowPower.active = lowPower;
            lowBattery.sensitive = lowPower;
            lowBattery.value = settings.get_int('low-battery-percent');

            const resume = settings.get_boolean('resume-where-left');
            resumeRow.visible = !still;
            resumeRow.active = resume;
            resetRow.visible = !still;
            resetRow.sensitive = !resume;
            resetRow.active = settings.get_boolean('reset-zoom-on-unlock');

            const li = LOCK_VALUES.indexOf(settings.get_string('lock-screen'));
            lockRow.selected = li < 0 ? 1 : li;
        });

        // -------------------------------------------------------- Desktop controls
        const controls = new Adw.PreferencesGroup({title: 'Desktop controls'});
        pagePicture.add(controls);

        const dragButtonRow = comboRow('Drag with', BUTTON_LABELS);
        controls.add(dragButtonRow);
        dragButtonRow.connect('notify::selected', user(() => {
            const b = BUTTONS[dragButtonRow.selected];
            settings.set_string('drag-button', b);
            // Plain right click is the desktop menu, so right needs a key.
            if (b === 'right' && settings.get_string('drag-modifier') === 'none')
                settings.set_string('drag-modifier', 'ctrl');
            refreshAll();
        }));

        const dragModRow = comboRow('Holding', MODIFIER_LABELS);
        controls.add(dragModRow);
        dragModRow.connect('notify::selected', user(() => {
            let m = MODIFIERS[dragModRow.selected];
            if (m === 'none' && settings.get_string('drag-button') === 'right')
                m = 'ctrl';
            settings.set_string('drag-modifier', m);
            refreshAll();
        }));

        const scrollRow = new Adw.SwitchRow({title: 'Scroll to zoom'});
        controls.add(scrollRow);
        scrollRow.connect('notify::active', user(() => {
            settings.set_boolean('scroll-zoom', scrollRow.active);
            refreshAll();
        }));

        const scrollModRow = comboRow('Holding', MODIFIER_LABELS);
        controls.add(scrollModRow);
        scrollModRow.connect('notify::selected', user(() =>
            settings.set_string('scroll-modifier', MODIFIERS[scrollModRow.selected])));

        const freezeRow = new Adw.ActionRow({
            title: 'Freeze all screens',
            subtitle: 'Works while the desktop has the focus (click the empty desktop first)',
        });
        const freezeButton = new Gtk.Button({valign: Gtk.Align.CENTER});
        freezeRow.add_suffix(freezeButton);
        freezeRow.activatable_widget = freezeButton;
        controls.add(freezeRow);

        const holdRow = spinRow('Resume after scrolling or dragging', 0, 3600, 5, 0, 5);
        controls.add(holdRow);
        holdRow.connect('output', () => {
            const v = Math.round(holdRow.adjustment.value);
            holdRow.set_text(v === 0 ? 'next unlock' : `${v} s`);
            return true;
        });
        holdRow.connect('input', () => {
            const t = holdRow.get_text();
            return [true, /unlock/i.test(t) ? 0 : (parseInt(t) || 0)];
        });
        holdRow.connect('notify::value', user(() =>
            settings.set_int('manual-hold-seconds', Math.round(holdRow.value))));

        const freezeLabel = () => {
            const key = settings.get_string('freeze-key');
            if (!key)
                return 'None';
            const [ok, keyval, mods] = Gtk.accelerator_parse(key);
            return ok ? Gtk.accelerator_get_label(keyval, mods) : key;
        };

        freezeButton.connect('clicked', () => {
            const dialog = new Adw.AlertDialog({
                heading: 'Freeze all screens',
                body: 'Press the key or combination to use.\nEscape cancels, Backspace clears.',
            });
            dialog.add_response('cancel', 'Cancel');
            dialog.set_close_response('cancel');

            const keys = new Gtk.EventControllerKey();
            keys.connect('key-pressed', (_c, keyval, _keycode, state) => {
                if (keyval === Gdk.KEY_Escape) {
                    dialog.close();
                    return true;
                }
                if (keyval === Gdk.KEY_BackSpace) {
                    settings.set_string('freeze-key', '');
                    dialog.close();
                    return true;
                }
                if (isModifierKey(keyval))
                    return true;
                const mods = state & Gtk.accelerator_get_default_mod_mask();
                settings.set_string('freeze-key', Gtk.accelerator_name(keyval, mods));
                dialog.close();
                return true;
            });
            dialog.add_controller(keys);
            dialog.present(window);
        });

        refreshers.push(() => {
            const button = settings.get_string('drag-button');
            const dm = MODIFIERS.indexOf(settings.get_string('drag-modifier'));
            dragButtonRow.selected = Math.max(0, BUTTONS.indexOf(button));
            dragModRow.visible = button !== 'off';
            dragModRow.selected = dm < 0 ? 0 : dm;

            const zoom = settings.get_boolean('scroll-zoom');
            scrollRow.active = zoom;
            scrollModRow.sensitive = zoom;
            const sm = MODIFIERS.indexOf(settings.get_string('scroll-modifier'));
            scrollModRow.selected = sm < 0 ? 0 : sm;

            freezeButton.label = freezeLabel();

            holdRow.visible = !settings.get_boolean('keep-still');
            holdRow.value = settings.get_int('manual-hold-seconds');
        });

        // ------------------------------------------------------------------ sync
        function refreshAll() {
            updating = true;
            try {
                for (const r of refreshers)
                    r();
            } finally {
                updating = false;
            }
        }

        const changedId = settings.connect('changed', () => refreshAll());
        handlers.push([settings, changedId]);
        refreshAll();

        window.connect('close-request', () => {
            for (const [obj, id] of handlers)
                obj.disconnect(id);
            handlers.length = 0;
            Gtk.StyleContext.remove_provider_for_display(Gdk.Display.get_default(), provider);
            return false;
        });
    }
}

function isModifierKey(keyval) {
    return [
        Gdk.KEY_Shift_L, Gdk.KEY_Shift_R, Gdk.KEY_Control_L, Gdk.KEY_Control_R,
        Gdk.KEY_Alt_L, Gdk.KEY_Alt_R, Gdk.KEY_Meta_L, Gdk.KEY_Meta_R,
        Gdk.KEY_Super_L, Gdk.KEY_Super_R, Gdk.KEY_Hyper_L, Gdk.KEY_Hyper_R,
        Gdk.KEY_ISO_Level3_Shift, Gdk.KEY_Caps_Lock, Gdk.KEY_Num_Lock,
    ].includes(keyval);
}
