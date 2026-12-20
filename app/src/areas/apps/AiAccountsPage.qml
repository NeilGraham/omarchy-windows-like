import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// AI accounts: Omarchy's coding-agent subscriptions (omarchy agent account
// …). Claude, Codex and Grok can each hold several accounts; one is the
// active one that sessions use, and Omarchy offers to switch when it gets
// as full as the threshold. Each account shows its plan and how much of
// each limit is used (from omarchy agent account list --json); a provider
// that is signed in shows what was done with it today and this week
// (omarchy agent usage <provider>). Signing in opens the provider's login
// in a terminal; using, renaming and removing are quick commands.
SettingsPage {
    id: page
    pageId: "accounts/ai"
    parentId: "accounts"
    title: qsTr("AI accounts")
    description: qsTr("Claude, Codex and Grok subscriptions: switch, usage and limits")
    keywords: "ai agent claude codex grok subscription account usage limits tokens switch"

    property var providers: []
    // provider id -> its usage record
    property var usage: ({})
    property string defaultAgent: ""
    property bool loading: false
    property string message: ""
    readonly property color accent: theme.accent
    readonly property color warn: theme.color("yellow") || "#e5b800"

    readonly property var others: [
        { value: "agy", label: "Gemini (Antigravity)" }, { value: "copilot", label: "GitHub Copilot" },
        { value: "cursor", label: "Cursor" }, { value: "muse", label: "Muse" }, { value: "opencode", label: "OpenCode" },
        { value: "openrouter", label: "OpenRouter" }, { value: "deepseek", label: "DeepSeek" },
        { value: "fireworks", label: "Fireworks" }, { value: "minimax", label: "MiniMax" },
        { value: "synthetic", label: "Synthetic" }, { value: "zai", label: "Z.ai" }
    ]
    readonly property var agentNames: ({
        claude: "Claude Code", codex: "Codex", grok: "Grok", pi: "Pi", opencode: "OpenCode", copilot: "GitHub Copilot",
        agy: "Antigravity", "cursor-agent": "Cursor CLI", amp: "Amp", local: qsTr("Local model"), omp: "Oh My Pi",
        crush: "Crush", kimi: "Kimi", qwen: "Qwen Code", hermes: "Hermes", openclaw: "OpenClaw", devin: "Devin CLI"
    })

    function refresh() {
        page.defaultAgent = sys.readFile("~/.config/omarchy/defaults/agent").trim()
        page.loading = true
        sys.runJson(["omarchy", "agent", "account", "list", "--json"], (ok, value) => {
            page.loading = false
            page.providers = ok && Array.isArray(value) ? value : []
            for (const p of page.providers) {
                if (!(p.accounts || []).some(a => a.signedIn))
                    continue
                sys.runJson(["omarchy", "agent", "usage", p.provider], (ok2, record) => {
                    if (!ok2)
                        return
                    const copy = Object.assign({}, page.usage)
                    copy[p.provider] = record
                    page.usage = copy
                }, 30000)
            }
        })
    }
    onShownChanged: if (shown) refresh()

    function quick(command, done) {
        sys.run(command, (code, out, err) => {
            if (code !== 0)
                page.message = (err || out).trim().split("\n").pop() || qsTr("That didn't work.")
            page.refresh()
            if (done)
                done(code)
        }, 60000)
    }
    function inTerminal(command) {
        sys.terminal(command, () => page.refresh())
    }

    // 58725754 -> "58.7M"
    function count(n) {
        n = Number(n) || 0
        if (n >= 1e9) return (n / 1e9).toFixed(1) + "B"
        if (n >= 1e6) return (n / 1e6).toFixed(1) + "M"
        if (n >= 1e3) return (n / 1e3).toFixed(1) + "K"
        return String(n)
    }
    function resetsIn(when) {
        const at = new Date(when)
        if (isNaN(at.getTime()))
            return ""
        const minutes = Math.round((at.getTime() - Date.now()) / 60000)
        if (minutes <= 0)
            return qsTr("resets now")
        if (minutes < 60)
            return qsTr("resets in %1 min").arg(minutes)
        if (minutes < 48 * 60)
            return qsTr("resets in %1 h %2 min").arg(Math.floor(minutes / 60)).arg(minutes % 60)
        return qsTr("resets %1").arg(at.toLocaleDateString(Qt.locale(), "ddd d MMM"))
    }
    function logo(provider) {
        return "file://" + (sys.env("OMARCHY_PATH") || "/usr/share/omarchy") + "/shell/plugins/agents/assets/" + provider + ".svg"
    }

    ConfirmDialog { id: confirm }

    // A name for an account: a new one's label, or a new name.
    Dialog {
        id: nameDialog
        property string provider: ""
        property string account: ""
        property bool adding: true
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        width: 420
        title: adding ? qsTr("Add a %1 account").arg(provider === "claude" ? "Claude" : provider === "codex" ? "Codex" : "Grok")
                      : qsTr("Rename account")
        onOpened: { nameInput.text = adding ? "" : account; nameInput.forceActiveFocus() }
        ColumnLayout {
            width: parent.width
            Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: nameDialog.adding ? qsTr("A name for it, like Work or Personal. Its sign-in page opens in a terminal next.")
                                        : qsTr("What this account is called here and in the agents panel.")
            }
            TextField {
                id: nameInput
                Layout.fillWidth: true
                placeholderText: qsTr("Work")
                onAccepted: nameDialog.accept()
            }
        }
        standardButtons: Dialog.Ok | Dialog.Cancel
        onAccepted: {
            const name = nameInput.text.trim()
            if (adding)
                page.inTerminal(["omarchy", "agent", "account", "add", provider].concat(name !== "" ? [name] : []))
            else if (name !== "")
                page.quick(["omarchy", "agent", "account", "rename", provider, account, name])
        }
    }

    PageHero {
        pictureWidth: 72
        pictureHeight: 72
        picture: Rectangle {
            anchors.fill: parent
            radius: Math.min(16, theme.radius + 8)
            color: Qt.rgba(page.accent.r, page.accent.g, page.accent.b, 0.15)
            Image {
                id: heroLogo
                anchors.centerIn: parent
                width: 40
                height: 40
                visible: status === Image.Ready && page.defaultAgent !== ""
                source: ["claude", "codex", "grok"].includes(page.defaultAgent) ? page.logo(page.defaultAgent) : ""
                sourceSize: Qt.size(80, 80)
            }
            Icon {
                anchors.centerIn: parent
                visible: !heroLogo.visible
                path: AppIcons.ai
                duo: AppIcons.aiDuo
                color: theme.accent
                size: 40
                lineWidth: 1.3
            }
        }
        title: qsTr("AI accounts")
        subtitle: page.defaultAgent !== "" ? qsTr("Default coding agent: %1").arg(page.agentNames[page.defaultAgent] || page.defaultAgent)
                                           : qsTr("No default coding agent chosen yet")
        actions: Button {
            text: qsTr("Change default agent")
            flat: true
            onClicked: page.navigate("apps/defaults")
        }
    }

    InfoBar {
        visible: page.message !== ""
        severity: "error"
        text: page.message
        closable: true
        onClosed: page.message = ""
    }

    Repeater {
        model: page.providers
        delegate: ColumnLayout {
            id: provider
            required property var modelData
            readonly property var record: page.usage[modelData.provider] || null
            Layout.fillWidth: true
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 20
                Layout.bottomMargin: 4
                spacing: 10
                Item {
                    Layout.preferredWidth: 22
                    Layout.preferredHeight: 22
                    Image {
                        anchors.fill: parent
                        source: page.logo(provider.modelData.provider)
                        sourceSize: Qt.size(44, 44)
                    }
                }
                Label {
                    Layout.fillWidth: true
                    text: provider.modelData.name
                    font.pixelSize: 16
                    font.bold: true
                }
                Label { text: qsTr("Offer to switch at"); opacity: 0.7 }
                ComboBox {
                    Layout.preferredWidth: 110
                    model: [75, 80, 85, 90, 95, 100]
                    displayText: currentText + "%"
                    currentIndex: model.indexOf(provider.modelData.threshold)
                    onActivated: page.quick(["omarchy", "agent", "account", "threshold", provider.modelData.provider, String(currentValue)])
                }
                Button {
                    text: qsTr("Add account")
                    flat: true
                    onClicked: { nameDialog.provider = provider.modelData.provider; nameDialog.adding = true; nameDialog.open() }
                }
            }

            Repeater {
                model: provider.modelData.accounts || []
                delegate: Rectangle {
                    id: account
                    required property var modelData
                    readonly property color tint: Material.foreground
                    Layout.fillWidth: true
                    implicitHeight: accountColumn.implicitHeight + 28
                    radius: theme.radius
                    color: theme.card
                    border.width: modelData.active && modelData.signedIn ? 2 : 1
                    border.color: modelData.active && modelData.signedIn ? Qt.rgba(page.accent.r, page.accent.g, page.accent.b, 0.7)
                                                   : Qt.rgba(tint.r, tint.g, tint.b, 0.06)

                    ColumnLayout {
                        id: accountColumn
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        anchors.leftMargin: 16
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12
                            Avatar {
                                size: 36
                                name: account.modelData.label || account.modelData.id
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1
                                RowLayout {
                                    spacing: 8
                                    Label { text: account.modelData.label || account.modelData.id; font.pixelSize: 15 }
                                    Rectangle {
                                        visible: account.modelData.active && account.modelData.signedIn
                                        radius: height / 2
                                        color: Qt.rgba(page.accent.r, page.accent.g, page.accent.b, 0.2)
                                        implicitWidth: activeLabel.implicitWidth + 14
                                        implicitHeight: activeLabel.implicitHeight + 4
                                        Label { id: activeLabel; anchors.centerIn: parent; text: qsTr("In use"); color: theme.accent; font.pixelSize: 11 }
                                    }
                                    Label {
                                        visible: !!account.modelData.plan
                                        text: account.modelData.plan
                                        opacity: 0.7
                                        font.pixelSize: 12
                                    }
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: account.modelData.signedIn ? (account.modelData.email || qsTr("Signed in")) : qsTr("Not signed in")
                                    opacity: 0.65
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                }
                            }
                            Button {
                                visible: account.modelData.signedIn && !account.modelData.active
                                text: qsTr("Use this account")
                                onClicked: page.quick(["omarchy", "agent", "account", "use", provider.modelData.provider, account.modelData.id])
                            }
                            Button {
                                visible: !account.modelData.signedIn
                                text: qsTr("Sign in")
                                highlighted: true
                                onClicked: page.inTerminal(["omarchy", "agent", "account", "add", "--reauth", account.modelData.id, provider.modelData.provider])
                            }
                            ToolButton {
                                id: more
                                implicitWidth: 36
                                implicitHeight: 36
                                Accessible.name: qsTr("More options")
                                contentItem: Item {
                                    Icon { anchors.centerIn: parent; path: AppIcons.more; color: Material.foreground; size: 18; lineWidth: 2.6 }
                                }
                                onClicked: accountMenu.open()
                                Menu {
                                    id: accountMenu
                                    y: more.height
                                    MenuItem {
                                        text: qsTr("Rename")
                                        onTriggered: {
                                            nameDialog.provider = provider.modelData.provider
                                            nameDialog.account = account.modelData.id
                                            nameDialog.adding = false
                                            nameDialog.open()
                                        }
                                    }
                                    MenuItem {
                                        text: qsTr("Sign in again")
                                        onTriggered: page.inTerminal(["omarchy", "agent", "account", "add", "--reauth", account.modelData.id, provider.modelData.provider])
                                    }
                                    MenuSeparator {}
                                    MenuItem {
                                        text: qsTr("Remove")
                                        onTriggered: confirm.ask({
                                            title: qsTr("Remove %1?").arg(account.modelData.label || account.modelData.id),
                                            text: qsTr("Omarchy forgets this sign-in. Its sessions are handed to another %1 account, if there is one.").arg(provider.modelData.name),
                                            confirmText: qsTr("Remove"),
                                            accepted: () => page.quick(["omarchy", "agent", "account", "remove", "--yes", provider.modelData.provider, account.modelData.id])
                                        })
                                    }
                                }
                            }
                        }

                        // How full each limit is, as the agents panel shows it.
                        Repeater {
                            model: account.modelData.limits || []
                            delegate: ColumnLayout {
                                id: limit
                                required property var modelData
                                readonly property real used: Math.max(0, Math.min(1, Number(modelData.percent) || 0))
                                readonly property bool high: used * 100 >= provider.modelData.threshold || used >= 0.9
                                Layout.fillWidth: true
                                Layout.leftMargin: 48
                                spacing: 4
                                RowLayout {
                                    Layout.fillWidth: true
                                    Label { Layout.fillWidth: true; text: limit.modelData.title || limit.modelData.label; font.pixelSize: 13 }
                                    Label {
                                        text: qsTr("%1% used").arg(Math.round(limit.used * 100)) + "  ·  " + page.resetsIn(limit.modelData.resetsAt)
                                        opacity: 0.7
                                        font.pixelSize: 12
                                    }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 6
                                    radius: 3
                                    color: Qt.rgba(account.tint.r, account.tint.g, account.tint.b, 0.1)
                                    Rectangle {
                                        width: Math.max(limit.used > 0 ? 6 : 0, parent.width * limit.used)
                                        height: parent.height
                                        radius: 3
                                        color: limit.high ? page.warn : theme.accent
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // What was done with it: today, and the week as bars.
            Rectangle {
                visible: provider.record !== null && provider.record.hasLocalStats === true
                readonly property color tint: Material.foreground
                Layout.fillWidth: true
                implicitHeight: statsRow.implicitHeight + 28
                radius: theme.radius
                color: theme.card
                border.color: Qt.rgba(tint.r, tint.g, tint.b, 0.06)
                RowLayout {
                    id: statsRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 28
                    Icon { path: AppIcons.gauge; color: theme.accent; size: 22; Layout.alignment: Qt.AlignTop }
                    Repeater {
                        model: provider.record ? [
                            { value: page.count(provider.record.todayTotalTokens), label: qsTr("Tokens today") },
                            { value: String(provider.record.todaySessions || 0), label: qsTr("Sessions today") },
                            { value: String(provider.record.todayPrompts || 0), label: qsTr("Prompts today") },
                            { value: String(provider.record.activeDays || 0), label: qsTr("Days used") }
                        ] : []
                        delegate: ColumnLayout {
                            required property var modelData
                            spacing: 0
                            Label { text: modelData.value; font.pixelSize: 20; font.weight: Font.DemiBold }
                            Label { text: modelData.label; opacity: 0.65; font.pixelSize: 12 }
                        }
                    }
                    Item { Layout.fillWidth: true }
                    // The last seven days' tokens.
                    ColumnLayout {
                        spacing: 4
                        readonly property var days: provider.record ? (provider.record.recentDays || []) : []
                        readonly property real most: Math.max(1, ...days.map(d => Number(d.messageCount) || 0))
                        RowLayout {
                            id: bars
                            spacing: 5
                            Repeater {
                                model: parent.parent.days
                                delegate: Item {
                                    required property var modelData
                                    implicitWidth: 14
                                    implicitHeight: 44
                                    ToolTip.visible: barHover.hovered
                                    ToolTip.text: new Date(modelData.date + "T12:00:00").toLocaleDateString(Qt.locale(), "ddd d MMM") + ": " + page.count(modelData.messageCount)
                                    HoverHandler { id: barHover }
                                    Rectangle {
                                        anchors.bottom: parent.bottom
                                        width: parent.width
                                        height: Math.max(2, parent.height * (Number(modelData.messageCount) || 0) / bars.parent.most)
                                        radius: 2
                                        color: Number(modelData.messageCount) > 0 ? theme.accent : Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.15)
                                    }
                                }
                            }
                        }
                        Label { text: qsTr("Last 7 days"); opacity: 0.65; font.pixelSize: 11; Layout.alignment: Qt.AlignHCenter }
                    }
                }
            }
        }
    }

    Label {
        visible: !page.loading && page.providers.length === 0
        Layout.fillWidth: true
        Layout.topMargin: 12
        text: qsTr("No subscription accounts yet. Sign in to one below, or with omarchy agent account add.")
        wrapMode: Text.WordWrap
        opacity: 0.65
    }

    SectionHeader { text: qsTr("Other providers") }
    SettingsCard {
        iconPath: AppIcons.plus
        title: qsTr("Sign in to another provider")
        description: qsTr("Gemini, Copilot, Cursor, or an API key for OpenRouter, DeepSeek and others. Their usage shows in the bar's agents panel.")
        keywords: "gemini copilot cursor openrouter deepseek api key provider sign in"
        ComboBox {
            id: otherProvider
            Layout.preferredWidth: 220
            model: page.others
            textRole: "label"
            valueRole: "value"
        }
        Button {
            text: qsTr("Sign in")
            onClicked: page.inTerminal(["omarchy", "agent", "account", "add", otherProvider.currentValue])
        }
    }
}
