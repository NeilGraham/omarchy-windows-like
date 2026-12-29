// GLib's headers first: Qt's "signals" is a word of theirs.
#include <gio/gio.h>

#include "networkdrives.h"
#include "remote.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPointer>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>
#include <QUuid>
#include <memory>

namespace {

const QStringList Protocols{"sftp", "ftp", "ftps", "ftpis"};

QString protocolName(const QString &protocol) {
    return protocol == "sftp" ? QStringLiteral("SFTP") : protocol == "ftp" ? QStringLiteral("FTP") : QStringLiteral("FTPS");
}

// What a mount was started for: the object may be gone when it is done.
struct Started {
    QPointer<NetworkDrives> drives;
    QString id;
    std::function<void(GObject *, GAsyncResult *)> then;
};

} // namespace

QString NetworkDrives::defaultFile() {
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + "/omarchy-windows-like/network-drives.json";
}

NetworkDrives::NetworkDrives(const QString &file, QObject *parent) : QObject(parent), m_file(file) { load(); }

NetworkDrives::~NetworkDrives() {
    if (m_cancel)
        g_cancellable_cancel(m_cancel);
}

QString NetworkDrives::missing() const {
    const char *const *schemes = g_vfs_get_supported_uri_schemes(g_vfs_get_default());
    for (; schemes && *schemes; ++schemes)
        if (QByteArray(*schemes) == "sftp")
            return {};
    return tr("Network drives need gvfs (omarchy pkg add gvfs).");
}

// ---------- The list ----------

void NetworkDrives::load() {
    m_places.clear();
    QFile file(m_file);
    if (!file.open(QIODevice::ReadOnly))
        return;
    for (const auto &one : QJsonDocument::fromJson(file.readAll()).object().value("drives").toArray()) {
        const QVariantMap place = one.toObject().toVariantMap();
        if (!place.value("id").toString().isEmpty() && Protocols.contains(place.value("protocol").toString()))
            m_places << place;
    }
}

void NetworkDrives::store() {
    QJsonArray all;
    for (const QVariantMap &place : std::as_const(m_places))
        all << QJsonObject::fromVariantMap(place);
    QDir().mkpath(QFileInfo(m_file).absolutePath());
    QSaveFile file(m_file);
    if (file.open(QIODevice::WriteOnly)) {
        file.setPermissions(QFile::ReadOwner | QFile::WriteOwner);
        file.write(QJsonDocument(QJsonObject{{"version", 1}, {"drives", all}}).toJson());
        file.commit();
    }
    emit changed();
}

int NetworkDrives::indexOf(const QString &id) const {
    for (int i = 0; i < m_places.size(); ++i)
        if (m_places.at(i).value("id") == id)
            return i;
    return -1;
}

QVariantList NetworkDrives::places() const {
    QVariantList out;
    for (const QVariantMap &place : m_places)
        out << place;
    return out;
}

QVariantMap NetworkDrives::place(const QString &id) const { return m_places.value(indexOf(id)); }

QString NetworkDrives::save(const QVariantMap &given) {
    // Another window may have changed the list.
    load();
    QVariantMap place;
    const QString protocol = given.value("protocol").toString();
    place["protocol"] = Protocols.contains(protocol) ? protocol : QStringLiteral("sftp");
    const QString alias = place["protocol"] == "sftp" ? given.value("sshHost").toString().trimmed() : QString();
    m_problem.clear();
    if (!alias.isEmpty()) {
        place["sshHost"] = alias;
    } else {
        QString host = given.value("host").toString().trimmed();
        // An address pasted whole: "sftp://bob@example.com:2222/srv".
        if (host.contains("://") || host.contains('@')) {
            const QUrl url(host.contains("://") ? host : place["protocol"].toString() + "://" + host);
            if (Protocols.contains(url.scheme()))
                place["protocol"] = url.scheme();
            host = url.host();
            if (!url.userName().isEmpty() && given.value("user").toString().isEmpty())
                place["user"] = url.userName();
            if (url.port() > 0 && given.value("port").toInt() <= 0)
                place["port"] = url.port();
            if (url.path().size() > 1 && given.value("folder").toString().isEmpty())
                place["folder"] = url.path();
        }
        static const QRegularExpression odd(R"([\s/\\#?])");
        if (host.isEmpty() || host.contains(odd) || host.startsWith('-')) {
            m_problem = host.isEmpty() ? tr("Type the server's name or address.") : tr("\"%1\" isn't a server's name.").arg(host);
            return {};
        }
        place["host"] = host;
        if (const int port = given.value("port").toInt(); port > 0 && port < 65536)
            place["port"] = port;
        if (const QString user = given.value("user").toString().trimmed(); !user.isEmpty())
            place["user"] = user;
    }
    if (const QString folder = given.value("folder").toString().trimmed(); !folder.isEmpty())
        place["folder"] = folder;
    place["remember"] = given.value("remember").toBool();
    const QString name = given.value("name").toString().trimmed();
    place["name"] = !name.isEmpty() ? name : alias.isEmpty() ? place.value("host").toString() : alias;
    QString id = given.value("id").toString();
    const int at = indexOf(id);
    if (at >= 0) {
        // Another server or user: what was kept for the old one isn't its.
        if (uriOf(m_places.at(at)) == uriOf(place) && m_places.at(at).contains("home"))
            place["home"] = m_places.at(at).value("home");
        place["id"] = id;
        m_places[at] = place;
    } else {
        id = QUuid::createUuid().toString(QUuid::WithoutBraces);
        place["id"] = id;
        m_places << place;
    }
    store();
    return id;
}

