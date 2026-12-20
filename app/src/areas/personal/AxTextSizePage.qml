import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Accessibility > Text size, like Windows': a preview that grows with the
// slider, and Apply. Omarchy has one knob for it, `omarchy display text
// size <9-20>` (12 is normal), which sets Omarchy's bar and menus, GTK apps'
// text scaling and the terminals' font size together.
SettingsPage {
    id: page
    pageId: "accessibility/textsize"
    parentId: "accessibility"
    title: qsTr("Text size")
    description: qsTr("Make text bigger in the bar, apps and terminals")
    keywords: "text size bigger larger smaller font scale"

    readonly property int normal: 12
    property int applied: normal
    property bool known: false
    property bool busy: false
    property string error: ""

    function refresh() {
        // "text size: 14 px" or "text size: 12 (default) px".
        sys.run(["omarchy", "display", "text", "size"], (code, out) => {
            const match = /text size:\s*(\d+)/.exec(out)
            if (code === 0 && match) {
                page.applied = parseInt(match[1])
                page.known = true
                slider.value = page.applied
            }
        })
    }
    onShownChanged: if (shown) refresh()

    function apply(size) {
        page.busy = true
        page.error = ""
        sys.run(["omarchy", "display", "text", "size", size === page.normal ? "reset" : String(size)], (code, out, err) => {
            page.busy = false
            if (code !== 0)
                page.error = (err || out).trim() || qsTr("The text size couldn't be changed.")
            page.refresh()
        }, 30000)
    }
    function percent(size) {
        return Math.round(size / page.normal * 100) + "%"
    }

    InfoBar {
        visible: page.error !== ""
        severity: "error"
        text: page.error
        closable: true
        onClosed: page.error = ""
    }

    // As tall as the sample needs at the largest size, the sample centered
    // in it, so the box keeps still while the slider moves.
    Rectangle {
        id: previewBox
        readonly property string sample: qsTr("The size of these words changes as you move the slider. Changes you make here apply to Omarchy's bar and menus, your apps and your terminals.")
        // Omarchy's 12 px is about the size of this app's own text.
        function pixels(size) { return Math.round(size * 14 / page.normal) }

        Layout.fillWidth: true
        implicitHeight: previewHeader.implicitHeight + largest.implicitHeight + 16 * 2 + 16
        radius: theme.radius
        color: theme.card
        border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.06)

        Label {
            id: previewHeader
            x: 16
            y: 16
            text: qsTr("Text size preview")
            font.pixelSize: 15
            font.weight: Font.DemiBold
        }
        // Measures the sample at the largest size; never shown.
        Label {
            id: largest
            visible: false
            width: previewBox.width - 32
            text: previewBox.sample
            font.pixelSize: previewBox.pixels(slider.to)
            wrapMode: Text.WordWrap
        }
        Label {
            x: 16
            width: previewBox.width - 32
            y: previewHeader.y + previewHeader.height + 8
            height: previewBox.height - y - 16
            text: previewBox.sample
            font.pixelSize: previewBox.pixels(slider.value)
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            opacity: 0.85
        }
    }

    SettingsCard {
        iconPath: PIcons.textSize
        title: qsTr("Text size")
        description: page.known ? qsTr("Now %1").arg(page.percent(page.applied)) : ""
        searchDescription: qsTr("How big text is in the bar, apps and terminals")
        keywords: "text size font bigger"

        Label {
            text: page.percent(slider.value)
            opacity: 0.8
            Layout.minimumWidth: 44
            horizontalAlignment: Text.AlignRight
        }
        Label { text: "A"; font.pixelSize: 12 }
        Slider {
            id: slider
            Layout.preferredWidth: 220
            from: 9
            to: 20
            stepSize: 1
            snapMode: Slider.SnapAlways
            value: page.normal
            enabled: page.known && !page.busy
        }
        Label { text: "A"; font.pixelSize: 22 }
        BusyIndicator {
            visible: page.busy
            running: visible
            implicitWidth: 22
            implicitHeight: 22
        }
        Button {
            text: qsTr("Apply")
            highlighted: true
            enabled: page.known && !page.busy && slider.value !== page.applied
            onClicked: page.apply(slider.value)
        }
    }
    SettingsCard {
        visible: page.known && page.applied !== page.normal
        title: qsTr("Back to the normal size")
        description: qsTr("Omarchy's own text size, 100%")
        keywords: "reset default text size"
        Button {
            text: qsTr("Reset")
            enabled: !page.busy
            onClicked: page.apply(page.normal)
        }
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        searchable: false
        iconPath: Icons.display
        title: qsTr("Display")
        description: qsTr("Scale, resolution, refresh rate, night light")
        onClicked: page.navigate("display")
    }
    LinkCard {
        searchable: false
        iconPath: PIcons.fonts
        title: qsTr("Fonts")
        description: qsTr("Monospace font")
        onClicked: page.navigate("personalization/fonts")
    }
}
