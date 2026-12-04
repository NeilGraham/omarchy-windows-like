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
    readonly property string envText: {
        const env = extras.env || {}
        return Object.keys(env).map(name => name + "=" + env[name]).join("\n")
    }

    function show(argument) {
        program = argument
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
        if (Object.keys(mine).length === 0)
            delete all[program]
        else
            all[program] = mine
        if (JSON.stringify(all) !== JSON.stringify(backend.value("compatibility.programs") || {}))
            backend.setValue("compatibility.programs", all)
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
