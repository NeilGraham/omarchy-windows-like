import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Gaming, Windows 11's page made of what Omarchy has for games: the game
// launchers and cloud services it installs (Install > Gaming in its menu),
// GameMode with MangoHud and Gamescope, the Xbox controller driver, and Game
// Vibes. Each install and removal is Omarchy's own script
// (omarchy install gaming … / omarchy remove gaming …), run in a terminal
// since most ask for a password, after asking here first: removing a
// launcher also deletes its games. What's installed is read the way
// Omarchy's menu reads it (its package, folder or web app).
SettingsPage {
    id: page
    pageId: "gaming"
    title: qsTr("Gaming")
    description: qsTr("Game launchers, cloud gaming, Game Mode, controllers")
    keywords: "games gaming steam launcher controller gamepad game mode"

    // What Omarchy's menu offers, with how it tells each is installed.
    readonly property var launchers: [
        { id: "steam", name: "Steam", icon: PIcons.steam,
          about: qsTr("Valve's store and library. Windows games run through Proton. Installs the graphics drivers this computer needs."),
          packages: ["steam"], desktop: ["steam"],
          removeText: qsTr("Steam is removed with all of its game libraries, settings and caches.") },
        { id: "heroic", name: "Heroic Games Launcher", icon: PIcons.launcher, x86: true,
          about: qsTr("Your Epic, GOG and Amazon Prime Gaming games in one launcher."),
          packages: ["heroic-games-launcher-bin"], desktop: ["heroic"],
          removeText: qsTr("Heroic is removed with its game libraries (~/Games/Heroic), settings and caches.") },
        { id: "epic", name: "Epic Games Launcher", icon: PIcons.launcher, x86: true,
          about: qsTr("Epic's own launcher, for the Epic Games Store."),
          packages: ["epic-games-launcher-bin"], desktop: ["epic-games-launcher"],
          removeText: qsTr("The launcher is removed with its settings, caches and each game's Wine prefix. Installed games stay, but saves kept only in a prefix are lost.") },
        { id: "lutris", name: "Lutris", icon: PIcons.wine, x86: true,
          about: qsTr("Windows games from other stores (Battle.net, EA, Ubisoft Connect…) with Wine and DXVK."),
          packages: ["lutris"], desktop: ["net.lutris.Lutris", "lutris"],
          removeText: qsTr("Lutris, Wine, umu-launcher and all their settings and caches are removed, ~/.wine too.") },
        { id: "battlenet", name: "Battle.net", icon: PIcons.launcher, x86: true,
          about: qsTr("Blizzard's launcher, run with Proton through umu-launcher. No Steam or Lutris needed."),
          folder: "~/Games/battlenet", command: ["omarchy-launch-battlenet"],
          removeText: qsTr("Battle.net is removed with its Proton prefix and the games installed in it.") },
        { id: "retroarch", name: "RetroArch", icon: PIcons.retro, iconDuo: PIcons.retroDuo,
          about: qsTr("Classic consoles, with every libretro core. Your games go in ~/Games/roms."),
          packages: ["retroarch"], desktop: ["com.libretro.RetroArch", "retroarch"],
          removeText: qsTr("RetroArch is removed with its cores, settings and saves. Your games and BIOS files in ~/Games stay.") },
        { id: "minecraft", name: "Minecraft", icon: PIcons.cube, iconDuo: PIcons.cubeDuo, x86: true,
          about: qsTr("Mojang's Minecraft launcher."),
          packages: ["minecraft-launcher"], desktop: ["minecraft-launcher"],
          installDirect: ["omarchy-install-and-launch", "Minecraft", "minecraft-launcher", "minecraft-launcher"],
          removeText: qsTr("The launcher is removed with your worlds, mods and caches.") }
    ]
    readonly property var cloud: [
        { id: "geforce-now", name: "NVIDIA GeForce NOW", icon: PIcons.cloud, iconDuo: PIcons.cloudDuo, x86: true, global: true,
          about: qsTr("Play the games you own on NVIDIA's servers. Installs as a Flatpak."),
          flatpak: "com.nvidia.geforcenow", command: ["flatpak", "run", "com.nvidia.geforcenow"],
          removeText: qsTr("GeForce NOW is removed with its data.") },
        { id: "xbox-cloud", name: "Xbox Cloud Gaming", icon: PIcons.cloud, iconDuo: PIcons.cloudDuo, global: true,
          about: qsTr("Game Pass games in the browser, as a web app."),
          file: "~/.local/share/applications/Xbox Cloud Gaming.desktop", command: ["omarchy-launch-webapp", "https://www.xbox.com/en-US/play"],
          removeCommand: ["omarchy", "remove", "gaming", "xbox", "cloud"],
          removeText: qsTr("The Xbox Cloud Gaming web app is removed.") },
        { id: "moonlight", name: "Moonlight", icon: PIcons.stream, iconDuo: PIcons.streamDuo,
          about: qsTr("Stream games from your own gaming PC (one running Sunshine or GameStream)."),
          packages: ["moonlight-qt"], desktop: ["com.moonlight_stream.Moonlight"],
          installDirect: ["omarchy-install-and-launch", "Moonlight", "moonlight-qt", "com.moonlight_stream.Moonlight"],
          removeText: qsTr("Moonlight is removed with the computers it was paired with and its settings.") }
    ]
    readonly property var toolPackages: ["gamemode", "mangohud", "gamescope"]
    readonly property var controllerPackages: ["xpadneo", "xpadneo-dkms"]

    property var installed: ({})
    property var folders: ({})
    property bool x86: true
    property bool global: true
    property bool inGamemodeGroup: true
    property bool checked: false
    property string working: ""

    function allPackages() {
        let list = page.toolPackages.concat(page.controllerPackages, ["lib32-gamemode", "lib32-mangohud"])
        for (const item of page.launchers.concat(page.cloud))
            list = list.concat(item.packages || [])
        return list
    }
    function refresh() {
        sys.run(["pacman", "-Qq"].concat(allPackages()), (code, out) => {
            const found = {}
            for (const name of out.split("\n"))
                if (name.trim() !== "")
                    found[name.trim()] = true
            page.installed = found
            page.checked = true
        })
        const present = {}
        for (const item of page.launchers.concat(page.cloud)) {
            if (item.folder || item.file)
                present[item.id] = sys.exists(sys.expand(item.folder || item.file))
        }
        page.folders = present
        if (sys.which("flatpak") !== "")
            sys.run(["flatpak", "info", "com.nvidia.geforcenow"], code => {
                const next = Object.assign({}, page.folders)
                next["geforce-now"] = code === 0
                page.folders = next
            })
        sys.run(["omarchy-hw-x86"], code => page.x86 = code === 0)
        sys.run(["omarchy-region-global"], code => page.global = code === 0)
        sys.run(["id", "-nG"], (code, out) => page.inGamemodeGroup = out.split(/\s+/).indexOf("gamemode") >= 0)
    }
    onShownChanged: if (shown) refresh()

    function isInstalled(item) {
        if (item.packages)
            return item.packages.some(p => page.installed[p])
        return !!page.folders[item.id]
    }
    readonly property bool toolsInstalled: toolPackages.every(p => installed[p])
    readonly property bool toolsAny: toolPackages.some(p => installed[p])
    readonly property bool controllersInstalled: controllerPackages.some(p => installed[p])

    function open(item) {
        if (item.command) {
            sys.launch(item.command)
            return
        }
        const dirs = ["/usr/share/applications", sys.home + "/.local/share/applications", "/var/lib/flatpak/exports/share/applications"]
        for (const id of item.desktop || [])
            for (const dir of dirs)
                if (sys.exists(dir + "/" + id + ".desktop")) {
                    sys.launch(["gtk-launch", id])
                    return
                }
    }
    // Omarchy's installer in its floating terminal, which shows the password
    // prompt and the progress, then the page looks again.
    function install(item, name, command, direct) {
        confirm.ask({
            title: qsTr("Install %1?").arg(name),
            text: qsTr("Omarchy installs it in a terminal window, where you may be asked for your password."),
            confirmText: qsTr("Install"),
            accepted: () => {
                page.working = item
                const done = () => { page.working = ""; page.refresh() }
                if (direct)
                    sys.run(command, done, 0)  // opens its own terminal
                else if (!sys.terminal(command, done))
                    done()
            }
        })
    }
    function remove(item, name, command, text) {
        confirm.ask({
            title: qsTr("Remove %1?").arg(name),
            text: text,
            confirmText: qsTr("Remove"),
            accepted: () => {
                page.working = item
                if (!sys.terminal(command, () => { page.working = ""; page.refresh() }))
                    page.working = ""
            }
        })
    }

    ConfirmDialog { id: confirm }

    component AppCard: SettingsCard {
        id: card
        required property var item
        readonly property bool present: page.isInstalled(item)
        readonly property bool offered: (!item.x86 || page.x86) && (!item.global || page.global)
        visible: present || offered
        searchable: false
        iconPath: item.icon
        iconDuo: item.iconDuo || ""
        title: item.name
        description: item.about
        BusyIndicator {
            visible: page.working === card.item.id
            running: visible
            implicitWidth: 22
            implicitHeight: 22
        }
        Label {
            visible: card.present
            text: qsTr("Installed")
            opacity: 0.6
        }
        Button {
            visible: card.present
            text: qsTr("Open")
            enabled: page.working === ""
            onClicked: page.open(card.item)
        }
        Button {
            visible: page.checked && !card.present
            text: qsTr("Install")
            highlighted: true
            enabled: page.working === ""
            onClicked: page.install(card.item.id, card.item.name,
                                    card.item.installDirect || ["omarchy", "install", "gaming", card.item.id],
                                    !!card.item.installDirect)
        }
        ToolButton {
            visible: card.present
            enabled: page.working === ""
            Accessible.name: qsTr("More options")
            onClicked: menu.openAt(this, 0, height)
            contentItem: Item {
                Icon { anchors.centerIn: parent; path: Icons.more; color: Material.foreground; size: 18 }
            }
            FeMenu {
                id: menu
                plain: true
                FeMenuItem {
                    text: qsTr("Remove")
                    onTriggered: page.remove(card.item.id, card.item.name,
                                             card.item.removeCommand || ["omarchy", "remove", "gaming", card.item.id],
                                             card.item.removeText)
                }
            }
        }
    }

    SectionHeader { text: qsTr("Game launchers") }
    // For search, which can't see the cards made from the lists: a stand-in
    // at the top of each list (search scrolls there).
    SettingsCard {
        visible: false
        title: qsTr("Game launchers")
        description: qsTr("Install Steam, Heroic, Epic, Lutris, Battle.net, RetroArch or Minecraft")
        keywords: "steam heroic epic gog lutris battle.net blizzard retroarch emulator minecraft install"
    }
    Repeater {
        model: page.launchers
        AppCard { required property var modelData; item: modelData }
    }

    SectionHeader { text: qsTr("Cloud and streaming") }
    SettingsCard {
        visible: false
        title: qsTr("Cloud gaming")
        description: qsTr("GeForce NOW, Xbox Cloud Gaming, Moonlight")
        keywords: "cloud streaming geforce now xbox game pass moonlight sunshine"
    }
    Repeater {
        model: page.cloud
        AppCard { required property var modelData; item: modelData }
    }

    SectionHeader { text: qsTr("Performance and controllers") }
    PzExpanderCard {
        id: tools
        iconPath: PIcons.gauge
        iconDuo: PIcons.gaugeDuo
        title: qsTr("Game Mode")
        description: qsTr("GameMode, MangoHud and Gamescope: more speed while you play, an overlay with the frame rate, and a compositor of a game's own")
        keywords: "game mode gamemode performance mangohud fps overlay gamescope"
        trailingItems: [
            BusyIndicator {
                visible: page.working === "tools"
                running: visible
                implicitWidth: 22
                implicitHeight: 22
            },
            Label {
                visible: page.toolsInstalled
                text: qsTr("Installed")
                opacity: 0.6
            },
            Button {
                visible: page.checked && !page.toolsInstalled
                text: qsTr("Install")
                highlighted: true
                enabled: page.working === ""
                onClicked: page.install("tools", qsTr("GameMode, MangoHud and Gamescope"), ["omarchy", "install", "gaming", "tools"], false)
            },
            Button {
                visible: page.toolsAny
                text: qsTr("Remove")
                enabled: page.working === ""
                onClicked: page.remove("tools", qsTr("GameMode, MangoHud and Gamescope"), ["omarchy", "remove", "gaming", "tools"],
                                       qsTr("GameMode, MangoHud and Gamescope are removed."))
            }
        ]

        Repeater {
            model: [
                { name: "GameMode", pkg: "gamemode", use: "gamemoderun %command%",
                  what: qsTr("Asks the system for full CPU speed and a higher priority for the game while it runs.") },
                { name: "MangoHud", pkg: "mangohud", use: "MANGOHUD=1 %command%",
                  what: qsTr("Shows the frame rate, frame times and CPU and GPU load over the game.") },
                { name: "Gamescope", pkg: "gamescope", use: "gamescope -f -- %command%",
                  what: qsTr("Runs the game in a small compositor of its own: scaling, a frame limit, full screen.") }
            ]
            RowLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: 12
                Icon {
                    Layout.alignment: Qt.AlignTop
                    path: page.installed[modelData.pkg] ? Icons.check : Icons.plus
                    color: page.installed[modelData.pkg] ? theme.accent : Material.foreground
                    opacity: page.installed[modelData.pkg] ? 1 : 0.4
                    size: 16
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Label { text: modelData.name; font.weight: Font.DemiBold }
                    Label {
                        Layout.fillWidth: true
                        text: modelData.what
                        opacity: 0.7
                        wrapMode: Text.WordWrap
                    }
                    Label {
                        text: modelData.use
                        font.family: "monospace"
                        opacity: 0.85
                    }
                }
            }
        }
        Label {
            Layout.fillWidth: true
            text: qsTr("Put them in a game's launch options in Steam or your launcher, for example: gamemoderun mangohud %command%")
            opacity: 0.65
            font.pixelSize: 12
            wrapMode: Text.WordWrap
        }
        InfoBar {
            visible: page.installed["gamemode"] === true && !page.inGamemodeGroup
            severity: "warning"
            text: qsTr("Sign out and back in to give GameMode its full priority boosts.")
        }
    }
    SettingsCard {
        id: controllers
        iconPath: PIcons.controller
        title: qsTr("Xbox controllers")
        description: page.controllersInstalled ? qsTr("The xpadneo driver is installed. Pair a controller in Bluetooth & devices (Super + Ctrl + B).")
                                               : qsTr("The xpadneo driver, for Xbox controllers over Bluetooth. Controllers on a USB cable work without it.")
        searchDescription: qsTr("The driver for Xbox controllers over Bluetooth")
        keywords: "xbox controller gamepad joystick bluetooth xpadneo"
        BusyIndicator {
            visible: page.working === "xbox-controllers"
            running: visible
            implicitWidth: 22
            implicitHeight: 22
        }
        Button {
            visible: page.controllersInstalled
            text: qsTr("Pair")
            onClicked: page.navigate("devices")
        }
        Button {
            visible: page.checked && !page.controllersInstalled
            text: qsTr("Install")
            highlighted: true
            enabled: page.working === ""
            onClicked: page.install("xbox-controllers", qsTr("the Xbox controller driver"), ["omarchy", "install", "gaming", "xbox-controllers"], false)
        }
        Button {
            visible: page.controllersInstalled
            text: qsTr("Remove")
            enabled: page.working === ""
            onClicked: page.remove("xbox-controllers", qsTr("the Xbox controller driver"), ["omarchy", "remove", "gaming", "xbox-controllers"],
                                   qsTr("The xpadneo driver and its settings are removed. Restart afterwards to unload it."))
        }
    }

    SectionHeader { text: qsTr("More") }
    LinkCard {
        external: true
        iconPath: PIcons.vibes
        iconDuo: PIcons.vibesDuo
        title: qsTr("Game Vibes")
        description: qsTr("Omarchy's own little games, and the ones you make with a coding agent in ~/Games/vibes")
        keywords: "game vibes games three.js arcade browser"
        onClicked: sys.launch(["omarchy", "games", "vibes", "launch"])
    }
    LinkCard {
        iconPath: PIcons.windows
        title: qsTr("Windows games and programs")
        description: qsTr("Run a Windows game that isn't in a launcher")
        keywords: "windows wine proton exe compatibility"
        onClicked: page.navigate("compatibility")
    }
}
