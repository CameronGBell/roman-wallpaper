pragma ComponentBehavior: Bound
import QtQuick

// One Deep Zoom level of one image, laid out in its ORIGINAL (unrotated) full-resolution
// pixel coordinates; the parent rotates and scales it. Only tiles in the requested range exist.
// Each tile loads from the local cache, falling back to the remote server if it isn't there yet.
// Tiles are created and loaded in `priority` order (lowest first), in batches: Qt's image loader takes
// the newest request first, so each batch goes in farthest first and the next one waits until it's in.
// Otherwise early (central) tiles starve at the bottom.
Item {
    id: tl

    property var image: null            // catalog entry
    property string tileRoot: ""        // file:// URL of the local tile cache
    property int level: -1
    // ms to wait before a tile fades in (the launch reveal wave); 0 = fade in as soon as it loads
    property var revealDelay: function (level, c, r) { return 0; }
    property int fadeMs: 600
    // lower loads sooner (the launch wave passes distance from the wave centre)
    property var priority: function (level, c, r) { return 0; }
    property int maxInFlight: 16       // batch size

    readonly property int tileSize: image ? (image.tileSize || 256) : 256
    readonly property string ext: image ? (image.format || "jpg") : "jpg"
    readonly property real s: image ? Math.pow(2, image.topLevel - level) : 1  // full-res px per level px
    readonly property int cols: image ? Math.ceil(Math.ceil(image.width / s) / tileSize) : 0
    readonly property int rows: image ? Math.ceil(Math.ceil(image.height / s) / tileSize) : 0

    property int wantCount: 0      // tiles in the current range
    property int readyCount: 0     // of those, loaded (or given up on)
    readonly property bool allReady: wantCount > 0 && readyCount >= wantCount
    property string rangeKey: ""

    // ---- load queue ----
    // A tile is only created when its turn to load comes: creating a whole level's worth at once (hundreds)
    // froze every screen for a moment. Tiles are keyed by r * cols + c.
    property var made: ({})        // key -> true for tiles in the model
    property var pending: []       // keys still to create, farthest first, so pop() gives the next one
    property var flying: ({})      // key -> true for the current batch, until loaded
    property int flyingCount: 0
    signal hurry()                 // show tiles still waiting for the launch wave at once

    function pump() {
        if (flyingCount > 0 || pending.length === 0)
            return;
        const batch = pending.splice(Math.max(0, pending.length - maxInFlight));
        flying = {};
        flyingCount = batch.length;
        for (const key of batch) {
            flying[key] = true;
            made[key] = true;
        }
        watchdog.restart();
        // the farthest first: Qt's loader serves the newest request first
        for (const key of batch)
            tiles.append({ key: key, c: key % cols, r: Math.floor(key / cols), ready: false });
    }
    // the priorities changed: put the tiles still to load in their new order
    function resort() {
        pending = pending.map(key => [priority(level, key % cols, Math.floor(key / cols)), key])
                         .sort((p, q) => q[0] - p[0]).map(t => t[1]);
    }
    function landed(key) {
        if (!flying[key])
            return;
        delete flying[key];
        if (--flyingCount === 0) {
            watchdog.stop();
            Qt.callLater(pump);
        }
    }
    Timer {
        id: watchdog
        interval: 15000      // a batch still not in after this long no longer holds up the rest
        onTriggered: { tl.flying = {}; tl.flyingCount = 0; tl.pump(); }
    }

    function clear() {
        pending = [];
        flying = {};
        flyingCount = 0;
        made = {};
        watchdog.stop();
        wantCount = 0;
        readyCount = 0;
        tiles.clear();
        rangeKey = "";
    }

    function syncAll() {
        sync([[0, 0], [image.width, 0], [image.width, image.height], [0, image.height]], 0);
    }
    // Show the tiles a convex quad (full-res image coords) touches, plus `pad` rings around them.
    // Keeps tiles already loaded.
    function sync(quad, pad) {
        if (!image || level < 0)
            return;
        const ts = tileSize * s;
        let y0 = Infinity, y1 = -Infinity;
        for (const p of quad) { y0 = Math.min(y0, p[1]); y1 = Math.max(y1, p[1]); }
        const r0 = Math.max(0, Math.floor(y0 / ts) - pad), r1 = Math.min(rows - 1, Math.floor(y1 / ts) + pad);
        const spans = [];      // per row: first and last column
        for (let r = r0; r <= r1; r++) {
            // the quad's extent in x within this row (and `pad` rows either side)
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
        const rk = image.id + ":" + level + ":" + r0 + ":" + spans.join(";");
        if (rk === rangeKey)
            return;
        rangeKey = rk;

        const want = {}, todo = [];
        let n = 0;
        for (let i = 0; i < spans.length; i++)
            for (let c = spans[i][0]; c <= spans[i][1]; c++) {
                const key = (r0 + i) * cols + c;
                want[key] = true;
                n++;
                if (!made[key]) todo.push([priority(level, c, r0 + i), key]);
            }
        let ready = 0;
        for (let i = tiles.count - 1; i >= 0; i--) {
            const t = tiles.get(i), key = t.key;
            if (want[key]) {
                if (t.ready) ready++;
            } else {
                delete made[key];
                tiles.remove(i);
                landed(key);
            }
        }
        todo.sort((p, q) => q[0] - p[0]);
        pending = todo.map(t => t[1]);
        wantCount = n;
        readyCount = ready;
        Qt.callLater(pump);
    }

    ListModel { id: tiles }

    Repeater {
        model: tiles
        delegate: Image {
            id: tile
            required property int index
            required property int key
            required property int c
            required property int r
            readonly property string name: tl.level + "/" + c + "_" + r + "." + tl.ext
            property bool remote: false
            property bool settled: false
            x: (c * tl.tileSize - (c > 0 ? 1 : 0)) * tl.s
            y: (r * tl.tileSize - (r > 0 ? 1 : 0)) * tl.s
            width: implicitWidth * tl.s
            height: implicitHeight * tl.s
            source: remote ? tl.image.base + "/manifest_files/" + name
                    : tl.tileRoot + "/" + tl.image.id + "/" + name
            asynchronous: true
            cache: false
            smooth: true
            mipmap: true
            opacity: 0

            SequentialAnimation {
                id: reveal
                PauseAnimation { id: wait; duration: 0 }
                NumberAnimation { target: tile; property: "opacity"; to: 1; duration: tl.fadeMs; easing.type: Easing.InOutQuad }
            }

            Connections {
                target: tl
                function onHurry() {
                    if (reveal.running) { reveal.stop(); tile.opacity = 1; }
                }
            }
            function done() {
                if (settled) return;
                settled = true;
                tiles.setProperty(index, "ready", true);
                tl.readyCount++;
                tl.landed(key);
            }
            onStatusChanged: {
                if (status === Image.Ready) {
                    wait.duration = Math.max(0, tl.revealDelay(tl.level, c, r));
                    reveal.start();
                    done();
                } else if (status === Image.Error) {
                    if (!remote) remote = true;   // not cached yet: stream it from the server
                    else done();                  // give up on this tile; the base layer shows through
                }
            }
        }
    }
}
