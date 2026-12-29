/*
 * Glasshouse screensaver: photos from ImmichKiosk, drawn natively, with
 * Kiosk's metadata as a caption.
 *
 * For each photo it asks Kiosk's /image/data for a random photo: JSON with the
 * photo's URL and the metadata Kiosk would show with it (following Kiosk's
 * show_* settings). Two Image layers take turns: the next photo loads in the
 * hidden one, then crossfades in. Each photo slowly zooms and drifts while it
 * is shown, towards its faces when Kiosk gives their position, and the caption
 * moves to the next corner with each photo, so nothing stays still on the OLED
 * panel. A Kiosk without /image/data, or a failed request, falls back to
 * /image for that photo, without a caption.
 * Each request lists the last photos shown, so Kiosk picks one not seen lately.
 *
 * Settings are in config.json beside this file; the photo filter is the
 * screensaver's option in Glasshouse.
 *
 * Mounted over com.webos.app.screensaver, so it makes its own screen saver
 * window. QtQuick 2.4 and Eos.Window 0.1 are what a webOS 4 TV has.
 */
import QtQuick 2.4
import Eos.Window 0.1

WebOSWindow {
    id: win

    // The compositor's 1920x1080 layout, not Screen, which can report smaller.
    width: 1920
    height: 1080

    windowType: "_WEBOS_WINDOW_TYPE_SCREENSAVER"
    appId: "com.webos.app.screensaver"
    title: "Screen Saver"
    visible: true
    color: "black"

    // From the screensaver's option in Glasshouse.
    property string filter: "__TVWEB_CHOICE__"

    // From config.json (see loadConfig).
    property string kioskUrl: ""     // without a trailing slash
    property string query: ""        // filter, params and password, joined
    property int intervalSec: 30
    property bool captions: true     // shown with each photo, as Kiosk does
    property real fontSize: 17.6     // px; Kiosk's 1.1rem on a 1920 wide screen
    property real captionPadding: -1 // px from the screen's edges; -1: Kiosk's 1rem
    property var showField: ({})     // caption field -> false to hide it (config.json "caption")
    property bool debug: false

    // The caption switches in config.json and the Kiosk setting each one asks for.
    property var kioskShow: ({
        date: "show_image_date",
        time: "show_image_time",
        location: "show_image_location",
        people: "show_person_name",
        age: "show_person_age",
        albums: "show_album_name",
        description: "show_image_description",
        camera: "show_image_camera",
        exif: "show_image_exif"
    })

    property int fadeMs: 2500
    // How long a failed load waits before trying again.
    property int retryMs: 15000
    // How long /image/data has to answer before the photo comes from /image.
    property int dataTimeoutMs: 20000
    // How many shown photos Kiosk is asked to skip; the same as Kiosk's own history.
    property int historyLimit: 20

    property int loading: 0          // index of the layer loading the next photo
    // Counts /image/data requests; an answer to any but the latest is ignored.
    property int requestSeq: 0
    property var pendingXhr: null    // kept only to abort it on a timeout
    property string photoFrom: ""    // with debug on: where the photo on screen came from
    property var history: []         // IDs of the last photos shown, oldest first
    property int corner: 0           // 0 bottom-left, 1 bottom-right
    property var captionLines: []
    property string status: ""

    // Reads config.json, then calls done(error).
    function loadConfig(done) {
        var xhr = new XMLHttpRequest();
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE) return;
            // A local file answers with status 0, not 200.
            if (!xhr.responseText) return done("config.json could not be read");
            var c;
            try {
                c = JSON.parse(xhr.responseText);
            } catch (e) {
                return done("config.json is not valid JSON: " + e);
            }
            if (!c.kioskUrl) return done("config.json has no kioskUrl");
            kioskUrl = String(c.kioskUrl).replace(/\/+$/, "");
            if (c.debug !== undefined) debug = !!c.debug;
            if (c.intervalSec > 0) intervalSec = c.intervalSec;
            // "caption": { "show", "fontSize", and a true/false switch per field }.
            var cc = c.caption || {};
            if (cc.show !== undefined) captions = !!cc.show;
            if (cc.fontSize > 0) fontSize = cc.fontSize;
            if (typeof cc.padding === "number" && cc.padding >= 0) captionPadding = cc.padding;

            var parts = [];
            if (filter && filter.indexOf("__TVWEB_") !== 0) parts.push(filter);
            // Kiosk uses the first of a repeated setting, so params override
            // everything after them.
            if (c.params) parts.push(c.params);
            // A switch that is set asks Kiosk for its show_* setting, on or off;
            // one left out, or set in params, follows Kiosk's answer.
            var shown = {};
            for (var field in kioskShow) {
                if (("&" + c.params).indexOf("&" + kioskShow[field] + "=") >= 0) delete cc[field];
                if (typeof cc[field] === "boolean") parts.push(kioskShow[field] + "=" + cc[field]);
            }
            for (var key in cc) {
                if (typeof cc[key] === "boolean") shown[key] = cc[key];
            }
            showField = shown;
            // Asks for the position of each photo's faces.
            parts.push("image_effect=smart-zoom");
            if (c.password) parts.push("password=" + encodeURIComponent(c.password));
            query = parts.join("&");
            done("");
        };
        xhr.open("GET", Qt.resolvedUrl("config.json"));
        xhr.send();
    }

    // A Kiosk address with the query, the photos to skip, and a new t each time,
    // so neither Qt nor anything between answers from a cache.
    function kioskAddress(path) {
        return kioskUrl + path + "?" + (query ? query + "&" : "")
            + (history.length ? "history=" + history.join(",") + "&" : "") + "t=" + Date.now();
    }

    // Adds a shown photo to the history. Kiosk repeats one only when it finds
    // no unseen photo, so a repeat starts the history again from that photo.
    function remember(id) {
        history = history.indexOf(id) >= 0 ? [id] : history.concat(id).slice(-historyLimit);
    }

    function layerAt(index) {
        return index === 0 ? layerA : layerB;
    }

    // Asks /image/data for the next photo and loads it in the hidden layer.
    function fetchNext() {
        var index = loading;
        var seq = ++requestSeq;
        var xhr = new XMLHttpRequest();
        pendingXhr = xhr;
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE || seq !== win.requestSeq) return;
            // Answered: any later answer or timeout for this request is ignored.
            win.requestSeq++;
            win.pendingXhr = null;
            dataTimeout.stop();
            var d = null;
            if (xhr.status === 200) {
                try { d = JSON.parse(xhr.responseText); } catch (e) { d = null; }
            }
            if (d && d.url) {
                var layer = layerAt(index);
                layer.meta = d;
                layer.from = "/image/data, " + linesOf(d).length + " caption line(s)";
                layer.source = kioskUrl + d.url;
            } else {
                loadPlain(index, "/image/data answered " + xhr.status + (d ? " without a url" : ""));
            }
        };
        xhr.open("GET", kioskAddress("/image/data"));
        xhr.send();
        dataTimeout.restart();
    }

    // The photo from /image, without metadata.
    function loadPlain(index, why) {
        var layer = layerAt(index);
        layer.meta = null;
        layer.from = "/image (" + why + ")";
        layer.source = kioskAddress("/image");
    }

    function onLayerStatus(index, layer) {
        if (index !== loading) return;
        if (layer.status === Image.Ready) {
            status = "";
            reveal(index);
        } else if (layer.status === Image.Error) {
            // The address only, so a password is never shown.
            status = "Could not load a photo from " + kioskUrl + " - trying again";
            retry.start();
        }
    }

    function reveal(index) {
        var incoming = layerAt(index);
        var outgoing = layerAt(1 - index);
        incoming.startDrift(intervalSec * 1000 + fadeMs * 2);
        incoming.z = 1;
        outgoing.z = 0;
        fadeIn.target = incoming;
        fadeIn.restart();
        showCaption(incoming.meta);
        photoFrom = incoming.from;
        // A photo from /image has no ID to remember.
        if (incoming.meta && incoming.meta.id) remember(incoming.meta.id);
        loading = 1 - index;
        next.restart();
    }

    // Drops the hidden layer's old photo once it has faded out, to keep memory down.
    function clearHidden() {
        var hidden = layerAt(loading);
        hidden.opacity = 0;
        hidden.source = "";
        hidden.meta = null;
    }

    // The caption's lines, in the order Kiosk shows them, each with its icon
    // (images/icon-<key>.png, rendered from Kiosk's own icons).
    function linesOf(m) {
        if (!m) return [];
        var keys = ["memory", "people", "albums", "date", "description", "camera", "exif", "location"];
        var lines = [];
        for (var i = 0; i < keys.length; i++) {
            if (m[keys[i]] && isShown(keys[i])) lines.push({ key: keys[i], text: String(m[keys[i]]) });
        }
        return lines;
    }

    // False when config.json switches the field off. Also applied here, not
    // only asked of Kiosk, for a Kiosk that ignores URL settings
    // (disable_url_queries). The date line holds the date and the time, and
    // the people line names and ages, so each is off when both its parts are.
    function isShown(key) {
        if (key === "date") return showField.date !== false || showField.time !== false;
        if (key === "people") return showField.people !== false || showField.age !== false;
        return showField[key] !== false;
    }

    function escapeHtml(s) {
        return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }

    // A line as styled text. EXIF follows Kiosk's look: a bold ƒ, and faint
    // separators with space either side.
    function styledLine(key, text) {
        var s = escapeHtml(text);
        if (key === "exif") {
            s = s.replace(/ƒ/g, "<b>ƒ</b>")
                 .replace(/ \| /g, "&nbsp;&nbsp;<font color=\"#7a7a7a\">|</font>&nbsp;&nbsp;");
        }
        return s;
    }

    function showCaption(m) {
        if (!captions) return;
        captionLines = linesOf(m);
        captionSwap.restart();
    }

    // Called halfway through captionSwap, while the caption is hidden: the
    // caption alternates between the bottom-left and bottom-right corners.
    function applyCaption() {
        corner = 1 - corner;
        captionText.model = captionLines;
    }

    // Kiosk's font, Barlow (SIL Open Font License, fonts/OFL.txt): regular, and
    // semi-bold for its bold ƒ.
    FontLoader { id: barlow; source: "fonts/Barlow-Regular.ttf" }
    FontLoader { id: barlowBold; source: "fonts/Barlow-SemiBold.ttf" }

    Component {
        id: layerComponent
        Image {
            id: photo
            // Sized in startDrift to the whole photo, which can be larger than the screen.
            width: win.width
            height: win.height
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            smooth: true
            // Decoded at screen size, not the photo's full size.
            sourceSize.width: 1920
            sourceSize.height: 1080
            opacity: 0

            // This photo's /image/data answer, or null, and where it came from.
            property var meta: null
            property string from: ""

            // Ken Burns: a slow zoom, in or out, with a slight drift. With faces,
            // the zoomed in end is also moved towards them.
            function startDrift(ms) {
                drift.stop();
                var fill = Math.max(win.width / implicitWidth, win.height / implicitHeight);
                width = implicitWidth * fill;
                height = implicitHeight * fill;
                x = (win.width - width) / 2;
                y = (win.height - height) / 2;

                var focus = meta && meta.focus ? meta.focus : null;
                var h = pan(focus ? focus.x : -1, width, win.width, 60);
                var v = pan(focus ? focus.y : -1, height, win.height, 40);
                var zoomIn = Math.random() < 0.5;
                scaleFrom = zoomIn ? zoomMin : zoomMax;
                scaleTo = zoomIn ? zoomMax : zoomMin;
                xFrom = zoomIn ? h.wide : h.close;
                xTo = zoomIn ? h.close : h.wide;
                yFrom = zoomIn ? v.wide : v.close;
                yTo = zoomIn ? v.close : v.wide;
                drift.span = ms;
                drift.start();
            }
            // How far to move the photo from the middle of the screen, along one
            // axis, when zoomed out (wide) and zoomed in (close). percent is the
            // position of the faces in the photo, or -1.
            function pan(percent, size, screenSize, drift) {
                var wide = (Math.random() - 0.5) * drift;
                var close = (Math.random() - 0.5) * drift;
                if (percent >= 0) {
                    var face = (percent / 100 - 0.5) * size;
                    // Zoomed out, only as far as brings the faces 15% onto the screen.
                    var reach = screenSize * 0.35;
                    wide = clamp(wide, -reach - face * zoomMin, reach - face * zoomMin);
                    wide = keepCovered(wide, zoomMin, size, screenSize);
                    // Zoomed in, towards centring them, but slowly.
                    close = clamp(close - face * zoomMax, wide - 160, wide + 160);
                }
                return {
                    wide: keepCovered(wide, zoomMin, size, screenSize),
                    close: keepCovered(close, zoomMax, size, screenSize)
                };
            }
            // Limits a move so the photo's edge never shows.
            function keepCovered(move, zoom, size, screenSize) {
                var room = (size * zoom - screenSize) / 2;
                return clamp(move, -room, room);
            }
            function clamp(value, low, high) {
                return Math.max(low, Math.min(high, value));
            }
            // zoomMin leaves room for the drift.
            property real zoomMin: 1.06
            property real zoomMax: 1.16
            property real scaleFrom: 1.06
            property real scaleTo: 1.06
            scale: 1.06
            property real xFrom: 0
            property real xTo: 0
            property real yFrom: 0
            property real yTo: 0

            transform: Translate { id: shift }

            ParallelAnimation {
                id: drift
                property int span: 30000
                NumberAnimation { target: photo; property: "scale"; from: photo.scaleFrom; to: photo.scaleTo; duration: drift.span; easing.type: Easing.InOutSine }
                NumberAnimation { target: shift; property: "x"; from: photo.xFrom; to: photo.xTo; duration: drift.span; easing.type: Easing.InOutSine }
                NumberAnimation { target: shift; property: "y"; from: photo.yFrom; to: photo.yTo; duration: drift.span; easing.type: Easing.InOutSine }
            }
        }
    }

    Item {
        id: stage
        anchors.fill: parent
        clip: true
    }

    property var layerA: null
    property var layerB: null

    // The caption, styled as Kiosk's metadata with its default "fade" theme,
    // in the bottom-left or bottom-right corner. Sizes follow Kiosk's CSS in
    // rem, where the text is 1.1rem: so fontSize sets the rem, and the icons,
    // spacing and background scale with the text.
    Item {
        id: caption
        z: 5
        anchors.fill: parent
        opacity: 0
        property bool alignRight: win.corner === 1
        property real rem: win.fontSize / 1.1
        // From the screen's bottom and side edges: Kiosk's 1rem unless set.
        property real pad: win.captionPadding >= 0 ? win.captionPadding : rem

        // The fade theme: a radial gradient from the corner, 150% of the
        // metadata's width and 200% of its height (theme-fade.css).
        Image {
            source: "images/fade.png"
            smooth: true
            mirror: caption.alignRight
            visible: win.captionLines.length > 0
            width: (meta.width + caption.pad) * 1.5
            height: (meta.height + caption.pad) * 2
            x: caption.alignRight ? parent.width - width : 0
            y: parent.height - height
        }

        // .asset--metadata: a column, 0.5rem apart, pad from the corner,
        // at most 70% of the screen wide.
        Column {
            id: meta
            spacing: 0.5 * caption.rem
            x: caption.alignRight ? parent.width - width - caption.pad : caption.pad
            y: parent.height - height - caption.pad

            Repeater {
                id: captionText
                model: []

                // .asset--metadata--has-icon: icon and text 0.5rem apart, the
                // icon after the text on the right (.right-align-icons).
                Row {
                    spacing: 0.5 * caption.rem
                    layoutDirection: caption.alignRight ? Qt.RightToLeft : Qt.LeftToRight
                    x: caption.alignRight ? meta.width - width : 0

                    // A Row ignores anchors on its own children, so the icon is
                    // centred on the text inside a box as tall as the text.
                    Item {
                        width: 0.9 * caption.rem
                        height: lineText.height

                        Image {
                            source: "images/icon-" + modelData.key + ".png"
                            width: parent.width
                            height: width
                            smooth: true
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.verticalCenterOffset: 0.09 * caption.rem
                        }
                    }

                    Text {
                        id: lineText
                        text: win.styledLine(modelData.key, modelData.text)
                        textFormat: Text.StyledText
                        color: "#ffffff"
                        font.family: barlow.status === FontLoader.Ready ? barlow.name : "Barlow"
                        font.pixelSize: 1.1 * caption.rem
                        font.letterSpacing: 0.0625 * caption.rem
                        horizontalAlignment: caption.alignRight ? Text.AlignRight : Text.AlignLeft
                        wrapMode: Text.Wrap
                        width: Math.min(implicitWidth, win.width * 0.7 - 1.4 * caption.rem)
                    }
                }
            }
        }
    }

    // Fades the old caption out, moves and fills it, and fades it in.
    SequentialAnimation {
        id: captionSwap
        NumberAnimation { target: caption; property: "opacity"; to: 0; duration: 400 }
        ScriptAction { script: win.applyCaption() }
        PauseAnimation { duration: win.fadeMs / 2 }
        NumberAnimation { target: caption; property: "opacity"; to: win.captionLines.length ? 1 : 0; duration: 1200 }
    }

    NumberAnimation {
        id: fadeIn
        property: "opacity"
        from: 0
        to: 1
        duration: win.fadeMs
        easing.type: Easing.InOutQuad
        onStopped: win.clearHidden()
    }

    // Time to show the next photo: start loading it in the hidden layer.
    Timer {
        id: next
        interval: win.intervalSec * 1000
        onTriggered: win.fetchNext()
    }

    Timer {
        id: retry
        interval: win.retryMs
        onTriggered: win.fetchNext()
    }

    // /image/data did not answer in time: take this photo from /image.
    Timer {
        id: dataTimeout
        interval: win.dataTimeoutMs
        onTriggered: {
            // Invalidates the request first, so its abort is ignored.
            win.requestSeq++;
            var xhr = win.pendingXhr;
            win.pendingXhr = null;
            if (xhr) xhr.abort();
            win.loadPlain(win.loading, "/image/data took over " + win.dataTimeoutMs / 1000 + "s");
        }
    }

    Component.onCompleted: {
        layerA = layerComponent.createObject(stage);
        layerB = layerComponent.createObject(stage);
        layerA.statusChanged.connect(function () { win.onLayerStatus(0, layerA); });
        layerB.statusChanged.connect(function () { win.onLayerStatus(1, layerB); });
        loadConfig(function (error) {
            if (error) {
                // Shown even with debug off: there is nothing else to show.
                win.debug = true;
                win.status = error;
                return;
            }
            fetchNext();
        });
    }

    Text {
        visible: win.debug && (win.status !== "" || win.photoFrom !== "")
        z: 10
        // Top centre, clear of the caption's corners.
        x: (win.width - width) / 2
        y: 16
        width: win.width * 0.5
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        color: "#ffcc66"
        style: Text.Outline
        styleColor: "black"
        font.pixelSize: 18
        text: win.status !== "" ? win.status : "Photo from " + win.photoFrom
    }
}
