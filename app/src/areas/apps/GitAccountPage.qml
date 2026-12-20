import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Git and GitHub: the name and email on your commits (omarchy setup git
// --name/--email, which also fills the Compose shortcuts for them), your
// GitHub sign-in (gh auth status; gh auth login / logout in a terminal),
// and the SSH keys you have.
SettingsPage {
    id: page
    pageId: "accounts/git"
    parentId: "accounts"
    title: qsTr("Git and GitHub")
    description: qsTr("The name and email on your commits, and your GitHub sign-in")
    keywords: "git github name email commit gh sign in ssh key"

    property string gitName: ""
    property string gitEmail: ""
    property bool hasGh: false
    property string ghAccount: ""
    property string ghProtocol: ""
    property bool ghChecked: false
    property var keys: []
    property string message: ""
    property string severity: "success"

    function refresh() {
        sys.run(["git", "config", "--global", "user.name"], (code, out) => { page.gitName = out.trim(); nameField.text = page.gitName })
        sys.run(["git", "config", "--global", "user.email"], (code, out) => { page.gitEmail = out.trim(); emailField.text = page.gitEmail })
        page.hasGh = sys.which("gh") !== ""
        if (page.hasGh)
            sys.run(["gh", "auth", "status", "--hostname", "github.com"], (code, out, err) => {
                const text = out + "\n" + err
                const account = text.match(/Logged in to github\.com (?:account|as) (\S+)/)
                const protocol = text.match(/Git operations protocol: (\S+)/)
                page.ghAccount = code === 0 && account ? account[1] : ""
                page.ghProtocol = protocol ? protocol[1] : ""
                page.ghChecked = true
            })
        page.keys = sys.list("~/.ssh", ["*.pub"])
    }
    onShownChanged: if (shown) refresh()

    SectionHeader { text: qsTr("Your commits") }
    InfoBar {
        visible: page.message !== ""
        severity: page.severity
        text: page.message
        closable: true
        onClosed: page.message = ""
    }
    SettingsCard {
        iconPath: AppIcons.person
        iconDuo: AppIcons.personDuo
        title: qsTr("Name")
        description: qsTr("Who your commits say made them")
        keywords: "git user name author"
        TextField {
            id: nameField
            Layout.preferredWidth: 280
            placeholderText: qsTr("Your name")
        }
    }
    SettingsCard {
        iconPath: AppIcons.mail
        title: qsTr("Email")
        description: qsTr("The email on your commits. GitHub links them to you by it.")
        keywords: "git user email author"
        TextField {
            id: emailField
            Layout.preferredWidth: 280
            placeholderText: "you@example.com"
            inputMethodHints: Qt.ImhEmailCharactersOnly
        }
    }
    RowLayout {
        Layout.fillWidth: true
        Item { Layout.fillWidth: true }
        Button {
            text: qsTr("Save")
            highlighted: true
            enabled: (nameField.text.trim() !== page.gitName || emailField.text.trim() !== page.gitEmail)
                     && nameField.text.trim() !== "" && emailField.text.trim() !== ""
            onClicked: {
                const command = ["omarchy", "setup", "git"]
                if (nameField.text.trim() !== page.gitName) command.push("--name", nameField.text.trim())
                if (emailField.text.trim() !== page.gitEmail) command.push("--email", emailField.text.trim())
                sys.run(command, (code, out, err) => {
                    page.severity = code === 0 ? "success" : "error"
                    page.message = code === 0 ? qsTr("Saved. New commits use these.") : (err || out).trim()
                    page.refresh()
                })
            }
        }
    }

    SectionHeader { text: qsTr("GitHub") }
    SettingsCard {
        iconPath: AppIcons.github
        title: qsTr("GitHub account")
        searchDescription: qsTr("Sign in to GitHub for gh, pushing and pulling")
        description: !page.hasGh ? qsTr("The GitHub CLI isn't installed. Signing in installs it.")
                   : !page.ghChecked ? qsTr("Checking…")
                   : page.ghAccount !== "" ? qsTr("Signed in as %1").arg(page.ghAccount) + (page.ghProtocol !== "" ? "  ·  " + qsTr("git over %1").arg(page.ghProtocol) : "")
                   : qsTr("Not signed in")
        keywords: "github gh sign in login logout token"
        Button {
            visible: page.ghAccount === ""
            text: qsTr("Sign in")
            highlighted: true
            // Omarchy's own sign-in: a token page opened with the right scopes, pasted in the terminal.
            onClicked: sys.terminal(page.hasGh ? ["gh", "auth", "login", "--hostname", "github.com"] : ["omarchy-setup-git"], () => page.refresh())
        }
        Button {
            visible: page.ghAccount !== ""
            text: qsTr("Sign out")
            flat: true
            onClicked: sys.terminal(["gh", "auth", "logout", "--hostname", "github.com"], () => page.refresh())
        }
    }
    LinkCard {
        iconPath: AppIcons.github
        title: qsTr("Your GitHub profile")
        description: page.ghAccount !== "" ? "github.com/" + page.ghAccount : "github.com"
        searchDescription: "github.com"
        keywords: "github profile web"
        external: true
        onClicked: sys.openUrl("https://github.com/" + page.ghAccount)
    }

    SectionHeader { text: qsTr("SSH keys") }
    SettingsCard {
        iconPath: AppIcons.key
        iconDuo: AppIcons.keyDuo
        title: qsTr("Your SSH keys")
        searchDescription: qsTr("The keys in ~/.ssh that sign you in to GitHub and servers")
        description: page.keys.length > 0 ? page.keys.join(", ") : qsTr("None in ~/.ssh")
        keywords: "ssh key public id_ed25519 id_rsa"
        Button {
            text: qsTr("Open folder")
            flat: true
            onClicked: sys.openUrl("file://" + sys.home + "/.ssh")
        }
    }
    LinkCard {
        iconPath: AppIcons.ssh
        title: qsTr("SSH server")
        description: qsTr("Let others sign in to this computer over SSH")
        searchable: false
        onClicked: page.navigate("privacy/ssh")
    }
}
