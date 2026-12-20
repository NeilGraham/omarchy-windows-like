import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Updates, as Windows Update: whether Omarchy has an update (omarchy update
// available) and how many packages do (checkupdates), Update now (omarchy
// update in the floating terminal: it snapshots first, asks, and runs the
// migrations), the version and the channel it follows. Checking downloads
// the package lists, so it is done at most every six hours by itself, and
// what it found is kept in ~/.cache/windows-like-settings/updates.json,
// where Home's Updates tile reads it too.
SettingsPage {
    id: page
    pageId: "updates"
    title: qsTr("Updates")
    description: qsTr("Omarchy, packages, firmware")
    keywords: "update upgrade windows update omarchy packages pacman"

    readonly property string cacheFile: sys.home + "/.cache/windows-like-settings/updates.json"
    property var cache: ({})
    property bool checking: false
    property var packages: []
    property string version: ""
    property string channel: ""
    property string lastUpgrade: ""
    property bool rebootRequired: false
    property string channelBusy: ""

    readonly property bool omarchyUpdate: cache.available === true
    readonly property int packageCount: cache.packages !== undefined ? cache.packages : -1

    function readCache() {
        try {
            page.cache = JSON.parse(sys.readFile(cacheFile) || "{}")
        } catch (e) {
            page.cache = {}
        }
    }

    function refresh() {
        readCache()
        sys.run(["omarchy", "version"], (code, out) => page.version = out.trim())
        sys.run(["omarchy", "version", "channel"], (code, out) => page.channel = out.trim())
        sys.run(["omarchy", "version", "pkgs"], (code, out) => page.lastUpgrade = out.trim())
        page.rebootRequired = sys.exists("~/.local/state/omarchy/reboot-required")
        const age = Date.now() / 1000 - (cache.checked || 0)
        if (!cache.checked || age > 6 * 3600)
            check()
        else if (cache.list)
            page.packages = cache.list
    }
    onShownChanged: if (shown) refresh()

    // Both checks download the package lists (to a temporary copy: nothing
    // on the system changes).
    function check() {
        if (page.checking || sys.dryRun)
            return
        page.checking = true
        sys.run(["omarchy", "update", "available"], (code, out) => {
            const lines = out.split("\n").map(l => l.trim()).filter(l => l !== "")
            sys.run(["checkupdates", "--nocolor"], (code2, out2) => {
                // 0: updates, 2: none, anything else: it couldn't tell.
                const list = code2 === 0 ? appsData.checkupdates(out2) : []
                const result = { checked: Math.floor(Date.now() / 1000), available: code === 0, lines: lines }
                if (code2 === 0 || code2 === 2)
                    result.packages = list.length
                result.list = list
                sys.writeFile(page.cacheFile, JSON.stringify(result, null, 2) + "\n")
                page.cache = result
                page.packages = list
                page.checking = false
            }, 180000)
        }, 180000)
    }

    function updateNow() {
        sys.terminal(["omarchy", "update"], () => {
            // Whatever was waiting is likely installed now: look again.
            sys.writeFile(page.cacheFile, "{}\n")
            page.refresh()
        })
    }

    function when(seconds) {
        if (!seconds)
            return ""
        const d = new Date(seconds * 1000)
        const today = new Date()
        return d.toDateString() === today.toDateString()
            ? qsTr("today, %1").arg(d.toLocaleTimeString(Qt.locale(), Locale.ShortFormat))
            : d.toLocaleString(Qt.locale(), Locale.ShortFormat)
    }

    readonly property string headline: checking ? qsTr("Checking for updates…")
        : omarchyUpdate ? qsTr("An Omarchy update is available")
        : packageCount > 0 ? (packageCount === 1 ? qsTr("1 update available") : qsTr("%1 updates available").arg(packageCount))
        : cache.checked ? qsTr("You're up to date") : qsTr("Check for updates")

    ConfirmDialog { id: confirm }

    PageHero {
        pictureWidth: 96
        pictureHeight: 84
        picture: Item {
            anchors.fill: parent
            Icon {
                id: arrows
                anchors.centerIn: parent
                path: AppIcons.update
                color: theme.accent
                size: 76
                lineWidth: 1.4
                RotationAnimation on rotation {
                    running: page.checking
                    loops: Animation.Infinite
                    from: 0
                    to: 360
                    duration: 1600
                    onStopped: arrows.rotation = 0
                }
            }
            Rectangle {
                visible: !page.checking && page.cache.checked !== undefined
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.rightMargin: 6
                width: 30
                height: 30
                radius: 15
                readonly property bool pending: page.omarchyUpdate || page.packageCount > 0
                color: pending ? theme.accent : (theme.color("green") || "#3fb950")
                border.color: theme.window
                border.width: 2
                Icon {
                    anchors.centerIn: parent
                    path: parent.pending ? "M12 6v9 M8 11l4 4 4-4" : "M6.5 12.5l3.5 3.5 7.5-8"
                    color: theme.window
                    size: 18
                    lineWidth: 2.4
                }
            }
        }
        title: page.headline
        subtitle: page.cache.checked ? qsTr("Last checked: %1").arg(page.when(page.cache.checked)) : qsTr("Not checked yet")
        detail: page.omarchyUpdate && page.cache.lines && page.cache.lines.length > 0 ? page.cache.lines[0] : ""
        actions: [
            Button {
                visible: page.omarchyUpdate || page.packageCount > 0
                text: qsTr("Update now")
                highlighted: true
                onClicked: page.updateNow()
            },
            Button {
                text: qsTr("Check for updates")
                enabled: !page.checking
                flat: page.omarchyUpdate || page.packageCount > 0
                onClicked: page.check()
            }
        ]
    }

    InfoBar {
        visible: page.rebootRequired
        severity: "warning"
        title: qsTr("Restart required")
        text: qsTr("An update needs a restart to finish.")
        Button {
            text: qsTr("Restart now")
            onClicked: sys.terminal(["omarchy", "update", "restart"], () => page.refresh())
        }
    }

    ExpanderCard {
        visible: page.packages.length > 0
        searchable: false
        iconPath: AppIcons.package_
        iconDuo: AppIcons.packageDuo
        title: page.packages.length === 1 ? qsTr("1 package to update") : qsTr("%1 packages to update").arg(page.packages.length)
        description: page.packages.slice(0, 6).map(p => p.name).join(", ") + (page.packages.length > 6 ? ", …" : "")
        Repeater {
            model: page.packages
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Label { Layout.fillWidth: true; text: modelData.name; elide: Text.ElideRight }
                Label { text: modelData.from + "  →  " + modelData.to; opacity: 0.7; font.pixelSize: 12 }
            }
        }
    }

    SectionHeader { text: qsTr("More options") }
    SettingsCard {
        iconPath: AppIcons.tag
        title: qsTr("Omarchy version")
        searchDescription: qsTr("The version of Omarchy installed")
        description: page.version !== "" ? page.version + (page.lastUpgrade !== "" ? "  ·  " + qsTr("packages last updated %1").arg(page.lastUpgrade) : "") : ""
        keywords: "version omarchy release about"
    }
    ChoiceCard {
        iconPath: AppIcons.channel
        title: qsTr("Release channel")
        description: qsTr("Stable gets tested releases; release candidates and edge get new things first")
        keywords: "channel stable rc edge insider preview beta release"
        busy: page.channelBusy !== ""
        options: [{ value: "stable", label: qsTr("Stable") }, { value: "rc", label: qsTr("Release candidate") },
                  { value: "edge", label: qsTr("Edge") }].concat(page.channel === "dev" ? [{ value: "dev", label: qsTr("Developer") }] : [])
        value: page.channel
        onActivated: v => {
            if (v === page.channel)
                return
            confirm.ask({
                title: qsTr("Change to the %1 channel?").arg(v === "rc" ? qsTr("release candidate") : v),
                text: (v === "edge" ? qsTr("Edge gets every change as it is made: newest, and the most likely to break.")
                     : v === "rc" ? qsTr("Release candidates are next release's builds, before they are called stable.")
                     : qsTr("Stable gets each release once it has been tested."))
                      + " " + qsTr("Omarchy switches its packages and runs an update in a terminal, which asks for your password."),
                confirmText: qsTr("Change channel"),
                accepted: () => {
                    page.channelBusy = v
                    sys.terminal(["omarchy", "channel", "set", v], () => { page.channelBusy = ""; page.refresh() })
                }
            })
        }
    }
    LinkCard {
        iconPath: AppIcons.history
        title: qsTr("Update history")
        description: qsTr("What was installed, updated and removed, and when")
        keywords: "update history log pacman installed removed upgraded"
        onClicked: page.navigate("updates/history")
    }
    LinkCard {
        iconPath: AppIcons.advanced
        title: qsTr("Advanced options")
        description: qsTr("AUR, firmware, dev tools, plugins, snapshots, cleaning up")
        keywords: "advanced aur firmware mise plugins orphans cache snapshot"
        onClicked: page.navigate("updates/advanced")
    }
    LinkCard {
        iconPath: AppIcons.community
        title: qsTr("What's new in Omarchy")
        description: qsTr("The release notes")
        keywords: "release notes changelog what's new"
        external: true
        onClicked: sys.openUrl("https://github.com/omacom/omarchy/releases")
    }
}
