import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "ConnectIcons.js" as ConnectIcons

// Time & language > Typing: the keyboard layouts to switch between, saved
// the way Omarchy's own layout picker saves them (its typing_setup.py:
// ~/.config/omarchy/keyboard-layouts, Hyprland reloaded, Fcitx kept in step),
// the input methods for Japanese, Korean and Chinese (omarchy setup input),
// and the compose key.
SettingsPage {
    id: page
    pageId: "time/typing"
    parentId: "time"
    title: qsTr("Typing")
    description: qsTr("Keyboard layouts, input methods, the compose key")
    keywords: "typing keyboard layout language input method ime japanese korean chinese compose key switch layout"

    readonly property string root: sys.env("OMARCHY_PATH") !== "" ? sys.env("OMARCHY_PATH") : "/usr/share/omarchy"
    readonly property string typingSetup: root + "/default/input-methods/typing_setup.py"
    // "us", "us:intl", in switching order; the first is the default.
    property var layouts: []
    property string options: ""
    property var catalog: ({})
    property string method: ""
    property bool busy: false
    property string error: ""

    function refresh() {
        sys.run(["hyprctl", "-j", "getoption", "input:kb_layout"], (code, out) => {
            let layoutText = ""
            try { layoutText = JSON.parse(out).str } catch (e) {}
            sys.run(["hyprctl", "-j", "getoption", "input:kb_variant"], (code2, out2) => {
                let variantText = ""
                try { variantText = JSON.parse(out2).str } catch (e) {}
                const variants = String(variantText || "").replace("[[EMPTY]]", "").split(",")
                page.layouts = String(layoutText || "").split(",").filter(l => l !== "")
                    .map((l, i) => l + (variants[i] ? ":" + variants[i] : ""))
            })
        })
        sys.run(["hyprctl", "-j", "getoption", "input:kb_options"], (code, out) => {
            try { page.options = JSON.parse(out).str } catch (e) { page.options = "" }
        })
        sys.run(["omarchy", "input", "method", "status"], (code, out) => {
            try { page.method = JSON.parse(out).installed_method || "" } catch (e) { page.method = "" }
        })
        if (Object.keys(catalog).length === 0)
            // The layouts Omarchy's picker offers, from its own list.
            sys.run(["env", "OMARCHY_PATH=" + root, "python3", "-c",
                     "import sys, json; sys.path.insert(0, sys.argv[1]); import typing_setup; print(json.dumps(typing_setup.keyboard_catalog()))",
                     root + "/default/input-methods"], (code, out) => {
                try { page.catalog = JSON.parse(out) } catch (e) {}
            })
    }
    onShownChanged: if (shown) refresh()

    function nameOf(key) {
        return catalog[key] || key
    }

    // Saves a new list of layouts through Omarchy's picker's own "apply":
    // it takes the picker's labels, so they're made the way it makes them.
    function save(keys) {
        const all = Object.assign({}, catalog)
        for (const key of keys)
            if (!(key in all))
                all[key] = key
        const counts = {}
        for (const key in all)
            counts[all[key]] = (counts[all[key]] || 0) + 1
        const label = key => all[key] + (counts[all[key]] > 1 ? " (" + key + ")" : "")
        busy = true
        error = ""
        sys.run(["env", "OMARCHY_PATH=" + root, "python3", typingSetup, "apply", "keyboard",
                 JSON.stringify({ catalog: all, overrides: {} }), JSON.stringify(keys.map(label))], (code, out, err) => {
            busy = false
            if (code !== 0)
                error = String(err || out).trim().split("\n").pop() || qsTr("The keyboard layouts didn't change.")
            refresh()
        }, 60000)
    }
    function move(index, by) {
        const keys = layouts.slice()
        const [key] = keys.splice(index, 1)
        keys.splice(index + by, 0, key)
        save(keys)
    }

    readonly property string switchKeys: {
        const known = { "grp:alts_toggle": qsTr("Left Alt + Right Alt"), "grp:win_space_toggle": qsTr("Super + Space"),
                        "grp:alt_shift_toggle": qsTr("Alt + Shift"), "grp:ctrl_shift_toggle": qsTr("Ctrl + Shift"),
                        "grp:caps_toggle": qsTr("Caps Lock"), "grp:alt_space_toggle": qsTr("Alt + Space") }
        const found = options.split(",").find(o => o.indexOf("grp:") === 0)
        return found ? (known[found] || found) : ""
    }
    readonly property var methods: [
        { key: "mozc", label: qsTr("Japanese (Mozc)") }, { key: "hangul", label: qsTr("Korean (Hangul)") },
        { key: "pinyin", label: qsTr("Chinese (Simplified, Pinyin)") }, { key: "chewing", label: qsTr("Taiwan (Zhuyin)") },
        { key: "cangjie5", label: qsTr("Hong Kong (Cangjie)") }
    ]

    InfoBar {
        visible: page.error !== ""
        severity: "error"
        text: page.error
        closable: true
        onClosed: page.error = ""
    }

    SectionHeader { text: qsTr("Keyboard layouts") }
    Repeater {
        model: page.layouts
        SettingsCard {
            id: layoutCard
            required property string modelData
            required property int index
            searchable: false
            iconPath: ConnectIcons.keyboard
            iconDuo: index === 0 ? ConnectIcons.keyboardDuo : ""
            title: page.nameOf(modelData)
            description: index === 0 ? qsTr("Default · %1").arg(modelData) : modelData
            ToolButton {
                implicitWidth: 36
                implicitHeight: 36
                enabled: !page.busy
                Accessible.name: qsTr("More options")
                onClicked: layoutMenu.open()
                contentItem: Item {
                    Icon { anchors.centerIn: parent; path: Icons.more; color: Material.foreground; size: 18; lineWidth: 2.4 }
                }
                Menu {
                    id: layoutMenu
                    y: parent.height
                    MenuItem {
                        text: qsTr("Make default")
                        enabled: layoutCard.index > 0
                        onTriggered: page.move(layoutCard.index, -layoutCard.index)
                    }
                    MenuItem {
                        text: qsTr("Move up")
                        enabled: layoutCard.index > 0
                        onTriggered: page.move(layoutCard.index, -1)
                    }
                    MenuItem {
                        text: qsTr("Move down")
                        enabled: layoutCard.index < page.layouts.length - 1
                        onTriggered: page.move(layoutCard.index, 1)
                    }
                    MenuSeparator {}
                    MenuItem {
                        text: qsTr("Remove")
                        enabled: page.layouts.length > 1
                        onTriggered: page.save(page.layouts.filter((k, i) => i !== layoutCard.index))
                    }
                }
            }
        }
    }
    SettingsCard {
        iconPath: Icons.plus
        title: qsTr("Add a keyboard layout")
        description: page.busy ? qsTr("Saving…") : qsTr("Another language's keys, or Dvorak or Colemak")
        searchDescription: qsTr("Another language's keys, or Dvorak or Colemak")
        keywords: "add keyboard layout language dvorak colemak azerty qwertz"
        BusyIndicator {
            visible: page.busy
            running: visible
            implicitWidth: 22
            implicitHeight: 22
        }
        Button {
            text: qsTr("Add a keyboard")
            Material.roundedScale: theme.radius
            enabled: !page.busy && Object.keys(page.catalog).length > 0
            onClicked: addDialog.open()
        }
    }
    SettingsCard {
        visible: page.layouts.length > 1
        searchable: page.layouts.length > 1
        iconPath: ConnectIcons.swap
        title: qsTr("Switch layouts with")
        description: page.switchKeys !== "" ? page.switchKeys : qsTr("The keyboard layout on the bar")
        keywords: "switch layout shortcut"
    }

    SectionHeader { text: qsTr("Input methods") }
    SettingsCard {
        iconPath: ConnectIcons.inputMethod
        iconDuo: ConnectIcons.inputMethodDuo
        title: qsTr("Input methods")
        description: page.method === "" || page.method === "none"
                     ? qsTr("None: what you type is what the layout gives")
                     : qsTr("%1. Switch with Super + I").arg((page.methods.find(m => m.key === page.method) || { label: page.method }).label)
        searchDescription: qsTr("Type Japanese, Korean or Chinese")
        keywords: "input method ime fcitx japanese korean chinese mozc hangul pinyin"
        Button {
            text: qsTr("Choose")
            flat: true
            onClicked: sys.run(["omarchy", "setup", "input"])
        }
    }
    ExpanderCard {
        iconPath: Icons.plus
        title: qsTr("Add an input method")
        description: qsTr("Installs it and adds it, in a terminal that asks for your password")
        keywords: "add input method japanese korean chinese taiwan hong kong install"
        Repeater {
            model: page.methods.filter(m => m.key !== page.method)
            RowLayout {
                id: methodRow
                required property var modelData
                Layout.fillWidth: true
                Layout.leftMargin: 38
                Label { text: methodRow.modelData.label; Layout.fillWidth: true }
                Button {
                    text: qsTr("Add")
                    flat: true
                    onClicked: sys.terminal(["omarchy", "setup", "input", methodRow.modelData.key], () => page.refresh())
                }
            }
        }
    }

    SectionHeader { text: qsTr("Special characters") }
    SettingsCard {
        iconPath: ConnectIcons.compose
        title: qsTr("Compose key")
        description: page.options.indexOf("shift_caps_compose") >= 0
                     ? qsTr("Shift + Caps Lock, then two keys: ' and e for é, o and c for ©")
                     : qsTr("Not set")
        searchDescription: qsTr("Type accented letters and symbols")
        keywords: "compose key accents special characters symbols"
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        iconPath: ConnectIcons.keyboard
        iconDuo: ConnectIcons.keyboardDuo
        title: qsTr("Keyboard")
        description: qsTr("Repeat delay and rate, Num Lock")
        searchable: false
        onClicked: page.navigate("devices/keyboard")
    }

    Dialog {
        id: addDialog
        title: qsTr("Add a keyboard layout")
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        background: Rectangle {
            color: theme.card
            radius: Math.max(8, theme.radius)
            border.color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.12)
        }
        width: Math.min(460, parent ? parent.width - 32 : 460)
        height: Math.min(540, parent ? parent.height - 32 : 540)
        onOpened: { filter.text = ""; filter.forceActiveFocus() }
        readonly property var choices: Object.keys(page.catalog)
            .filter(k => page.layouts.indexOf(k) < 0)
            .filter(k => (page.catalog[k] + " " + k).toLowerCase().indexOf(filter.text.toLowerCase()) >= 0)
            .sort((a, b) => page.catalog[a].localeCompare(page.catalog[b]))
        ColumnLayout {
            anchors.fill: parent
            TextField {
                id: filter
                Layout.fillWidth: true
                placeholderText: qsTr("Search for a language")
            }
            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                model: addDialog.choices
                ScrollBar.vertical: ScrollBar {}
                delegate: ItemDelegate {
                    required property string modelData
                    width: ListView.view.width
                    text: page.catalog[modelData] + "  ·  " + modelData
                    onClicked: {
                        page.save(page.layouts.concat([modelData]))
                        addDialog.close()
                    }
                }
            }
        }
        footer: DialogButtonBox {
            Button {
                text: qsTr("Cancel")
                DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
            }
        }
    }
}
