import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "SystemIcons.js" as SysIcons

// Clipboard, as Windows 11 has it, for Omarchy's clipboard manager (a panel
// of the Omarchy shell, Super + Ctrl + V): it keeps what's copied in
// ~/.local/state/omarchy/clipboard-history.json, pictures beside it. The
// shell holds that history while it runs, so it is cleared in its own
// window; what's copied right now is cleared here (wl-copy --clear).
SettingsPage {
    id: page
    pageId: "system/clipboard"
    parentId: "system"
    title: qsTr("Clipboard")
    description: qsTr("Cut and copy history, clear")
    keywords: "clipboard copy paste history clear cut"

    property int texts: 0
    property int pictures: 0
    property bool cleared: false

    readonly property string historyFile: sys.home + "/.local/state/omarchy/clipboard-history.json"

    function refresh() {
        let rows = []
        try {
            rows = JSON.parse(sys.readFile(historyFile) || "[]")
        } catch (e) {
            rows = []
        }
        rows = Array.isArray(rows) ? rows : []
        page.texts = rows.filter(r => r && r.type === "text").length
        page.pictures = rows.filter(r => r && r.type === "image").length
    }
    onShownChanged: if (shown) { cleared = false; refresh() }

    function openHistory() {
        sys.run(["omarchy-shell", "shell", "toggle", "omarchy.clipboard"])
    }

    SettingsCard {
        iconPath: SysIcons.clipboard
        iconDuo: SysIcons.clipboardDuo
        title: qsTr("Clipboard history")
        description: page.texts + page.pictures === 0
            ? qsTr("Everything you copy is kept here to paste again later. Nothing yet.")
            : qsTr("Everything you copy is kept to paste again later. Kept now: %1 text, %2 pictures.").arg(page.texts).arg(page.pictures)
        searchDescription: qsTr("Everything you copy is kept to paste again later")
        keywords: "clipboard history paste previous win v super ctrl v"
        Button {
            text: qsTr("Open")
            onClicked: page.openHistory()
        }
    }

    SectionHeader { text: qsTr("Clear clipboard data") }

    SettingsCard {
        iconPath: SysIcons.trash
        iconDuo: SysIcons.trashDuo
        title: qsTr("Clear what's copied now")
        description: page.cleared ? qsTr("Cleared. Pasting gives nothing until you copy something again.")
                                  : qsTr("So it can't be pasted anywhere. The history keeps its copy.")
        searchDescription: qsTr("So it can't be pasted anywhere")
        keywords: "clear clipboard empty copied password"
        Button {
            text: qsTr("Clear")
            onClicked: sys.run(["wl-copy", "--clear"], code => page.cleared = code === 0)
        }
    }

    SettingsCard {
        iconPath: SysIcons.history
        title: qsTr("Clear clipboard history")
        description: qsTr("Open the history and use its delete button, at the top right, to remove everything in it.")
        keywords: "clear delete clipboard history everything"
        Button {
            text: qsTr("Open history")
            onClicked: page.openHistory()
        }
    }

    SectionHeader { text: qsTr("Copy and paste anywhere") }

    ExpanderCard {
        iconPath: SysIcons.keyboard
        title: qsTr("Keyboard shortcuts")
        description: qsTr("The same keys in every app, the terminal too")
        keywords: "copy paste keys shortcuts super c super v universal terminal"
        expanded: true

        Repeater {
            model: [
                [qsTr("Super + C"), qsTr("Copy, in any app")],
                [qsTr("Super + X"), qsTr("Cut, in any app")],
                [qsTr("Super + V"), qsTr("Paste, in any app")],
                [qsTr("Super + Ctrl + V"), qsTr("Clipboard history")]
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
}
