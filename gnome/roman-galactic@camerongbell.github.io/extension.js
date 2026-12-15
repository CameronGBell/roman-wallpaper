// Roman Galactic Centre: NASA Roman first images as a live, deep-zooming wallpaper across all monitors.
// The extension stays enabled while the screen is locked (session mode unlock-dialog) so the view,
// the pause and the download carry on across a lock. The lock screen itself shows GNOME's own
// background; while locked the extension draws nothing new and takes no input.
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
