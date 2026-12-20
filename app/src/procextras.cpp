#include "procextras.h"

#include <QCoreApplication>
#include <QRegularExpression>
#include <QStringList>
#include <algorithm>

namespace ProcExtras {

static bool loopback(const QByteArray &address) {
    return address.startsWith("127.") || address.startsWith("[::1]") || address.startsWith("[::ffff:127.")
        || address.startsWith("::1:") || address.startsWith("::ffff:127.");
}

static quint64 counter(const QByteArray &line, const QByteArray &name) {
    const qsizetype at = line.indexOf(" " + name + ":");
    if (at < 0)
        return 0;
    const qsizetype from = at + name.size() + 2;
    qsizetype to = from;
    while (to < line.size() && line.at(to) >= '0' && line.at(to) <= '9')
        ++to;
    return line.mid(from, to - from).toULongLong();
}

QList<Socket> parseSs(const QByteArray &output) {
    static const QRegularExpression owner("pid=(\\d+)");
    QList<Socket> out;
    for (const QByteArray &raw : output.split('\n')) {
        const QByteArray line = raw.simplified();
        // Recv-Q Send-Q Local Peer [users:((…))] details…
        const QList<QByteArray> words = line.split(' ');
        if (words.size() < 5)
            continue;
        const qsizetype users = line.indexOf("users:((");
        if (users < 0)
            continue;  // somebody else's
        const auto match = owner.match(QString::fromLatin1(line.mid(users, line.indexOf("))", users) - users)));
        if (!match.hasMatch() || loopback(words.at(2)) || loopback(words.at(3)))
            continue;
        Socket s;
        s.pid = match.captured(1).toInt();
        s.key = words.at(2) + ' ' + words.at(3);
        s.sent = counter(line, "bytes_sent");
        s.received = counter(line, "bytes_received");
        out.append(s);
    }
    return out;
}

QList<GpuUse> parsePmon(const QByteArray &text) {
    QList<GpuUse> out;
    QHash<QString, int> at;  // column -> index
    for (const QByteArray &raw : text.split('\n')) {
        const QByteArray line = raw.trimmed();
        if (line.startsWith('#')) {
            const QList<QByteArray> words = line.mid(1).simplified().split(' ');
            if (words.contains("pid")) {
                at.clear();
                for (int i = 0; i < words.size(); ++i)
                    at.insert(QString::fromLatin1(words.at(i)), i);
            }
            continue;
        }
        const QList<QByteArray> words = line.simplified().split(' ');
        if (at.isEmpty() || !at.contains("pid") || words.size() <= at.value("pid"))
            continue;
        const auto value = [&](const char *name) {
            const int i = at.value(name, -1);
            return i >= 0 && i < words.size() ? words.at(i).toDouble() : 0.0;  // "-" is 0
        };
        GpuUse u;
        u.gpu = int(value("gpu"));
        u.pid = int(value("pid"));
        if (u.pid <= 0)
            continue;
        const double sm = value("sm"), enc = value("enc"), dec = value("dec"), jpg = value("jpg"), ofa = value("ofa");
        u.percent = std::max({sm, enc, dec, jpg, ofa});
        const QByteArray type = at.contains("type") && at.value("type") < words.size() ? words.at(at.value("type")) : QByteArray();
        u.engine = enc > sm && enc >= dec ? QStringLiteral("Video Encode")
                 : dec > sm ? QStringLiteral("Video Decode")
                 : type == "C" ? QStringLiteral("Compute") : QStringLiteral("3D");
        u.memoryMb = value("fb");
        out.append(u);
    }
    return out;
}

DrmClient parseFdinfo(const QByteArray &text) {
    DrmClient c;
    QString client;
    for (const QByteArray &raw : text.split('\n')) {
        const qsizetype colon = raw.indexOf(':');
        if (colon < 0 || !raw.startsWith("drm-"))
            continue;
        const QByteArray key = raw.left(colon), value = raw.mid(colon + 1).trimmed();
        if (key == "drm-client-id") {
            client = QString::fromLatin1(value);
        } else if (key == "drm-pdev") {
            c.pdev = QString::fromLatin1(value);
        } else if (key.startsWith("drm-engine-") && !key.startsWith("drm-engine-capacity-")) {
            c.engines.insert(QString::fromLatin1(key.mid(11)), value.split(' ').value(0).toULongLong());
        } else if (key == "drm-total-vram0" || key == "drm-memory-vram" || key == "drm-total-local0") {
            // "123456 KiB"
            const QList<QByteArray> parts = value.split(' ');
            quint64 bytes = parts.value(0).toULongLong();
            const QByteArray unit = parts.value(1);
            bytes *= unit == "KiB" ? 1024ULL : unit == "MiB" ? 1024ULL * 1024 : unit == "GiB" ? 1024ULL * 1024 * 1024 : 1;
            c.memory = std::max(c.memory, bytes);
        }
    }
    if (!client.isEmpty())
        c.id = c.pdev + "/" + client;
    return c;
}

QHash<QString, QString> parseOwners(const QByteArray &output) {
    QHash<QString, QString> out;
    for (const QByteArray &raw : output.split('\n')) {
        const QString line = QString::fromUtf8(raw);
        const qsizetype at = line.lastIndexOf(" is owned by ");
        if (at <= 0)
            continue;
        out.insert(line.left(at), line.mid(at + 13).section(' ', 0, 0));
    }
    return out;
}

QHash<QString, QString> parseRepositories(const QByteArray &output) {
    QHash<QString, QString> out;
    for (const QByteArray &raw : output.split('\n')) {
        // "extra foot 1.28.0-2 [installed]"
        if (!raw.contains("[installed"))
            continue;
        const QList<QByteArray> words = raw.split(' ');
        if (words.size() >= 2)
            out.insert(QString::fromUtf8(words.at(1)), QString::fromUtf8(words.at(0)));
    }
    return out;
}

QHash<QString, QString> parseDescriptions(const QByteArray &output) {
    QHash<QString, QString> out;
    QString name;
    for (const QByteArray &raw : output.split('\n')) {
        const QString line = QString::fromUtf8(raw);
        const qsizetype colon = line.indexOf(':');
        if (colon < 0)
            continue;
        const QString key = line.left(colon).trimmed(), value = line.mid(colon + 1).trimmed();
        if (key == "Name")
            name = value;
        else if (key == "Description" && !name.isEmpty())
            out.insert(name, value);
    }
    return out;
}

QString publisher(const QString &repository) {
    if (repository.isEmpty())
        return QCoreApplication::translate("Processes", "AUR or local");
    if (repository == "core" || repository == "extra" || repository == "multilib" || repository.startsWith("core-")
        || repository.startsWith("extra-") || repository.startsWith("multilib-"))
        return QStringLiteral("Arch Linux");
    if (repository.startsWith("omarchy"))
        return QStringLiteral("Omarchy");
    return repository;
}

}