void NetworkDrives::remove(const QString &id) {
    load();
    const int at = indexOf(id);
    if (at < 0)
        return;
    forgetPassword(id);
    disconnectPlace(id);
    m_places.removeAt(at);
    store();
}

void NetworkDrives::forgetPassword(const QString &id) {
    const QVariantMap place = this->place(id);
    const QString tool = QStandardPaths::findExecutable("secret-tool");
    if (place.isEmpty() || tool.isEmpty())
        return;
    // As gvfs keeps it.
    QStringList arguments{"clear", "protocol", place.value("protocol").toString(), "server",
                          place.contains("sshHost") ? place.value("sshHost").toString() : place.value("host").toString()};
    if (place.contains("user"))
        arguments << "user" << place.value("user").toString();
    if (place.contains("port"))
        arguments << "port" << QString::number(place.value("port").toInt());
    QProcess::startDetached(tool, arguments);
}

QString NetworkDrives::uriOf(const QVariantMap &place) {
    const QString alias = place.value("sshHost").toString();
    QString host = alias.isEmpty() ? place.value("host").toString() : alias;
    if (host.contains(':') && !host.startsWith('['))
        host = "[" + host + "]";
    const QString user = alias.isEmpty() ? place.value("user").toString() : QString();
    const int port = alias.isEmpty() ? place.value("port").toInt() : 0;
    return place.value("protocol").toString() + "://" + (user.isEmpty() ? QString() : QString::fromLatin1(QUrl::toPercentEncoding(user)) + "@") + host
           + (port > 0 ? ":" + QString::number(port) : QString()) + "/";
}

// ---------- In This PC ----------

QString NetworkDrives::entryOf(const QVariantMap &place, const QStringList &entries) const {
    const QString alias = place.value("sshHost").toString();
    const QString host = alias.isEmpty() ? place.value("host").toString() : alias;
    for (const QString &entry : entries) {
        if (entry.section(':', 0, 0) != place.value("protocol").toString())
            continue;
        QHash<QString, QString> keys;
        for (const QString &pair : entry.section(':', 1).split(',', Qt::SkipEmptyParts))
            keys.insert(pair.section('=', 0, 0), QUrl::fromPercentEncoding(pair.section('=', 1).toUtf8()));
        const int port = place.value("port").toInt(), usual = place.value("protocol") == "sftp" ? 22 : place.value("protocol") == "ftpis" ? 990 : 21;
        const int has = keys.value("port").toInt();
        if (keys.value("host").compare(host, Qt::CaseInsensitive) == 0 && keys.value("user") == place.value("user").toString()
            && (has ? has : usual) == (port ? port : usual))
            return entry;
    }
    return {};
}

