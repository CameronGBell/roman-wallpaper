// Reasons to hold the picture still and pause the download (each one a vote, see Wallpaper.setVote):
//   fullscreen  a fullscreen window on the primary monitor (games); one on a side monitor pauses nothing
//   steamvr     SteamVR is running (vrserver, checked every 5 s): its GPU time goes to the headset
//   lowpower    battery below low-battery-percent, or the power-saver profile is on
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';

const UPOWER_DEVICE_TYPE_BATTERY = 2;

export class Watchers {
    constructor(wp) {
        this.wp = wp;
        this._steamvr = false;
        this._fsId = global.display.connect('in-fullscreen-changed', () => this.revote());
        this._primaryId = Main.layoutManager.connect('monitors-changed', () => this.revote());

        this._vrTimer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 5, () => {
            this._checkVR();
            return GLib.SOURCE_CONTINUE;
        });
        this._checkVR();

        this._battery = null;
        this._profiles = null;
        this._proxy('org.freedesktop.UPower', '/org/freedesktop/UPower/devices/DisplayDevice',
            'org.freedesktop.UPower.Device', p => (this._battery = p));
        this._proxy('org.freedesktop.UPower.PowerProfiles', '/org/freedesktop/UPower/PowerProfiles',
            'org.freedesktop.UPower.PowerProfiles', p => (this._profiles = p));
        this.revote();
    }

    _proxy(name, path, iface, set) {
        Gio.DBusProxy.new_for_bus(Gio.BusType.SYSTEM, Gio.DBusProxyFlags.DO_NOT_AUTO_START, null,
            name, path, iface, null, (_o, res) => {
                if (this._destroyed)
                    return;
                try {
                    const p = Gio.DBusProxy.new_for_bus_finish(res);
                    p._romanId = p.connect('g-properties-changed', () => this.revote());
                    set(p);
                    this.revote();
                } catch {}
            });
    }

    _prop(p, name) {
        return p?.get_cached_property(name)?.deepUnpack();
    }

    get fullscreen() {
        const i = Main.layoutManager.primaryIndex;
        return i >= 0 && global.display.get_monitor_in_fullscreen(i);
    }

    get lowPower() {
        const s = this.wp.settings;
        if (!s.get_boolean('pause-on-low-power'))
            return false;
        const saver = this._prop(this._profiles, 'ActiveProfile') === 'power-saver';
        // a battery that powers the machine (UPower's display device), not a wireless mouse's
        const b = this._battery;
        const low = !!b && this._prop(b, 'IsPresent') === true &&
            this._prop(b, 'Type') === UPOWER_DEVICE_TYPE_BATTERY &&
            this._prop(b, 'PowerSupply') !== false &&
            Number(this._prop(b, 'Percentage')) < s.get_int('low-battery-percent');
        return saver || low;
    }

    revote() {
        if (this._destroyed)
            return;
        const pauseFs = this.wp.settings.get_boolean('pause-when-fullscreen');
        this.wp.setVote('fullscreen', pauseFs && this.fullscreen);
        this.wp.setVote('steamvr', pauseFs && this._steamvr);
        this.wp.setVote('lowpower', this.lowPower);
    }

    _checkVR() {
        try {
            const p = Gio.Subprocess.new(['pgrep', '-x', 'vrserver'], Gio.SubprocessFlags.STDOUT_SILENCE);
            p.wait_async(null, (proc, res) => {
                try {
                    proc.wait_finish(res);
                } catch {
                    return;
                }
                if (this._destroyed)
                    return;
                const running = proc.get_if_exited() && proc.get_exit_status() === 0;
                if (running !== this._steamvr) {
                    this._steamvr = running;
                    this.revote();
                }
            });
        } catch {}
    }

    destroy() {
        this._destroyed = true;
        global.display.disconnect(this._fsId);
        Main.layoutManager.disconnect(this._primaryId);
        GLib.source_remove(this._vrTimer);
        for (const p of [this._battery, this._profiles]) {
            if (p)
                p.disconnect(p._romanId);
        }
        this._battery = this._profiles = null;
        for (const k of ['fullscreen', 'steamvr', 'lowpower'])
            this.wp.setVote(k, false);
    }
}
