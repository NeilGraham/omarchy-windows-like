import QtQuick
import QtQuick.Controls

// A submenu whose line in the menu above has an icon, as Windows 11's
// "Compress to" and "Open with" have.
FeMenu {
    property string iconPath: ""
    property bool shown: true
    width: 280 + 2 * shade
    delegate: FeMenuItem {}
}
