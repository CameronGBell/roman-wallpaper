pragma ComponentBehavior: Bound
import QtQuick

// One Deep Zoom level of one image, laid out in its ORIGINAL (unrotated) full-resolution
// pixel coordinates; the parent rotates and scales it. Only tiles in the requested range exist.
// Each tile loads from the local cache, falling back to the remote server if it isn't there yet.
// Loads go through a queue in `priority` order (lowest first), in batches: Qt's image loader takes
// the newest request first, so tiles are handed over a batch at a time, the batch's farthest first,
// and the next batch waits until this one is in. Otherwise early (central) tiles starve at the bottom.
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

    property int readyCount: 0
    readonly property bool allReady: tiles.count > 0 && readyCount >= tiles.count
    property string rangeKey: ""

    // ---- load queue ----
    property var queued: ({})      // "c_r" -> tile item still waiting or loading
    property var pending: []       // [prio, key], sorted descending so pop() gives the next tile
    property bool pendingDirty: false
    property int inFlight: 0
    property int gen: 0            // bumped by clear(), so tiles of an old batch don't touch the counters

    function enqueue(t) {
        const key = t.c + "_" + t.r;
        queued[key] = t;
        pending.push([priority(level, t.c, t.r), key]);
        pendingDirty = true;
        Qt.callLater(pump);
    }
    function pump() {
        if (pendingDirty) {
            pending.sort((a, b) => b[0] - a[0]);
            pendingDirty = false;
        }
        if (inFlight > 0)
            return;
        const batch = [];
        while (batch.length < maxInFlight && pending.length > 0) {
            const t = queued[pending.pop()[1]];
            if (t && !t.loading && !t.go)
                batch.push(t);
        }
        inFlight = batch.length;
        for (let i = batch.length - 1; i >= 0; i--) {
            batch[i].loading = true;
            batch[i].go = true;
        }
    }
    function finished(t) {
        if (t.loading && t.gen === gen) {
            t.loading = false;
            if (--inFlight === 0)
                Qt.callLater(pump);
        }
    }
    function forget(t) {
        if (t.gen !== gen)
            return;
        const key = t.c + "_" + t.r;
        if (queued[key] === t)
            delete queued[key];
        finished(t);
    }

    function clear() {
        gen++;
        queued = {};
        pending = [];
        inFlight = 0;
        tiles.clear();
        readyCount = 0;
        rangeKey = "";
    }

    // Show tiles c0..c1 x r0..r1 (clamped). Keeps tiles already loaded.
    function sync(c0, c1, r0, r1) {
        if (!image || level < 0)
            return;
        c0 = Math.max(0, c0); r0 = Math.max(0, r0);
        c1 = Math.min(cols - 1, c1); r1 = Math.min(rows - 1, r1);
        const key = image.id + ":" + level + ":" + c0 + "," + c1 + "," + r0 + "," + r1;
        if (key === rangeKey)
            return;
        rangeKey = key;
        const want = {};
        for (let r = r0; r <= r1; r++)
            for (let c = c0; c <= c1; c++)
                want[c + "_" + r] = true;
        for (let i = tiles.count - 1; i >= 0; i--) {
            const t = tiles.get(i);
            const k = t.c + "_" + t.r;
            if (want[k]) delete want[k];
            else {
                if (t.ready) readyCount--;
                tiles.remove(i);
            }
        }
        for (const k in want) {
            const p = k.split("_");
            tiles.append({ c: parseInt(p[0]), r: parseInt(p[1]), ready: false });
        }
    }

    ListModel { id: tiles }

    Repeater {
        model: tiles
        delegate: Image {
            id: tile
            required property int index
            required property int c
            required property int r
            readonly property string name: tl.level + "/" + c + "_" + r + "." + tl.ext
            property bool remote: false
            property bool go: false        // set by the queue when it's this tile's turn to load
            property bool loading: false
            property int gen: -1           // tl.gen when created (assigned once, not bound)
            x: (c * tl.tileSize - (c > 0 ? 1 : 0)) * tl.s
            y: (r * tl.tileSize - (r > 0 ? 1 : 0)) * tl.s
            width: implicitWidth * tl.s
            height: implicitHeight * tl.s
            source: !go ? ""
                    : remote ? tl.image.base + "/manifest_files/" + name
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

            function done() {
                tiles.setProperty(index, "ready", true);
                tl.readyCount++;
                tl.finished(tile);
            }
            Component.onCompleted: { gen = tl.gen; tl.enqueue(tile); }
            Component.onDestruction: tl.forget(tile)
            onStatusChanged: {
                if (status === Image.Ready) {
                    wait.duration = Math.max(0, tl.revealDelay(tl.level, c, r));
                    reveal.start();
                    done();
                } else if (status === Image.Error && go) {
                    if (!remote) remote = true;   // not cached yet: stream it from the server
                    else done();                  // give up on this tile; the base layer shows through
                }
            }
        }
    }
}
