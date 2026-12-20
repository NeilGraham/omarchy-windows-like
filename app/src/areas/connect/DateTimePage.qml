import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "ConnectIcons.js" as ConnectIcons
import "ConnectUtil.js" as Util

// Time & language > Date & time, as on Windows 11: the time now, setting it
// automatically (network time: timedatectl set-ntp), the time zone (as
// Omarchy's menu sets it: sudo timedatectl set-timezone, which Omarchy lets
// through without a password), setting the clock by hand, syncing now
// (omarchy update time), and the taskbar clock's format (omarchy bar set
// omarchy.clock format).
SettingsPage {
    id: page
    pageId: "time/datetime"
    parentId: "time"
    title: qsTr("Date & time")
    description: qsTr("Time zone, setting the clock automatically, the taskbar clock")
    keywords: "date time clock timezone time zone ntp network time sync automatic manual 24 hour 12 hour seconds taskbar clock"

    onShownChanged: if (shown) { clock.refresh(); clock.loadLists() }

    TimeState { id: clock }
    Timer {
        interval: 1000
        repeat: true
        running: page.shown
        onTriggered: clock.now = new Date()
    }
    TimeZoneDialog {
        id: zoneDialog
        onChosen: zone => clock.setZone(zone)
    }

    // The time, big, with the time zone and region beside it.
    RowLayout {
        Layout.fillWidth: true
        Layout.bottomMargin: 16
        spacing: 24
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0
            Label {
                text: clock.now.toLocaleTimeString(Qt.locale(), Locale.ShortFormat)
                font.pixelSize: 40
                font.weight: Font.DemiBold
            }
            Label {
                text: clock.now.toLocaleDateString(Qt.locale(), Locale.LongFormat)
                opacity: 0.7
            }
        }
        HeroTile {
            iconPath: ConnectIcons.globe
            title: qsTr("Time zone")
            subtitle: clock.zoneText
            clickable: true
            onClicked: zoneDialog.ask(clock.zone)
        }
        HeroTile {
            iconPath: ConnectIcons.region
            title: qsTr("Region")
            subtitle: clock.region === "default" ? qsTr("Follows the language")
                    : clock.regionRow ? clock.regionRow.name : ""
            clickable: true
            onClicked: page.navigate("time/language")
        }
    }

    InfoBar {
        visible: clock.error !== ""
        severity: "error"
        text: clock.error
        closable: true
        onClosed: clock.error = ""
    }

    SwitchCard {
        iconPath: ConnectIcons.sync
        title: qsTr("Set time automatically")
        description: clock.ntp ? (clock.synced ? qsTr("In time with %1").arg(clock.server || qsTr("the network")) : qsTr("Waiting to sync"))
                               : qsTr("Off: the clock keeps the time it's set to")
        searchDescription: qsTr("Keep the clock right with network time")
        keywords: "ntp network time automatic sync timesyncd"
        enabled: clock.canNtp
        isOn: clock.ntp
        busy: clock.busy
        onSwitched: value => clock.setNtp(value)
    }
    SettingsCard {
        iconPath: ConnectIcons.globe
        iconDuo: ConnectIcons.globeDuo
        title: qsTr("Time zone")
        keywords: "time zone timezone city region utc offset"
        Button {
            text: clock.zoneText !== "" ? clock.zoneText : qsTr("Choose")
            Material.roundedScale: theme.radius
            enabled: !clock.busy
            onClicked: zoneDialog.ask(clock.zone)
        }
    }
    SettingsCard {
        iconPath: ConnectIcons.calendar
        title: qsTr("Set the date and time manually")
        description: clock.ntp ? qsTr("Turn off setting the time automatically first") : ""
        searchDescription: qsTr("Change the clock by hand")
        keywords: "set date time manually change clock"
        Button {
            text: qsTr("Change")
            Material.roundedScale: theme.radius
            enabled: !clock.ntp && !clock.busy
            onClicked: timeDialog.edit()
        }
    }

    SectionHeader { text: qsTr("Additional settings") }
    SettingsCard {
        iconPath: ConnectIcons.sync
        title: qsTr("Sync now")
        description: clock.server !== "" ? qsTr("Time server: %1").arg(clock.server) : ""
        searchDescription: qsTr("Sync the clock with the time server")
        keywords: "sync time now server ntp"
        enabled: clock.ntp
        Button {
            text: qsTr("Sync now")
            Material.roundedScale: theme.radius
            enabled: clock.ntp && !clock.busy
            onClicked: clock.syncNow()
        }
    }

    SectionHeader {
        visible: clock.hasClock
        text: qsTr("Taskbar clock")
    }
    ChoiceCard {
        visible: clock.hasClock
        iconPath: ConnectIcons.clock
        iconDuo: ConnectIcons.clockDuo
        title: qsTr("Time format")
        description: qsTr("How the clock beside the system tray shows the time")
        keywords: "24 hour 12 hour am pm clock format military"
        options: [{ value: false, label: qsTr("12-hour (1:30 PM)") }, { value: true, label: qsTr("24-hour (13:30)") }]
        value: Util.is24Hour(clock.clockFormat)
        onActivated: v => clock.setClock(f => Util.with24Hour(f, v))
    }
    SwitchCard {
        visible: clock.hasClock
        iconPath: ConnectIcons.clock
        title: qsTr("Show seconds in the taskbar clock")
        keywords: "seconds clock taskbar"
        isOn: Util.hasSeconds(clock.clockFormat)
        onSwitched: value => clock.setClock(f => Util.withSeconds(f, value))
    }

    Dialog {
        id: timeDialog
        function edit() {
            const now = new Date()
            dateField.text = Qt.formatDate(now, "yyyy-MM-dd")
            timeField.text = Qt.formatTime(now, "HH:mm")
            open()
        }
        readonly property bool valid: /^\d{4}-\d{2}-\d{2}$/.test(dateField.text.trim()) && /^\d{1,2}:\d{2}$/.test(timeField.text.trim())
        title: qsTr("Change date and time")
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        background: Rectangle {
            color: theme.card
            radius: Math.max(8, theme.radius)
            border.color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.12)
        }
        width: Math.min(400, parent ? parent.width - 32 : 400)
        GridLayout {
            width: parent.width
            columns: 2
            columnSpacing: 12
            Label { text: qsTr("Date") }
            TextField { id: dateField; Layout.fillWidth: true; placeholderText: "2026-12-31"; inputMask: "9999-99-99" }
            Label { text: qsTr("Time") }
            TextField { id: timeField; Layout.fillWidth: true; placeholderText: "13:30"; inputMask: "99:99" }
        }
        footer: DialogButtonBox {
            Button {
                text: qsTr("Change")
                highlighted: true
                enabled: timeDialog.valid
                onClicked: {
                    clock.setTime(dateField.text.trim() + " " + timeField.text.trim() + ":00")
                    timeDialog.close()
                }
            }
            Button {
                text: qsTr("Cancel")
                DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
            }
        }
    }
}
