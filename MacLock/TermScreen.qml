// TermScreen: the terminal-style lock / login screen (lockStyle "terminal"). Drop-in alternative to LockScreen.qml:
// it uses the same shared state object (`st`: pass, busy, fails, message, unlocking, capsLock, wallpaper, submit(),
// poke()) plus `st.finishUnlock()`, which it calls once its success sequence and fade are done.
//
// Every monitor shows the blurred wallpaper; the primary one also shows the terminal box. Typing works on any monitor.
// Nothing here can unlock by itself: the success sequence only starts when the shell sets st.unlocking after PAM
// (MacLock) or greetd (MacGreeter) reported success.
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io

Item {
    id: ts
    required property var st
    property bool isPrimary: true
    property string mode: "lock"                 // "lock" | "login"
    property string loginName: Quickshell.env("USER") || "user"
    property string headerLine: ""               // "" = a default for the mode
    property string statusLine: ""               // bottom-right of the box (login: F-keys, session)
    signal fnKey(int n)                          // F1..F3, login mode only

    // ── look: "dunes" palette, Monocraft (bundled in fonts/, loaded here) ──
    FontLoader { id: termFont; source: Qt.resolvedUrl("fonts/Monocraft.ttf") }
    readonly property string fam: termFont.status === FontLoader.Ready ? termFont.name : "monospace"
    readonly property color cBg: "#1c1b1f"
    readonly property color cFg: "#e6e1dc"
    readonly property color cDim: "#6a6369"
    readonly property color cRose: "#cf938d"
    readonly property color cSage: "#a9b496"
    readonly property color cSand: "#d9bf94"
    readonly property color cMauve: "#b79ea9"
    readonly property color cStone: "#95aaa6"
    readonly property color cBlue: "#8f9db1"
    // box: same size as the welcome terminal Hyprland opens after login (1100x860 at scale 1: room for the shell plus
    // the 21-row spinning-logo strip), scaled down on small screens
    readonly property real boxW: Math.max(0, Math.min(1100, width - 80))
    readonly property real boxH: Math.max(0, Math.min(860, height - 80))
    readonly property int px: 16                 // Ghostty font-size 12 pt at 96 dpi

    function hx(c) { return String(c); }
    // rich text collapses spaces: keep them (indents, gaps) as non-breaking spaces
    function nb(t) { return String(t).replace(/ /g, "&nbsp;"); }
    function span(c, t) { return "<font color=\"" + hx(c) + "\">" + nb(t) + "</font>"; }
    function esc(t) { return String(t).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;"); }
    function pad2(n) { return (n < 10 ? "0" : "") + n; }

    // host name for the prompt
    FileView { id: hostFile; path: "/etc/hostname"; blockLoading: true; printErrors: false }
    readonly property string hostName: (hostFile.text() || "").trim() || "localhost"
    readonly property string promptHtml: span(cRose, "\uf489 ") + span(cMauve, esc(loginName) + "@" + esc(hostName) + " ")
        + span(cDim, "~ ") + span(cBlue, "\u276f") + span(cStone, "\u276f ")

    // ── state ──
    property var lines: []                       // history, rich-text strings, oldest first
    property int lastLen: 0                      // bullets typed when Enter was pressed
    property bool sequencing: false
    property bool fading: false
    property bool shown: false
    readonly property int maxLines: Math.max(4, Math.floor((boxH - 3.4 * lineH) / lineH))
    readonly property real lineH: Math.round(px * 1.5)

    function push(html) {
        var l = lines.slice();
        l.push(html);
        while (l.length > maxLines) l.shift();
        lines = l;
    }
    function setLast(html) { var l = lines.slice(); l[l.length - 1] = html; lines = l; }
    function bullets(n) { var s = ""; for (var i = 0; i < n; i++) s += "•"; return s; }

    focus: true
    Timer { interval: 450; running: true; onTriggered: ts.shown = true }
    Connections {
        target: wall
        function onStatusChanged() { if (wall.status === Image.Ready || wall.status === Image.Error) ts.shown = true; }
    }
    opacity: shown && !(fading && mode === "lock") ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: ts.fading ? 380 : 500; easing.type: Easing.OutCubic } }

    Component.onCompleted: {
        var d = new Date();
        var days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"], mons = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
        var stamp = days[d.getDay()] + " " + mons[d.getMonth()] + " " + d.getDate() + " " + pad2(d.getHours()) + ":" + pad2(d.getMinutes());
        var h = headerLine !== "" ? headerLine : (mode === "login" ? "" : "Session locked: " + stamp);
        if (h !== "" && lines.length === 0) push(span(cDim, esc(h)));
    }
    onHeaderLineChanged: if (headerLine !== "" && lines.length <= 1 && !sequencing) lines = [span(cDim, esc(headerLine))]

    // a failed attempt: keep the prompt line in the history, then the error, like a real terminal
    property int seenFails: 0
    Connections {
        target: ts.st
        function onFailsChanged() {
            if (ts.st.fails <= ts.seenFails) return;
            ts.seenFails = ts.st.fails;
            ts.push(ts.promptHtml + span(ts.cFg, ts.bullets(ts.lastLen)));
            var m = String(ts.st.message || "");
            var txt = /too many/i.test(m) ? m : (ts.mode === "login" ? "Login incorrect" : "Sorry, try again.");
            ts.push(span(ts.cRose, esc(txt)));
        }
        function onUnlockingChanged() { if (ts.st.unlocking) ts.startSequence(); }
    }

    // ═════════════ success sequence (invented commands; fake values only) ═════════════
    function loginScript() {
        var u = esc(loginName);
        return [
            { t: span(cSage, "[ OK ]") + " pam_unix(auth): credentials verified for " + span(cMauve, u), d: 90 },
            { cmd: "./ignite --kernel-ring 0 --mode stealth", d: 40 },
            { t: span(cDim, "  loading modules ") + span(cStone, "[crypto] [netfilter] [ghost] [sentinel]"), d: 80 },
            { cmd: "decrypt --vault /secure/keyring --cipher xchacha20-poly1305", d: 20 },
            { bar: "  unsealing", ms: 380 },
            { t: span(cSage, "[ OK ]") + " vault unsealed " + span(cDim, "(4096-bit keyring, sig 0xDEADBEEF)"), d: 70 },
            { cmd: "firewall --arm --policy paranoid", d: 30 },
            { t: span(cSage, "[ OK ]") + " 1337 rules loaded " + span(cDim, "· inbound: DROP · outbound: ALLOWLIST"), d: 70 },
            { cmd: "netscan --stealth --range ghostnet", d: 30 },
            { t: span(cDim, "  3 hosts up · 0 threats · trace scrubbed"), d: 70 },
            { cmd: "ids --watch --honeypots 3", d: 30 },
            { t: span(cSage, "[ OK ]") + " intrusion detection online", d: 60 },
            { cmd: "spawn ghost-shell --user " + u + " --tty 1", d: 20 },
            { bar: "  establishing encrypted session", ms: 320 },
            { t: span(cRose, "<b>ACCESS GRANTED</b>"), d: 380 }
        ];
    }
    function lockScript() {
        return [
            { t: span(cSage, "[ OK ]") + " identity verified", d: 60 },
            { cmd: "unseal --session", d: 20 },
            { bar: "  restoring", ms: 220 },
            { t: span(cRose, "<b>ACCESS GRANTED</b>"), d: 260 }
        ];
    }
    property var script: []
    property int step: -1
    property string typing: ""                   // the command being typed
    property int typed: 0
    property string barLabel: ""
    property int barTicks: 0

    function startSequence() {
        if (sequencing || fading) return;
        push(promptHtml + span(cFg, bullets(lastLen)));
        script = mode === "login" ? loginScript() : lockScript();
        step = -1;
        sequencing = true;
        advance();
    }
    function advance() {
        step++;
        if (step >= script.length) { sequencing = false; startFade(); return; }
        var s = script[step];
        if (s.cmd !== undefined) {
            typing = s.cmd; typed = 0;
            push(span(cBlue, "$ "));
            typeTimer.start();
        } else if (s.bar !== undefined) {
            barLabel = s.bar; barTicks = 0;
            push(barHtml(0));
            barTimer.interval = Math.max(10, s.ms / 14);
            barTimer.start();
        } else {
            push(s.t);
            seqTimer.interval = s.d; seqTimer.start();
        }
    }
    function barHtml(n) {
        var full = "", empty = "";
        for (var i = 0; i < 20; i++) { if (i < n) full += "█"; else empty += "░"; }
        return span(cDim, esc(barLabel) + " [") + span(cSand, full) + span(cDim, empty + "] ") + span(cFg, Math.round(n * 5) + "%");
    }
    Timer {
        id: typeTimer
        interval: 7; repeat: true
        onTriggered: {
            ts.typed = Math.min(ts.typing.length, ts.typed + 2);
            ts.setLast(ts.span(ts.cBlue, "$ ") + ts.span(ts.cFg, ts.esc(ts.typing.substring(0, ts.typed))));
            if (ts.typed >= ts.typing.length) { stop(); seqTimer.interval = ts.script[ts.step].d; seqTimer.start(); }
        }
    }
    Timer {
        id: barTimer
        repeat: true
        onTriggered: {
            ts.barTicks++;
            var n = Math.min(20, Math.round(ts.barTicks * 20 / 14));
            ts.setLast(ts.barHtml(n));
            if (ts.barTicks >= 14) { stop(); seqTimer.interval = 50; seqTimer.start(); }
        }
    }
    Timer { id: seqTimer; onTriggered: ts.advance() }

    // the end: login fades every screen to black (the greeter -> session hand-off is black), lock fades out to the desktop
    function startFade() {
        if (fading) return;
        typeTimer.stop(); barTimer.stop(); seqTimer.stop();
        sequencing = false;
        fading = true;
        doneTimer.interval = mode === "login" ? 520 : 400;
        doneTimer.start();
    }
    Timer { id: doneTimer; onTriggered: ts.st.finishUnlock() }

    // ═════════════ BACKDROP ═════════════
    Rectangle { anchors.fill: parent; color: "#000000" }
    Image {
        id: wall
        anchors.fill: parent
        visible: false
        source: ts.st.wallpaper !== "" ? "file://" + ts.st.wallpaper : ""
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        sourceSize.width: Math.max(1, Math.min(ts.width * 1.1, 2560))
    }
    MultiEffect {
        anchors.fill: parent
        source: wall
        visible: wall.status === Image.Ready
        blurEnabled: true; blurMax: 48; blur: 0.6
        brightness: -0.12
        scale: 1.04                               // push the blur's soft edges off-screen
    }

    // ═════════════ THE BOX (primary monitor) ═════════════
    Item {
        id: box
        visible: ts.isPrimary
        width: ts.boxW; height: ts.boxH
        anchors.centerIn: parent

        Rectangle { anchors.fill: parent; radius: 10; color: ts.cBg; opacity: 0.88 }
        // 2 px gradient border like Hyprland's (sky -> sand -> mauve, 45 deg)
        Rectangle {
            id: borderGrad
            anchors.fill: parent
            radius: 10
            visible: false
            layer.enabled: true
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "#ebe8e5" }
                GradientStop { position: 0.5; color: "#ceb6b0" }
                GradientStop { position: 1.0; color: "#8b7e80" }
            }
        }
        Rectangle {
            id: ringMask
            anchors.fill: parent
            radius: 10
            color: "transparent"
            border.width: 2; border.color: "white"
            visible: false
            layer.enabled: true
        }
        MultiEffect {
            anchors.fill: parent
            source: borderGrad
            maskEnabled: true
            maskSource: ringMask
        }

        Column {
            id: term
            x: 18; y: 14
            width: parent.width - 36
            spacing: 0
            Repeater {
                model: ts.lines
                delegate: Text {
                    required property string modelData
                    width: term.width
                    height: ts.lineH
                    verticalAlignment: Text.AlignVCenter
                    text: modelData
                    textFormat: Text.StyledText
                    color: ts.cFg
                    font.family: ts.fam; font.pixelSize: ts.px
                    elide: Text.ElideRight
                }
            }
            // the live prompt
            Row {
                visible: !ts.sequencing && !ts.fading && !ts.st.unlocking
                height: ts.lineH
                Text {
                    id: promptText
                    anchors.verticalCenter: parent.verticalCenter
                    text: ts.promptHtml
                    textFormat: Text.StyledText
                    font.family: ts.fam; font.pixelSize: ts.px
                }
                Text {
                    id: dots
                    anchors.verticalCenter: parent.verticalCenter
                    // long passwords: show the newest bullets that fit, the cursor stays visible
                    readonly property int room: Math.max(1, Math.floor((term.width - promptText.width - capsTag.width - 3 * cw.width) / cw.width))
                    text: ts.bullets(Math.min(ts.st.pass.length, room))
                    color: ts.cFg
                    font.family: ts.fam; font.pixelSize: ts.px
                }
                Rectangle {
                    id: cursor
                    anchors.verticalCenter: parent.verticalCenter
                    width: cw.width; height: ts.px * 1.15
                    color: "#d8c3bc"
                    opacity: blink.on || ts.st.busy ? 0.9 : 0.0
                    Timer { id: blink; property bool on: true; interval: 530; repeat: true; running: true; onTriggered: on = !on }
                }
                Text {
                    id: capsTag
                    anchors.verticalCenter: parent.verticalCenter
                    text: ts.st.capsLock ? "  [CAPS]" : ""
                    color: ts.cSand
                    font.family: ts.fam; font.pixelSize: ts.px
                }
            }
        }
        TextMetrics { id: cw; font.family: ts.fam; font.pixelSize: ts.px; text: "M" }

        Text {
            anchors { right: parent.right; bottom: parent.bottom; rightMargin: 18; bottomMargin: 12 }
            visible: !ts.sequencing && !ts.fading
            text: ts.statusLine
            color: ts.cDim
            font.family: ts.fam; font.pixelSize: ts.px - 2
        }
    }

    // login: everything fades to black before the session takes over
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: ts.fading && ts.mode === "login" ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 450; easing.type: Easing.InOutQuad } }
    }

    // ═════════════ INPUT ═════════════
    Keys.onPressed: event => {
        ts.st.poke();
        if (ts.mode === "login" && event.key >= Qt.Key_F1 && event.key <= Qt.Key_F3 && !ts.st.unlocking) {
            ts.fnKey(event.key - Qt.Key_F1 + 1);
            event.accepted = true; return;
        }
        if (ts.sequencing && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Escape)) {
            ts.startFade();                       // skip the rest of the sequence
            event.accepted = true; return;
        }
        if (ts.st.busy || ts.st.unlocking || ts.fading) { event.accepted = true; return; }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (event.isAutoRepeat) { event.accepted = true; return; }
            ts.lastLen = ts.st.pass.length;
            if (ts.st.pass.length === 0) ts.push(ts.promptHtml);   // empty Enter: just a new prompt line
            else ts.st.submit();
        } else if (event.key === Qt.Key_Escape) {
            ts.st.pass = "";
        } else if (event.key === Qt.Key_Backspace) {
            if (event.modifiers & Qt.ControlModifier) ts.st.pass = "";
            else ts.st.pass = ts.st.pass.slice(0, -1);
        } else if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_U || event.key === Qt.Key_C)) {
            if (event.key === Qt.Key_C && ts.st.pass.length > 0) ts.push(ts.promptHtml + span(ts.cFg, ts.bullets(ts.st.pass.length)) + span(ts.cDim, "^C"));
            ts.st.pass = "";
        } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_L) {
            ts.lines = [];
        } else if (event.text !== "" && event.text.charCodeAt(0) >= 32 && !(event.modifiers & Qt.ControlModifier)) {
            ts.st.pass += event.text;
            ts.st.message = "";
        }
        event.accepted = true;
    }
    MouseArea { anchors.fill: parent; z: -1; onPressed: ts.forceActiveFocus() }
}
