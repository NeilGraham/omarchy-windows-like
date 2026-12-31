#include "titletabs.h"

#include <QGuiApplication>
#include <QStringList>
#include <dlfcn.h>

QString TitleTabs::defaultPath() {
    const QString runtime = qEnvironmentVariable("XDG_RUNTIME_DIR"), signature = qEnvironmentVariable("HYPRLAND_INSTANCE_SIGNATURE");
    if (runtime.isEmpty() || signature.isEmpty() || QGuiApplication::platformName() != "wayland")
        return {};
    return runtime + "/hypr/" + signature + "/.wl-tabs.sock";
}

QByteArray TitleTabs::line(const QStringList &fields) {
    QByteArray out;
    for (const QString &field : fields) {
        if (&field != &fields.first())
            out += '\t';
        out += field.toUtf8().replace('\\', "\\\\").replace('\t', "\\t").replace('\n', "\\n");
    }
    return out + '\n';
}

QStringList TitleTabs::fields(const QByteArray &line) {
    QList<QByteArray> out{{}};
    for (qsizetype i = 0; i < line.size() && line[i] != '\n'; ++i) {
        if (line[i] == '\t')
            out << QByteArray();
        else if (line[i] == '\\' && i + 1 < line.size()) {
            const char c = line[++i];
            out.last() += c == 't' ? '\t' : c == 'n' ? '\n' : c;
        } else
            out.last() += line[i];
    }
    QStringList text;
    for (const QByteArray &field : std::as_const(out))
        text << QString::fromUtf8(field);
    return text;
}

TitleTabs::TitleTabs(const QString &path, QObject *parent) : QObject(parent), m_path(path) {
    if (m_path.isEmpty())
        return;
    connect(&m_socket, &QLocalSocket::readyRead, this, &TitleTabs::read);
    connect(&m_socket, &QLocalSocket::disconnected, this, [this] {
        setAvailable(false);
        m_again.start();
    });
    // The plugin is taken out and put back as it is updated.
    m_again.setSingleShot(true);
    m_again.setInterval(1000);
    connect(&m_again, &QTimer::timeout, this, &TitleTabs::connectNow);
    connectNow();
}

TitleTabs::~TitleTabs() { m_socket.disconnect(this); }

void TitleTabs::connectNow() {
    // (On this machine it is there at once, or it isn't: the window's first
    // frame knows whether to show its tabs itself.)
    m_socket.connectToServer(m_path);
    if (m_socket.state() != QLocalSocket::ConnectedState) {
        m_socket.abort();
        m_again.setInterval(5000);
        m_again.start();
        return;
    }
    m_again.setInterval(1000);
    m_seen = 0;
    m_told = 0;
    setAvailable(true);
    tell();
}

void TitleTabs::setAvailable(bool available) {
    if (available == m_available)
        return;
    m_available = available;
    emit availableChanged();
}

// The window's wl_surface, as its number, which is the same on both sides.
quint32 TitleTabs::surface() const {
    if (!m_window || !m_window->isVisible() || !m_window->handle())
        return 0;
    using Id = quint32 (*)(void *);
    static const Id id = [] {
        void *client = ::dlopen("libwayland-client.so.0", RTLD_LAZY | RTLD_NOLOAD);
        return client ? reinterpret_cast<Id>(::dlsym(client, "wl_proxy_get_id")) : nullptr;
    }();
    // (Qt gives a Wayland window's surface as its winId.)
    const WId surface = m_window->winId();
    return id && surface > 0xffff ? id(reinterpret_cast<void *>(surface)) : 0;
}

void TitleTabs::show(QWindow *window, const QVariantList &tabs, int current) {
    if (window != m_window) {
        if (m_window)
            m_window->disconnect(this);
        m_window = window;
        // Shown again it has another surface.
        if (window)
            connect(window, &QWindow::visibleChanged, this, [this] { QTimer::singleShot(0, this, &TitleTabs::tell); });
    }
    m_tabs = tabs;
    m_current = current;
    m_shown = true;
    tell();
}

void TitleTabs::tell() {
    if (m_socket.state() != QLocalSocket::ConnectedState)
        return;
    const quint32 now = m_tabs.isEmpty() ? 0 : surface();
    if (m_told != 0 && m_told != now)
        m_socket.write(line({"none", QString::number(m_told)}));
    m_told = now;
    if (now == 0)
        return;
    QStringList fields{"tabs", QString::number(now), QString::number(m_seen), QString::number(m_current)};
    for (const QVariant &one : std::as_const(m_tabs)) {
        const QVariantMap tab = one.toMap();
        fields << QString::number(tab.value("id").toInt()) << tab.value("label").toString() << tab.value("data").toString();
    }
    m_socket.write(line(fields));
    m_socket.flush();
}

void TitleTabs::read() {
    while (m_socket.canReadLine()) {
        const QStringList f = fields(m_socket.readLine());
        if (f.first() == "hello") {
            setAvailable(f.value(2, "1") != "0");
            continue;
        }
        if (f.size() < 3 || f.at(1).toUInt() != m_told)
            continue;
        m_seen = f.at(2).toULongLong();
        m_shown = false;
        const QString &what = f.first();
        if (what == "select")
            emit selectAsked(f.value(3).toInt());
        else if (what == "close")
            emit closeAsked(f.value(3).toInt());
        else if (what == "new")
            emit newAsked();
        else if (what == "move")
            emit moveAsked(f.value(3).toInt(), f.value(4).toInt());
        else if (what == "detach")
            emit detachAsked(f.value(3).toInt());
        else if (what == "adopt")
            emit adoptAsked(f.value(3).toInt(), f.value(4));
        else if (what == "leave")
            emit leaveAsked();
        if (!m_shown)
            tell();
    }
}
