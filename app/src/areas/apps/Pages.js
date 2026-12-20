.pragma library

// The pages of this area: each page's id (what --page, search and
// navigate() open) and its file, by its alias in apps.qrc. A page says its
// own title and parent (SettingsPage.parentId).
var sources = {
    "apps": "AppsPage.qml",
    "apps/installed": "InstalledAppsPage.qml",
    "apps/defaults": "DefaultAppsPage.qml",
    "apps/startup": "StartupAppsPage.qml",
    "apps/webapps": "WebAppsPage.qml",
    "apps/optional": "OptionalFeaturesPage.qml",
    "accounts": "AccountsPage.qml",
    "accounts/info": "YourInfoPage.qml",
    "accounts/signin": "SignInOptionsPage.qml",
    "accounts/ai": "AiAccountsPage.qml",
    "accounts/git": "GitAccountPage.qml",
    "privacy": "PrivacyPage.qml",
    "privacy/firewall": "FirewallPage.qml",
    "privacy/ports": "OpenPortsPage.qml",
    "privacy/ssh": "SshServerPage.qml",
    "privacy/security": "DeviceSecurityPage.qml",
    "updates": "UpdatesPage.qml",
    "updates/history": "UpdateHistoryPage.qml",
    "updates/advanced": "UpdateAdvancedPage.qml"
}
