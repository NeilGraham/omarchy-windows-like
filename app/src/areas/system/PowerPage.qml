import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "SystemIcons.js" as SysIcons

// Power (& battery, on a laptop), as Windows 11 lays it out, with what
// Omarchy really has behind each card:
// - Screen and sleep: the Omarchy shell's idle timeouts, idle.screensaver and
//   idle.lock in ~/.config/omarchy/shell.json (systemConfig); locking turns
//   the screen off. Omarchy doesn't put the PC to sleep when idle.
// - Stay awake: omarchy-toggle-idle (Super + Ctrl + I).
// - Power mode: power-profiles-daemon through omarchy-powerprofiles-set,
//   remembered for plugged in and on battery.
// - Sleep: Suspend in the system menu (omarchy-toggle-suspend), hibernation
//   (omarchy-hibernation-available, set up in a terminal).
// - Battery: omarchy-battery-status --shell; the charge limit through
//   omarchy-battery-limit.
SettingsPage {
    id: page
    pageId: "system/power"
    parentId: "system"
    title: sys.laptop ? qsTr("Power & battery") : qsTr("Power")
    description: qsTr("Screen and sleep, power mode, battery")
    keywords: "power battery sleep idle lock screensaver energy profile performance suspend hibernate"

    property var idle: ({ screensaver: 150, lock: 300 })
    property string idleError: ""
    property bool stayAwake: false
    property bool stayAwakeBusy: false
    property var profiles: []
    property string activeProfile: ""
    property bool unplugged: false
    property var saved: ({ ac: "", battery: "" })
    property string profileBusy: ""
    property bool suspendShown: true
    property bool sleepDisabled: false
    property bool suspendBusy: false
    property bool hibernation: false
    property var battery: ({})
    property bool limitBusy: false

    readonly property bool laptop: sys.laptop
    readonly property string stateDir: sys.home + "/.local/state/omarchy"
    readonly property bool hasBattery: battery.percentage !== undefined

    function refresh() {
        page.idle = systemConfig.idle()
        page.stayAwake = sys.exists(stateDir + "/indicators/stay-awake")
        page.stayAwakeBusy = false
        page.suspendShown = !sys.exists(stateDir + "/toggles/suspend-off")
        page.sleepDisabled = sys.exists("/etc/systemd/sleep.conf.d/omarchy-sleep-disabled.conf")
        page.suspendBusy = false
        page.saved = {
            ac: sys.readFile(stateDir + "/powerprofiles/ac").trim(),
            battery: sys.readFile(stateDir + "/powerprofiles/battery").trim()
        }
        // "power-saver\t0" … with the active one marked 1.
        sys.run(["omarchy-powerprofiles-list", "--active-state"], (code, out) => {
            const rows = code === 0 ? out.trim().split("\n").filter(l => l !== "").map(l => l.split("\t")) : []
            page.profiles = rows.map(r => r[0])
            const active = rows.find(r => r[1] === "1")
            page.activeProfile = active ? active[0] : ""
            page.profileBusy = ""
        })
        sys.run(["busctl", "get-property", "org.freedesktop.UPower", "/org/freedesktop/UPower", "org.freedesktop.UPower", "OnBattery"],
                (code, out) => page.unplugged = code === 0 && out.trim() === "b true")
        sys.run(["omarchy-hibernation-available"], code => page.hibernation = code === 0)
        if (page.laptop)
            readBattery()
    }

    function readBattery() {
        sys.run(["omarchy-battery-status", "--shell"], (code, out) => {
            const values = {}
            for (const line of out.split("\n")) {
                const tab = line.indexOf("\t")
                if (tab > 0)
                    values[line.slice(0, tab)] = line.slice(tab + 1)
            }
            page.battery = code === 0 ? values : {}
            page.limitBusy = false
        })
    }

    onShownChanged: if (shown) refresh()

    // The battery and the power source change by themselves.
    Timer {
        interval: 10000
        repeat: true
        running: page.shown && page.laptop
        onTriggered: page.refresh()
    }

    // ---------- What each choice means ----------

    function durations(current) {
        const values = [60, 120, 180, 300, 600, 900, 1200, 1800, 2700, 3600, 7200, 10800, 18000]
        if (current > 0 && !values.includes(current))
            values.push(current)
        values.sort((a, b) => a - b)
        return values.map(v => ({ value: v, label: page.duration(v) })).concat([{ value: 0, label: qsTr("Never") }])
    }

    function duration(seconds) {
        if (seconds % 3600 === 0)
            return seconds === 3600 ? qsTr("1 hour") : qsTr("%1 hours").arg(seconds / 3600)
        if (seconds % 30 === 0)
            return seconds === 60 ? qsTr("1 minute") : qsTr("%1 minutes").arg(Number(seconds / 60).toLocaleString(Qt.locale(), "f", seconds % 60 === 0 ? 0 : 1))
        return qsTr("%1 seconds").arg(seconds)
    }

    function profileName(profile) {
        return { "power-saver": qsTr("Best power efficiency"), "balanced": qsTr("Balanced"),
                 "performance": qsTr("Best performance") }[profile] || profile
    }

    // What omarchy-powerprofiles-set falls back to when nothing is saved.
    function savedProfile(source) {
        const saved = page.saved[source]
        if (saved !== "" && page.profiles.includes(saved))
            return saved
        return source === "ac" && page.profiles.includes("performance") ? "performance" : "balanced"
    }

    function setIdle(key, seconds) {
        page.idleError = systemConfig.setIdle(key, seconds)
        // A screensaver turned back on needs Omarchy's off switch off too.
        if (key === "screensaver" && seconds > 0 && sys.exists(stateDir + "/toggles/screensaver-off"))
            sys.run(["omarchy-toggle", "screensaver-off", "off"])
        page.idle = systemConfig.idle()
    }

    // The source the PC is on now changes the mode at once; the other one is
    // only remembered, where Omarchy keeps it, for when it switches.
    function setProfile(source, profile) {
        const now = page.unplugged ? "battery" : "ac"
        page.profileBusy = source
        if (source === now || !page.laptop) {
            sys.run(["omarchy-powerprofiles-set", page.laptop ? source : "ac", profile], () => page.refresh())
        } else {
            sys.writeFile(stateDir + "/powerprofiles/" + source, profile + "\n")
            page.refresh()
        }
    }

    // ---------- The battery ----------

    PageHero {
        visible: page.laptop && page.hasBattery
        pictureWidth: 120
        pictureHeight: 72
        picture: Item {
            anchors.fill: parent
            readonly property real level: Math.max(0, Math.min(100, parseInt(page.battery.percentage) || 0)) / 100
            readonly property color fg: theme.foreground
            readonly property color fill: level <= 0.15 ? theme.danger : theme.accent
            Rectangle {
                id: shell
                x: 4
                y: 10
                width: parent.width - 18
                height: parent.height - 20
                radius: Math.min(8, theme.radius + 3)
                color: "transparent"
                border.width: 3
                border.color: Qt.rgba(parent.fg.r, parent.fg.g, parent.fg.b, 0.6)
                Rectangle {
                    x: 6
                    y: 6
                    height: parent.height - 12
                    width: Math.max(4, (parent.width - 12) * parent.parent.level)
                    radius: Math.max(2, parent.radius - 4)
                    color: parent.parent.fill
                }
                Icon {
                    anchors.centerIn: parent
                    visible: page.battery.state === "charging"
                    path: "M13 3L6 13h5l-1 8 7-10h-5z"
                    fill: theme.window
                    color: theme.window
                    size: 26
                }
            }
            Rectangle {
                anchors.left: shell.right
                anchors.leftMargin: 2
                anchors.verticalCenter: shell.verticalCenter
                width: 6
                height: shell.height * 0.36
                radius: 2
                color: Qt.rgba(parent.fg.r, parent.fg.g, parent.fg.b, 0.6)
            }
        }
        title: page.battery.percentage || ""
        subtitle: {
            const s = page.battery.state
            const time = page.battery.time || ""
            if (s === "charging")
                return time !== "" ? qsTr("Charging, %1 until full").arg(time) : qsTr("Charging")
            if (s === "holding")
                return qsTr("Plugged in, held at the charge limit")
            if (s === "fully-charged")
                return qsTr("Fully charged")
            if (s === "discharging")
                return time !== "" ? qsTr("%1 left").arg(time) : qsTr("On battery")
            return page.unplugged ? qsTr("On battery") : qsTr("Plugged in")
        }
        detail: page.battery.rate && page.battery.rate !== "0W" ? qsTr("Using %1").arg(page.battery.rate) : ""
    }

    // ---------- Power ----------

    SectionHeader { text: qsTr("Power") }

    InfoBar {
        visible: page.idleError !== ""
        severity: "error"
        title: qsTr("That didn't work")
        text: page.idleError
        closable: true
        onClosed: page.idleError = ""
    }

    ExpanderCard {
        iconPath: SysIcons.screenOff
        title: qsTr("Screen and sleep")
        description: qsTr("When the screensaver starts and the screen locks and turns off")
        keywords: "screen timeout idle lock turn off display screensaver sleep after minutes"
        expanded: true

        ChoiceCardRow {
            iconPath: SysIcons.screensaver
            title: qsTr("Start the screensaver after")
            options: page.durations(page.idle.screensaver)
            value: page.idle.screensaver
            onActivated: v => page.setIdle("screensaver", v)
        }
        ChoiceCardRow {
            iconPath: SysIcons.lock
            title: qsTr("Lock and turn off my screen after")
            options: page.durations(page.idle.lock)
            value: page.idle.lock
            onActivated: v => page.setIdle("lock", v)
        }
    }

    SwitchCard {
        iconPath: SysIcons.awake
        iconDuo: SysIcons.awakeDuo
        title: qsTr("Stay awake")
        description: qsTr("No screensaver and no locking while it's on, for a presentation or a long download (Super + Ctrl + I)")
        keywords: "caffeine keep awake inhibit idle presentation stay on"
        isOn: page.stayAwake
        busy: page.stayAwakeBusy
        onSwitched: on => {
            page.stayAwakeBusy = true
            sys.run(["omarchy-toggle-idle", on ? "stay-awake" : "allow-idle"], () => page.refresh())
        }
    }

    ChoiceCard {
        visible: page.profiles.length > 0 && !page.laptop
        iconPath: SysIcons.powerMode
        title: qsTr("Power mode")
        description: qsTr("Optimize your device based on power use and performance")
        keywords: "power mode profile performance balanced saver efficiency"
        options: page.profiles.map(p => ({ value: p, label: page.profileName(p) }))
        value: page.activeProfile
        busy: page.profileBusy !== ""
        comboWidth: 220
        onActivated: v => page.setProfile("ac", v)
    }

    ExpanderCard {
        visible: page.profiles.length > 0 && page.laptop
        searchable: false
        iconPath: SysIcons.powerMode
        title: qsTr("Power mode")
        description: page.activeProfile !== "" ? qsTr("Now: %1").arg(page.profileName(page.activeProfile)) : ""
        expanded: true

        ChoiceCardRow {
            iconPath: SysIcons.plug
            title: qsTr("When plugged in")
            options: page.profiles.map(p => ({ value: p, label: page.profileName(p) }))
            value: page.savedProfile("ac")
            onActivated: v => page.setProfile("ac", v)
        }
        ChoiceCardRow {
            iconPath: SysIcons.battery
            title: qsTr("On battery")
            options: page.profiles.map(p => ({ value: p, label: page.profileName(p) }))
            value: page.savedProfile("battery")
            onActivated: v => page.setProfile("battery", v)
        }
    }

    // ---------- Battery ----------

    SectionHeader {
        visible: page.laptop && page.hasBattery
        text: qsTr("Battery")
    }

    SettingsCard {
        visible: page.laptop && page.hasBattery && page.battery.health !== undefined
        searchable: page.laptop
        iconPath: SysIcons.health
        title: qsTr("Battery health")
        description: [page.battery.health ? qsTr("%1 of its original capacity").arg(page.battery.health) : "",
                      page.battery.cycles ? qsTr("Charge cycles: %1").arg(page.battery.cycles) : "",
                      page.battery.size ? qsTr("Holds %1").arg(page.battery.size) : ""].filter(s => s !== "").join(" · ")
        searchDescription: qsTr("How much charge the battery still holds")
        keywords: "battery health wear capacity cycles"
    }

    SwitchCard {
        visible: page.laptop && page.battery.limit_supported === "1"
        searchable: page.laptop
        iconPath: SysIcons.chargeLimit
        title: qsTr("Charge limit")
        description: page.battery.limit_end ? qsTr("Stop charging at %1% to make the battery last longer").arg(page.battery.limit_end)
                                            : qsTr("Stop charging early to make the battery last longer")
        searchDescription: qsTr("Stop charging early to make the battery last longer")
        keywords: "battery charge limit threshold 80 percent conservation longevity"
        isOn: page.battery.limit_state === "on"
        busy: page.limitBusy
        onSwitched: on => {
            page.limitBusy = true
            sys.run(["omarchy-battery-limit", on ? "on" : "off"], () => page.readBattery())
        }
    }

    SettingsCard {
        visible: page.laptop && page.battery.limit_supported === "1" && page.battery.limit_state !== "off"
        searchable: false
        iconPath: SysIcons.battery
        iconDuo: SysIcons.batteryDuo
        title: qsTr("Charge to full once")
        description: page.battery.limit_state === "once" ? qsTr("Charging to 100%, then the limit comes back by itself")
                                                         : qsTr("For a long day away from a charger; the limit comes back by itself")
        Button {
            text: qsTr("Charge to full")
            enabled: page.battery.limit_state === "on" && !page.limitBusy
            onClicked: {
                page.limitBusy = true
                sys.run(["omarchy-battery-limit", "once"], () => page.readBattery())
            }
        }
    }

    // ---------- Sleep ----------

    SectionHeader { text: qsTr("Sleep") }

    SwitchCard {
        iconPath: SysIcons.sleep
        iconDuo: SysIcons.sleepDuo
        title: qsTr("Show Suspend in the power menu")
        description: page.sleepDisabled ? qsTr("Sleep is turned off on this PC, so Suspend can't be offered")
                                        : qsTr("Suspend keeps your work in memory and uses a little power")
        searchDescription: qsTr("Suspend keeps your work in memory and uses a little power")
        keywords: "suspend sleep standby menu"
        enabled: !page.sleepDisabled
        isOn: page.suspendShown && !page.sleepDisabled
        busy: page.suspendBusy
        onSwitched: on => {
            page.suspendBusy = true
            sys.run(["omarchy-toggle-suspend"], () => page.refresh())
        }
    }

    SettingsCard {
        iconPath: SysIcons.hibernate
        title: qsTr("Hibernate")
        description: page.hibernation ? qsTr("Set up: your work is saved to the disk and the PC turns off, using no power")
                                      : qsTr("Not set up. Hibernating saves your work to the disk and turns the PC off, using no power.")
        searchDescription: qsTr("Save your work to the disk and turn the PC off")
        keywords: "hibernate hibernation swap resume"
        Button {
            text: page.hibernation ? qsTr("Remove") : qsTr("Set up")
            onClicked: confirm.ask(page.hibernation ? {
                title: qsTr("Remove hibernation?"),
                text: qsTr("The swap space hibernation uses and its boot settings are removed. This runs in a terminal and asks for your password."),
                confirmText: qsTr("Remove"),
                accepted: () => sys.terminal(["omarchy-hibernation-remove"], () => page.refresh())
            } : {
                title: qsTr("Set up hibernation?"),
                text: qsTr("Omarchy makes swap space as big as your memory on the system drive and changes how the PC starts. This runs in a terminal and asks for your password."),
                confirmText: qsTr("Set up"),
                accepted: () => sys.terminal(["omarchy-hibernation-setup"], () => page.refresh())
            })
        }
    }

    LinkCard {
        external: true
        visible: page.laptop
        searchable: page.laptop
        iconPath: SysIcons.power
        title: qsTr("Battery and power use")
        description: qsTr("Omarchy's power panel, with usage history (Super + Ctrl + P)")
        keywords: "battery usage history power panel"
        onClicked: sys.run(["omarchy-shell", "shell", "toggle", "omarchy.power"])
    }

    ConfirmDialog { id: confirm }

    // A drop-down inside an expander, as a row of its own.
    component ChoiceCardRow: RowLayout {
        id: choiceRow
        property string iconPath
        property string title
        property var options: []
        property var value
        signal activated(var value)
        Layout.fillWidth: true
        Layout.leftMargin: 38
        spacing: 16
        Icon { path: choiceRow.iconPath; color: theme.accent; size: 18 }
        Label { Layout.fillWidth: true; text: choiceRow.title; wrapMode: Text.WordWrap }
        AppComboBox {
            Layout.preferredWidth: 220
            model: choiceRow.options
            textRole: "label"
            valueRole: "value"
            currentIndex: choiceRow.options.findIndex(o => o.value === choiceRow.value)
            onActivated: {
                const v = currentValue
                currentIndex = Qt.binding(() => choiceRow.options.findIndex(o => o.value === choiceRow.value))
                if (v !== choiceRow.value)
                    choiceRow.activated(v)
            }
        }
    }
}