QVariantList NetworkDrives::merge(const QVariantList &network) const {
    QVariantList rest = network, out;
    QStringList entries;
    for (const QVariant &item : network)
        entries << item.toMap().value("id").toString();
    for (const QVariantMap &place : m_places) {
        const QString entry = entryOf(place, entries);
        const QString server = place.contains("sshHost") ? place.value("sshHost").toString()
            : (place.contains("user") ? place.value("user").toString() + "@" : QString()) + place.value("host").toString();
        const QString about = protocolName(place.value("protocol").toString()) + QString::fromUtf8(" · ") + server;
        const QString root = entry.isEmpty() ? QString() : Remote::root() + "/" + entry;
        // Where it opens: the folder asked for, else the user's own there.
        const QString home = place.value("home").toString(), folder = place.value("folder").toString();
        QString path = root;
        if (!root.isEmpty())
            path = QDir::cleanPath(root + "/" + (folder.startsWith('/') ? folder : home + "/" + (folder.startsWith("~") ? folder.mid(1) : folder)));
        QVariantMap item{{"id", "place:" + place.value("id").toString()}, {"place", place.value("id")}, {"kind", "network"},
                         {"name", place.value("name")}, {"title", place.value("name")}, {"mount", root}, {"root", root}, {"path", path},
                         {"mounted", !root.isEmpty()}, {"locked", false}, {"removable", false}, {"device", uriOf(place)},
                         {"host", server}, {"fstype", place.value("protocol")}, {"hasUsage", false}, {"nearlyFull", false}, {"usedFraction", 0},
                         {"sizeText", QString()}, {"size", -1}, {"used", -1}, {"free", -1}, {"usedText", QString()}, {"freeText", QString()},
                         {"about", root.isEmpty() ? tr("Not connected") + QString::fromUtf8(" · ") + about : about}};
        out << item;
        if (!entry.isEmpty())
            rest.removeIf([&](const QVariant &other) { return other.toMap().value("id").toString() == entry; });
    }
    return out + rest;
}

// ---------- Connecting ----------

void NetworkDrives::connectPlace(const QString &id, const QString &password) {
    if (!m_connecting.isEmpty())
        return;
    const QVariantMap place = this->place(id);
    if (place.isEmpty())
        return;
    if (const QString why = missing(); !why.isEmpty()) {
        emit failed(id, why);
        return;
    }
    m_connecting = id;
    m_password = password;
    m_given = false;
    emit connectingChanged();

    m_cancel = g_cancellable_new();
    m_operation = g_mount_operation_new();
    if (place.contains("user"))
        g_mount_operation_set_username(m_operation, place.value("user").toString().toUtf8().constData());
    g_signal_connect(m_operation, "ask-password",
                     G_CALLBACK(+[](GMountOperation *operation, char *message, char *user, char *, GAskPasswordFlags flags, gpointer data) {
                         // Or GLib answers for whoever takes longer than a moment: no.
                         g_signal_stop_emission_by_name(operation, "ask-password");
                         auto *self = static_cast<NetworkDrives *>(data);
                         const QVariantMap place = self->place(self->m_connecting);
                         const bool wantsUser = flags & G_ASK_PASSWORD_NEED_USERNAME;
                         const QString name = place.contains("user") ? place.value("user").toString() : QString::fromUtf8(user ? user : "");
                         // FTP with nobody named: as a guest.
                         if (!self->m_given && self->m_password.isEmpty() && place.value("protocol") != "sftp" && !place.contains("user")
                             && (flags & G_ASK_PASSWORD_ANONYMOUS_SUPPORTED)) {
                             self->m_given = true;
                             g_mount_operation_set_anonymous(operation, TRUE);
                             g_mount_operation_reply(operation, G_MOUNT_OPERATION_HANDLED);
                             return;
                         }
                         if (!self->m_given && !self->m_password.isEmpty()) {
                             self->answerPassword(name, self->m_password, place.value("remember").toBool());
                             return;
                         }
                         emit self->passwordWanted(self->m_connecting, QString::fromUtf8(message ? message : "").section('\n', -1), name, wantsUser, self->m_given);
                     }), this);
    g_signal_connect(m_operation, "ask-question",
                     G_CALLBACK(+[](GMountOperation *operation, char *message, GStrv choices, gpointer data) {
                         g_signal_stop_emission_by_name(operation, "ask-question");
                         auto *self = static_cast<NetworkDrives *>(data);
                         QStringList all;
                         for (; choices && *choices; ++choices)
                             all << QString::fromUtf8(*choices);
                         emit self->questionAsked(self->m_connecting, QString::fromUtf8(message ? message : ""), all);
                     }), this);

    GFile *file = g_file_new_for_uri(uriOf(place).toUtf8().constData());
    auto *started = new Started{this, id, {}};
    g_file_mount_enclosing_volume(file, G_MOUNT_MOUNT_NONE, m_operation, m_cancel,
                                  [](GObject *source, GAsyncResult *result, gpointer data) {
                                      std::unique_ptr<Started> started(static_cast<Started *>(data));
                                      GError *error = nullptr;
                                      const bool ok = g_file_mount_enclosing_volume_finish(G_FILE(source), result, &error)
                                                      || g_error_matches(error, G_IO_ERROR, G_IO_ERROR_ALREADY_MOUNTED);
                                      const bool quiet = g_error_matches(error, G_IO_ERROR, G_IO_ERROR_FAILED_HANDLED)
                                                         || g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED);
                                      const QString message = ok || !error ? QString() : QString::fromUtf8(error->message);
                                      g_clear_error(&error);
                                      if (started->drives)
                                          started->drives->done(started->id, ok ? QString() : message.isEmpty() ? tr("It couldn't be connected.") : message, quiet);
                                  }, started);
    g_object_unref(file);
}

