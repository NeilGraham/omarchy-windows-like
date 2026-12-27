import QtQuick.Controls
import QtQuick.Controls.Material

// A drop-down whose list is a window of its own, so it isn't cut off at the
// edge of the app's. (popupplacer.cpp puts it under the box.)
ComboBox {
    popup.popupType: Popup.Window
}
