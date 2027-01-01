#include "explorerwindow.h"

#include "drives.h"
#include "explorer.h"
#include "fileactions.h"
#include "filetransfer.h"
#include "foldermodel.h"
#include "foldertree.h"
#include "launcherprogress.h"
#include "networkdrives.h"
#include "recyclebin.h"
#include "remote.h"
#include "titletabs.h"
#include "undohistory.h"

#include <QCryptographicHash>
#include <QFile>
#include <QLocalSocket>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QTimer>

#include <csignal>
#include <malloc.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

// ---------- A window ----------

ExplorerWindow::ExplorerWindow(QQmlEngine *engine, const QString &start, std::unique_ptr<FileActions> actions, QObject *parent)
    : QObject(parent), m_actions(std::move(actions)), m_drives(std::make_unique<Drives>()), m_explorer(std::make_unique<Explorer>()),
      m_folder(std::make_unique<FolderModel>()), m_bin(std::make_unique<RecycleBin>()),
      m_undo(std::make_unique<UndoHistory>(m_explorer.get(), m_bin.get())), m_progress(std::make_unique<LauncherProgress>(m_explorer.get())),
      m_tabs(std::make_unique<TitleTabs>()), m_network(std::make_unique<NetworkDrives>()), m_tree(std::make_unique<FolderTree>()),
      m_context(std::make_unique<QQmlContext>(engine->rootContext())),
      m_transfer(std::make_unique<FileTransfer>(m_explorer.get(), m_actions.get(), engine)) {
    connect(m_drives.get(), &Drives::changed, m_bin.get(), &RecycleBin::refresh);
    // Network drives kept in This PC.
    m_drives->setPlaces([this](const QVariantList &network) { return m_network->merge(network); });
    connect(m_network.get(), &NetworkDrives::changed, m_drives.get(), &Drives::refresh);
    m_drives->refresh();

    m_context->setContextProperties({{"fileActions", QVariant::fromValue(m_actions.get())},
                                     {"drives", QVariant::fromValue(m_drives.get())},
                                     {"explorer", QVariant::fromValue(m_explorer.get())},
                                     {"folder", QVariant::fromValue(m_folder.get())},
                                     {"recycleBin", QVariant::fromValue(m_bin.get())},
                                     {"undoHistory", QVariant::fromValue(m_undo.get())},
                                     {"titleTabs", QVariant::fromValue(m_tabs.get())},
                                     {"networkDrives", QVariant::fromValue(m_network.get())},
                                     {"folderTree", QVariant::fromValue(m_tree.get())},
                                     {"startLocation", start.startsWith("file:") ? QUrl(start).toLocalFile() : start}});
    QQmlComponent component(engine, QUrl("qrc:/FileExplorer.qml"));
    QObject *made = component.create(m_context.get());
    m_window = qobject_cast<QQuickWindow *>(made);
    if (!m_window) {
        qWarning("a File Explorer window couldn't be made: %s", qPrintable(component.errorString()));
        delete made;
        return;
    }
    m_transfer->setOver(m_window);
    connect(m_window, &QWindow::visibleChanged, this, &ExplorerWindow::look);
    connect(m_transfer.get(), &FileTransfer::finishedAlone, this, &ExplorerWindow::look);
}

ExplorerWindow::~ExplorerWindow() {
    // What is shown goes before what it reads.
    m_transfer.reset();
    delete m_window;
    m_context.reset();
}

void ExplorerWindow::look() {
    // (Once whatever closed it is through.)
    QTimer::singleShot(0, this, [this] {
        if (m_done || (m_window && m_window->isVisible()) || m_transfer->alone())
            return;
        m_done = true;
        emit done();
    });
}

// ---------- All of them ----------

// Named for what a window handed over would otherwise have had: this session
// and home, and this very build of the program. "" where there is none.
QByteArray ExplorerWindows::socketPath() {
    const QByteArray runtime = qgetenv("XDG_RUNTIME_DIR"), platform = qgetenv("QT_QPA_PLATFORM");
    if (runtime.isEmpty() || qgetenv("WAYLAND_DISPLAY").isEmpty() || (!platform.isEmpty() && !platform.startsWith("wayland")))
        return {};
    struct stat self {};
    if (::stat("/proc/self/exe", &self) != 0)
        return {};
    QCryptographicHash hash(QCryptographicHash::Sha1);
    for (const char *name : {"WAYLAND_DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "DBUS_SESSION_BUS_ADDRESS", "HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME",
                             "XDG_STATE_HOME", "XDG_CACHE_HOME"})
        hash.addData(qgetenv(name) + '\n');
    hash.addData(QByteArray::number(quint64(self.st_dev)) + ' ' + QByteArray::number(quint64(self.st_ino)) + ' '
                 + QByteArray::number(qint64(self.st_mtim.tv_sec)) + '.' + QByteArray::number(qint64(self.st_mtim.tv_nsec)));
    const QByteArray path = runtime + "/windows-like-explorer-" + hash.result().toHex().left(16);
    return path.size() < qsizetype(sizeof(sockaddr_un::sun_path)) ? path : QByteArray();
}

