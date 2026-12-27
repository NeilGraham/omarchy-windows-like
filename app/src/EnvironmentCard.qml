import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// One separate Windows: a Windows system of its own for programs that don't
// get on with the shared one. What's in it and how big it is, the layer and
// version it runs under (its own, whatever the shared Windows uses), and
// Remove, which takes its programs with it.
SettingsCard {
    id: card
    // { name, path, size, sizeText, layer, version, programs: [id…], running }
    required property var environment
    // The page's ConfirmDialog, to ask before removing.
    property var confirm: null

    readonly property string name: environment.name || ""
    readonly property bool running: environment.running === true
    readonly property var programNames: {
        compat.programs
        return (environment.programs || []).map(id => compat.programName(id) || id)
    }
    readonly property var layerOptions: {
        const options = compat.layers.map(l => ({ value: l.id, label: l.label || l.id }))
        const mine = environment.layer || ""
        return mine === "" || options.some(o => o.value === mine) ? options : [{ value: mine, label: mine }].concat(options)
    }
    readonly property var versionOptions: {
        const out = [{ value: "latest", label: qsTr("Latest, kept up to date") }]
        for (const v of compat.versions)
            if (v.installed === true && v.layer === environment.layer && v.name !== "latest")
                out.push({ value: v.name, label: v.name })
        const mine = environment.version || "latest"
        return out.some(o => o.value === mine) ? out : out.concat([{ value: mine, label: mine }])
    }
    // Bumped when a choice isn't taken, so its drop-down goes back.
    property int revision: 0

    searchable: false
    iconPath: Icons.systemDrive
    title: name
    description: [environment.sizeText || "",
                  programNames.length > 0 ? programNames.join(", ") : qsTr("No programs"),
                  running ? qsTr("Running") : ""].filter(t => t !== "").join("  ·  ")

    Button {
        text: qsTr("Open")
        flat: true
        visible: !!card.environment.path
        Material.roundedScale: theme.radius
        Accessible.name: qsTr("Open %1").arg(card.name)
        onClicked: compat.open(card.environment.path)
    }
    Button {
        text: qsTr("Remove")
        flat: true
        // Not while something runs in it; the command would refuse.
        enabled: !card.running && !compat.busy && card.confirm !== null
        Material.roundedScale: theme.radius
        Accessible.name: qsTr("Remove %1").arg(card.name)
        onClicked: card.confirm.ask({
            title: qsTr("Remove %1?").arg(card.name),
            text: card.environment.of
                  ? qsTr("%1 goes back to the shared Windows. Its files, settings and saves are shared and stay; what it changed in this Windows' registry is lost.").arg(card.programNames.join(", "))
                  : (card.programNames.length > 0
                   ? qsTr("This Windows and the programs installed in it are deleted: %1.").arg(card.programNames.join(", "))
                   : qsTr("This Windows is deleted."))
                  + " " + qsTr("Your documents and saves are outside it and stay."),
            confirmText: qsTr("Remove"),
            accepted: () => compat.removeEnvironment(card.name)
        })
    }

    below: RowLayout {
        Layout.fillWidth: true
        spacing: 12
        Label { text: qsTr("Layer"); opacity: 0.8 }
        AppComboBox {
            Layout.fillWidth: true
            Layout.maximumWidth: 260
            enabled: !card.running && !compat.busy
            model: card.layerOptions
            textRole: "label"
            valueRole: "value"
            Accessible.name: qsTr("Layer of %1").arg(card.name)
            currentIndex: { card.revision; return card.layerOptions.findIndex(o => o.value === card.environment.layer) }
            onActivated: if (currentValue !== card.environment.layer) compat.setEnvironment(card.name, "layer", currentValue)
        }
        Label { text: qsTr("Version"); opacity: 0.8 }
        AppComboBox {
            Layout.fillWidth: true
            Layout.maximumWidth: 260
            enabled: !card.running && !compat.busy
            model: card.versionOptions
            textRole: "label"
            valueRole: "value"
            Accessible.name: qsTr("Version of %1").arg(card.name)
            currentIndex: { card.revision; return card.versionOptions.findIndex(o => o.value === (card.environment.version || "latest")) }
            onActivated: if (currentValue !== (card.environment.version || "latest")) compat.setEnvironment(card.name, "version", currentValue)
        }
        Item { Layout.fillWidth: true }
    }
}
