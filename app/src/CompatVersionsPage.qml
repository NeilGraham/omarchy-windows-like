import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// Versions of the compatibility layer: follow the latest or stay on one, and
// the versions on this PC with their size, to download or remove.
SettingsPage {
    id: page
    pageId: "compatibility/versions"
    parentId: "compatibility"
    title: qsTr("Versions")

    readonly property string layerId: {
        backend.settings
        return backend.value("compatibility.layer") || compat.status.layer || ""
    }
    readonly property string version: {
        backend.settings
        return backend.value("compatibility.version") || "latest"
    }
    // The chosen layer's versions; every version when they don't say whose they are.
    readonly property var list: {
        const mine = compat.versions.filter(v => v.layer === layerId)
        return mine.length > 0 || compat.versions.every(v => v.layer) ? mine : compat.versions
    }
    readonly property var choices: {
        const out = [{ value: "latest", label: qsTr("Latest, kept up to date") }]
        for (const v of list)
            if (v.installed === true && v.name !== "latest")
                out.push({ value: v.name, label: v.name })
        return out.some(o => o.value === version) ? out : out.concat([{ value: version, label: version }])
    }

    ConfirmDialog { id: confirm }

    SettingsCard {
        title: qsTr("Version to use")
        description: qsTr("Latest follows new releases by itself. A version you pick stays until you change it.")
        keywords: "version latest pin pinned stay update"
        AppComboBox {
            Layout.preferredWidth: 260
            model: page.choices
            textRole: "label"
            valueRole: "value"
            currentIndex: page.choices.findIndex(o => o.value === page.version)
            onActivated: backend.setValue("compatibility.version", currentValue)
        }
    }
    SettingsCard {
        title: qsTr("Check for updates")
        description: qsTr("Looks for versions released since the list was last fetched.")
        keywords: "update check new release"
        Button {
            text: qsTr("Check now")
            flat: true
            enabled: compat.available
            Material.roundedScale: theme.radius
            onClicked: compat.checkForUpdates()
        }
    }

    SectionHeader { text: qsTr("On this PC and to download") }
    Repeater {
        model: page.list
        SettingsCard {
            id: versionCard
            required property var modelData
            searchable: false
            title: modelData.name || ""
            description: [modelData.current === true ? qsTr("In use") : "",
                          modelData.installed === true ? (modelData.sizeText || qsTr("Installed")) : qsTr("Not downloaded"),
                          // How big the download is, where that's known.
                          modelData.installed !== true && modelData.size > 0 ? modelData.sizeText : "",
                          modelData.source || ""].filter(t => t !== "").join("  ·  ")
            Button {
                visible: versionCard.modelData.installed !== true
                text: qsTr("Download")
                flat: true
                enabled: !compat.busy
                Material.roundedScale: theme.radius
                Accessible.name: qsTr("Download %1").arg(versionCard.modelData.name)
                onClicked: compat.downloadVersion(versionCard.modelData.name)
            }
            Button {
                // Steam's own copies and the system's Wine aren't ours to remove.
                visible: versionCard.modelData.installed === true && versionCard.modelData.current !== true
                         && versionCard.modelData.removable !== false
                text: qsTr("Remove")
                flat: true
                enabled: !compat.busy
                Material.roundedScale: theme.radius
                Accessible.name: qsTr("Remove %1").arg(versionCard.modelData.name)
                onClicked: confirm.ask({
                    title: qsTr("Remove %1?").arg(versionCard.modelData.name),
                    text: qsTr("It's deleted from this PC (%1). It can be downloaded again.").arg(versionCard.modelData.sizeText || versionCard.modelData.path || ""),
                    confirmText: qsTr("Remove"),
                    accepted: () => compat.removeVersion(versionCard.modelData.name)
                })
            }
        }
    }
    Label {
        visible: page.list.length === 0
        Layout.topMargin: 8
        text: compat.available ? qsTr("No versions to show for this layer.") : compat.problem
        opacity: 0.6
    }
}