void NetworkDrives::done(const QString &id, const QString &error, bool quiet) {
    if (m_operation) {
        g_signal_handlers_disconnect_by_data(m_operation, this);
        g_clear_object(&m_operation);
    }
    g_clear_object(&m_cancel);
    m_password.fill('x');
    m_password.clear();
    m_connecting.clear();
    emit connectingChanged();
    if (!error.isEmpty()) {
        emit failed(id, quiet ? QString() : error);
        return;
    }
    // Where its folder is, and the user's own in it.
    const int at = indexOf(id);
    if (at < 0)
        return;
    GFile *file = g_file_new_for_uri(uriOf(m_places.at(at)).toUtf8().constData());
    GMount *mount = g_file_find_enclosing_mount(file, nullptr, nullptr);
    GFile *root = mount ? g_mount_get_root(mount) : nullptr;
    GFile *home = mount ? g_mount_get_default_location(mount) : nullptr;
    char *rootPath = root ? g_file_get_path(root) : nullptr;
    char *homePath = home ? g_file_get_path(home) : nullptr;
    const QString in = QFile::decodeName(rootPath), opens = QFile::decodeName(homePath);
    g_free(rootPath);
    g_free(homePath);
    for (gpointer object : {gpointer(file), gpointer(mount), gpointer(root), gpointer(home)})
        if (object)
            g_object_unref(object);
    if (in.isEmpty()) {
        emit failed(id, tr("It is connected, but its files can't be reached: gvfs's folder isn't there (is fuse3 installed?)."));
        return;
    }
    const QString own = opens.startsWith(in) ? opens.mid(in.size()) : QString();
    if (m_places.at(at).value("home").toString() != own) {
        load();
        if (const int now = indexOf(id); now >= 0) {
            m_places[now]["home"] = own;
            store();
        }
    }
    const QString entry = QFileInfo(in).fileName();
    for (const QVariant &item : merge({QVariantMap{{"id", entry}}}))
        if (item.toMap().value("place") == id && item.toMap().value("mounted").toBool()) {
            emit changed();
            emit connected(id, item.toMap().value("path").toString());
            return;
        }
    emit changed();
    emit connected(id, opens.isEmpty() ? in : opens);
}

void NetworkDrives::cancel() {
    if (m_operation && !m_connecting.isEmpty())
        g_mount_operation_reply(m_operation, G_MOUNT_OPERATION_ABORTED);
    if (m_cancel)
        g_cancellable_cancel(m_cancel);
}

void NetworkDrives::answerPassword(const QString &user, const QString &password, bool remember) {
    if (!m_operation)
        return;
    m_given = true;
    if (!user.isEmpty())
        g_mount_operation_set_username(m_operation, user.toUtf8().constData());
    g_mount_operation_set_anonymous(m_operation, FALSE);
    g_mount_operation_set_password(m_operation, password.toUtf8().constData());
    g_mount_operation_set_password_save(m_operation, remember ? G_PASSWORD_SAVE_PERMANENTLY : G_PASSWORD_SAVE_NEVER);
    g_mount_operation_reply(m_operation, G_MOUNT_OPERATION_HANDLED);
}

void NetworkDrives::answerQuestion(int choice) {
    if (!m_operation)
        return;
    g_mount_operation_set_choice(m_operation, choice);
    g_mount_operation_reply(m_operation, choice < 0 ? G_MOUNT_OPERATION_ABORTED : G_MOUNT_OPERATION_HANDLED);
}

