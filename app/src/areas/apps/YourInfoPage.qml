import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Your info: your picture (~/.face, which the login screen and Settings
// show) and your full name (the account's, changed with chfn in a
// terminal, which asks for your password).
SettingsPage {
    id: page
    pageId: "accounts/info"
    parentId: "accounts"
    title: qsTr("Your info")
    description: qsTr("Your account picture and name")
    keywords: "picture photo avatar name full name profile"

    property bool admin: false
    property var groups: []
    property string message: ""

    function refresh() {
        sys.refreshUser()
        nameField.text = sys.fullName
        sys.run(["id", "-nG"], (code, out) => {
            page.groups = out.trim().split(/\s+/).filter(g => g !== "")
            page.admin = page.groups.includes("wheel")
        })
    }
    onShownChanged: if (shown) refresh()

    // A picture, from File Explorer's Open dialog (sys.chooseFile).
    function choosePicture() {
        sys.chooseFile({ title: qsTr("Choose a picture"), folder: sys.home + "/Pictures",
                         filters: [{ name: qsTr("Pictures"), patterns: ["*.png", "*.jpg", "*.jpeg", "*.webp", "*.bmp"] }] }, paths => {
            if (!paths || paths.length === 0)
                return
            if (appsData.setPicture(paths[0])) {
                sys.refreshUser()
                // sys.avatar is the same address as before: a new one, so the picture is read again.
                avatar.source = ""
                avatar.source = Qt.binding(() => sys.avatar !== "" ? sys.avatar + "?" + Date.now() : "")
            } else {
                page.message = qsTr("The picture couldn't be copied to ~/.face.")
            }
        })
    }

    ColumnLayout {
        Layout.fillWidth: true
        Layout.bottomMargin: 16
        spacing: 6
        Avatar {
            id: avatar
            Layout.alignment: Qt.AlignHCenter
            size: 140
            source: sys.avatar
            name: sys.fullName !== "" ? sys.fullName : sys.userName
        }
        Label {
            Layout.alignment: Qt.AlignHCenter
            text: sys.fullName !== "" ? sys.fullName : sys.userName
            font.pixelSize: 20
            font.weight: Font.DemiBold
        }
        Label {
            Layout.alignment: Qt.AlignHCenter
            text: sys.userName + "  ·  " + (page.admin ? qsTr("Administrator") : qsTr("Standard user"))
            opacity: 0.7
        }
    }

    InfoBar {
        visible: page.message !== ""
        severity: "error"
        text: page.message
        closable: true
        onClosed: page.message = ""
    }

    SectionHeader { text: qsTr("Adjust your photo") }
    SettingsCard {
        iconPath: AppIcons.folder
        title: qsTr("Choose a file")
        description: qsTr("Copied to ~/.face, where the login screen and apps look for it")
        keywords: "picture photo avatar face image"
        Button {
            text: qsTr("Browse files")
            onClicked: page.choosePicture()
        }
    }

    SectionHeader { text: qsTr("Account") }
    SettingsCard {
        iconPath: AppIcons.person
        iconDuo: AppIcons.personDuo
        title: qsTr("Full name")
        description: qsTr("Changed with chfn in a terminal, which asks for your password")
        keywords: "name full name display name chfn"
        TextField {
            id: nameField
            Layout.preferredWidth: 240
            placeholderText: qsTr("Your name")
            selectByMouse: true
        }
        Button {
            text: qsTr("Change")
            enabled: nameField.text.trim() !== "" && nameField.text.trim() !== sys.fullName && !/[:,=\n]/.test(nameField.text)
            onClicked: sys.terminal(["chfn", "-f", nameField.text.trim()], () => page.refresh())
        }
    }
    SettingsCard {
        iconPath: AppIcons.tag
        title: qsTr("User name")
        searchDescription: qsTr("The name you sign in with")
        description: sys.userName
        keywords: "user name login"
    }
    SettingsCard {
        iconPath: AppIcons.community
        title: qsTr("Groups")
        searchDescription: qsTr("What this account may do: wheel is administrator")
        description: page.groups.join(", ")
        keywords: "groups wheel administrator admin docker"
    }
    LinkCard {
        iconPath: AppIcons.key
        iconDuo: AppIcons.keyDuo
        title: qsTr("Sign-in options")
        description: qsTr("Password, fingerprint, security key")
        searchable: false
        onClicked: page.navigate("accounts/signin")
    }
}
