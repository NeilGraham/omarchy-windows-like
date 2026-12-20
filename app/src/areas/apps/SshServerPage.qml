import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// SSH server: whether others can sign in to this computer over SSH (sshd),
// set up and taken away the Omarchy way (omarchy setup security sshd:
// installs OpenSSH, opens port 22 in the firewall, authorizes a key;
// omarchy remove security sshd undoes it), the keys that may sign in
// (~/.ssh/authorized_keys), and the SSH agent that unlocks your own keys.
SettingsPage {
    id: page
    pageId: "privacy/ssh"
    parentId: "privacy"
    title: qsTr("SSH server")
    description: qsTr("Let others sign in to this computer over SSH, with a key")
    keywords: "ssh sshd server remote login openssh authorized keys agent"

    property string enabledState: ""
    property string activeState: ""
    property var keys: []
    property bool agent: false
    property bool firewallRule: false

    function refresh() {
        sys.run(["systemctl", "is-enabled", "sshd"], (code, out) => page.enabledState = out.trim())
        sys.run(["systemctl", "is-active", "sshd"], (code, out) => page.activeState = out.trim())
        sys.run(["systemctl", "--user", "is-enabled", "gcr-ssh-agent.socket"], code => page.agent = code === 0)
        const fw = appsData.firewall()
        page.firewallRule = (fw.rules || []).some(r => r.port === "22" && (r.action === "allow" || r.action === "limit"))
        page.keys = sys.readFile("~/.ssh/authorized_keys").split("\n").map(l => l.trim())
            .filter(l => l !== "" && !l.startsWith("#"))
            .map(l => {
                const parts = l.split(/\s+/)
                const type = parts.findIndex(p => p.startsWith("ssh-") || p.startsWith("ecdsa-") || p.startsWith("sk-"))
                return { type: type >= 0 ? parts[type] : "", key: type >= 0 ? parts[type + 1] || "" : "", comment: type >= 0 ? parts.slice(type + 2).join(" ") : "" }
            })
    }
    onShownChanged: if (shown) refresh()

    readonly property bool on: activeState === "active"
    function inTerminal(command) { sys.terminal(command, () => page.refresh()) }

    ConfirmDialog { id: confirm }

    SwitchCard {
        iconPath: AppIcons.ssh
        title: qsTr("SSH server")
        searchDescription: qsTr("Let others sign in to this computer over SSH")
        description: page.on ? qsTr("On: computers with an authorized key can sign in as you")
                   : page.enabledState === "enabled" ? qsTr("Set to start, but not running now") : qsTr("Off")
        keywords: "ssh server sshd on off enable disable"
        isOn: page.on
        onSwitched: on => {
            if (on) {
                page.inTerminal(["omarchy-setup-security-sshd"])
                return
            }
            confirm.ask({
                title: qsTr("Turn off the SSH server?"),
                text: qsTr("Nobody can sign in over SSH any more, and its firewall rules are removed. A terminal asks whether to remove the authorized keys too."),
                confirmText: qsTr("Turn off"),
                accepted: () => page.inTerminal(["omarchy-remove-security-sshd"])
            })
        }
    }
    SettingsCard {
        iconPath: AppIcons.firewall
        iconDuo: AppIcons.firewallDuo
        title: qsTr("Firewall")
        searchDescription: qsTr("Whether the firewall lets SSH in")
        description: page.firewallRule ? qsTr("Port 22 is open in the firewall") : qsTr("Port 22 is closed in the firewall")
        keywords: "ssh port 22 firewall"
    }

    SectionHeader { text: qsTr("Keys that can sign in") }
    Repeater {
        model: page.keys
        delegate: SettingsCard {
            required property var modelData
            searchable: false
            iconPath: AppIcons.key
            iconDuo: AppIcons.keyDuo
            title: modelData.comment !== "" ? modelData.comment : qsTr("A key without a name")
            description: modelData.type + "  ·  …" + modelData.key.slice(-16)
        }
    }
    Label {
        visible: page.keys.length === 0
        text: qsTr("No keys are authorized: nobody can sign in with one.")
        opacity: 0.6
    }
    SettingsCard {
        iconPath: AppIcons.github
        title: qsTr("Add the keys of a GitHub account")
        description: qsTr("Authorizes the public keys on someone's GitHub profile, and turns the server on")
        keywords: "github keys authorize ssh add"
        TextField {
            id: githubUser
            Layout.preferredWidth: 200
            placeholderText: qsTr("GitHub user name")
            validator: RegularExpressionValidator { regularExpression: /^[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?$/ }
        }
        Button {
            text: qsTr("Add")
            enabled: githubUser.acceptableInput
            onClicked: page.inTerminal(["omarchy-setup-security-sshd", "--gh-keys", githubUser.text])
        }
    }
    LinkCard {
        iconPath: AppIcons.editor
        title: qsTr("Edit authorized keys")
        description: "~/.ssh/authorized_keys"
        searchDescription: qsTr("The file listing the keys that can sign in")
        keywords: "authorized_keys edit"
        external: true
        onClicked: sys.launch(["omarchy-launch-editor", sys.home + "/.ssh/authorized_keys"])
    }

    SectionHeader { text: qsTr("Your keys") }
    SwitchCard {
        iconPath: AppIcons.unlock
        title: qsTr("SSH agent")
        description: qsTr("Asks for a key's passphrase in a window once, and remembers it while you're signed in")
        keywords: "ssh agent gcr passphrase keyring"
        isOn: page.agent
        onSwitched: on => page.inTerminal([on ? "omarchy-setup-security-ssh-agent" : "omarchy-remove-service-ssh-agent"])
    }
}
