import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Device security, as Windows Security has it: Secure Boot and the TPM
// (bootctl status, which needs no root for these), whether the system disk
// is encrypted (LUKS, from lsblk), and Docker's access, which Omarchy keeps
// behind a password (omarchy setup/remove security sudoless docker).
SettingsPage {
    id: page
    pageId: "privacy/security"
    parentId: "privacy"
    title: qsTr("Device security")
    description: qsTr("Secure Boot, disk encryption and Docker access")
    keywords: "device security secure boot tpm disk encryption luks docker firmware"

    property string secureBoot: ""
    property string tpm: ""
    property string firmware: ""
    property string bootLoader: ""
    property bool canSecureBoot: false
    property string rootCrypt: ""
    property bool dockerSudoless: false
    property bool hasDocker: false

    readonly property color good: theme.color("green") || "#3fb950"
    readonly property color warn: theme.color("yellow") || "#e5b800"

    function refresh() {
        sys.run(["bootctl", "status"], (code, out) => {
            const field = name => { const m = out.match(new RegExp("^\\s*" + name + ":\\s*(.+)$", "m")); return m ? m[1].trim() : "" }
            page.secureBoot = field("Secure Boot")
            page.tpm = field("TPM2 Support")
            page.firmware = field("Firmware")
            page.bootLoader = field("Product")
        })
        // The menu's own test for whether Omarchy can set Secure Boot up here.
        sys.run(["bash", "-c", "omarchy-pkg-present omarchy-boot-secure && { [[ $(omarchy-boot-backend) == \"systemd-boot\" ]] || omarchy-boot-switch --available; }"],
                code => page.canSecureBoot = code === 0)
        sys.runJson(["lsblk", "-J", "-o", "NAME,TYPE,FSTYPE,MOUNTPOINTS"], (ok, value) => {
            page.rootCrypt = ""
            if (!ok)
                return
            // The LUKS partition holding "/", if there is one.
            const walk = (devices, luks) => {
                for (const d of devices || []) {
                    const here = d.fstype === "crypto_LUKS" ? d.name : luks
                    if ((d.mountpoints || []).includes("/"))
                        return here || "none"
                    const found = walk(d.children, here)
                    if (found)
                        return found
                }
                return ""
            }
            page.rootCrypt = walk(value.blockdevices, "")
        })
        page.hasDocker = sys.which("docker") !== ""
        sys.run(["omarchy-sudo-docker", "--configured"], code => page.dockerSudoless = code === 1)
    }
    onShownChanged: if (shown) refresh()

    function inTerminal(command) { sys.terminal(command, () => page.refresh()) }

    component Status: RowLayout {
        property bool ok: false
        property string text
        spacing: 6
        Rectangle {
            implicitWidth: 10
            implicitHeight: 10
            radius: 5
            color: parent.ok ? page.good : page.warn
        }
        Label { text: parent.text; opacity: 0.8 }
    }

    SectionHeader { text: qsTr("Core isolation and boot") }
    SettingsCard {
        iconPath: AppIcons.shieldCheck
        title: qsTr("Secure Boot")
        searchDescription: qsTr("Only signed boot loaders and kernels start the computer")
        description: page.secureBoot === "" ? qsTr("Only signed boot loaders and kernels start the computer")
                   : (page.bootLoader !== "" ? qsTr("Boot loader: %1").arg(page.bootLoader) : "")
                     + (page.canSecureBoot ? "" : (page.bootLoader !== "" ? "  ·  " : "") + qsTr("Omarchy can't set it up on this computer yet"))
        keywords: "secure boot uefi signed boot loader"
        Status {
            visible: page.secureBoot !== ""
            ok: page.secureBoot.startsWith("enabled")
            text: page.secureBoot.startsWith("enabled") ? qsTr("On") : qsTr("Off")
        }
        Button {
            visible: page.canSecureBoot
            text: qsTr("Set up…")
            onClicked: page.inTerminal(["omarchy-setup-security-secure-boot"])
        }
    }
    SettingsCard {
        iconPath: AppIcons.chip
        iconDuo: AppIcons.chipDuo
        title: qsTr("Security processor")
        searchDescription: qsTr("The TPM, which keeps keys safe in hardware")
        description: page.firmware !== "" ? qsTr("Firmware: %1").arg(page.firmware) : qsTr("The TPM, which keeps keys safe in hardware")
        keywords: "tpm security processor tpm2 firmware uefi"
        Status {
            visible: page.tpm !== ""
            ok: page.tpm === "yes"
            text: page.tpm === "yes" ? qsTr("TPM 2.0") : qsTr("None")
        }
    }

    SectionHeader { text: qsTr("Data protection") }
    SettingsCard {
        iconPath: AppIcons.lock
        iconDuo: AppIcons.lockDuo
        title: qsTr("Disk encryption")
        searchDescription: qsTr("Whether the system disk can be read without your password")
        description: page.rootCrypt === "" ? qsTr("Whether the system disk can be read without your password")
                   : page.rootCrypt === "none" ? qsTr("The system disk isn't encrypted: anyone with the computer can read it. Encryption is chosen when Omarchy is installed.")
                   : qsTr("The system disk (%1) is encrypted with LUKS, and unlocks with your password at boot").arg(page.rootCrypt)
        keywords: "disk encryption luks bitlocker encrypted drive"
        Status {
            visible: page.rootCrypt !== ""
            ok: page.rootCrypt !== "none"
            text: page.rootCrypt !== "none" ? qsTr("On") : qsTr("Off")
        }
        Button {
            visible: page.rootCrypt !== "" && page.rootCrypt !== "none"
            text: qsTr("Change password")
            flat: true
            onClicked: page.inTerminal(["omarchy-drive-password"])
        }
    }

    SectionHeader { text: qsTr("For developers") }
    SwitchCard {
        iconPath: AppIcons.docker
        title: qsTr("Docker without a password")
        searchDescription: qsTr("Use Docker without sudo. Anything you run could then act as root.")
        description: !page.hasDocker ? qsTr("Docker isn't installed")
                   : page.dockerSudoless ? qsTr("On: you're in the docker group, which is as good as root. Takes effect after a restart.")
                   : qsTr("Off: Docker asks for your password first, as Omarchy sets it up")
        keywords: "docker sudoless sudo group root"
        enabled: page.hasDocker
        isOn: page.dockerSudoless
        onSwitched: on => page.inTerminal([on ? "omarchy-setup-security-sudoless-docker" : "omarchy-remove-security-sudoless-docker"])
    }
    LinkCard {
        iconPath: AppIcons.key
        iconDuo: AppIcons.keyDuo
        title: qsTr("Sign-in options")
        description: qsTr("Fingerprint, security key, passwordless login and sudo")
        searchable: false
        onClicked: page.navigate("accounts/signin")
    }
}
