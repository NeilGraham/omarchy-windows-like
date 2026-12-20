import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// Plugin: omarchy-windows-like itself. What it is and which version, then
// its two parts: Configuration (the taskbar and Start, snapping, windows and
// tabs) and Compatibility (running Windows programs).
SettingsPage {
    id: page
    pageId: "plugin"
    title: qsTr("Plugin")
    description: qsTr("omarchy-windows-like: configuration and Windows programs")
    keywords: "omarchy-windows-like windows-like package"

    property var manifest: ({})
    function refresh() {
        const dir = backend.pluginDirectory()
        try {
            page.manifest = JSON.parse(sys.readFile(dir + "/manifest.json"))
        } catch (e) {
            page.manifest = {}
        }
    }
    onShownChanged: if (shown) refresh()

    PageHero {
        pictureWidth: 72
        pictureHeight: 72
        picture: Rectangle {
            anchors.fill: parent
            radius: Math.min(16, theme.radius + 8)
            color: Qt.rgba(Qt.color(theme.accent).r, Qt.color(theme.accent).g, Qt.color(theme.accent).b, 0.15)
            Icon {
                anchors.centerIn: parent
                path: Icons.plugin
                duo: Icons.pluginDuo
                color: theme.accent
                size: 44
                lineWidth: 1.2
            }
        }
        title: page.manifest.name ? page.manifest.name + "  " + (page.manifest.version || "") : "omarchy-windows-like"
        subtitle: backend.installed ? qsTr("Installed and on") : qsTr("Not installed: these settings are saved, and take effect once it is")
        detail: page.manifest.homepage || ""
        actions: [
            Button {
                text: qsTr("Reset to defaults")
                flat: true
                enabled: backend.installed
                onClicked: backend.resetToDefaults()
            },
            Button {
                visible: !!page.manifest.homepage
                text: qsTr("Project page")
                flat: true
                onClicked: sys.openUrl(page.manifest.homepage)
            }
        ]
    }

    LinkCard {
        searchable: false
        iconPath: Icons.package_
        title: qsTr("Configuration")
        description: qsTr("Windows and tabs, and links to where the taskbar, Start and snapping are now")
        onClicked: page.navigate("package")
    }
    LinkCard {
        searchable: false
        iconPath: Icons.compatibility
        title: qsTr("Compatibility")
        description: qsTr("Run Windows programs: the layer, its version, installed programs, the Windows system")
        onClicked: page.navigate("compatibility")
    }
}
