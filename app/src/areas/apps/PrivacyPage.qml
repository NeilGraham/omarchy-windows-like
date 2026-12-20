import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Privacy & security, as Windows Security's protection areas: each with how
// it stands now. The firewall (ufw, which Omarchy installs and turns on),
// what is open to the network (ss), the SSH server, the device (Secure Boot,
// disk encryption), how you sign in, and what is using the camera and the
// microphone right now.
SettingsPage {
    id: page
    pageId: "privacy"
    title: qsTr("Privacy & security")
    description: qsTr("Firewall, open ports, SSH, device security")
    keywords: "security privacy protection"

    property var firewall: ({})
    property int exposed: -1
    property string ssh: ""
    property bool encrypted: false
    property string secureBoot: ""
    property var pam: ({})
    property var camera: []
    property var microphone: []

    readonly property color good: theme.color("green") || "#3fb950"
    readonly property color warn: theme.color("yellow") || "#e5b800"
    readonly property bool protectedWell: firewall.enabled === true && encrypted

    function refresh() {
        page.firewall = appsData.firewall()
        page.pam = appsData.pam()
        page.camera = appsData.cameraUsers()
        sys.run(["ss", "-tulpnH"], (code, out) => page.exposed = appsData.sockets(out).filter(s => s.scope !== "local").length)
        sys.run(["systemctl", "is-active", "sshd"], (code, out) => page.ssh = out.trim())
        sys.runJson(["lsblk", "-J", "-o", "FSTYPE"], (ok, value) => page.encrypted = ok && JSON.stringify(value).includes("crypto_LUKS"))
        sys.run(["bootctl", "status"], (code, out) => {
            const m = out.match(/Secure Boot: (\S+)/)
            page.secureBoot = m ? m[1] : ""
        })
        sys.runJson(["pactl", "-f", "json", "list", "source-outputs"], (ok, value) => {
            const list = ok && Array.isArray(value) ? value : []
            const names = []
            for (const o of list) {
                const p = o.properties || {}
                const name = p["application.name"] || p["application.process.binary"] || ""
                if (!o.corked && name !== "" && !names.includes(name))
                    names.push(name)
            }
            page.microphone = names
        })
    }
    onShownChanged: if (shown) refresh()
    Timer {
        // What uses the camera and microphone changes as you look.
        interval: 5000
        repeat: true
        running: page.shown
        onTriggered: {
            page.camera = appsData.cameraUsers()
            sys.runJson(["pactl", "-f", "json", "list", "source-outputs"], (ok, value) => {
                const list = ok && Array.isArray(value) ? value : []
                page.microphone = list.filter(o => !o.corked).map(o => (o.properties || {})["application.name"] || "").filter((n, i, all) => n !== "" && all.indexOf(n) === i)
            })
        }
    }

    PageHero {
        pictureWidth: 84
        pictureHeight: 84
        picture: Item {
            anchors.fill: parent
            Icon {
                anchors.centerIn: parent
                path: AppIcons.shield
                duo: AppIcons.shieldDuo
                color: theme.accent
                size: 76
                lineWidth: 1.2
            }
            Rectangle {
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 6
                width: 28
                height: 28
                radius: 14
                color: page.protectedWell ? page.good : page.warn
                Icon {
                    anchors.centerIn: parent
                    path: page.protectedWell ? "M6 12.5l4 4 8-9" : "M12 6v8 M12 17.5v.5"
                    color: theme.window
                    size: 18
                    lineWidth: 2.4
                }
            }
        }
        title: page.protectedWell ? qsTr("Your computer is protected") : qsTr("Some protection is off")
        subtitle: page.protectedWell ? qsTr("The firewall is on and the disk is encrypted.")
                : page.firewall.enabled !== true ? qsTr("The firewall is off: anything listening is open to the network.")
                : qsTr("The disk isn't encrypted: anyone with the computer can read it.")
    }

    SectionHeader { text: qsTr("Protection areas") }
    LinkCard {
        iconPath: AppIcons.firewall
        iconDuo: AppIcons.firewallDuo
        title: qsTr("Firewall & network protection")
        searchDescription: qsTr("The firewall and the rules that let connections in")
        description: page.firewall.installed === false ? qsTr("No firewall installed")
                   : page.firewall.enabled ? qsTr("On: connections in are blocked unless a rule lets them in (rules: %1)").arg((page.firewall.rules || []).length)
                   : qsTr("Off")
        keywords: "firewall ufw network protection rules block allow"
        onClicked: page.navigate("privacy/firewall")
    }
    LinkCard {
        iconPath: AppIcons.ports
        iconDuo: AppIcons.portsDuo
        title: qsTr("Open ports")
        searchDescription: qsTr("Programs listening for connections from the network")
        description: page.exposed < 0 ? qsTr("Programs listening for connections from the network")
                   : page.exposed === 0 ? qsTr("Nothing listens to the network")
                   : page.exposed === 1 ? qsTr("1 port listens to the network") : qsTr("%1 ports listen to the network").arg(page.exposed)
        keywords: "ports listening open ss netstat network server"
        onClicked: page.navigate("privacy/ports")
    }
    LinkCard {
        iconPath: AppIcons.ssh
        title: qsTr("SSH server")
        searchDescription: qsTr("Signing in to this computer from another one")
        description: page.ssh === "active" ? qsTr("On: others can sign in to this computer with an authorized key")
                   : qsTr("Off")
        keywords: "ssh sshd remote login server openssh"
        onClicked: page.navigate("privacy/ssh")
    }
    LinkCard {
        iconPath: AppIcons.chip
        iconDuo: AppIcons.chipDuo
        title: qsTr("Device security")
        searchDescription: qsTr("Secure Boot, disk encryption, Docker access")
        description: (page.encrypted ? qsTr("Disk encrypted") : qsTr("Disk not encrypted"))
                     + "  ·  " + (page.secureBoot === "enabled" ? qsTr("Secure Boot on") : page.secureBoot === "" ? qsTr("Secure Boot unknown") : qsTr("Secure Boot off"))
        keywords: "secure boot tpm disk encryption luks docker device security"
        onClicked: page.navigate("privacy/security")
    }
    LinkCard {
        iconPath: AppIcons.key
        iconDuo: AppIcons.keyDuo
        title: qsTr("Account protection")
        searchDescription: qsTr("Password, fingerprint and security key")
        description: page.pam.fingerprint && page.pam.fido2 ? qsTr("Fingerprint and security key are on")
                   : page.pam.fingerprint ? qsTr("Fingerprint is on")
                   : page.pam.fido2 ? qsTr("Security key is on") : qsTr("Password only")
        keywords: "account protection password fingerprint fido2 security key"
        onClicked: page.navigate("accounts/signin")
    }

    SectionHeader { text: qsTr("App permissions") }
    SettingsCard {
        iconPath: AppIcons.camera
        title: qsTr("Camera")
        searchDescription: qsTr("Which apps are using the camera now")
        description: page.camera.length > 0 ? qsTr("In use by %1").arg(page.camera.join(", ")) : qsTr("No app is using the camera")
        keywords: "camera webcam privacy in use"
    }
    SettingsCard {
        iconPath: AppIcons.mic
        title: qsTr("Microphone")
        searchDescription: qsTr("Which apps are listening to the microphone now")
        description: page.microphone.length > 0 ? qsTr("In use by %1").arg(page.microphone.join(", ")) : qsTr("No app is using the microphone")
        keywords: "microphone mic privacy recording in use"
        Button {
            text: qsTr("Mute or unmute")
            flat: true
            onClicked: sys.run(["omarchy", "audio", "input", "mute"])
        }
    }
}
