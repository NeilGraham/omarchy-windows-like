import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Personalization > Fonts. Omarchy picks one font for everything monospace
// (terminals, the bar, code) with `omarchy font set`, which writes it into
// fontconfig and each terminal's config and restarts the shell. Each font
// is shown in itself. CJK text gets the glyph forms of one language
// (`omarchy font cjk`), and more fonts come from Omarchy's menu.
SettingsPage {
    id: page
    pageId: "personalization/fonts"
    parentId: "personalization"
    title: qsTr("Fonts")
    description: qsTr("Monospace font, Chinese, Japanese and Korean text")
    keywords: "font fonts typeface monospace terminal nerd font cjk"

    property var fonts: []
    property string current: ""
    property string cjk: ""
    property string applying: ""
    property bool cjkBusy: false
    property string error: ""

    function refresh() {
        sys.run(["omarchy", "font", "list"], (code, out) => {
            if (code === 0)
                page.fonts = out.split("\n").map(s => s.trim()).filter(s => s !== "")
        })
        sys.run(["omarchy", "font", "current"], (code, out) => { if (code === 0) page.current = out.trim() })
        sys.run(["omarchy", "font", "cjk"], (code, out) => { if (code === 0) page.cjk = out.trim() })
    }
    onShownChanged: if (shown) refresh()

    function setFont(name) {
        if (page.applying !== "" || name === page.current)
            return
        page.applying = name
        page.error = ""
        sys.run(["omarchy", "font", "set", name], (code, out, err) => {
            page.applying = ""
            if (code !== 0)
                page.error = (out || err).trim() || qsTr("The font couldn't be changed.")
            page.refresh()
        }, 60000)
    }
    function setCjk(value) {
        page.cjkBusy = true
        sys.run(["omarchy", "font", "cjk", value], () => {
            page.cjkBusy = false
            page.refresh()
        }, 60000)
    }

    InfoBar {
        visible: page.error !== ""
        severity: "error"
        text: page.error
        closable: true
        onClosed: page.error = ""
    }

    PzExpanderCard {
        iconPath: PIcons.fonts
        title: qsTr("Monospace font")
        description: qsTr("For terminals, the bar and code. Changing it restarts the bar; open terminals pick it up when they restart.")
        searchDescription: qsTr("The font for terminals, the bar and code")
        keywords: "font terminal monospace nerd font jetbrains"
        expanded: true
        trailingItems: Label {
            text: page.current
            opacity: 0.8
        }

        Repeater {
            model: page.fonts
            ItemDelegate {
                id: fontRow
                required property string modelData
                Layout.fillWidth: true
                topPadding: 2
                bottomPadding: 2
                enabled: page.applying === ""
                onClicked: page.setFont(modelData)
                background: Rectangle {
                    radius: Math.min(6, theme.radius)
                    color: fontRow.hovered ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.05) : "transparent"
                }
                contentItem: RowLayout {
                    spacing: 12
                    RadioButton {
                        checked: fontRow.modelData === page.current
                        focusPolicy: Qt.NoFocus
                        onClicked: page.setFont(fontRow.modelData)
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label {
                            text: fontRow.modelData
                            font.pixelSize: 13
                            opacity: 0.75
                        }
                        Label {
                            Layout.fillWidth: true
                            text: "The quick brown fox jumps over the lazy dog  0O 1lI {}[] => !="
                            font.family: fontRow.modelData
                            font.pixelSize: 16
                            elide: Text.ElideRight
                        }
                    }
                    BusyIndicator {
                        visible: page.applying === fontRow.modelData
                        running: visible
                        implicitWidth: 22
                        implicitHeight: 22
                    }
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            Label {
                Layout.fillWidth: true
                text: qsTr("More fonts (Cascadia Mono, Fira Code, Iosevka…) install from Omarchy's menu.")
                opacity: 0.65
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }
            Button {
                text: qsTr("Get more fonts")
                onClicked: sys.run(["omarchy", "menu", "summon", "install.style.font"])
            }
        }
    }

    ChoiceCard {
        iconPath: PIcons.cjk
        title: qsTr("Chinese, Japanese and Korean text")
        description: qsTr("The same characters are drawn a little differently in each language. Pick whose forms to use; apps show it once restarted.")
        keywords: "cjk chinese japanese korean han kanji hanzi glyph"
        comboWidth: 230
        options: [
            { value: "default", label: qsTr("Automatic") },
            { value: "jp", label: qsTr("Japanese") },
            { value: "kr", label: qsTr("Korean") },
            { value: "sc", label: qsTr("Chinese (Simplified)") },
            { value: "tc", label: qsTr("Chinese (Traditional)") },
            { value: "hk", label: qsTr("Chinese (Hong Kong)") }
        ]
        value: page.cjk
        busy: page.cjkBusy
        enabled: page.cjk !== ""
        onActivated: v => page.setCjk(v)
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        searchable: false
        iconPath: PIcons.textSize
        title: qsTr("Text size")
        description: qsTr("Make text bigger in the bar, apps and terminals")
        onClicked: page.navigate("accessibility/textsize")
    }
}
