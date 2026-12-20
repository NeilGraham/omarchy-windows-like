import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "ConnectIcons.js" as ConnectIcons

// Time & language, as on Windows 11: the time now, the time zone and the
// language at the top, then Date & time, Language & region and Typing.
SettingsPage {
    id: page
    pageId: "time"
    title: qsTr("Time & language")
    description: qsTr("Date and time, language, region, typing")
    keywords: "time date clock timezone language region format keyboard typing"

    onShownChanged: if (shown) { clock.refresh(); clock.loadLists() }

    TimeState { id: clock }
    Timer {
        interval: 1000
        repeat: true
        running: page.shown
        onTriggered: clock.now = new Date()
    }

    PageHero {
        pictureWidth: 96
        pictureHeight: 96
        picture: ClockFace { anchors.fill: parent; time: clock.now }
        title: clock.now.toLocaleTimeString(Qt.locale(), Locale.ShortFormat)
        subtitle: clock.now.toLocaleDateString(Qt.locale(), Locale.LongFormat)
        tiles: [
            HeroTile {
                iconPath: ConnectIcons.globe
                title: qsTr("Time zone")
                subtitle: clock.zoneText
                clickable: true
                onClicked: page.navigate("time/datetime")
            },
            HeroTile {
                iconPath: ConnectIcons.language
                title: qsTr("Language")
                subtitle: clock.languageRow ? clock.languageRow.native : ""
                clickable: true
                onClicked: page.navigate("time/language")
            }
        ]
    }

    LinkCard {
        iconPath: ConnectIcons.calendarClock
        iconDuo: ConnectIcons.calendarClockDuo
        title: qsTr("Date & time")
        description: qsTr("Time zone, setting the clock automatically, the taskbar clock")
        keywords: "date time clock timezone ntp sync 24 hour"
        onClicked: page.navigate("time/datetime")
    }
    LinkCard {
        iconPath: ConnectIcons.language
        iconDuo: ConnectIcons.languageDuo
        title: qsTr("Language & region")
        description: qsTr("Omarchy's language, and how dates, times and numbers are written")
        keywords: "language region format locale display language"
        onClicked: page.navigate("time/language")
    }
    LinkCard {
        iconPath: ConnectIcons.typing
        title: qsTr("Typing")
        description: qsTr("Keyboard layouts, input methods, the compose key")
        keywords: "typing keyboard layout input method compose"
        onClicked: page.navigate("time/typing")
    }
}
