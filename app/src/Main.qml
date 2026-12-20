import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Effects
import QtQuick.Layouts
import "Icons.js" as Icons
import "Pages.js" as CorePages
import "SystemPages.js" as SystemPages
import "ConnectPages.js" as ConnectPages
import "PersonalPages.js" as PersonalPages
import "AppsPages.js" as AppsPages

// Laid out like Windows 11's Settings: your account, search and the
// categories down the left, the current page on the right under its title
// (with the pages above it before it, each a link back), its settings in
// cards.
//
// Pages are made the first time they're opened (see Pages.js and each
// area's), and kept: search goes by settings-index.json, written from every
// page by --search-index, so it finds what is on a page never opened.
ApplicationWindow {
    id: win
    width: 1100
    height: 760
    // Narrow enough for half of a small screen, or a third of a wide one.
    minimumWidth: 480
    minimumHeight: 420
    visible: true
    title: qsTr("Settings")
    color: theme.window

    Material.theme: theme.dark ? Material.Dark : Material.Light
    Material.accent: theme.accent
    Material.background: theme.card
    Material.foreground: theme.foreground
    Material.roundedScale: theme.radius

    // The navigation by the room there is, as Windows' does it: whole; then
    // slimmer, its picture smaller; then put away behind a menu button (☰),
    // which opens it over the page.
    readonly property bool navSlim: width < 920
    readonly property bool navHidden: width < 660
    property bool navOpen: false
    onNavHiddenChanged: navOpen = false
    readonly property int titleSize: navSlim ? 24 : 28
    // ☰: the navigation, over the page.
    component MenuButton: ToolButton {
        focusPolicy: Qt.NoFocus
        implicitWidth: 40
        implicitHeight: 36
        Accessible.name: qsTr("Navigation")
        ToolTip.visible: hovered
        ToolTip.text: win.navOpen ? qsTr("Close navigation") : qsTr("Open navigation")
        onClicked: win.navOpen = !win.navOpen
        contentItem: Item {
            Icon { anchors.centerIn: parent; path: Icons.menu; color: Material.foreground; size: 18 }
        }
    }
    function focusSearch() {
        if (navHidden)
            navOpen = true
        searchField.forceActiveFocus()
    }

    property bool helpVisible: false
    property string pageId: "home"
    // The pages visited before this one, for Back.
    property var history: []

    // The navigation, top to bottom; each is a page with the same id.
    readonly property var categories: [
        { id: "home", title: qsTr("Home"), icon: Icons.home, duo: Icons.homeDuo },
        { id: "system", title: qsTr("System"), icon: Icons.system, duo: Icons.systemDuo },
        { id: "devices", title: qsTr("Bluetooth & devices"), icon: Icons.devices, duo: Icons.devicesDuo },
        { id: "network", title: qsTr("Network & internet"), icon: Icons.network, duo: Icons.networkDuo },
        { id: "personalization", title: qsTr("Personalization"), icon: Icons.personalization, duo: Icons.personalizationDuo },
        { id: "apps", title: qsTr("Apps"), icon: Icons.apps, duo: Icons.appsDuo },
        { id: "accounts", title: qsTr("Accounts"), icon: Icons.accounts, duo: Icons.accountsDuo },
        { id: "time", title: qsTr("Time & language"), icon: Icons.time, duo: Icons.timeDuo },
        { id: "gaming", title: qsTr("Gaming"), icon: Icons.gaming, duo: Icons.gamingDuo },
        { id: "accessibility", title: qsTr("Accessibility"), icon: Icons.accessibility, duo: Icons.accessibilityDuo },
        { id: "privacy", title: qsTr("Privacy & security"), icon: Icons.privacy, duo: Icons.privacyDuo },
        { id: "updates", title: qsTr("Updates"), icon: Icons.updates, duo: Icons.updatesDuo },
        { id: "plugin", title: qsTr("Plugin"), icon: Icons.plugin, duo: Icons.pluginDuo }
    ]

    // Every page there is: id -> file.
    readonly property var sources: Object.assign({}, CorePages.sources, SystemPages.sources, ConnectPages.sources,
                                                 PersonalPages.sources, AppsPages.sources)
    // Pages that moved, by the id they had: what opens them (open(), --page,
    // the Start menu's and the taskbar's links) still finds them.
    readonly property var movedPages: ({
        "package/taskbar": "personalization/taskbar",
        "package/snapping": "system/multitasking"
    })
    // The pages made so far: id -> page. `made` changes with it, for bindings.
    property var made: ({})
    property int madeCount: 0

    readonly property var currentPage: { madeCount; return made[pageId] || null }
    // The pages above this one, top first: System, then Display's own.
    readonly property var ancestors: {
        madeCount
        const out = []
        let page = currentPage
        while (page && page.parentId !== "" && made[page.parentId]) {
            page = made[page.parentId]
            out.unshift(page)
        }
        return out
    }
    readonly property string categoryId: ancestors.length > 0 ? ancestors[0].pageId : pageId
    readonly property bool canGoBack: history.length > 0 || ancestors.length > 0

    function category(id) {
        return categories.find(c => c.id === id) || null
    }

    // Whether the page in front is `id` or under it.
    function under(id) {
        return pageId === id || ancestors.some(p => p.pageId === id)
    }

    // Makes a page (and the pages above it, for the title) if it isn't yet.
    function ensure(id) {
        if (made[id])
            return made[id]
        const source = sources[id]
        if (!source)
            return null
        const component = Qt.createComponent(source)
        if (component.status !== Component.Ready) {
            console.warn("Settings: " + id + ": " + component.errorString())
            return null
        }
        const page = component.createObject(pageHost, { visible: false })
        if (!page) {
            console.warn("Settings: " + id + " couldn't be made")
            return null
        }
        page.anchors.fill = pageHost
        page.navigate.connect(target => win.open(target))
        made[id] = page
        madeCount++
        if (page.parentId !== "")
            ensure(page.parentId)
        return page
    }

    function findPage(id) {
        return ensure(id)
    }

    function go(id) {
        if (id === pageId || !ensure(id))
            return
        history = history.concat([pageId])
        pageId = id
    }

    // A page by its id, or a page and what it's to show after it:
    // "compatibility/files/7-zip" is the Files page, for 7-zip.
    function open(target) {
        for (const old in movedPages) {
            if (target === old || target.startsWith(old + "/"))
                target = movedPages[old] + target.slice(old.length)
        }
        let id = target, argument = ""
        while (!sources[id]) {
            const cut = id.lastIndexOf("/")
            if (cut < 0)
                return false
            argument = id.slice(cut + 1) + (argument !== "" ? "/" + argument : "")
            id = id.slice(0, cut)
        }
        const page = ensure(id)
        if (!page)
            return false
        if (argument !== "" && typeof page.show === "function")
            page.show(argument)
        go(id)
        return true
    }

    // From the command line, or another start of Settings (the Start menu's
    // search): a page, and the setting on it to point at.
    function openFromOutside(target, setting) {
        if (target !== "" && !open(target))
            return
        if (setting !== "")
            Qt.callLater(() => revealSetting(currentPage, setting))
    }

    function revealSetting(page, title) {
        const item = page ? findCard(page, title) : null
        if (item)
            page.reveal(item)
    }

    function findCard(item, title) {
        for (let i = 0; i < item.children.length; ++i) {
            const child = item.children[i]
            if (child.searchable === true && (child.searchTitle === title || child.title === title))
                return child
            const found = findCard(child, title)
            if (found)
                return found
        }
        return null
    }

    // `--page compatibility/files/<program>`, as Files' right-click menu opens it.
    // Back from there goes up to the page above, not to a page never seen.
    Component.onCompleted: {
        ensure("home")
        if (startPage !== "" || startSetting !== "")
            openFromOutside(startPage, startSetting)
        history = []
    }

    onPageIdChanged: {
        navOpen = false
        showCurrent()
        remember(pageId)
    }

    // The pages opened lately, newest first, for Home's Recommended settings
    // (~/.local/state/omarchy-windows-like/settings-recent.json). Only pages
    // under a category: the categories are in the navigation already.
    readonly property string recentFile: "~/.local/state/omarchy-windows-like/settings-recent.json"
    function remember(id) {
        if (screenshotMode || sys.dryRun || id === "home" || categories.some(c => c.id === id))
            return
        let list = []
        try { list = JSON.parse(sys.readFile(recentFile)) } catch (e) {}
        if (!Array.isArray(list))
            list = []
        list = [id].concat(list.filter(p => p !== id)).slice(0, 12)
        sys.writeFile(recentFile, JSON.stringify(list) + "\n")
    }
    onActiveChanged: showCurrent()
    onCurrentPageChanged: showCurrent()
    function showCurrent() {
        for (const id in made) {
            const page = made[id]
            page.visible = page === currentPage
            page.shown = page === currentPage && (win.active || win.alwaysShown)
        }
    }
    // A screenshot (or the index) is taken with no window manager to make the window active.
    readonly property bool alwaysShown: screenshotMode

    function back() {
        if (history.length > 0) {
            pageId = history[history.length - 1]
            history = history.slice(0, -1)
        } else if (ancestors.length > 0) {
            pageId = ancestors[ancestors.length - 1].pageId
        }
    }

    function stepCategory(step) {
        const ids = categories.map(c => c.id)
        go(ids[(ids.indexOf(categoryId) + step + ids.length) % ids.length])
    }

    // ---------- Search ----------

    // Every page, and every card on it, that search can find: the card's
    // title, description and keywords, but not its page's title, so
    // "snapping" finds the page rather than everything on it. Written to
    // settings-index.json by --search-index, from every page.
    function buildIndex() {
        for (const id in sources)
            ensure(id)
        const crumbOf = page => {
            const names = []
            let p = page
            while (p) {
                names.unshift(p.title)
                p = p.parentId !== "" ? made[p.parentId] : null
            }
            return names
        }
        const categoryOf = page => {
            let p = page
            while (p && p.parentId !== "" && made[p.parentId])
                p = made[p.parentId]
            return p ? p.pageId : ""
        }
        const out = []
        const walk = (page, item) => {
            for (let i = 0; i < item.children.length; ++i) {
                const child = item.children[i]
                if (child.searchable === true && child.searchTitle)
                    out.push({ page: page.pageId, setting: child.searchTitle, title: child.searchTitle,
                               description: child.searchDescription || "", keywords: child.keywords || "",
                               path: crumbOf(page), category: categoryOf(page) })
                // A card holding settings of its own (Multitasking's Snap
                // windows) says so with searchChildren, and they're found too.
                if (!(child.searchable === true && child.searchTitle) || child.searchChildren === true)
                    walk(page, child)
            }
        }
        const ids = Object.keys(sources).sort()
        for (const id of ids) {
            const page = made[id]
            if (!page)
                continue
            const entry = { page: id, setting: "", title: page.title, description: page.description || "",
                            keywords: page.keywords || "", path: crumbOf(page).slice(0, -1), category: categoryOf(page) }
            out.push(entry)
            const from = out.length
            walk(page, page)
            // A card named as its page (Wi-Fi's own switch) is the page in
            // search: one result, found by the card's words too.
            for (let i = out.length - 1; i >= from; --i) {
                if (out[i].title !== page.title)
                    continue
                entry.keywords = [entry.keywords, out[i].keywords].filter(k => k !== "").join(" ")
                out.splice(i, 1)
            }
        }
        return out
    }

    // What search looks through: the index (the pages' as written), else
    // the pages made so far (a build without one).
    readonly property var index: searchIndex.length > 0 ? searchIndex : []

    function search(query, max) {
        const words = query.toLowerCase().split(/\s+/).filter(w => w !== "")
        if (words.length === 0)
            return []
        const rows = index.length > 0 ? index : liveIndex()
        const found = []
        for (let i = 0; i < rows.length; ++i) {
            const r = rows[i]
            const title = r.title.toLowerCase()
            const text = (title + " " + r.description + " " + r.keywords).toLowerCase()
            if (!words.every(w => text.includes(w)))
                continue
            // Titles that start with what was typed first, then titles that
            // have it, then pages before settings, then index order.
            const rank = title.startsWith(words.join(" ")) ? 0 : words.every(w => title.includes(w)) ? 1 : 2
            found.push({ r: r, rank: rank * 2 + (r.setting === "" ? 0 : 1), i: i })
        }
        return found.sort((a, b) => a.rank - b.rank || a.i - b.i).map(x => x.r).slice(0, max || 8)
    }

    function liveIndex() {
        const out = []
        for (const id in made) {
            const page = made[id]
            out.push({ page: id, setting: "", title: page.title, description: "", keywords: "", path: [], category: categoryId })
        }
        return out
    }

    function openResult(result) {
        searchField.text = ""
        searchField.focus = false
        navOpen = false
        openFromOutside(result.page, result.setting)
    }

    Shortcut { sequence: "?"; context: Qt.ApplicationShortcut; enabled: !searchField.activeFocus; onActivated: win.helpVisible = !win.helpVisible }
    Shortcut { sequence: "Ctrl+Q"; context: Qt.ApplicationShortcut; onActivated: Qt.quit() }
    Shortcut {
        sequence: "Esc"
        context: Qt.ApplicationShortcut
        onActivated: {
            if (win.helpVisible)
                win.helpVisible = false
            else if (searchField.activeFocus || searchField.text !== "") {
                searchField.text = ""
                searchField.focus = false
            } else {
                win.navOpen = false
            }
        }
    }
    Shortcut { sequences: ["Ctrl+F", "Ctrl+E"]; context: Qt.ApplicationShortcut; onActivated: win.focusSearch() }
    Shortcut { sequences: [StandardKey.Back]; context: Qt.ApplicationShortcut; onActivated: win.back() }
    Shortcut { sequence: "Ctrl+Tab"; context: Qt.ApplicationShortcut; onActivated: win.stepCategory(1) }
    Shortcut { sequences: ["Ctrl+Shift+Tab", "Ctrl+Shift+Backtab"]; context: Qt.ApplicationShortcut; onActivated: win.stepCategory(-1) }
    // Ctrl + 1, 2, … 9 for the first nine categories in the navigation.
    Instantiator {
        model: win.categories.slice(0, 9)
        delegate: Shortcut {
            required property var modelData
            required property int index
            sequence: "Ctrl+" + (index + 1)
            context: Qt.ApplicationShortcut
            onActivated: win.go(modelData.id)
        }
    }

    // The Display page lists the monitors as they are now, so ask Hyprland
    // again while it's in front (Displays may just have changed them).
    Timer {
        interval: 2000
        repeat: true
        triggeredOnStart: true
        running: win.active && win.pageId === "display"
        onTriggered: monitors.refresh()
    }
    // The same for Compatibility: everything when it comes to the front, then
    // whether it's ready and what is running (a terminal may be installing it).
    // It is asked once whenever the category is opened, in front or not
    // (Files may open it behind another window).
    readonly property bool compatibilityShown: under("compatibility")
    onCompatibilityShownChanged: if (compatibilityShown) compat.refresh()
    Timer {
        interval: 3000
        repeat: true
        running: win.active && win.compatibilityShown
        onRunningChanged: if (running) compat.refresh()
        onTriggered: compat.poll()
    }

    // Right-to-left languages mirror the window; the Translator sets the
    // application's layout direction.
    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: Qt.application.layoutDirection === Qt.RightToLeft
        LayoutMirroring.childrenInherit: true

        // The mouse's back button, anywhere.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.BackButton
            onClicked: win.back()
        }

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // The navigation's place beside the page, while it has one.
            Item {
                visible: !win.navHidden
                Layout.preferredWidth: navPane.width
                Layout.fillHeight: true
            }

            // The current page
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.topMargin: win.navHidden ? 12 : 28
                Layout.leftMargin: win.navHidden ? 20 : win.navSlim ? 20 : 28
                Layout.rightMargin: win.navSlim ? 4 : 12
                spacing: 0

                // Back and the menu, while the navigation is put away.
                RowLayout {
                    visible: win.navHidden
                    Layout.fillWidth: true
                    Layout.leftMargin: -8
                    Layout.bottomMargin: 8
                    spacing: 4
                    ToolButton {
                        enabled: win.canGoBack
                        opacity: enabled ? 1 : 0.35
                        focusPolicy: Qt.NoFocus
                        implicitWidth: 40
                        implicitHeight: 36
                        Accessible.name: qsTr("Back")
                        onClicked: win.back()
                        contentItem: Item {
                            Icon { anchors.centerIn: parent; path: Icons.back; color: Material.foreground; size: 16; mirrorable: true }
                        }
                    }
                    MenuButton {}
                    Label {
                        Layout.fillWidth: true
                        Layout.leftMargin: 4
                        text: qsTr("Settings")
                        font.pixelSize: 13
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.rightMargin: 16
                    Layout.bottomMargin: 20
                    spacing: 12

                    // "System  ›  Display": the pages above are links back.
                    Repeater {
                        model: win.ancestors
                        RowLayout {
                            id: crumb
                            required property var modelData
                            spacing: 12
                            Label {
                                text: crumb.modelData.title
                                Layout.maximumWidth: pageHost.width * 0.4
                                elide: Text.ElideRight
                                font.pixelSize: win.titleSize
                                font.weight: Font.DemiBold
                                opacity: parentLink.containsMouse ? 0.85 : 0.6
                                MouseArea {
                                    id: parentLink
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.go(crumb.modelData.pageId)
                                }
                            }
                            Icon {
                                path: Icons.chevron
                                color: Material.foreground
                                opacity: 0.6
                                size: 20
                                mirrorable: true
                            }
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        text: win.currentPage ? win.currentPage.title : ""
                        font.pixelSize: win.titleSize
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    // The package's changes apply in the background.
                    BusyIndicator {
                        visible: (win.under("package") && backend.applying)
                                 || (win.under("compatibility") && compat.busy)
                        running: visible
                        implicitWidth: 24
                        implicitHeight: 24
                    }
                    Label {
                        visible: win.under("package") && backend.error === "" && backend.status !== ""
                        text: backend.status
                        opacity: 0.6
                    }
                    // What Compatibility is doing: a download, an uninstall.
                    Label {
                        visible: win.under("compatibility") && compat.busy
                        text: compat.doing
                        opacity: 0.6
                    }
                }

                // An error from saving or applying, like Windows' info bar.
                InfoBar {
                    id: errorBar
                    Layout.rightMargin: 16
                    Layout.bottomMargin: 12
                    readonly property bool compatError: win.under("compatibility") && compat.error !== ""
                    visible: (win.under("package") && backend.error !== "") || compatError
                    severity: "error"
                    text: compatError ? compat.error : backend.error
                    // Something that failed once stays said until dismissed.
                    closable: compatError
                    onClosed: compat.clearError()
                }

                Item {
                    id: pageHost
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                }
            }
        }

        // Under the navigation while it's open over the page: a click puts it away.
        Rectangle {
            anchors.fill: parent
            visible: opacity > 0
            opacity: win.navHidden && win.navOpen ? 1 : 0
            color: "#66000000"
            Behavior on opacity { NumberAnimation { duration: 150 } }
            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onClicked: win.navOpen = false
                onWheel: wheel => wheel.accepted = true
            }
        }

        // Navigation
        Rectangle {
            id: navPane
            readonly property bool away: win.navHidden && !win.navOpen
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.leftMargin: away ? -width : 0
            // Wide enough for the names; a longer one (in another
            // language) wraps to a second line.
            width: win.navSlim && !win.navHidden ? 220 : 288
            visible: !win.navHidden || anchors.leftMargin > -width
            color: win.navHidden ? theme.window : "transparent"
            Behavior on anchors.leftMargin {
                enabled: win.navHidden
                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
            }
            // Clicks between its items stay in it.
            MouseArea { anchors.fill: parent; enabled: win.navHidden; hoverEnabled: true }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 12
                anchors.rightMargin: 4
                spacing: 2

                RowLayout {
                    Layout.fillWidth: true
                    Layout.bottomMargin: 6
                    spacing: 8
                    ToolButton {
                        enabled: win.canGoBack
                        opacity: enabled ? 1 : 0.35
                        focusPolicy: Qt.NoFocus
                        implicitWidth: 40
                        implicitHeight: 36
                        Accessible.name: qsTr("Back")
                        ToolTip.visible: hovered
                        ToolTip.text: qsTr("Back")
                        onClicked: win.back()
                        contentItem: Item {
                            Icon {
                                anchors.centerIn: parent
                                path: Icons.back
                                color: Material.foreground
                                size: 16
                                mirrorable: true
                            }
                        }
                    }
                    MenuButton { visible: win.navHidden }
                    Label {
                        Layout.fillWidth: true
                        text: qsTr("Settings")
                        font.pixelSize: 13
                    }
                }

                // Your account, as Windows has it at the top: a click opens Accounts.
                ItemDelegate {
                    id: profile
                    Layout.fillWidth: true
                    Layout.bottomMargin: 10
                    padding: 8
                    hoverEnabled: true
                    focusPolicy: Qt.NoFocus
                    Accessible.name: sys.fullName
                    onClicked: win.go("accounts")
                    background: Rectangle {
                        radius: Math.min(6, theme.radius)
                        color: profile.hovered ? Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.05) : "transparent"
                    }
                    contentItem: RowLayout {
                        spacing: win.navSlim ? 10 : 14
                        Avatar {
                            size: win.navSlim ? 44 : 60
                            source: sys.avatar
                            name: sys.fullName
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Label {
                                Layout.fillWidth: true
                                text: sys.fullName
                                font.pixelSize: 15
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            Label {
                                Layout.fillWidth: true
                                text: win.navSlim && !win.navHidden ? qsTr("Local account") : qsTr("Local account") + " · " + sys.hostName
                                font.pixelSize: 12
                                opacity: 0.65
                                elide: Text.ElideRight
                            }
                        }
                    }
                }

                // Search, as Windows has it above the categories.
                TextField {
                    id: searchField
                    Layout.fillWidth: true
                    Layout.leftMargin: 4
                    Layout.rightMargin: 4
                    Layout.bottomMargin: 10
                    implicitHeight: 36
                    leftPadding: 12
                    rightPadding: 36
                    topPadding: 0
                    bottomPadding: 0
                    verticalAlignment: TextInput.AlignVCenter
                    font.pixelSize: 14
                    Accessible.name: qsTr("Find a setting")

                    readonly property var results: win.search(text)
                    property int selected: 0
                    onTextChanged: selected = 0

                    Keys.onDownPressed: selected = Math.min(selected + 1, results.length - 1)
                    Keys.onUpPressed: selected = Math.max(selected - 1, 0)
                    Keys.onReturnPressed: if (results.length > 0) win.openResult(results[selected])
                    Keys.onEnterPressed: if (results.length > 0) win.openResult(results[selected])

                    background: Rectangle {
                        radius: Math.min(6, theme.radius)
                        color: theme.card
                        border.width: 1
                        border.color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.08)
                        // Windows underlines the field in the accent while it's typed in.
                        Rectangle {
                            visible: searchField.activeFocus
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 2
                            color: theme.accent
                        }
                    }

                    Label {
                        anchors.fill: parent
                        anchors.leftMargin: searchField.leftPadding
                        anchors.rightMargin: searchField.rightPadding
                        verticalAlignment: Text.AlignVCenter
                        visible: searchField.text === ""
                        text: qsTr("Find a setting")
                        font.pixelSize: 14
                        opacity: 0.55
                        elide: Text.ElideRight
                    }
                    Icon {
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        path: Icons.search
                        color: Material.foreground
                        opacity: 0.7
                        size: 16
                    }

                    Popup {
                        y: searchField.height + 4
                        width: Math.max(searchField.width, 380)
                        padding: 4
                        visible: searchField.activeFocus && searchField.text.trim() !== ""
                        closePolicy: Popup.NoAutoClose
                        focus: false
                        background: Rectangle {
                            radius: Math.min(8, theme.radius)
                            color: theme.card
                            border.color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.12)
                        }
                        contentItem: ColumnLayout {
                            spacing: 0
                            Repeater {
                                model: searchField.results
                                ItemDelegate {
                                    id: result
                                    required property var modelData
                                    required property int index
                                    readonly property var cat: win.category(modelData.category)
                                    Layout.fillWidth: true
                                    focusPolicy: Qt.NoFocus
                                    highlighted: index === searchField.selected
                                    onClicked: win.openResult(modelData)
                                    contentItem: RowLayout {
                                        spacing: 12
                                        Icon {
                                            path: result.cat ? result.cat.icon : Icons.search
                                            duo: result.cat ? result.cat.duo : ""
                                            color: theme.accent
                                            size: 18
                                        }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 0
                                            Label {
                                                Layout.fillWidth: true
                                                text: result.modelData.title
                                                font.pixelSize: 14
                                                elide: Text.ElideRight
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                visible: text !== ""
                                                text: (result.modelData.path || []).join("  ›  ")
                                                font.pixelSize: 12
                                                opacity: 0.6
                                                elide: Text.ElideRight
                                            }
                                        }
                                    }
                                }
                            }
                            Label {
                                visible: searchField.results.length === 0
                                Layout.margins: 12
                                text: qsTr("No results")
                                opacity: 0.6
                            }
                        }
                    }
                }

                ScrollView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    contentWidth: availableWidth
                    clip: true
                    ColumnLayout {
                        width: parent.width
                        spacing: 2
                        Repeater {
                            model: win.categories
                            NavItem {
                                required property var modelData
                                label: modelData.title
                                iconPath: modelData.icon
                                iconDuo: modelData.duo
                                current: win.categoryId === modelData.id
                                onClicked: win.go(modelData.id)
                            }
                        }
                    }
                }

                Label {
                    Layout.leftMargin: 12
                    Layout.topMargin: 6
                    text: qsTr("? for shortcuts")
                    opacity: 0.5
                }
            }

        }

        // Shortcuts
        Rectangle {
            anchors.fill: parent
            visible: win.helpVisible
            color: "#cc000000"
            MouseArea {
                anchors.fill: parent
                onClicked: win.helpVisible = false
            }
            Pane {
                anchors.centerIn: parent
                padding: 24
                Material.roundedScale: theme.radius
                GridLayout {
                    columns: 2
                    columnSpacing: 32
                    rowSpacing: 8
                    Repeater {
                        // Key, then what it does: two cells per row.
                        model: [
                            "Ctrl + F", qsTr("Find a setting"),
                            "Ctrl + 1 … 9", qsTr("Go to a category"),
                            "Ctrl + Tab", qsTr("Next category"),
                            "Ctrl + Shift + Tab", qsTr("Previous category"),
                            "Alt + ←", qsTr("Back"),
                            "Space", qsTr("Toggle the focused setting"),
                            "?", qsTr("Show or hide these shortcuts"),
                            "Ctrl + Q", qsTr("Quit")
                        ]
                        delegate: Label {
                            required property var modelData
                            required property int index
                            text: modelData
                            font.bold: index % 2 === 0
                        }
                    }
                }
            }
        }
    }
}
