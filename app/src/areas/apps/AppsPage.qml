import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Apps, as on Windows 11: what is installed, which app opens what, what
// starts at login, web apps, and the extras Omarchy can install.
SettingsPage {
    id: page
    pageId: "apps"
    title: qsTr("Apps")
    description: qsTr("Installed apps, default apps, startup, web apps")
    keywords: "programs applications software"

    LinkCard {
        iconPath: AppIcons.installed
        title: qsTr("Installed apps")
        description: qsTr("Uninstall and manage the apps in your launcher")
        keywords: "uninstall remove programs list size"
        onClicked: page.navigate("apps/installed")
    }
    LinkCard {
        iconPath: AppIcons.defaults
        iconDuo: AppIcons.defaultsDuo
        title: qsTr("Default apps")
        description: qsTr("Browser, terminal, editor, and which app opens each kind of file")
        keywords: "default browser terminal editor open with file type mime"
        onClicked: page.navigate("apps/defaults")
    }
    LinkCard {
        iconPath: AppIcons.startup
        title: qsTr("Startup")
        description: qsTr("Apps that start automatically when you sign in")
        keywords: "autostart login boot startup apps"
        onClicked: page.navigate("apps/startup")
    }
    LinkCard {
        iconPath: AppIcons.webapp
        iconDuo: AppIcons.webappDuo
        title: qsTr("Apps for websites")
        description: qsTr("Web apps: websites that open in a window of their own")
        keywords: "web app webapp website pwa"
        onClicked: page.navigate("apps/webapps")
    }
    LinkCard {
        iconPath: AppIcons.optional
        iconDuo: AppIcons.optionalDuo
        title: qsTr("Optional features")
        description: qsTr("Apps, tools and services Omarchy can install and set up for you")
        keywords: "install optional features extras steam docker editor browser"
        onClicked: page.navigate("apps/optional")
    }
    LinkCard {
        iconPath: AppIcons.windowsApp
        title: qsTr("Windows programs")
        description: qsTr("Programs installed in the Windows compatibility layer")
        keywords: "windows exe wine proton programs"
        onClicked: page.navigate("compatibility/programs")
    }
}
