import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Sign-in options, as on Windows 11, with Omarchy's own: the password
// (passwd), a fingerprint and a security key for sudo, polkit and the lock
// screen (omarchy setup/remove security fingerprint | fido2, which edit PAM:
// whether they are on is read from /etc/pam.d), passwordless login (the disk
// unlocks itself at boot: omarchy setup security passwordless login) and
// passwordless sudo (omarchy sudo passwordless). Every change runs in
// Omarchy's floating terminal, where it asks for your password.
SettingsPage {
    id: page
    pageId: "accounts/signin"
    parentId: "accounts"
    title: qsTr("Sign-in options")
    description: qsTr("Password, fingerprint, security key, passwordless login and sudo")
    keywords: "password fingerprint fido2 security key yubikey sudo passwordless login unlock pam"

    property bool hasReader: false
    property var pam: ({})
    property bool encrypted: false
    property bool passwordlessLogin: false
    property bool passwordlessSudo: false

    function refresh() {
        page.pam = appsData.pam()
        sys.run(["omarchy", "hw", "fingerprint"], code => page.hasReader = code === 0)
        sys.run(["omarchy", "setup", "security", "passwordless", "login", "--active"], code => page.passwordlessLogin = code === 0)
        sys.run(["omarchy", "sudo", "passwordless", "--active"], code => page.passwordlessSudo = code === 0)
        sys.runJson(["lsblk", "-J", "-o", "FSTYPE"], (ok, value) => {
            page.encrypted = ok && JSON.stringify(value).includes("crypto_LUKS")
        })
    }
    onShownChanged: if (shown) refresh()

    // In the floating terminal; the page looks again once it closes.
    function inTerminal(command) {
        sys.terminal(command, () => page.refresh())
    }

    ConfirmDialog { id: confirm }

    SectionHeader { text: qsTr("Ways to sign in") }
    SettingsCard {
        iconPath: AppIcons.password
        title: qsTr("Password")
        description: qsTr("Sign in, unlock, and confirm changes with your account's password")
        keywords: "password change passwd"
        Button {
            text: qsTr("Change")
            onClicked: page.inTerminal(["passwd"])
        }
    }
    SettingsCard {
        iconPath: AppIcons.fingerprint
        title: qsTr("Fingerprint")
        searchDescription: qsTr("Sign in to sudo, polkit and the lock screen with your finger")
        description: !page.hasReader ? qsTr("No fingerprint reader was found on this computer")
                   : page.pam.fingerprint ? qsTr("On: sudo, polkit and the lock screen take your finger")
                   : qsTr("Sign in to sudo, polkit and the lock screen with your finger")
        keywords: "fingerprint fprintd biometric windows hello"
        enabled: page.hasReader || page.pam.fingerprint === true
        Button {
            visible: page.pam.fingerprint !== true
            text: qsTr("Set up")
            enabled: page.hasReader
            onClicked: sys.launch(["omarchy-setup-security-fingerprint"])
        }
        Button {
            visible: page.pam.fingerprint === true
            text: qsTr("Remove")
            onClicked: page.inTerminal(["omarchy-remove-security-fingerprint"])
        }
    }
    SettingsCard {
        iconPath: AppIcons.usbKey
        title: qsTr("Security key")
        searchDescription: qsTr("A FIDO2 key, like a YubiKey, for sudo and polkit")
        description: page.pam.fido2 ? qsTr("On: sudo and polkit take your FIDO2 key")
                                    : qsTr("A FIDO2 key, like a YubiKey, for sudo and polkit")
        keywords: "security key fido2 yubikey u2f hardware key"
        Button {
            visible: page.pam.fido2 !== true
            text: qsTr("Set up")
            onClicked: page.inTerminal(["omarchy-setup-security-fido2"])
        }
        Button {
            visible: page.pam.fido2 === true
            text: qsTr("Remove")
            onClicked: page.inTerminal(["omarchy-remove-security-fido2"])
        }
    }

    SectionHeader { text: qsTr("Additional settings") }
    ChoiceCard {
        iconPath: AppIcons.unlock
        title: qsTr("Passwordless login")
        searchDescription: qsTr("Unlock the encrypted disk at boot and wake without a password")
        description: !page.encrypted ? qsTr("Only for an encrypted disk, which this computer doesn't have")
                   : page.passwordlessLogin ? qsTr("On: the disk unlocks itself at boot and wake. Anyone with the computer can get in.")
                   : qsTr("Unlock the encrypted disk at boot and wake without a password")
        keywords: "passwordless login auto unlock luks boot disk encryption tpm reboot"
        enabled: page.encrypted
        options: page.passwordlessLogin
                 ? [{ value: "on", label: qsTr("On") }, { value: "off", label: qsTr("Off") }]
                 : [{ value: "off", label: qsTr("Off") }, { value: "1", label: qsTr("For the next boot") },
                    { value: "3", label: qsTr("For the next 3 boots") }, { value: "always", label: qsTr("Always") }]
        value: page.passwordlessLogin ? "on" : "off"
        onActivated: v => {
            if (v === "on" || (v === "off" && !page.passwordlessLogin))
                return
            if (v === "off") {
                page.inTerminal(["omarchy-setup-security-passwordless-login", "--disable"])
                return
            }
            confirm.ask({
                title: qsTr("Turn on passwordless login?"),
                text: qsTr("Your disk unlocks itself when the computer starts, so anyone who has the computer gets to your files. It is meant for a reboot you won't be there for."),
                confirmText: qsTr("Turn on"),
                accepted: () => page.inTerminal(["omarchy-setup-security-passwordless-login", v])
            })
        }
    }
    ChoiceCard {
        iconPath: AppIcons.sudo
        title: qsTr("Passwordless sudo")
        searchDescription: qsTr("Run administrator commands without typing your password")
        description: page.passwordlessSudo ? qsTr("On: sudo doesn't ask for your password. Any program you run can act as administrator.")
                                           : qsTr("Run administrator commands without typing your password")
        keywords: "sudo passwordless nopasswd administrator root"
        options: page.passwordlessSudo
                 ? [{ value: "on", label: qsTr("On") }, { value: "off", label: qsTr("Off") }]
                 : [{ value: "off", label: qsTr("Off") }, { value: "15", label: qsTr("For 15 minutes") },
                    { value: "60", label: qsTr("For an hour") }, { value: "permanent", label: qsTr("Always") }]
        value: page.passwordlessSudo ? "on" : "off"
        onActivated: v => {
            if (v === "on" || (v === "off" && !page.passwordlessSudo))
                return
            if (v === "off") {
                page.inTerminal(["omarchy-sudo-passwordless", "--disable"])
                return
            }
            confirm.ask({
                title: qsTr("Turn on passwordless sudo?"),
                text: qsTr("Any program you run can then change the system as administrator without asking you."),
                confirmText: qsTr("Turn on"),
                accepted: () => page.inTerminal(["omarchy-sudo-passwordless", v])
            })
        }
    }
    LinkCard {
        iconPath: AppIcons.lock
        iconDuo: AppIcons.lockDuo
        title: qsTr("Disk encryption password")
        description: qsTr("Change the password that unlocks the encrypted disk at boot")
        keywords: "disk encryption password luks change"
        external: true
        enabled: page.encrypted
        onClicked: page.inTerminal(["omarchy-drive-password"])
    }
}
