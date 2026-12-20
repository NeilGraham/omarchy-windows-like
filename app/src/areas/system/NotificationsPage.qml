import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "SystemIcons.js" as SysIcons

// Notifications, as Windows 11 has them, for the Omarchy shell's own
// notification daemon: do not disturb (Omarchy's silencing toggle), the
// history it keeps (~/.local/state/omarchy/notifications/history.json, put
// back on screen by the shell), what it shows when a program crashes, and the
// keys that work the notifications.
SettingsPage {
    id: page
    pageId: "system/notifications"
    parentId: "system"
    title: qsTr("Notifications")
    description: qsTr("Alerts from apps and system, do not disturb")
    keywords: "notification alerts toasts banners dnd quiet"

    property bool dnd: false
    property bool dndKnown: false
    property bool dndBusy: false
    property bool crashCapture: true
    property bool crashBusy: false
    property var recent: []

    readonly property string stateDir: sys.home + "/.local/state/omarchy"

    function refresh() {
        sys.run(["omarchy-shell", "notifications", "isDnd"], (code, out) => {
            page.dndKnown = code === 0 && (out.trim() === "on" || out.trim() === "off")
            page.dnd = out.trim() === "on"
            page.dndBusy = false
        }, 5000)
        page.crashCapture = !sys.exists(stateDir + "/toggles/crash-capture-off")
        page.crashBusy = false
        readHistory()
    }

    // The newest few the shell kept, newest first.
    function readHistory() {
        let rows = []
        try {
            rows = JSON.parse(sys.readFile(stateDir + "/notifications/history.json") || "[]")
        } catch (e) {
            rows = []
        }
        page.recent = (Array.isArray(rows) ? rows : []).slice(0, 8).map(r => ({
            app: String(r.app || r.source || ""),
            summary: String(r.summary || ""),
            body: String(r.body || ""),
            when: Number(r.ts || 0)
        })).filter(r => r.summary !== "")
    }

    function ago(seconds) {
        const minutes = Math.floor((Date.now() / 1000 - seconds) / 60)
        if (minutes < 1)
            return qsTr("Just now")
        if (minutes < 60)
            return minutes === 1 ? qsTr("1 minute ago") : qsTr("%1 minutes ago").arg(minutes)
        const hours = Math.floor(minutes / 60)
        if (hours < 24)
            return hours === 1 ? qsTr("1 hour ago") : qsTr("%1 hours ago").arg(hours)
        return new Date(seconds * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat)
    }

    function setDnd(on) {
        if (on === page.dnd || page.dndBusy)
            return
        page.dndBusy = true
        // Omarchy's toggle, so the bar's indicator follows too.
        sys.run(["omarchy-toggle-notification-silencing"], () => refresh(), 8000)
    }

    function setCrashCapture(on) {
        if (on === page.crashCapture || page.crashBusy)
            return
        page.crashBusy = true
        sys.run(["omarchy-toggle-crash-capture"], () => refresh(), 15000)
    }

    onShownChanged: if (shown) refresh()

    // The shell may change it behind our back (Super + Ctrl + Alt + ,).
    Timer {
        interval: 3000
        repeat: true
        running: page.shown
        onTriggered: page.refresh()
    }

    InfoBar {
        visible: page.shown && !sys.dryRun && !page.dndKnown
        severity: "warning"
        text: qsTr("The Omarchy shell isn't answering, so notifications can't be changed now.")
    }

    SwitchCard {
        iconPath: page.dnd ? SysIcons.bellOff : SysIcons.notifications
        iconDuo: page.dnd ? "" : SysIcons.notificationsDuo
        title: qsTr("Do not disturb")
        description: qsTr("Notifications go straight to the history instead of showing. Urgent ones still show.")
        keywords: "dnd silence quiet focus mute notifications super ctrl alt comma"
        enabled: page.dndKnown
        isOn: page.dnd
        busy: page.dndBusy
        onSwitched: on => page.setDnd(on)
    }

    SectionHeader { text: qsTr("Notifications on screen") }

    SettingsCard {
        iconPath: SysIcons.history
        title: qsTr("Notification history")
        description: qsTr("Show the last few notifications again (Super + Shift + Alt + ,)")
        keywords: "history missed recent notifications center"
        Button {
            text: qsTr("Show")
            enabled: page.dndKnown
            onClicked: sys.run(["omarchy-shell", "notifications", "showHistory"])
        }
    }

    SettingsCard {
        iconPath: SysIcons.dismiss
        title: qsTr("Dismiss all notifications")
        description: qsTr("Clear every notification on screen (Super + Shift + ,)")
        keywords: "clear dismiss close notifications"
        Button {
            text: qsTr("Dismiss all")
            enabled: page.dndKnown
            onClicked: sys.run(["omarchy-shell", "notifications", "dismissAll"])
        }
    }

    SwitchCard {
        iconPath: SysIcons.crash
        title: qsTr("Tell me when a program crashes")
        description: qsTr("A notification for each crash, with a way to find out why")
        keywords: "crash capture core dump segfault notification diagnose"
        isOn: page.crashCapture
        busy: page.crashBusy
        onSwitched: on => page.setCrashCapture(on)
    }

    ExpanderCard {
        iconPath: SysIcons.keyboard
        title: qsTr("Keyboard shortcuts")
        description: qsTr("Work the notifications without the mouse")
        keywords: "keys shortcuts keyboard notifications"

        Repeater {
            model: [
                [qsTr("Super + ,"), qsTr("Dismiss, open or focus the newest notification")],
                [qsTr("Super + Alt + ,"), qsTr("Dismiss the newest notification")],
                [qsTr("Super + Shift + ,"), qsTr("Dismiss all notifications")],
                [qsTr("Super + Ctrl + ,"), qsTr("Control notifications with the keyboard")],
                [qsTr("Super + Shift + Alt + ,"), qsTr("Show notification history")],
                [qsTr("Super + Ctrl + Alt + ,"), qsTr("Turn do not disturb on or off")]
            ]
            RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Layout.leftMargin: 38
                spacing: 16
                Label { text: parent.modelData[0]; Layout.preferredWidth: 200; font.weight: Font.DemiBold }
                Label { text: parent.modelData[1]; Layout.fillWidth: true; opacity: 0.75; wrapMode: Text.WordWrap }
            }
        }
    }

    SectionHeader {
        visible: page.recent.length > 0
        text: qsTr("Recent notifications")
    }

    Repeater {
        model: page.recent
        SettingsCard {
            required property var modelData
            searchable: false
            title: modelData.summary
            description: [modelData.app, modelData.when > 0 ? page.ago(modelData.when) : ""].filter(s => s !== "").join(" · ")
            iconPath: SysIcons.notifications
        }
    }
}
