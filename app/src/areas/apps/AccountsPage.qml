import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Accounts, as on Windows 11: you at the top (your picture, name, whether
// you're an administrator: in the wheel group), then your info, how you
// sign in, your AI subscriptions, and your git identity.
SettingsPage {
    id: page
    pageId: "accounts"
    title: qsTr("Accounts")
    description: qsTr("Your info, sign-in options, AI accounts, git")
    keywords: "account user profile"

    property bool admin: false
    property string gitName: ""
    property string aiSummary: ""

    function refresh() {
        sys.refreshUser()
        sys.run(["id", "-nG"], (code, out) => page.admin = out.trim().split(/\s+/).includes("wheel"))
        sys.run(["git", "config", "--global", "user.name"], (code, out) => page.gitName = out.trim())
        sys.runJson(["omarchy", "agent", "account", "list", "--json"], (ok, providers) => {
            if (!ok || !Array.isArray(providers)) {
                page.aiSummary = ""
                return
            }
            const signedIn = []
            for (const p of providers)
                for (const a of p.accounts || [])
                    if (a.signedIn)
                        signedIn.push(p.name + (a.plan ? " " + a.plan : ""))
            page.aiSummary = signedIn.length > 0 ? signedIn.join(", ") : qsTr("Not signed in")
        })
    }
    onShownChanged: if (shown) refresh()

    PageHero {
        pictureWidth: 96
        pictureHeight: 96
        picture: Avatar {
            anchors.fill: parent
            size: 96
            source: sys.avatar !== "" ? "file://" + sys.avatar : ""
            name: sys.fullName !== "" ? sys.fullName : sys.userName
        }
        title: sys.fullName !== "" ? sys.fullName : sys.userName
        subtitle: sys.userName + "@" + sys.hostName
        detail: page.admin ? qsTr("Administrator") : qsTr("Standard user")
        tiles: [
            HeroTile {
                iconPath: AppIcons.ai
                iconDuo: AppIcons.aiDuo
                title: qsTr("AI accounts")
                subtitle: page.aiSummary
                clickable: true
                onClicked: page.navigate("accounts/ai")
            },
            HeroTile {
                iconPath: AppIcons.git
                title: qsTr("Git")
                subtitle: page.gitName !== "" ? page.gitName : qsTr("Not set up")
                clickable: true
                onClicked: page.navigate("accounts/git")
            }
        ]
    }

    LinkCard {
        iconPath: AppIcons.info
        title: qsTr("Your info")
        description: qsTr("Your picture and your name")
        keywords: "picture photo avatar name full name profile"
        onClicked: page.navigate("accounts/info")
    }
    LinkCard {
        iconPath: AppIcons.key
        iconDuo: AppIcons.keyDuo
        title: qsTr("Sign-in options")
        description: qsTr("Password, fingerprint, security key, passwordless login and sudo")
        keywords: "password fingerprint fido2 security key sudo passwordless login unlock"
        onClicked: page.navigate("accounts/signin")
    }
    LinkCard {
        iconPath: AppIcons.ai
        iconDuo: AppIcons.aiDuo
        title: qsTr("AI accounts")
        description: qsTr("Claude, Codex and Grok subscriptions: switch, usage and limits")
        keywords: "ai agent claude codex grok subscription account usage limits"
        onClicked: page.navigate("accounts/ai")
    }
    LinkCard {
        iconPath: AppIcons.git
        title: qsTr("Git and GitHub")
        description: qsTr("The name and email on your commits, and your GitHub sign-in")
        keywords: "git github name email commit gh sign in"
        onClicked: page.navigate("accounts/git")
    }
}