void NetworkDrives::disconnectPlace(const QString &id) {
    const QVariantMap place = this->place(id);
    if (place.isEmpty())
        return;
    GFile *file = g_file_new_for_uri(uriOf(place).toUtf8().constData());
    GMount *mount = g_file_find_enclosing_mount(file, nullptr, nullptr);
    g_object_unref(file);
    if (!mount)
        return;
    GFile *root = g_mount_get_root(mount);
    char *path = g_file_get_path(root);
    const QString in = QFile::decodeName(path);
    g_free(path);
    g_object_unref(root);
    auto *started = new Started{this, id, {}};
    started->then = [guard = QPointer<NetworkDrives>(this), id, in](GObject *source, GAsyncResult *result) {
        GError *error = nullptr;
        const bool ok = g_mount_unmount_with_operation_finish(G_MOUNT(source), result, &error);
        const QString message = error ? QString::fromUtf8(error->message) : QString();
        g_clear_error(&error);
        if (!guard)
            return;
        emit guard->changed();
        if (ok)
            emit guard->disconnected(id, in);
        else
            emit guard->failed(id, message);
    };
    g_mount_unmount_with_operation(mount, G_MOUNT_UNMOUNT_NONE, nullptr, nullptr,
                                   [](GObject *source, GAsyncResult *result, gpointer data) {
                                       std::unique_ptr<Started> started(static_cast<Started *>(data));
                                       started->then(source, result);
                                   }, started);
    g_object_unref(mount);
}

// ---------- SSH hosts ----------

QVariantList NetworkDrives::sshHosts() const { return parseSshConfig(QDir::homePath() + "/.ssh/config"); }

QVariantList NetworkDrives::parseSshConfig(const QString &path, int depth) {
    QVariantList out;
    QFile file(path);
    if (depth > 8 || !file.open(QIODevice::ReadOnly))
        return out;
    // Those of the Host line it is at: what follows is about them.
    QList<int> at;
    static const QRegularExpression line(R"(^\s*([A-Za-z]+)(?:\s*=\s*|\s+)(.+?)\s*$)");
    for (const QByteArray &raw : file.readAll().split('\n')) {
        const auto match = line.match(QString::fromUtf8(raw));
        if (!match.hasMatch())
            continue;
        const QString key = match.captured(1).toLower();
        QString value = match.captured(2);
        if (key == "host") {
            at.clear();
            for (QString name : value.split(QRegularExpression("\\s+"), Qt::SkipEmptyParts)) {
                name.remove('"');
                // A pattern isn't a host.
                if (name.isEmpty() || name.contains(QRegularExpression("[*?!]")) || name.startsWith('-'))
                    continue;
                at << int(out.size());
                out << QVariantMap{{"name", name}};
            }
        } else if (key == "match") {
            at.clear();
        } else if (key == "include") {
            for (QString pattern : value.split(QRegularExpression("\\s+"), Qt::SkipEmptyParts)) {
                pattern.remove('"');
                if (pattern.startsWith("~/"))
                    pattern = QDir::homePath() + pattern.mid(1);
                else if (!pattern.startsWith('/'))
                    pattern = QDir::homePath() + "/.ssh/" + pattern;
                const QFileInfo info(pattern);
                for (const QFileInfo &one : QDir(info.absolutePath()).entryInfoList({info.fileName()}, QDir::Files | QDir::Hidden, QDir::Name))
                    out += parseSshConfig(one.absoluteFilePath(), depth + 1);
            }
        } else if (key == "hostname" || key == "user" || key == "port") {
            value.remove('"');
            for (const int i : std::as_const(at)) {
                QVariantMap host = out.at(i).toMap();
                if (!host.contains(key)) // the first one said counts, as for ssh
                    host[key] = value;
                out[i] = host;
            }
        }
    }
    if (depth == 0)
        for (QVariant &item : out) {
            QVariantMap host = item.toMap();
            const QString user = host.value("user").toString(), port = host.value("port").toString();
            host["detail"] = (user.isEmpty() ? QString() : user + "@") + host.value("hostname", host.value("name")).toString()
                             + (port.isEmpty() || port == "22" ? QString() : ":" + port);
            item = host;
        }
    return out;
}
