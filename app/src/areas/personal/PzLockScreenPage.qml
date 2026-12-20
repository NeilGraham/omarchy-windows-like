import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Personalization > Lock screen. Omarchy's lock screen is the shell's own,
// drawn over your background in the theme's colors; before it, after a
// while idle, comes the screensaver: Omarchy's logo (or your own text or
// picture, as ASCII art) drawn across every display. Whether the screensaver
// shows is `omarchy toggle screensaver`, what it draws is
// `omarchy branding screensaver`, and how long the computer waits for each is
// the shell's idle settings (System > Power).
SettingsPage {
    id: page
    pageId: "personalization/lockscreen"
    parentId: "personalization"
    title: qsTr("Lock screen")
    description: qsTr("Screensaver, its text or picture, when the screen locks")
    keywords: "lock screen screensaver idle branding logo ascii"

    property bool saverOn: true
    property bool saverBusy: false
    property string saverText: ""
    property var idle: ({ screensaver: 150, lock: 300 })
    property string busy: ""

    function refresh() {
        page.idle = personal.idle()
        page.saverText = sys.readFile(sys.home + "/.config/omarchy/branding/screensaver.txt")
        lockPicture.reload()
        // The flag records the screensaver being off.
        sys.run(["omarchy", "toggle", "enabled", "screensaver-off"], code => page.saverOn = code !== 0)
    }
    onShownChanged: if (shown) refresh()

    // 150 -> "2.5 minutes", as a sentence would say it.
    function duration(seconds) {
        if (seconds <= 0)
            return qsTr("never")
        if (seconds < 60)
            return seconds === 1 ? qsTr("1 second") : qsTr("%1 seconds").arg(seconds)
        const minutes = Math.round(seconds / 6) / 10
        return minutes === 1 ? qsTr("1 minute") : qsTr("%1 minutes").arg(minutes)
    }

    function setSaver(on) {
        if (on === page.saverOn)
            return
        page.saverBusy = true
        // It only toggles, so it's run when the state is to change.
        sys.run(["omarchy", "toggle", "screensaver"], () => {
            page.saverBusy = false
            page.refresh()
        })
    }
    // Branding opens an editor or a file picker and waits for it, then shows
    // the screensaver with the result.
    function brand(what) {
        page.busy = what
        sys.run(["omarchy", "branding", "screensaver", what], () => {
            page.busy = ""
            page.refresh()
        }, 0)
    }

    ConfirmDialog { id: confirm }

    // The lock screen, drawn: the background with the time over it.
    Item {
        Layout.preferredWidth: 320
        Layout.preferredHeight: 218
        Layout.bottomMargin: 16
        DesktopPicture {
            id: lockPicture
            anchors.fill: parent
            windows: false
        }
        Column {
            x: 0
            y: parent.height * 0.16
            width: parent.width
            spacing: 2
            Label {
                id: clock
                anchors.horizontalCenter: parent.horizontalCenter
                text: Qt.formatTime(new Date(), Qt.locale().timeFormat(Locale.ShortFormat).replace(/:ss|.ss/, ""))
                font.pixelSize: 38
                font.weight: Font.DemiBold
                color: "white"
                style: Text.Raised
                styleColor: Qt.rgba(0, 0, 0, 0.4)
            }
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Qt.formatDate(new Date(), "dddd, MMMM d")
                font.pixelSize: 11
                color: "white"
                style: Text.Raised
                styleColor: Qt.rgba(0, 0, 0, 0.4)
            }
            Item { width: 1; height: 18 }
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 110
                height: 18
                radius: 9
                color: Qt.rgba(0, 0, 0, 0.35)
                border.color: Qt.rgba(1, 1, 1, 0.35)
                Row {
                    anchors.centerIn: parent
                    spacing: 5
                    Repeater {
                        model: 6
                        Rectangle { width: 4; height: 4; radius: 2; color: "white"; opacity: 0.8 }
                    }
                }
            }
        }
        Timer {
            interval: 30000
            running: page.shown
            repeat: true
            onTriggered: clock.text = Qt.formatTime(new Date(), Qt.locale().timeFormat(Locale.ShortFormat).replace(/:ss|.ss/, ""))
        }
    }

    SwitchCard {
        iconPath: PIcons.screensaver
        iconDuo: PIcons.screensaverDuo
        title: qsTr("Screensaver")
        description: qsTr("After %1 idle, Omarchy's screensaver draws across every display until you move the mouse or press a key.").arg(page.duration(page.idle.screensaver))
        searchDescription: qsTr("Show the screensaver when the computer is idle")
        keywords: "screen saver idle animation"
        isOn: page.saverOn
        busy: page.saverBusy
        onSwitched: value => page.setSaver(value)
    }

    PzExpanderCard {
        iconPath: PIcons.text
        title: qsTr("Screensaver text")
        description: qsTr("What the screensaver draws: Omarchy's logo, your own text, or a picture turned into text")
        keywords: "branding logo ascii art screensaver text picture image"
        expanded: true

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 150
            radius: Math.min(6, theme.radius)
            color: Qt.darker(theme.window, 1.3)
            Text {
                anchors.fill: parent
                anchors.margins: 12
                text: page.saverText !== "" ? page.saverText : qsTr("(Omarchy's logo)")
                color: theme.accent
                font.family: "monospace"
                font.pixelSize: 14
                fontSizeMode: Text.Fit
                minimumPixelSize: 3
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.PlainText
            }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Button {
                text: qsTr("Edit text")
                enabled: page.busy === ""
                onClicked: page.brand("text")
            }
            Button {
                text: qsTr("Use a picture")
                enabled: page.busy === ""
                onClicked: page.brand("image")
            }
            Button {
                text: qsTr("Reset to Omarchy's logo")
                enabled: page.busy === ""
                onClicked: confirm.ask({
                    title: qsTr("Reset the screensaver?"),
                    text: qsTr("Your screensaver text is replaced with Omarchy's logo."),
                    confirmText: qsTr("Reset"),
                    accepted: () => page.brand("reset")
                })
            }
            BusyIndicator {
                visible: page.busy !== ""
                running: visible
                implicitWidth: 22
                implicitHeight: 22
            }
            Item { Layout.fillWidth: true }
            Button {
                text: qsTr("Preview")
                flat: true
                onClicked: sys.launch(["omarchy", "launch", "screensaver", "force"])
            }
        }
        Label {
            Layout.fillWidth: true
            text: qsTr("A picture should be a PNG or SVG with a plain background. After a change, the screensaver shows it until you move the mouse.")
            opacity: 0.65
            font.pixelSize: 12
            wrapMode: Text.WordWrap
        }
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        iconPath: PIcons.timer
        title: qsTr("Screen timeout")
        description: qsTr("Screensaver after %1, lock after %2").arg(page.duration(page.idle.screensaver)).arg(page.duration(page.idle.lock))
        searchDescription: qsTr("When the screensaver starts and the screen locks")
        keywords: "idle timeout lock after sleep"
        onClicked: page.navigate("system/power")
    }
    LinkCard {
        searchable: false
        iconPath: PIcons.background
        iconDuo: PIcons.backgroundDuo
        title: qsTr("Background")
        description: qsTr("The picture behind the lock screen")
        onClicked: page.navigate("personalization/background")
    }
}
