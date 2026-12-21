import QtQuick
import QtQuick.Controls

// A submenu whose line in the menu above has an icon, as Windows 11's
// "Compress to" and "Open with" have.
FeMenu {
    property string iconPath: ""
    property bool shown: true
    // As wide as its widest line.
    readonly property real fit: {
        let widest = 0
        for (let i = 0; i < count; ++i) {
            const line = itemAt(i)
            if (line && line.text !== undefined && line.shown !== false)
                widest = Math.max(widest, line.implicitWidth)
        }
        return widest
    }
    width: Math.max(120, Math.min(480, Math.ceil(fit))) + leftPadding + rightPadding
    delegate: FeMenuItem {}
}
