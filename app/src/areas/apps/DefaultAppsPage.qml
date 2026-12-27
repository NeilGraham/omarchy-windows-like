import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Default apps: Omarchy's own defaults (browser, terminal, editor, coding
// agent: omarchy default …, which installs a missing one in a terminal
// first), then which app opens each common kind of file (xdg-mime, which
// writes ~/.config/mimeapps.list over Omarchy's).
SettingsPage {
    id: page
    pageId: "apps/defaults"
    parentId: "apps"
    title: qsTr("Default apps")
    description: qsTr("Browser, terminal, editor, coding agent, and the apps that open your files")
    keywords: "default apps browser terminal editor agent open with file types mime"

    property string browser: ""
    property string terminal: ""
    property string editor: ""
    property string agent: ""
    property var mimeDefaults: ({})
    property string busy: ""

    // The kinds of file Windows lists first, each with the types it covers.
    readonly property var fileKinds: [
        { key: "folder", title: qsTr("Folders"), types: ["inode/directory"], icon: AppIcons.folder },
        { key: "image", title: qsTr("Pictures"), types: ["image/png", "image/jpeg", "image/gif", "image/webp", "image/bmp", "image/svg+xml"], icon: AppIcons.camera },
        { key: "video", title: qsTr("Videos"), types: ["video/mp4", "video/x-matroska", "video/webm", "video/quicktime"], icon: AppIcons.play },
        { key: "audio", title: qsTr("Music"), types: ["audio/mpeg", "audio/flac", "audio/ogg", "audio/x-wav", "audio/mp4"], icon: "M9 18V5l11-2v13 M6 15.5a3 3 0 1 1 0 5a3 3 0 1 1 0-5z M17 13.5a3 3 0 1 1 0 5a3 3 0 1 1 0-5z" },
        { key: "pdf", title: qsTr("PDF documents"), types: ["application/pdf"], icon: AppIcons.fileType },
        { key: "markdown", title: qsTr("Markdown"), types: ["text/markdown"], icon: AppIcons.fileType },
        { key: "mailto", title: qsTr("Email links"), types: ["x-scheme-handler/mailto"], icon: AppIcons.mail },
        { key: "zip", title: qsTr("Archives"), types: ["application/zip", "application/x-tar", "application/x-7z-compressed"], icon: AppIcons.box }
    ]

    function refresh() {
        sys.run(["omarchy", "default", "browser"], (code, out) => { if (code === 0) page.browser = out.trim() })
        sys.run(["omarchy", "default", "terminal"], (code, out) => { if (code === 0) page.terminal = out.trim() })
        sys.run(["omarchy", "default", "editor"], (code, out) => {
            const e = out.trim()
            if (code === 0)
                page.editor = e === "zeditor" ? "zed" : e === "subl" ? "sublime_text" : e
        })
        // Read, not asked: "omarchy default agent" with nothing after it opens the agent.
        page.agent = sys.readFile("~/.config/omarchy/defaults/agent").trim()
        for (const kind of fileKinds)
            sys.run(["xdg-mime", "query", "default", kind.types[0]], (code, out) => {
                const copy = Object.assign({}, page.mimeDefaults)
                copy[kind.key] = code === 0 ? out.trim().replace(/\.desktop$/, "") : ""
                page.mimeDefaults = copy
            })
        if (launchers.apps.length === 0)
            launchers.refresh()
    }
    onShownChanged: if (shown) refresh()

    function setDefault(kind, value) {
        page.busy = kind
        sys.run(["omarchy", "default", kind, value], () => { page.busy = ""; refresh() }, 120000)
    }

    function appName(id) {
        const app = launchers.apps.find(a => a.id === id)
        return app ? app.name : id
    }

    // The apps that say they open a type, by their launcher names.
    function handlers(kind) {
        let list = launchers.apps.filter(a => a.mimeTypes && kind.types.some(t => a.mimeTypes.includes(t)))
                                 .map(a => ({ value: a.id, label: a.name }))
        // No app says it opens these: offer every app that opens files.
        if (list.length === 0)
            list = launchers.apps.filter(a => a.kind === "app" && /%[fFuU]/.test(a.exec))
                                 .map(a => ({ value: a.id, label: a.name }))
        const current = mimeDefaults[kind.key] || ""
        if (current !== "" && !list.some(o => o.value === current))
            list.unshift({ value: current, label: appName(current) })
        return list.sort((a, b) => a.label.localeCompare(b.label))
    }

    SectionHeader { text: qsTr("Omarchy defaults") }
    ChoiceCard {
        iconPath: AppIcons.browser
        iconDuo: AppIcons.browserDuo
        title: qsTr("Web browser")
        description: qsTr("Opens links from every app. One that isn't installed yet is installed first.")
        keywords: "default browser chrome firefox brave chromium edge zen"
        busy: page.busy === "browser"
        options: [{ value: "chrome", label: "Google Chrome" }, { value: "chromium", label: "Chromium" },
                  { value: "brave", label: "Brave" }, { value: "brave-origin", label: "Brave Origin" },
                  { value: "edge", label: "Microsoft Edge" }, { value: "firefox", label: "Firefox" },
                  { value: "zen", label: "Zen" }, { value: "ladybird", label: "Ladybird" }]
        value: page.browser
        onActivated: v => page.setDefault("browser", v)
    }
    ChoiceCard {
        iconPath: AppIcons.tui
        title: qsTr("Terminal")
        description: qsTr("Super + Return and every app that opens a terminal")
        keywords: "default terminal foot alacritty ghostty kitty console"
        busy: page.busy === "terminal"
        options: [{ value: "foot", label: "Foot" }, { value: "alacritty", label: "Alacritty" },
                  { value: "ghostty", label: "Ghostty" }, { value: "kitty", label: "Kitty" }]
        value: page.terminal
        onActivated: v => page.setDefault("terminal", v)
    }
    ChoiceCard {
        iconPath: AppIcons.editor
        title: qsTr("Text editor")
        description: qsTr("Opens text files from every app, and is $EDITOR in the terminal")
        keywords: "default editor text code neovim vim vscode zed helix plain"
        busy: page.busy === "editor"
        options: [{ value: "plain", label: "Plain" }, { value: "nvim", label: "Neovim" },
                  { value: "code", label: "VS Code" }, { value: "cursor", label: "Grok Build" },
                  { value: "zed", label: "Zed" }, { value: "sublime_text", label: "Sublime Text" },
                  { value: "helix", label: "Helix" }, { value: "vim", label: "Vim" }, { value: "emacs", label: "Emacs" }]
        value: page.editor
        onActivated: v => page.setDefault("editor", v)
    }
    ChoiceCard {
        iconPath: AppIcons.ai
        iconDuo: AppIcons.aiDuo
        title: qsTr("Coding agent")
        description: qsTr("What Omarchy's Agent and the bar's agents panel open")
        keywords: "default agent ai claude codex pi opencode grok coding"
        busy: page.busy === "agent"
        options: [{ value: "claude", label: "Claude Code" }, { value: "codex", label: "Codex" },
                  { value: "grok", label: "Grok" }, { value: "pi", label: "Pi" }, { value: "opencode", label: "OpenCode" },
                  { value: "copilot", label: "GitHub Copilot" }, { value: "agy", label: "Antigravity" },
                  { value: "cursor-agent", label: "Cursor CLI" }, { value: "amp", label: "Amp" },
                  { value: "local", label: qsTr("Local model") }]
        value: page.agent
        comboWidth: 200
        // --select makes it the default without opening it (a missing one is installed in a terminal).
        onActivated: v => {
            page.busy = "agent"
            sys.run(["omarchy", "default", "agent", "--select", v], () => { page.busy = ""; page.refresh() }, 120000)
        }
    }

    SectionHeader { text: qsTr("Default apps for file types") }
    Label {
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        text: qsTr("Text and code files open in the text editor above.")
        opacity: 0.65
        wrapMode: Text.WordWrap
    }
    Repeater {
        model: page.fileKinds
        // A drop-down of its own, so a kind with no app yet says so.
        delegate: SettingsCard {
            id: kindCard
            required property var modelData
            readonly property var choices: page.handlers(modelData)
            readonly property string current: page.mimeDefaults[modelData.key] || ""
            searchable: false
            iconPath: modelData.icon
            title: modelData.title
            description: modelData.types.join(", ")
            AppComboBox {
                Layout.preferredWidth: 240
                enabled: kindCard.choices.length > 0
                model: kindCard.choices
                textRole: "label"
                valueRole: "value"
                currentIndex: kindCard.choices.findIndex(o => o.value === kindCard.current)
                displayText: currentIndex >= 0 ? currentText
                           : kindCard.choices.length > 0 ? qsTr("Choose an app") : qsTr("No app opens these")
                onActivated: {
                    const v = currentValue
                    currentIndex = Qt.binding(() => kindCard.choices.findIndex(o => o.value === kindCard.current))
                    sys.run(["xdg-mime", "default", v + ".desktop"].concat(kindCard.modelData.types), () => page.refresh())
                }
            }
        }
    }
}
