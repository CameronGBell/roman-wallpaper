// Roman Galactic Centre: NASA Roman first images as a live, deep-zooming wallpaper across all monitors.
// The extension stays enabled on the lock screen (session mode unlock-dialog) only to keep showing the
// picture there: while locked it draws nothing new, takes no input and holds the moment of locking.
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

import {Wallpaper} from './wallpaper.js';

export default class RomanGalacticExtension extends Extension {
    enable() {
        this._wallpaper = new Wallpaper(this);
    }

    disable() {
        this._wallpaper?.destroy();
        this._wallpaper = null;
    }
}
