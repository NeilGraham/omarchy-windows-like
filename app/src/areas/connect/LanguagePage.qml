import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "ConnectIcons.js" as ConnectIcons

// Time & language > Language & region, as on Windows 11: the language
// Omarchy and its apps speak (omarchy language <code>), and how dates,
// times and numbers are written (omarchy region formats <code>, or following
// the language). Both make the locale first if it's missing (that one step
// may ask for the password) and reach apps opened from then on.
SettingsPage {
    id: page
    pageId: "time/language"
    parentId: "time"
    title: qsTr("Language & region")
    description: qsTr("Omarchy's language, and how dates, times and numbers are written")
    keywords: "language display language locale region regional format date format number format translation"

    property bool languageBusy: false
    property bool regionBusy: false
    property string done: ""

    onShownChanged: if (shown) { clock.refresh(); clock.loadLists() }

    TimeState { id: clock }

    function setLanguage(code) {
        languageBusy = true
        clock.error = ""
        done = ""
        sys.run(["omarchy", "language", code], (status, out, err) => {
            languageBusy = false
            if (status !== 0)
                clock.error = clock.message(err, qsTr("The language didn't change."))
            else
                done = qsTr("Apps you open from now on use it. Sign out and back in for everything else.")
            clock.refresh()
        }, 180000)
    }
    function setRegion(code) {
        regionBusy = true
        clock.error = ""
        done = ""
        sys.run(["omarchy", "region", "formats", code], (status, out, err) => {
            regionBusy = false
            if (status !== 0)
                clock.error = clock.message(err, qsTr("The regional format didn't change."))
            else
                done = qsTr("Apps you open from now on use it. Sign out and back in for everything else.")
            clock.refresh()
        }, 180000)
    }

    InfoBar {
        visible: clock.error !== ""
        severity: "error"
        text: clock.error
        closable: true
        onClosed: clock.error = ""
    }
    InfoBar {
        visible: page.done !== ""
        severity: "success"
        text: page.done
        closable: true
        onClosed: page.done = ""
    }

    SectionHeader { text: qsTr("Language") }
    ChoiceCard {
        iconPath: ConnectIcons.language
        iconDuo: ConnectIcons.languageDuo
        title: qsTr("Omarchy display language")
        description: qsTr("Menus, the bar, notifications and Omarchy's apps appear in this language")
        keywords: "display language translation interface"
        comboWidth: 260
        busy: page.languageBusy
        options: clock.languages.map(l => ({ value: l.code, label: l.native === l.english ? l.native : l.native + " (" + l.english + ")" }))
        value: clock.language
        onActivated: v => page.setLanguage(v)
    }

    SectionHeader { text: qsTr("Region") }
    ChoiceCard {
        iconPath: ConnectIcons.region
        title: qsTr("Regional format")
        description: {
            const row = clock.region === "default" ? clock.languageRegion : clock.regionRow
            return row && row.sample !== "" ? qsTr("For example: %1").arg(row.sample) : qsTr("How dates, times, numbers and units are written")
        }
        searchDescription: qsTr("How dates, times, numbers and units are written")
        keywords: "region format date time number currency units measurement locale"
        comboWidth: 260
        busy: page.regionBusy
        options: [{ value: "default", label: qsTr("Same as the language") }].concat(clock.regions.map(r => ({ value: r.code, label: r.name })))
        value: clock.region
        onActivated: v => page.setRegion(v)
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        iconPath: ConnectIcons.typing
        title: qsTr("Typing")
        description: qsTr("Keyboard layouts, input methods")
        searchable: false
        onClicked: page.navigate("time/typing")
    }
    LinkCard {
        iconPath: ConnectIcons.calendarClock
        iconDuo: ConnectIcons.calendarClockDuo
        title: qsTr("Date & time")
        description: qsTr("Time zone, the taskbar clock")
        searchable: false
        onClicked: page.navigate("time/datetime")
    }
}
