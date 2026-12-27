import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// Compatibility: running Windows programs. Whether it's ready, which
// compatibility layer does the work, where programs and their data go, what
// is installed, and the Windows system underneath. The choices are settings
// ("compatibility.…", saved like the rest); what is there and what can be
// done about it comes from `omarchy-windows-like compat` (the compat object).
SettingsPage {
    id: page
    pageId: "compatibility"
    parentId: "plugin"
    title: qsTr("Compatibility")

    readonly property var status: compat.status
    readonly property var running: status.running || []
    readonly property var missing: status.missing || []
    readonly property var prefix: status.prefix || ({})
    readonly property var resolved: status.resolved || ({})
    readonly property string runningNames: running.map(r => r.exe || r.pid).join(", ")
    // Wine's Wayland driver: { supported, reason } once the command says.
    readonly property var wayland: status.wayland || ({})
    // Bumped when a choice isn't taken, so its drop-down goes back.
    property int revision: 0

    // A compatibility setting; one the plugin doesn't have yet reads as `fallback`.
    function setting(path, fallback) {
        backend.settings
        const value = backend.value("compatibility." + path)
        return value === undefined || value === null ? fallback : value
    }

    readonly property string layerId: setting("layer", status.layer || "proton")
    readonly property var currentLayer: compat.layers.find(l => l.id === layerId) || null
    readonly property bool customLayer: currentLayer ? currentLayer.kind === "custom" : layerId === "custom"
    readonly property var layerOptions: {
        const options = compat.layers.map(l => ({ value: l.id, label: l.label || l.id }))
        // The one chosen is always there to see, even before the layers are known.
        return options.some(o => o.value === layerId) ? options : [{ value: layerId, label: layerId }].concat(options)
    }

    // "Proton-GE" for "proton-ge".
    function layerName(id) {
        const known = compat.layers.find(l => l.id === id)
        return known && known.label ? known.label : id
    }

    function chooseLayer(id) {
        const option = layerOptions.find(o => o.value === id)
        const change = () => {
            // Whichever layer opens the Windows system updates it, so keep a
            // copy of it as it was. A pinned version belongs to the old layer.
            if (prefix.exists === true)
                compat.snapshot(qsTr("Before changing to %1").arg(option ? option.label : id))
            backend.setValue("compatibility.layer", id)
            backend.setValue("compatibility.version", "latest")
        }
        if (running.length === 0) {
            change()
            return
        }
        confirm.ask({
            title: qsTr("Windows programs are running"),
            text: qsTr("The compatibility layer can't change while they run: %1. Closing them loses anything not saved in them.").arg(runningNames),
            confirmText: qsTr("Close them and change"),
            accepted: () => { compat.kill(); change() },
            rejected: () => page.revision++
        })
    }

    // Closes what's running first, for the things that replace the Windows system.
    function closingFirst(action) {
        if (running.length > 0)
            compat.kill()
        action()
    }

    readonly property var folderNames: ({ programs: qsTr("Programs"), data: qsTr("Program data"),
                                          saves: qsTr("Saves"), temp: qsTr("Temporary files") })
    readonly property var folderList: {
        const known = Object.keys(folderNames)
        const reported = status.folders || {}
        const chosen = setting("folders", {})
        // Documents, Downloads and the like are reported too, but they are
        // your own folders, shown and moved elsewhere: only Windows' are here.
        const keys = Object.keys(Object.keys(reported).length > 0 ? reported : chosen)
                           .filter(key => known.includes(key) || chosen[key] !== undefined)
        const place = key => known.indexOf(key) < 0 ? known.length : known.indexOf(key)
        return keys.sort((a, b) => place(a) - place(b)).map(key => {
            const folder = reported[key] || {}
            return { key: key, label: folderNames[key] || key, path: folder.path || chosen[key] || "",
                     sizeText: folder.sizeText || "", exists: folder.exists !== false,
                     movable: chosen[key] !== undefined || known.includes(key) }
        })
    }

    // A date as a command gives it: seconds since 1970, or text.
    function when(value) {
        if (typeof value === "number")
            return new Date(value * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat)
        const date = new Date(value || "")
        return isNaN(date.getTime()) ? (value || "") : date.toLocaleString(Qt.locale(), Locale.ShortFormat)
    }

    readonly property string envText: {
        const env = setting("env", {})
        return Object.keys(env).map(name => name + "=" + env[name]).join("\n")
    }
    function saveEnv(text) {
        const env = {}
        for (const line of text.split("\n")) {
            const at = line.indexOf("=")
            if (at > 0 && line.slice(0, at).trim() !== "")
                env[line.slice(0, at).trim()] = line.slice(at + 1).trim()
        }
        if (JSON.stringify(env) !== JSON.stringify(setting("env", {})))
            backend.setValue("compatibility.env", env)
    }

    // A drop-down at the end of a card, for a setting that may be absent.
    component ChoiceCard: SettingsCard {
        id: choiceCard
        property var options: [] // [{ value, label }]
        property var current
        property int boxWidth: 220
        signal chosen(var value)

        AppComboBox {
            Layout.preferredWidth: choiceCard.boxWidth
            model: choiceCard.options
            textRole: "label"
            valueRole: "value"
            currentIndex: { page.revision; return choiceCard.options.findIndex(o => o.value === choiceCard.current) }
            onActivated: if (currentValue !== choiceCard.current) choiceCard.chosen(currentValue)
        }
    }

    component ActionButton: Button {
        flat: true
        Material.roundedScale: theme.radius
    }

    ConfirmDialog { id: confirm }

    // Files and folders are chosen in File Explorer's Open dialog (sys.chooseFile).
    readonly property var programFilters: [{ name: qsTr("Windows programs"), patterns: ["*.exe", "*.msi", "*.bat", "*.cmd", "*.lnk"] },
                                           { name: qsTr("All files"), patterns: ["*"] }]
    function chooseProgram() {
        sys.chooseFile({ title: qsTr("Run a Windows program"), filters: programFilters },
                       paths => { if (paths && paths.length > 0) compat.run(paths[0]) })
    }
    function chooseInstaller() {
        sys.chooseFile({ title: qsTr("Install into its own separate Windows"),
                         filters: [{ name: qsTr("Installers"), patterns: ["*.exe", "*.msi"] }, { name: qsTr("All files"), patterns: ["*"] }] },
                       paths => { if (paths && paths.length > 0) compat.runSeparate(paths[0], "") })
    }
    function chooseCustom(folderToo) {
        sys.chooseFile(folderToo ? { title: qsTr("Choose a Proton folder"), directory: true }
                                 : { title: qsTr("Choose a wine program") },
                       paths => { if (paths && paths.length > 0) backend.setValue("compatibility.customPath", compat.pathOf(paths[0])) })
    }
    function chooseMoveTarget(moving) {
        sys.chooseFile({ title: qsTr("Choose a folder"), directory: true, folder: explorerParent(moving.path) }, paths => {
            const target = paths && paths.length > 0 ? compat.pathOf(paths[0]) : ""
            if (target === "" || target === moving.path)
                return
            confirm.ask({
                title: qsTr("Move %1?").arg(moving.label),
                text: qsTr("What is in %1 moves to %2, and Windows programs find it there from then on.").arg(moving.path).arg(target)
                      + (page.running.length > 0 ? " " + qsTr("The Windows programs that are running are closed first.") : ""),
                confirmText: qsTr("Move"),
                accepted: () => page.closingFirst(() => compat.moveFolder(moving.key, target))
            })
        })
    }
    function explorerParent(path) {
        const cut = String(path).replace(/\/+$/, "").lastIndexOf("/")
        return cut > 0 ? String(path).slice(0, cut) : ""
    }

    // ---------- Status ----------

    SettingSwitch {
        path: "compatibility.enabled"
        title: qsTr("Run Windows programs")
        description: qsTr("Off: Windows programs don't open from Files or Start, and their windows are treated like any other.")
        keywords: "windows programs exe wine proton enable disable"
    }

    SettingsCard {
        id: statusCard
        iconPath: Icons.compatibility
        searchTitle: qsTr("Windows programs status")
        searchDescription: qsTr("Whether Windows programs can run, with what, and which are running")
        keywords: "windows exe msi proton wine umu install ready status programs"
        title: !compat.available ? qsTr("Windows programs can't run yet")
             : !compat.loaded ? qsTr("Checking…")
             : compat.problem !== "" ? qsTr("Couldn't check whether Windows programs can run")
             : page.status.ready === true ? qsTr("Ready to run Windows programs")
             : page.missing.length > 0 ? qsTr("Not installed yet")
             : qsTr("Not ready yet")
        description: compat.problem !== "" ? compat.problem
                   : !compat.loaded ? ""
                   : page.status.ready === true
                     ? (page.resolved.name ? qsTr("With %1.").arg(page.resolved.name) + " " : "")
                       + (page.running.length > 0 ? qsTr("Running now: %1.").arg(page.runningNames)
                                                  : qsTr("Double-click an .exe or .msi in Files and it runs."))
                   : page.missing.length > 0
                     ? qsTr("Needed: %1. Install opens a terminal, which asks for your password.").arg(page.missing.join(", "))
                   : (page.status.reason || (page.currentLayer && page.currentLayer.reason)
                      || qsTr("What's needed is downloaded the first time a Windows program runs."))
        ActionButton {
            visible: compat.available && page.missing.length > 0
            text: qsTr("Install")
            highlighted: true
            flat: false
            onClicked: compat.install(page.layerId)
        }
    }

    // ---------- Layer and version ----------

    ChoiceCard {
        title: qsTr("Compatibility layer")
        description: page.currentLayer && page.currentLayer.available === false && page.currentLayer.reason
                     ? page.currentLayer.reason
                     : qsTr("What runs Windows programs: Proton, Proton-GE, Steam's own Proton, Wine, or a build of your own.")
        keywords: "proton ge glorious eggroll wine staging steam umu custom layer"
        boxWidth: 260
        options: page.layerOptions
        current: page.layerId
        onChosen: value => page.chooseLayer(value)
    }
    SettingsCard {
        visible: page.customLayer
        searchable: page.customLayer
        title: qsTr("Custom build")
        description: qsTr("A Proton folder, or a wine program.")
        keywords: "custom path proton wine"
        below: RowLayout {
            Layout.fillWidth: true
            spacing: 8
            TextField {
                Layout.fillWidth: true
                text: page.setting("customPath", "")
                placeholderText: qsTr("Path")
                Accessible.name: qsTr("Custom build")
                onEditingFinished: if (text !== page.setting("customPath", "")) backend.setValue("compatibility.customPath", text)
            }
            ActionButton { text: qsTr("Folder…"); onClicked: page.chooseCustom(true) }
            ActionButton { text: qsTr("File…"); onClicked: page.chooseCustom(false) }
        }
    }
    LinkCard {
        title: qsTr("Version")
        description: (page.setting("version", "latest") === "latest" ? qsTr("Latest, kept up to date")
                                                                      : page.setting("version", ""))
                     + (page.resolved.name && page.resolved.name !== page.setting("version", "") ? " · " + page.resolved.name : "")
        keywords: "version latest pinned download remove update proton ge"
        onClicked: page.navigate("compatibility/versions")
    }
    SettingsCard {
        id: filesCard
        readonly property bool on: page.setting("handleFiles", page.status.handlesFiles === true)
        title: qsTr("Open Windows programs from Files")
        description: qsTr("Double-clicking an .exe, .msi or Windows shortcut runs it.")
        keywords: "exe msi lnk double click file association open with"
        clickable: true
        function toggle() {
            const next = !on
            backend.setValue("compatibility.handleFiles", next)
            compat.associate(next)
        }
        onClicked: toggle()
        Label {
            text: filesCard.on ? qsTr("On") : qsTr("Off")
            opacity: 0.8
        }
        Switch {
            checked: filesCard.on
            focusPolicy: Qt.NoFocus
            onToggled: filesCard.toggle()
        }
    }
    SettingSwitch {
        path: "compatibility.confirm"
        title: qsTr("Ask before running something new")
        description: qsTr("The first time a file from outside your programs folder is run, say what it is and who made it.")
        keywords: "prompt confirm warning smartscreen safety download"
    }

    ChoiceCard {
        title: qsTr("Open folders with")
        description: qsTr("What “Open folder” and “Show in folder” in a Windows program open: the real folder, in File Explorer (or Files, as picked in Windows & tabs), or the file explorer that comes with Proton and Wine. A program that is open already changes when it next starts.")
        options: [{ value: true, label: qsTr("Files") }, { value: false, label: qsTr("Windows file explorer") }]
        current: page.setting("openFolders", true)
        onChosen: value => backend.setValue("compatibility.openFolders", value)
        keywords: "explorer open folder show in folder files location"
    }
    SettingSwitch {
        path: "compatibility.console"
        title: qsTr("Console programs in a window")
        description: qsTr("A batch file or command-line program opened from Files gets a console window to read and type in, as on Windows.")
        keywords: "console terminal batch bat cmd command line tool decomp recomp"
    }

    // ---------- Games ----------

    SectionHeader { text: qsTr("Games") }
    SettingSwitch {
        path: "compatibility.steamGames"
        title: qsTr("Start Steam's games through Steam")
        description: qsTr("Opening an .exe in a Steam game's folder asks once whether it is the game, for Steam to start, or a tool, mod or recomp to run in place.")
        keywords: "steam games library launch recomp decomp mod"
    }
    SettingSwitch {
        path: "games.vrr"
        title: qsTr("Variable refresh rate in full screen")
        description: qsTr("The display follows the game's frame rate (G-Sync, FreeSync), if it can. Off: as your own Hyprland settings have it.")
        keywords: "vrr gsync g-sync freesync adaptive sync variable refresh rate games"
    }
    SettingSwitch {
        path: "games.tearing"
        title: qsTr("Let games tear")
        description: qsTr("A full-screen Windows game may show frames without waiting for the display: less delay, with visible tearing. Off: as your own Hyprland settings have it.")
        keywords: "tearing vsync latency immediate games input lag"
    }

    // ---------- Folders ----------

    SectionHeader { text: qsTr("Folders") }
    SettingsCard {
        iconPath: Icons.folder
        title: qsTr("Where Windows programs put things")
        description: qsTr("Programs, their data and saves go into folders of yours, not inside the Windows system. Change… moves what's there.")
        keywords: "folders programs program files appdata data saves games temp move location"
    }
    Repeater {
        model: page.folderList
        SettingsCard {
            id: folderCard
            required property var modelData
            searchable: false
            title: modelData.label
            description: [modelData.path, modelData.sizeText].filter(t => t !== "").join("  ·  ")
            ActionButton {
                text: qsTr("Open")
                enabled: folderCard.modelData.exists && folderCard.modelData.path !== ""
                Accessible.name: qsTr("Open %1").arg(folderCard.modelData.label)
                onClicked: compat.open(folderCard.modelData.path)
            }
            ActionButton {
                text: qsTr("Change…")
                visible: folderCard.modelData.movable
                enabled: compat.available && !compat.busy
                Accessible.name: qsTr("Change where %1 is").arg(folderCard.modelData.label)
                onClicked: page.chooseMoveTarget(folderCard.modelData)
            }
        }
    }

    SettingsCard {
        title: qsTr("Other folders programs may see")
        description: qsTr("Proton shows programs your home, /mnt, /media, /run/media, /opt and /tmp. Add others here, one to a line: ROMs or assets kept elsewhere.")
        keywords: "folders roms assets drive container see access path"
        below: TextArea {
            Layout.fillWidth: true
            text: (page.setting("showFolders", []) || []).join("\n")
            placeholderText: "/srv/roms"
            font.family: "monospace"
            wrapMode: TextEdit.NoWrap
            Accessible.name: qsTr("Other folders programs may see")
            Keys.onTabPressed: nextItemInFocusChain().forceActiveFocus(Qt.TabFocusReason)
            Keys.onBacktabPressed: nextItemInFocusChain(false).forceActiveFocus(Qt.BacktabFocusReason)
            onEditingFinished: {
                const folders = text.split("\n").map(l => l.trim()).filter(l => l !== "")
                if (JSON.stringify(folders) !== JSON.stringify(page.setting("showFolders", []) || []))
                    backend.setValue("compatibility.showFolders", folders)
            }
        }
    }

    // ---------- Programs ----------

    SectionHeader { text: qsTr("Programs") }
    LinkCard {
        iconPath: Icons.programs
        title: qsTr("Installed programs")
        description: compat.programs.length === 0 ? qsTr("No Windows programs yet")
                   : compat.programs.slice(0, 4).map(p => p.name || p.id).join(", ")
                     + (compat.programs.length > 4 ? qsTr(" and %1 more").arg(compat.programs.length - 4) : "")
        keywords: "installed programs apps uninstall remove files size leftovers undo"
        onClicked: page.navigate("compatibility/programs")
    }
    LinkCard {
        iconPath: Icons.systemDrive
        title: qsTr("Separate Windows")
        description: compat.environments.length === 0
                     ? qsTr("A Windows of its own for a program that doesn't get on with the rest")
                     : compat.environments.map(e => e.name).join(", ")
        keywords: "separate windows environment prefix own isolated bottle"
        onClicked: page.navigate("compatibility/environments")
    }

    // ---------- The Windows system ----------

    SectionHeader { text: qsTr("Windows system") }
    SettingsCard {
        iconPath: Icons.systemDrive
        title: qsTr("Windows system")
        description: page.prefix.exists === true
                     ? [page.prefix.path || "", page.prefix.sizeText || "",
                        page.prefix.layer ? qsTr("last used with %1").arg(page.layerName(page.prefix.layer)) : ""].filter(t => t !== "").join("  ·  ")
                     : qsTr("Windows' own files and registry. It's made the first time a Windows program runs.")
        keywords: "prefix wineprefix drive c registry windows system size"
        ActionButton {
            text: qsTr("Open in Files")
            enabled: page.prefix.exists === true
            onClicked: compat.open(page.prefix.path)
        }
    }
    SettingsCard {
        title: qsTr("Snapshots")
        description: qsTr("Copies of the Windows system, taken before each install and each change of layer. Going back to one undoes what happened to Windows since; your programs' folders and files aren't part of it.")
        keywords: "snapshot restore go back backup undo"
        ActionButton {
            text: qsTr("Take a snapshot")
            enabled: page.prefix.exists === true && !compat.busy
            onClicked: compat.snapshot("")
        }
        below: ColumnLayout {
            Layout.fillWidth: true
            spacing: 2
            Repeater {
                model: compat.snapshots
                RowLayout {
                    id: snapshotRow
                    required property var modelData
                    readonly property string name: modelData.label || modelData.name || modelData.id || ""
                    Layout.fillWidth: true
                    spacing: 12
                    // Its name, however long, then when, with what and how big.
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label {
                            Layout.fillWidth: true
                            text: snapshotRow.name
                            wrapMode: Text.WordWrap
                        }
                        Label {
                            Layout.fillWidth: true
                            text: [page.when(snapshotRow.modelData.date || snapshotRow.modelData.created || snapshotRow.modelData.time),
                                   page.layerName(snapshotRow.modelData.layer || ""), snapshotRow.modelData.sizeText || ""].filter(t => t !== "").join("  ·  ")
                            font.pixelSize: 12
                            opacity: 0.65
                            elide: Text.ElideRight
                        }
                    }
                    ActionButton {
                        text: qsTr("Go back")
                        enabled: !compat.busy
                        Accessible.name: qsTr("Go back to %1").arg(snapshotRow.name)
                        onClicked: confirm.ask({
                            title: qsTr("Go back to this snapshot?"),
                            text: qsTr("The Windows system becomes what it was at “%1”. Programs installed since then stop being registered with Windows; their folders and your files stay.").arg(snapshotRow.name)
                                  + (page.running.length > 0 ? " " + qsTr("The Windows programs that are running are closed first.") : ""),
                            confirmText: qsTr("Go back"),
                            accepted: () => page.closingFirst(() => compat.restore(String(snapshotRow.modelData.id)))
                        })
                    }
                }
            }
            Label {
                visible: compat.snapshots.length === 0
                text: qsTr("No snapshots yet")
                opacity: 0.6
            }
        }
    }
    ChoiceCard {
        title: qsTr("Snapshots kept")
        description: qsTr("Older ones are removed as new ones are taken.")
        keywords: "snapshots keep number"
        options: [0, 1, 2, 3, 5, 10].map(n => ({ value: n, label: n === 0 ? qsTr("None") : String(n) }))
        current: page.setting("snapshots", 3)
        onChosen: value => backend.setValue("compatibility.snapshots", value)
    }
    SettingsCard {
        title: qsTr("Reset Windows")
        description: qsTr("Starts again with a new Windows system. Programs' folders and your files are outside it and stay, but programs need installing again to be registered.")
        keywords: "reset new prefix start over broken repair"
        ActionButton {
            text: qsTr("Reset Windows")
            enabled: compat.available && !compat.busy
            onClicked: confirm.ask({
                title: qsTr("Reset Windows?"),
                text: qsTr("The Windows system is replaced by a new one: its registry and everything installed into Windows itself are gone. Programs' folders, their data, your saves and documents stay where they are.")
                      + (page.running.length > 0 ? " " + qsTr("The Windows programs that are running are closed first.") : ""),
                confirmText: qsTr("Reset Windows"),
                accepted: () => page.closingFirst(() => compat.reset())
            })
        }
    }

    // ---------- Tools ----------

    SectionHeader { text: qsTr("Tools") }
    SettingsCard {
        title: qsTr("Tools")
        description: qsTr("Run a program without Files, and Windows' own tools for the Windows system.")
        keywords: "run install separate own windows winecfg wine configuration control panel regedit registry editor task manager taskmgr winetricks kill close shortcuts sync"
        below: Flow {
            Layout.fillWidth: true
            spacing: 8
            ActionButton { text: qsTr("Run a program…"); enabled: compat.available; onClicked: page.chooseProgram() }
            ActionButton {
                text: qsTr("Install into its own separate Windows…")
                enabled: compat.available
                onClicked: page.chooseInstaller()
            }
            Repeater {
                model: [
                    { tool: "winecfg", label: qsTr("Wine configuration") },
                    { tool: "control", label: qsTr("Control Panel") },
                    { tool: "regedit", label: qsTr("Registry Editor") },
                    { tool: "taskmgr", label: qsTr("Task Manager") },
                    { tool: "winetricks", label: qsTr("Winetricks") }
                ]
                ActionButton {
                    required property var modelData
                    text: modelData.label
                    enabled: compat.available
                    onClicked: compat.tool(modelData.tool)
                }
            }
            ActionButton {
                text: qsTr("Update Start's shortcuts")
                enabled: compat.available && !compat.busy
                onClicked: compat.sync()
            }
            ActionButton {
                text: qsTr("Close all Windows programs")
                enabled: compat.available && !compat.busy
                onClicked: {
                    if (page.running.length === 0) {
                        compat.kill()
                        return
                    }
                    confirm.ask({
                        title: qsTr("Close all Windows programs?"),
                        text: qsTr("They are stopped at once: %1. Anything not saved in them is lost.").arg(page.runningNames),
                        confirmText: qsTr("Close them"),
                        accepted: () => compat.kill()
                    })
                }
            }
        }
    }

    // ---------- Advanced ----------

    SectionHeader { text: qsTr("Advanced") }
    ChoiceCard {
        title: qsTr("Size of Windows programs")
        description: qsTr("Windows programs draw at the size they're told. Automatic follows your display's scale.")
        keywords: "scale dpi size small tiny hidpi zoom"
        options: [{ value: "auto", label: qsTr("Automatic") }].concat(
            [1, 1.25, 1.5, 1.75, 2, 2.5, 3].map(s => ({ value: s, label: qsTr("%1 %").arg(Math.round(s * 100)) })))
        current: page.setting("scale", "auto")
        onChosen: value => backend.setValue("compatibility.scale", value)
    }
    ChoiceCard {
        title: qsTr("Light or dark")
        description: qsTr("What Windows programs are told to look like. Automatic follows your Omarchy theme; a program that is open already changes when it next starts.")
        keywords: "dark mode light mode theme color scheme appearance"
        options: [{ value: "auto", label: qsTr("Automatic") }, { value: "dark", label: qsTr("Dark") },
                  { value: "light", label: qsTr("Light") }]
        current: page.setting("theme", "auto")
        onChosen: value => backend.setValue("compatibility.theme", value)
    }
    ChoiceCard {
        title: qsTr("Windows version reported")
        description: qsTr("What Windows programs are told they run on. Some refuse to install on one they don't know.")
        keywords: "windows version 11 10 8.1 7 winver reported"
        options: [{ value: "", label: qsTr("Leave as it is") }, { value: "win11", label: qsTr("Windows 11") },
                  { value: "win10", label: qsTr("Windows 10") }, { value: "win81", label: qsTr("Windows 8.1") },
                  { value: "win7", label: qsTr("Windows 7") }]
        current: page.setting("windowsVersion", "")
        onChosen: value => backend.setValue("compatibility.windowsVersion", value)
    }
    SettingsCard {
        id: waylandCard
        readonly property bool supported: page.wayland.supported !== false
        readonly property bool on: page.setting("wayland", false) === true
        title: qsTr("Use Wayland instead of XWayland")
        description: !supported && page.wayland.reason ? page.wayland.reason
                   : qsTr("Windows programs draw through Wine's Wayland driver, at the display's own scale. Newer and less tried than XWayland.")
        keywords: "wayland xwayland x11 driver native scaling"
        clickable: supported
        enabled: supported || on
        // Unsupported, it can still be turned off, never on.
        onClicked: if (supported || on) backend.setValue("compatibility.wayland", !on)
        Label {
            text: waylandCard.on ? qsTr("On") : qsTr("Off")
            opacity: 0.8
        }
        Switch {
            checked: waylandCard.on
            enabled: waylandCard.supported || waylandCard.on
            focusPolicy: Qt.NoFocus
            onToggled: backend.setValue("compatibility.wayland", checked)
        }
    }
    SettingSwitch {
        readonly property string version: (page.status.shaderCompiler || {}).version || ""
        path: "compatibility.shaderCompiler"
        title: qsTr("DirectX shader compiler")
        description: qsTr("Microsoft's dxcompiler.dll and dxil.dll in Windows' own system folders, for DirectX 12 programs that otherwise open to an empty window. Downloaded once from Microsoft; a program that brings its own keeps using it.")
                     + (version ? " " + qsTr("Version %1.").arg(version.replace(/^v/, "")) : "")
        keywords: "dxc dxcompiler dxil directx 12 d3d12 shader compiler blank black empty window draw"
    }
    SettingSwitch {
        readonly property var versions: (page.status.directxVulkan || {}).versions || ({})
        path: "compatibility.directxVulkan"
        title: qsTr("DirectX through Vulkan under Wine")
        description: qsTr("With the Wine layers, DXVK and VKD3D-Proton draw Direct3D 8 to 12, as Proton does, instead of Wine's own: DirectX 12 games with ray tracing and shader model 6 need them. Downloaded once; Proton brings its own.")
                     + (versions.dxvk ? " " + qsTr("DXVK %1, VKD3D-Proton %2.").arg(versions.dxvk.replace(/^v/, "")).arg((versions["vkd3d-proton"] || "").replace(/^v/, "")) : "")
        keywords: "dxvk vkd3d vkd3d-proton vulkan directx d3d9 d3d11 d3d12 wine raytracing"
    }
    SettingSwitch {
        path: "compatibility.gameFixes"
        title: qsTr("Fixes for known games")
        description: qsTr("A GOG or Epic game gets the fixes umu knows for it, as its Steam copy would. Its id is looked up in umu's database, the copy Proton carries or umu's server.")
        keywords: "protonfixes umu gog game fixes gameid workarounds"
    }
    SettingSwitch {
        path: "compatibility.log"
        title: qsTr("Verbose logging")
        description: qsTr("Write everything the compatibility layer says to the logs. Slower; for finding out why something doesn't run.")
        keywords: "log debug verbose"
    }
    SettingsCard {
        title: qsTr("Environment variables")
        description: qsTr("Set for every Windows program, one NAME=value to a line.")
        keywords: "environment variables env dxvk proton wine"
        below: TextArea {
            Layout.fillWidth: true
            text: page.envText
            placeholderText: "DXVK_HUD=fps"
            font.family: "monospace"
            wrapMode: TextEdit.NoWrap
            Accessible.name: qsTr("Environment variables")
            // Tab moves on, as everywhere else on the page.
            Keys.onTabPressed: nextItemInFocusChain().forceActiveFocus(Qt.TabFocusReason)
            Keys.onBacktabPressed: nextItemInFocusChain(false).forceActiveFocus(Qt.BacktabFocusReason)
            onEditingFinished: page.saveEnv(text)
        }
    }
    LinkCard {
        external: true
        title: qsTr("Open logs")
        description: qsTr("What each Windows program said as it ran.")
        keywords: "logs errors"
        onClicked: compat.openLogs()
    }
}
