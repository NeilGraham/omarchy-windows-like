import QtQuick
import QtQuick.Controls

// Shortcuts, for File Explorer and the desktop alike: New > Shortcut's wizard
// (create), and opening one (open), which asks first about a .desktop file
// nobody has allowed to start its program. (Shortcuts, in C++, does the rest.)
Item {
    id: shortcuts
    // The keys are the wizard's or the question's.
    readonly property bool busy: wizardLater.visible || askingLater.visible || soon.running
    readonly property var wizard: wizardLater.made
    readonly property var question: askingLater.made
    // Made: select it. Something to say: an error.
    signal made(string path)
    signal failed(string message)

    function create(folder) {
        soon.what = () => {
            const made = wizardLater.now()
            made.folder = folder
            made.begin()
        }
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
            if (!askingLater.visible) {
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
        if (askingLater.visible || waiting.length === 0)
            return
        const next = waiting[0]
        waiting = waiting.slice(1)
        askingLater.ask(next.path, next.command)
    }

    FeLater {
        id: wizardLater
        over: shortcuts
        FeShortcutWizard { onMade: path => shortcuts.made(path) }
    }
    FeLater {
        id: askingLater
        over: shortcuts
        FeLaunchDialog {
            onAllowed: (path, command) => {
                const error = fileActions.shortcuts.allow(path, command)
                if (error !== "")
                    shortcuts.failed(error)
            }
            onClosed: shortcuts.askNext()
        }
    }
}
