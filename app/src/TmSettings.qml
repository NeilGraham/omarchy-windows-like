import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// Task Manager's own settings, in cards as Settings has them: the page it
// opens on, how often it looks, and whether efficiency mode asks first.
Item {
    id: page
    function takeFocus() {}

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        TmPageHeader {
            Layout.fillWidth: true
            title: qsTr("Settings")
        }

        ScrollView {
            id: scroller
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth
            clip: true

            ColumnLayout {
                width: Math.min(scroller.availableWidth - 40, 1000)
                x: 20
                spacing: 4

                Label {
                    Layout.topMargin: 16
                    Layout.bottomMargin: 4
                    text: qsTr("General")
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }
                ChoiceCard {
                    title: qsTr("Default start page")
                    description: qsTr("The page Task Manager opens on")
                    options: win.pageList.filter(p => p.id !== "settings").map(p => ({ value: p.id, label: p.title }))
                    value: win.startPage
                    onActivated: v => win.startPage = v
                }
                ChoiceCard {
                    title: qsTr("Real time update speed")
                    description: qsTr("How often the figures and graphs are read again")
                    options: [
                        { value: 500, label: qsTr("High") },
                        { value: 1000, label: qsTr("Normal") },
                        { value: 4000, label: qsTr("Low") },
                        { value: 0, label: qsTr("Paused") }
                    ]
                    value: win.speed
                    onActivated: v => win.speed = v
                }

                Label {
                    Layout.topMargin: 20
                    Layout.bottomMargin: 4
                    text: qsTr("Processes")
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }
                SwitchCard {
                    title: qsTr("Group by type")
                    description: qsTr("Apps, background processes and system processes apart")
                    isOn: processes.groupByType
                    onSwitched: on => processes.groupByType = on
                }
                SwitchCard {
                    title: qsTr("Ask me before applying Efficiency mode")
                    description: qsTr("Efficiency mode gives a process the processor only when nothing else wants it")
                    isOn: win.askEfficiency
                    onSwitched: on => win.askEfficiency = on
                }

                Label {
                    Layout.topMargin: 20
                    Layout.bottomMargin: 4
                    text: qsTr("Related")
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }
                SettingsCard {
                    title: qsTr("Startup apps in Settings")
                    description: qsTr("Add or remove what starts when you sign in")
                    clickable: true
                    onClicked: win.openSettings("apps/startup")
                }
                Item { Layout.preferredHeight: 20 }
            }
        }
    }
}
