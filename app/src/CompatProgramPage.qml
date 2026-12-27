import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// One Windows program's own settings. In the shared Windows: extra
// environment variables and the id Proton looks its fixes up by, kept under
// "compatibility.programs.<id>". In a Windows of its own: that Windows'
// layer and version. And Undo install, for what was installed through here.
SettingsPage {
    id: page
    pageId: "compatibility/program"
    parentId: "compatibility/programs"
    title: {
        compat.programs
        return compat.programName(program) || (program !== "" ? program : qsTr("Program"))
    }

    // Which program; the window sets it when it opens the page.
    property string program: ""
    readonly property var entry: compat.programs.find(p => p.id === program) || ({})
    readonly property string environmentName: entry.environment || ""
    readonly property var environment: compat.environments.find(e => e.name === environmentName) || null
    // { env: { NAME: value }, gameId: "umu-…" }
    readonly property var extras: {
        backend.settings
        const all = backend.value("compatibility.programs") || {}
        return all[program] || {}
    }
    // The Windows of its own this program was given, a copy of the shared one.
    readonly property var ownWindows: compat.environments.find(e => !!e.of && e.of === program) || null
    // Changed by the command, which the settings on show don't follow by themselves.
    property string offered: extras.openFiles || "off"
    readonly property string envText: {
        const env = extras.env || {}
        return Object.keys(env).map(name => name + "=" + env[name]).join("\n")
    }

    function show(argument) {
        program = argument
        offered = Qt.binding(() => extras.openFiles || "off")
    }

    // Saved as the whole table of programs, since an id may hold any character.
    function save(changes) {
        if (program === "")
            return
        const all = Object.assign({}, backend.value("compatibility.programs") || {})
        const mine = Object.assign({}, all[program] || {}, changes)
        if (mine.env !== undefined && Object.keys(mine.env).length === 0)
            delete mine.env
        if (mine.gameId !== undefined && mine.gameId === "")
            delete mine.gameId
        // Only what is turned on is written down.
        for (const key of ["hdr", "wayland", "dlss", "overlay"])
            if (mine[key] === false)
                delete mine[key]
        if (Object.keys(mine).length === 0)
            delete all[program]
        else
            all[program] = mine
        if (JSON.stringify(all) !== JSON.stringify(backend.value("compatibility.programs") || {}))
            backend.setValue("compatibility.programs", all)
    }
    component OptionCard: SettingsCard {
        id: option
        required property string key
        readonly property bool on: page.extras[key] === true
        visible: page.program !== "" && page.environmentName === ""
        searchable: false
        clickable: true
        onClicked: page.save({ [key]: !on })
        Label {
            text: option.on ? qsTr("On") : qsTr("Off")
            opacity: 0.8
        }
        Switch {
            checked: option.on
            focusPolicy: Qt.NoFocus
            Accessible.name: option.title
            onToggled: page.save({ [option.key]: checked })
        }
    }
    function saveEnv(text) {
        const env = {}
        for (const line of text.split("\n")) {
            const at = line.indexOf("=")
            if (at > 0 && line.slice(0, at).trim() !== "")
                env[line.slice(0, at).trim()] = line.slice(at + 1).trim()
        }
        save({ env: env })
    }

    ConfirmDialog { id: confirmDialog }

    SettingsCard {
        iconPath: Icons.programs
        title: page.title
        description: page.program === "" ? qsTr("Choose a program under Installed programs.")
                   : page.environmentName !== "" ? qsTr("In a Windows of its own: %1.").arg(page.environmentName)
                   : qsTr("In the shared Windows, with the layer chosen under Compatibility. What is set here is for this program only.")
        keywords: "program options settings per program override"
        Button {
            text: qsTr("Files")
            flat: true
            visible: page.program !== ""
            Material.roundedScale: theme.radius
            onClicked: page.navigate("compatibility/files/" + page.program)
        }
    }

    // In a Windows of its own: that Windows.
    Loader {
        Layout.fillWidth: true
        active: page.environment !== null
        visible: active
        sourceComponent: EnvironmentCard {
            environment: page.environment
            confirm: confirmDialog
        }
    }

    // In the shared Windows: one of its own, when it needs it.
    SettingsCard {
        id: ownCard
        readonly property bool on: page.ownWindows !== null
        visible: page.program !== "" && page.environmentName === "" && page.entry.installed !== false
        searchable: false
        iconPath: Icons.systemDrive
        title: qsTr("A Windows of its own")
        description: qsTr("For a game that needs its own Proton version, or Proton's fixes while other programs are open. It gets a copy of the shared Windows, with the same files, settings and saves; it no longer sees what is installed after that.")
        Button {
            text: ownCard.on ? qsTr("Back to the shared Windows") : qsTr("Give it its own")
            flat: true
            enabled: !compat.busy
            Material.roundedScale: theme.radius
            onClicked: ownCard.on ? compat.setOwnWindows(page.program, false) : confirmDialog.ask({
                title: qsTr("Give %1 a Windows of its own?").arg(page.title),
                text: qsTr("The shared Windows is copied as it is now. Its files, settings and saves stay where they are, shared. All Windows programs have to be closed first."),
                confirmText: qsTr("Give it its own"),
                accepted: () => compat.setOwnWindows(page.program, true)
            })
        }
    }
    Loader {
        Layout.fillWidth: true
        active: page.ownWindows !== null
        visible: active
        sourceComponent: EnvironmentCard {
            environment: page.ownWindows
            confirm: confirmDialog
        }
    }

    OptionCard {
        key: "hdr"
        title: qsTr("HDR")
        description: qsTr("Lets a game use HDR, through Wayland. Needs Proton-GE and a display that has HDR turned on.")
    }
    OptionCard {
        key: "wayland"
        title: qsTr("Use Wayland for this program")
        description: qsTr("Instead of XWayland. Newer and less tried; needs Proton-GE or Wine.")
    }
    OptionCard {
        key: "dlss"
        title: qsTr("Latest DLSS")
        description: qsTr("Uses NVIDIA's newest DLSS in a game that has an older one. Needs Proton-GE and an RTX card. Online games may not allow it.")
    }
    OptionCard {
        key: "overlay"
        title: qsTr("Performance overlay")
        description: qsTr("Frames per second over the game: MangoHud when it is installed, otherwise DXVK's own, which DirectX 12 games don't have.")
    }
    SettingsCard {
        visible: page.program !== "" && (page.entry.entries || []).length > 0
        searchable: false
        title: qsTr("Offer under Open with")
        description: qsTr("For the files this program opens on Windows, and its links if you choose (a mod manager's, a launcher's sign-in). What opens them now stays the default.")
        AppComboBox {
            Layout.preferredWidth: 180
            readonly property var options: [{ value: "off", label: qsTr("Off") }, { value: "on", label: qsTr("Files") },
                                            { value: "links", label: qsTr("Files and links") }]
            enabled: !compat.busy
            model: options
            textRole: "label"
            valueRole: "value"
            Accessible.name: qsTr("Offer under Open with")
            currentIndex: options.findIndex(o => o.value === page.offered)
            onActivated: {
                page.offered = currentValue
                compat.offerFor(page.program, currentValue)
            }
        }
    }

    // Only what was installed through here has a record to undo.
    SettingsCard {
        visible: page.program !== "" && page.entry.canUndo !== false
        searchable: false
        title: qsTr("Undo install")
        description: qsTr("Takes back exactly what its installer added, as recorded: files, folders, registry entries and shortcuts. Its own uninstaller doesn't run.")
        Button {
            text: qsTr("Undo install")
            flat: true
            enabled: !compat.busy
            Material.roundedScale: theme.radius
            onClicked: confirmDialog.ask({
                title: qsTr("Undo the install of %1?").arg(page.title),
                text: qsTr("Everything its installer added is removed: files, folders, registry entries and shortcuts, exactly as recorded. Its own uninstaller doesn't run."),
                confirmText: qsTr("Undo install"),
                accepted: () => {
                    compat.undo(page.program)
                    page.navigate("compatibility/programs")
                }
            })
        }
    }

    SettingsCard {
        visible: page.program !== "" && page.environmentName === ""
        searchable: false
        title: qsTr("Environment variables")
        description: qsTr("Set for this program on top of the ones for every program, one NAME=value to a line.")
        below: TextArea {
            Layout.fillWidth: true
            text: page.envText
            placeholderText: "WINEDLLOVERRIDES=d3d9=n"
            font.family: "monospace"
            wrapMode: TextEdit.NoWrap
            Accessible.name: qsTr("Environment variables")
            Keys.onTabPressed: nextItemInFocusChain().forceActiveFocus(Qt.TabFocusReason)
            Keys.onBacktabPressed: nextItemInFocusChain(false).forceActiveFocus(Qt.BacktabFocusReason)
            onEditingFinished: page.saveEnv(text)
        }
    }
    SettingsCard {
        visible: page.program !== "" && page.environmentName === ""
        searchable: false
        title: qsTr("Protonfixes id")
        description: qsTr("Proton has fixes for particular games, looked up by an id such as umu-1234. They install into the shared Windows. Empty: none.")
        TextField {
            Layout.preferredWidth: 220
            text: page.extras.gameId || ""
            placeholderText: "umu-…"
            Accessible.name: qsTr("Protonfixes id")
            onEditingFinished: page.save({ gameId: text.trim() })
        }
    }
}
