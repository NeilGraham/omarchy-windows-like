import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Firewall & network protection: ufw, which Omarchy installs and turns on
// (deny what comes in, allow what goes out, LocalSend's port open, Docker's
// containers kept behind it with ufw-docker). Whether it is on, its default
// policies and the rules people added are read from its files
// (/etc/ufw/ufw.conf, /etc/default/ufw, user.rules), since "ufw status"
// needs root. Changes are ufw commands in a terminal, which ask for your
// password.
SettingsPage {
    id: page
    pageId: "privacy/firewall"
    parentId: "privacy"
    title: qsTr("Firewall & network protection")
    description: qsTr("The firewall, what it blocks, and the rules that let connections in")
    keywords: "firewall ufw network protection rules block allow port"

    property var fw: ({})
    readonly property color good: theme.color("green") || "#3fb950"
    readonly property color warn: theme.color("yellow") || "#e5b800"

    function refresh() { page.fw = appsData.firewall() }
    onShownChanged: if (shown) refresh()

    function inTerminal(command) { sys.terminal(command, () => page.refresh()) }

    function ruleTitle(rule) {
        const what = rule.app !== "" ? rule.app : (rule.port !== "" ? rule.port.replace(/:/g, "–") : qsTr("all ports")) + (rule.protocol !== "" ? "/" + rule.protocol : "")
        const verb = rule.action === "allow" ? qsTr("Allow %1") : rule.action === "deny" ? qsTr("Block %1")
                   : rule.action === "reject" ? qsTr("Reject %1") : rule.action === "limit" ? qsTr("Allow %1, slowing repeated tries") : rule.action + " %1"
        return verb.arg(what)
    }
    function ruleDetail(rule) {
        const parts = []
        parts.push(rule.from !== "" ? qsTr("from %1").arg(rule.from) : qsTr("from anywhere"))
        if (rule.to !== "")
            parts.push(qsTr("to %1").arg(rule.to))
        if (rule.interface !== "")
            parts.push(qsTr("on %1").arg(rule.interface))
        parts.push(rule.v6 ? "IPv6" : "IPv4")
        if (rule.comment !== "")
            parts.push(rule.comment)
        return parts.join("  ·  ")
    }
    function policyText(p) {
        return p === "drop" ? qsTr("Blocked") : p === "reject" ? qsTr("Refused") : p === "accept" ? qsTr("Allowed") : (p || qsTr("Unknown"))
    }

    ConfirmDialog { id: confirm }

    InfoBar {
        visible: page.fw.installed === false
        severity: "warning"
        title: qsTr("No firewall")
        text: qsTr("ufw isn't installed, so nothing blocks connections to what is listening.")
        Button {
            text: qsTr("Install")
            onClicked: page.inTerminal(["omarchy-pkg-add", "ufw"])
        }
    }

    SwitchCard {
        iconPath: AppIcons.firewall
        iconDuo: AppIcons.firewallDuo
        title: qsTr("Firewall")
        searchDescription: qsTr("Block connections from the network that no rule lets in")
        description: page.fw.enabled ? qsTr("Connections in are blocked unless a rule below lets them in")
                                     : qsTr("Off: every program listening can be reached from the network")
        keywords: "firewall ufw on off enable disable"
        enabled: page.fw.installed !== false
        isOn: page.fw.enabled === true
        onSwitched: on => {
            if (on) {
                page.inTerminal(["sudo", "ufw", "enable"])
                return
            }
            confirm.ask({
                title: qsTr("Turn off the firewall?"),
                text: qsTr("Everything listening on this computer can then be reached by anyone on the same network."),
                confirmText: qsTr("Turn off"),
                accepted: () => page.inTerminal(["sudo", "ufw", "disable"])
            })
        }
    }
    SettingsCard {
        iconPath: AppIcons.download
        title: qsTr("Incoming connections")
        searchDescription: qsTr("What happens to a connection no rule mentions")
        description: qsTr("When no rule matches: %1").arg(page.policyText(page.fw.incoming))
        keywords: "incoming default policy deny"
    }
    SettingsCard {
        iconPath: "M12 20V9 M7 14l5-5 5 5 M5 4h14"
        title: qsTr("Outgoing connections")
        searchDescription: qsTr("Whether programs here can connect out")
        description: qsTr("When no rule matches: %1").arg(page.policyText(page.fw.outgoing))
        keywords: "outgoing default policy allow"
    }

    SectionHeader { text: qsTr("Rules") }
    Label {
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        wrapMode: Text.WordWrap
        opacity: 0.65
        text: page.fw.readable === false ? qsTr("The rules can only be read as administrator here: show them in a terminal.")
            : (page.fw.rules || []).length === 0 ? qsTr("No rules: nothing from the network gets in.")
            : qsTr("What gets in from the network, as ufw lists it.")
    }
    Repeater {
        model: page.fw.rules || []
        delegate: SettingsCard {
            required property var modelData
            searchable: false
            iconPath: modelData.action === "allow" || modelData.action === "limit" ? AppIcons.shieldCheck : AppIcons.shield
            title: page.ruleTitle(modelData)
            description: page.ruleDetail(modelData)
        }
    }

    SettingsCard {
        Layout.topMargin: 8
        iconPath: AppIcons.plus
        title: qsTr("Allow a port")
        description: qsTr("Let connections in to a port, for a server or a game you run")
        keywords: "allow port open firewall rule add"
        TextField {
            id: portField
            Layout.preferredWidth: 110
            placeholderText: "8080"
            validator: RegularExpressionValidator { regularExpression: /^[0-9]{1,5}(:[0-9]{1,5})?$/ }
        }
        AppComboBox {
            id: protocolBox
            Layout.preferredWidth: 110
            model: ["tcp", "udp", qsTr("both")]
        }
        Button {
            text: qsTr("Allow")
            enabled: portField.acceptableInput
            onClicked: page.inTerminal(["sudo", "ufw", "allow", portField.text + (protocolBox.currentIndex < 2 ? "/" + protocolBox.currentText : "")])
        }
    }
    SettingsCard {
        iconPath: AppIcons.trash
        title: qsTr("Remove a rule")
        description: qsTr("Shows the rules numbered in a terminal, and removes the one you pick")
        keywords: "remove delete rule firewall close port"
        Button {
            text: qsTr("Remove…")
            onClicked: page.inTerminal(["sh", "-c", "sudo ufw status numbered && printf 'Number of the rule to remove (Enter for none): ' && read n && [ -n \"$n\" ] && sudo ufw delete \"$n\""])
        }
    }
    LinkCard {
        iconPath: AppIcons.ssh
        title: qsTr("Show the full firewall status")
        description: qsTr("sudo ufw status verbose, in a terminal")
        keywords: "ufw status verbose terminal"
        external: true
        onClicked: page.inTerminal(["sudo", "ufw", "status", "verbose"])
    }
    LinkCard {
        iconPath: AppIcons.ports
        iconDuo: AppIcons.portsDuo
        title: qsTr("Open ports")
        description: qsTr("What listens on this computer, and whether the firewall lets it be reached")
        searchable: false
        onClicked: page.navigate("privacy/ports")
    }
}