static bool connectTo(int fd, const QByteArray &path) {
    sockaddr_un address{};
    address.sun_family = AF_UNIX;
    memcpy(address.sun_path, path.constData(), size_t(path.size()));
    return ::connect(fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) == 0;
}

bool ExplorerWindows::handOver(const QString &start) {
    const QByteArray path = socketPath();
    if (path.isEmpty() || start.contains('\n'))
        return false;
    const int fd = ::socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0)
        return false;
    bool opened = false;
    if (connectTo(fd, path)) {
        const QByteArray ask = start.toUtf8() + '\n';
        if (::send(fd, ask.constData(), size_t(ask.size()), MSG_NOSIGNAL) == ask.size()) {
            // Longer than it waits for a silent server, should it be doing that.
            pollfd answer{fd, POLLIN, 0};
            char said = 0;
            opened = ::poll(&answer, 1, 4000) == 1 && ::read(fd, &said, 1) == 1 && said == '+';
        }
    }
    ::close(fd);
    return opened;
}

ExplorerWindows::ExplorerWindows(QQmlEngine *engine, std::function<std::unique_ptr<FileActions>()> actions, QObject *parent)
    : QObject(parent), m_engine(engine), m_actions(std::move(actions)) {}

ExplorerWindows::~ExplorerWindows() {
    m_server.reset();
    for (ExplorerWindow *window : m_windows)
        delete window;
}

bool ExplorerWindows::open(const QString &start) {
    auto *window = new ExplorerWindow(m_engine, start, m_actions());
    if (!window->window()) {
        delete window;
        return false;
    }
    m_windows.push_back(window);
    connect(window, &ExplorerWindow::done, this, [this, window] {
        std::erase(m_windows, window);
        if (m_windows.empty()) {
            m_windows.push_back(window); // goes as the program does
            emit allDone();
            return;
        }
        // What of it still reads a network drive is waited for as it goes. A
        // server that has gone silent would stop the other windows with that:
        // then it stays, unseen.
        if (Remote::anySilent())
            return;
        delete window;
        m_engine->collectGarbage();
        malloc_trim(0);
    });
    // What was only for starting goes back to the system.
    QTimer::singleShot(3000, window, [] { malloc_trim(0); });
    // Started while the graphics memory is full, a program goes on without a
    // window to show, and always will: no more are handed to this one.
    QTimer::singleShot(5000, window, [this, window] {
        if (window->window() && window->window()->isVisible() && !window->window()->isExposed())
            m_server.reset();
    });
    return true;
}

void ExplorerWindows::serve() {
    const QByteArray path = socketPath();
    if (path.isEmpty())
        return;
    // Left behind by one that was killed: nobody answers there.
    if (const int fd = ::socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0); fd >= 0) {
        if (!connectTo(fd, path) && errno == ECONNREFUSED)
            ::unlink(path.constData());
        ::close(fd);
    }
    m_server = std::make_unique<QLocalServer>();
    m_server->setSocketOptions(QLocalServer::UserAccessOption);
    connect(m_server.get(), &QLocalServer::newConnection, this, [this] {
        while (QLocalSocket *socket = m_server->nextPendingConnection()) {
            connect(socket, &QLocalSocket::disconnected, socket, &QObject::deleteLater);
            connect(socket, &QLocalSocket::readyRead, this, [this, socket] { answer(socket); });
            answer(socket);
        }
    });
    if (!m_server->listen(QFile::decodeName(path))) {
        m_server.reset(); // another was quicker
        return;
    }
    // Its windows were opened from anywhere: it doesn't go with the terminal
    // that the first one was.
    ::signal(SIGHUP, SIG_IGN);
}

void ExplorerWindows::answer(QLocalSocket *socket) {
    if (!socket->canReadLine())
        return;
    const QString start = QString::fromUtf8(socket->readLine()).chopped(1);
    // It waited long enough, and opened its own.
    char more = 0;
    if (::recv(int(socket->socketDescriptor()), &more, 1, MSG_PEEK | MSG_DONTWAIT) == 0)
        return;
    socket->write(open(start) ? "+" : "-");
    socket->flush();
    socket->disconnectFromServer();
}
