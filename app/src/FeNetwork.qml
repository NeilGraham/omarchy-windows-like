import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// Network drives, for File Explorer: adding and changing one, connecting (with
// the password it asks for, and whether an unknown server is the right one),
// disconnecting and taking one off the list. NetworkDrives, in C++, does the
// rest. Every question is a window of its own (AppDialog).
Item {
    id: network
    readonly property var drives_: typeof networkDrives !== "undefined" ? networkDrives : null
    readonly property bool available: drives_ !== null
    readonly property bool busy: editorLater.visible || loginLater.visible || unknownLater.visible || confirm.visible || soon.running
    signal opened(string id, string path)
    signal closed(string root)
    // Connected for an address on it: that one's path.
    signal openedAt(string path, string address)
    signal failed(string message)

    // Connected in the background (its arrow in the navigation pane): not gone to.
    property bool quiet: false
    // The name of the one being connected (the status bar says so), or "".
    readonly property string connectingTo: available && drives_.connecting !== "" ? drives_.place(drives_.connecting).name || "" : ""
    readonly property string connectingPlace: available ? drives_.connecting : ""
    readonly property bool going: !quiet && location === askedAt
    // Where the window is, and was when it was asked to connect.
    property string location: ""
    property string askedAt: ""

    function add() { later(() => editorLater.now().begin(null)) }
    function edit(id) { later(() => editorLater.now().begin(drives_.place(id))) }
    function remove(id) {
        const place = drives_.place(id)
        later(() => confirm.ask({
            title: qsTr("Remove %1?").arg(place.name),
            text: qsTr("It is taken off This PC, and its saved password forgotten. Nothing on the server changes."),
            confirmText: qsTr("Remove"),
            accepted: () => drives_.remove(id)
        }))
    }
    // Connects, and goes to an address there rather than where it opens.
    property string wanted: ""
    function openAt(id, address) {
        open(id)
        if (connectingTo === "" || drives_.connecting === id)
            wanted = address
    }
    // One that isn't on the list: what the address says, to add.
    function addFor(address) { later(() => editorLater.now().begin(null, address)) }
    function open(id, quietly) {
        if (connectingTo !== "" && drives_.connecting !== id) {
            failed(qsTr("Still connecting to %1.").arg(connectingTo))
            return
        }
        askedAt = location
        wanted = ""
        quiet = quietly === true
        drives_.connectPlace(id)
    }
    function cancel() { drives_.cancel() }
    function disconnect(id) { drives_.disconnectPlace(id) }

    // Once the menu it was chosen from has gone, which gives the keys back.
    function later(what) { soon.what = what; soon.restart() }
    // (It takes a quarter of a second to fade out.)
    Timer { id: soon; property var what: null; interval: 320; onTriggered: what() }

    FeLater { id: confirm; over: network; ConfirmDialog {} }

    Connections {
        target: network.drives_
        function onConnected(id, path) {
            loginLater.close()
            const added = editorLater.visible
            editorLater.close()
            drives.refresh()
            const at = network.wanted !== "" ? explorer.pathOf(network.wanted, path) : ""
            // (Gone somewhere else meanwhile: it is left at that.)
            if (!added && network.location !== network.askedAt)
                network.quiet = true
            if (at !== "" && !network.quiet)
                network.openedAt(at, network.wanted)
            else if (!network.quiet)
                network.opened(id, path)
            network.wanted = ""
        }
        function onDisconnected(id, root) { drives.refresh(); network.closed(root) }
        function onFailed(id, message) {
            network.wanted = ""
            loginLater.close()
            unknownLater.close()
            drives.refresh()
            if (message === "")
                return
            if (editorLater.visible)
                editorLater.now().error = message
            else
                network.failed(qsTr("%1: %2").arg(network.drives_.place(id).name || qsTr("Network drive")).arg(message))
        }
        function onPasswordWanted(id, message, user, askUser, again) { loginLater.now().begin(id, message, user, askUser, again) }
        function onQuestionAsked(id, message, choices) {
            // gvfs doesn't find the fingerprint in what newer versions of ssh say.
            const unknown = unknownLater.now()
            unknown.message = message.indexOf("???") < 0 ? message
                : qsTr("This PC hasn't connected to %1 before, so it can't tell whether this is the right server. Go on if you expected that; if you have connected to it from here before, don't.").arg(network.drives_.place(id).name)
            unknown.choices = choices
            unknown.answered = false
            unknown.open()
        }
    }

    component Field: TextField {
        Layout.fillWidth: true
        Layout.preferredHeight: 40
        topPadding: 0
        bottomPadding: 0
        verticalAlignment: TextInput.AlignVCenter
        selectByMouse: true
    }

    // ---------- Add, or change ----------

    FeLater {
        id: editorLater
        over: network
        AppDialog {
            id: editor
            property string placeId: ""
            property string error: ""
            property var hosts: []
            readonly property bool sftp: protocol.currentValue === "sftp"
            readonly property bool byHost: sftp && way.currentIndex === 0 && hosts.length > 0
            readonly property bool working: network.available && network.drives_.connecting !== ""
            readonly property bool ready: !working && (byHost ? hostBox.currentIndex >= 0 : address.text.trim() !== "")

            function begin(known, address_) {
                const place = known || given(address_)
                placeId = known ? known.id : ""
                adding = !known
                error = network.drives_.missing
                hosts = network.drives_.sshHosts()
                protocol.currentIndex = Math.max(0, protocol.indexOfValue(place ? place.protocol : "sftp"))
                way.currentIndex = place && !place.sshHost ? 1 : 0
                hostBox.currentIndex = place && place.sshHost ? hosts.findIndex(h => h.name === place.sshHost) : hosts.length > 0 ? 0 : -1
                address.text = place && place.host ? place.host : ""
                port.text = place && place.port ? String(place.port) : ""
                user.text = place && place.user ? place.user : ""
                password.text = ""
                remember.checked = place ? place.remember === true : true
                folderField.text = place && place.folder ? place.folder : ""
                nameField.text = place && place.name ? place.name : ""
                open()
            }
            // What an address says of a place, null without one.
            function given(address) {
                const m = (address || "").match(/^([a-z]+):\/\/(?:([^\/@:]*)(?::[^\/@]*)?@)?(\[[^\]]*\]|[^\/:]*)(?::(\d+))?(\/.*)?$/i)
                if (!m)
                    return null
                const named = m[1].toLowerCase() === "sftp" && !m[2] && !m[4] && network.drives_.sshHosts().some(h => h.name === m[3])
                return { protocol: m[1].toLowerCase(), sshHost: named ? m[3] : "", host: named ? "" : m[3], port: parseInt(m[4]) || 0,
                         user: decodeURIComponent(m[2] || ""), folder: m[5] && m[5] !== "/" ? decodeURIComponent(m[5]) : "", remember: true }
            }
            function commit(andConnect) {
                error = ""
                const id = network.drives_.save({
                    id: placeId, protocol: protocol.currentValue, sshHost: byHost ? hosts[hostBox.currentIndex].name : "",
                    host: address.text, port: parseInt(port.text) || 0, user: user.text, folder: folderField.text,
                    name: nameField.text, remember: remember.checked
                })
                if (id === "") {
                    error = network.drives_.problem()
                    return
                }
                placeId = id
                drives.refresh()
                if (andConnect) {
                    network.quiet = false
                    network.drives_.connectPlace(id, byHost ? "" : password.text)
                } else {
                    close()
                }
            }

            wide: 500
            property bool adding: true
            title: adding ? qsTr("Add a network drive") : qsTr("Change network drive")
            closePolicy: Popup.CloseOnEscape
            onOpened: (byHost ? hostBox : address).forceActiveFocus()
            onClosed: { if (working) network.drives_.cancel(); password.text = "" }

            contentItem: ColumnLayout {
                spacing: 12
                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 14
                    rowSpacing: 10
                    enabled: !editor.working

                    Label { text: qsTr("Connect with") }
                    AppComboBox {
                        id: protocol
                        Layout.fillWidth: true
                        textRole: "label"
                        valueRole: "value"
                        model: [{ value: "sftp", label: qsTr("SFTP (over SSH)") }, { value: "ftp", label: qsTr("FTP (not encrypted)") },
                                { value: "ftps", label: qsTr("FTP with TLS (explicit)") }, { value: "ftpis", label: qsTr("FTP with TLS (implicit)") }]
                    }
                    Label { visible: editor.sftp && editor.hosts.length > 0; text: qsTr("Sign in with") }
                    AppComboBox {
                        id: way
                        visible: editor.sftp && editor.hosts.length > 0
                        Layout.fillWidth: true
                        model: [qsTr("An SSH host from this PC"), qsTr("A server, user name and password")]
                    }

                    Label { visible: editor.byHost; text: qsTr("SSH host") }
                    AppComboBox {
                        id: hostBox
                        visible: editor.byHost
                        Layout.fillWidth: true
                        textRole: "name"
                        model: editor.hosts
                    }
                    Item { visible: editor.byHost; implicitWidth: 1 }
                    Label {
                        visible: editor.byHost
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: hostBox.currentIndex >= 0 && editor.hosts[hostBox.currentIndex] ? qsTr("%1, with its key or as ~/.ssh/config says").arg(editor.hosts[hostBox.currentIndex].detail) : ""
                        font.pixelSize: 12
                        opacity: 0.7
                        elide: Text.ElideMiddle
                    }

                    Label { visible: !editor.byHost; text: qsTr("Server") }
                    RowLayout {
                        visible: !editor.byHost
                        spacing: 8
                        Field { id: address; placeholderText: qsTr("files.example.com"); Accessible.name: qsTr("Server"); onAccepted: if (editor.ready) editor.commit(true) }
                        Field {
                            id: port
                            Layout.fillWidth: false
                            Layout.preferredWidth: 84
                            placeholderText: editor.sftp ? "22" : protocol.currentValue === "ftpis" ? "990" : "21"
                            Accessible.name: qsTr("Port")
                            validator: IntValidator { bottom: 1; top: 65535 }
                        }
                    }
                    Label { visible: !editor.byHost; text: qsTr("User name") }
                    Field { id: user; visible: !editor.byHost; placeholderText: editor.sftp ? "" : qsTr("Empty: as a guest"); Accessible.name: qsTr("User name"); onAccepted: if (editor.ready) editor.commit(true) }
                    Label { visible: !editor.byHost; text: qsTr("Password") }
                    Field {
                        id: password
                        visible: !editor.byHost
                        echoMode: TextInput.Password
                        placeholderText: editor.adding ? qsTr("Empty: asked for when needed") : qsTr("Unchanged")
                        Accessible.name: qsTr("Password")
                        onAccepted: if (editor.ready) editor.commit(true)
                    }
                    Item { visible: !editor.byHost; implicitWidth: 1 }
                    CheckBox {
                        id: remember
                        visible: !editor.byHost
                        Layout.fillWidth: true
                        text: qsTr("Save the password (in your login keyring)")
                        leftPadding: 0
                    }

                    Label { text: qsTr("Folder") }
                    Field { id: folderField; placeholderText: qsTr("Empty: your own there, or like /srv/files"); Accessible.name: qsTr("Folder"); onAccepted: if (editor.ready) editor.commit(true) }
                    Label { text: qsTr("Name") }
                    Field { id: nameField; placeholderText: editor.byHost && hostBox.currentIndex >= 0 ? hostBox.currentText : address.text || qsTr("As shown in This PC"); Accessible.name: qsTr("Name"); onAccepted: if (editor.ready) editor.commit(true) }
                }
                RowLayout {
                    visible: editor.working
                    spacing: 10
                    BusyIndicator { running: visible; implicitWidth: 24; implicitHeight: 24 }
                    Label { text: qsTr("Connecting…") }
                }
                Label {
                    visible: editor.error !== "" && !editor.working
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: editor.error
                    color: theme.danger
                    wrapMode: Text.Wrap
                }
            }
            footer: RowLayout {
                spacing: 8
                Item { Layout.fillWidth: true }
                Button { Layout.bottomMargin: 14; text: qsTr("Save and connect"); highlighted: true; enabled: editor.ready; onClicked: editor.commit(true) }
                Button { Layout.bottomMargin: 14; text: qsTr("Save"); enabled: editor.ready; onClicked: editor.commit(false) }
                Button { Layout.bottomMargin: 14; Layout.rightMargin: 20; text: qsTr("Cancel"); onClicked: editor.reject() }
            }
        }
    }

    // ---------- Its password ----------

    FeLater {
        id: loginLater
        over: network
        AppDialog {
            id: login
            property string server: ""
            property string message: ""
            property bool askUser: false
            property bool again: false
            property bool answered: false
            function begin(id, message, user, askUser, again) {
                const place = network.drives_.place(id)
                server = place.name
                login.message = message
                login.askUser = askUser || user === ""
                login.again = again
                answered = false
                loginUser.text = user
                loginPassword.text = ""
                loginRemember.checked = place.remember === true
                open()
            }
            function answer() {
                answered = true
                network.drives_.answerPassword(loginUser.text.trim(), loginPassword.text, loginRemember.checked)
                loginPassword.text = ""
                close()
            }
            wide: 420
            title: qsTr("Sign in to %1").arg(server)
            closePolicy: Popup.CloseOnEscape
            onOpened: (askUser && loginUser.text === "" ? loginUser : loginPassword).forceActiveFocus()
            onClosed: if (!answered) { answered = true; network.drives_.cancel() }
            contentItem: ColumnLayout {
                spacing: 10
                Label { Layout.fillWidth: true; textFormat: Text.PlainText; text: login.message; visible: text !== ""; wrapMode: Text.Wrap }
                Label { Layout.fillWidth: true; visible: login.again; text: qsTr("That user name or password wasn't right."); color: theme.danger; wrapMode: Text.WordWrap }
                Label { visible: login.askUser; text: qsTr("User name") }
                Field { id: loginUser; visible: login.askUser; Accessible.name: qsTr("User name"); onAccepted: loginPassword.forceActiveFocus() }
                Label { text: qsTr("Password") }
                Field { id: loginPassword; echoMode: TextInput.Password; Accessible.name: qsTr("Password"); onAccepted: login.answer() }
                CheckBox { id: loginRemember; text: qsTr("Save the password (in your login keyring)"); leftPadding: 0 }
            }
            footer: DialogButtonBox {
                background: Item {}
                Button { text: qsTr("Sign in"); highlighted: true; onClicked: login.answer() }
                Button { text: qsTr("Cancel"); DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
            }
        }
    }

    // ---------- Is it the right server? ----------

    FeLater {
        id: unknownLater
        over: network
        AppDialog {
            id: unknown
            property string message: ""
            property var choices: []
            property bool answered: false
            function answer(choice) {
                answered = true
                network.drives_.answerQuestion(choice)
                close()
            }
            wide: 500
            title: qsTr("Connect to this server?")
            closePolicy: Popup.CloseOnEscape
            // The one that doesn't go on has the focus.
            onOpened: { if (buttons.count > 0) buttons.itemAt(buttons.count - 1).forceActiveFocus() }
            onClosed: if (!answered) { answered = true; network.drives_.cancel() }
            contentItem: ColumnLayout {
                Label { Layout.fillWidth: true; textFormat: Text.PlainText; text: unknown.message; wrapMode: Text.Wrap }
            }
            footer: RowLayout {
                spacing: 8
                Item { Layout.fillWidth: true }
                Repeater {
                    id: buttons
                    model: unknown.choices
                    Button {
                        required property string modelData
                        required property int index
                        Layout.bottomMargin: 14
                        Layout.rightMargin: index === unknown.choices.length - 1 ? 20 : 0
                        text: modelData
                        Keys.onReturnPressed: clicked()
                        Keys.onEnterPressed: clicked()
                        onClicked: unknown.answer(index)
                    }
                }
            }
        }
    }
}
