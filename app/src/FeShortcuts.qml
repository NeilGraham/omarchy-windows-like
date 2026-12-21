import QtQuick
import QtQuick.Controls

// Shortcuts, for File Explorer and the desktop alike: New > Shortcut's wizard
// (create), and opening one (open), which asks first about a .desktop file
// nobody has allowed to start its program. (Shortcuts, in C++, does the rest.)
Item {
    id: shortcuts
    // The keys are the wizard's or the question's.
    readonly property bool busy: wizard.visible || asking.visible || soon.running
    readonly property alias wizard: wizard
    readonly property alias question: asking
    // Where they open, as points of the window (null: in the middle).
    property alias wizardNear: wizard.near
    property alias questionNear: asking.near
    // Made: select it. Something to say: an error.
    signal made(string path)
    signal failed(string message)
    // Back from Browse's window: the keys belong here again.
    signal returned()

    function create(folder) {
        wizard.folder = folder
        soon.what = () => wizard.begin()
        soon.restart()
    }
    // Once the menu it was chosen from has gone: as it goes it gives the keys
    // back to what had them, which would take them from here.
    Timer {
        id: soon
        property var what: null
        interval: 150
        onTriggered: what()
    }

    // Opens a shortcut; false for any other file, which is opened as files are.
    property var waiting: []
    function open(path) {
        const result = fileActions.shortcuts.open(path)
        if (result.handled !== true)
            return false
        if (result.ask === true) {
            waiting = waiting.concat([{ path: path, command: result.command }])
            if (!asking.visible) {
                soon.what = () => shortcuts.askNext()
                soon.restart()
            }
        } else if (result.error) {
            failed(result.error)
        }
        return true
    }
    // Several opened at once are asked about one after another.
    function askNext() {
        if (asking.visible || waiting.length === 0)
            return
        const next = waiting[0]
        waiting = waiting.slice(1)
        asking.ask(next.path, next.command)
    }

    FeShortcutWizard {
        id: wizard
        onMade: path => shortcuts.made(path)
        onReturned: shortcuts.returned()
    }
    FeLaunchDialog {
        id: asking
        onAllowed: (path, command) => {
            const error = fileActions.shortcuts.allow(path, command)
            if (error !== "")
                shortcuts.failed(error)
        }
        onClosed: shortcuts.askNext()
    }
}
