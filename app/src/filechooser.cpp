#include "filechooser.h"

#include <QDBusConnection>
#include <QDBusMetaType>
#include <QDir>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickWindow>

#include "drives.h"
#include "explorer.h"
#include "foldermodel.h"
#include "remote.h"
#include <QFileInfo>
#include <QSettings>
#include <QStandardPaths>
#include <QUrl>

// ---------- The portal's types on the bus ----------

QDBusArgument &operator<<(QDBusArgument &argument, const PortalFilterRule &rule) {
    argument.beginStructure();
    argument << rule.type << rule.pattern;
    argument.endStructure();
    return argument;
}
const QDBusArgument &operator>>(const QDBusArgument &argument, PortalFilterRule &rule) {
    argument.beginStructure();
    argument >> rule.type >> rule.pattern;
    argument.endStructure();
    return argument;
}
QDBusArgument &operator<<(QDBusArgument &argument, const PortalFilter &filter) {
    argument.beginStructure();
    argument << filter.name << filter.rules;
    argument.endStructure();
    return argument;
}
const QDBusArgument &operator>>(const QDBusArgument &argument, PortalFilter &filter) {
    argument.beginStructure();
    argument >> filter.name >> filter.rules;
    argument.endStructure();
    return argument;
}
QDBusArgument &operator<<(QDBusArgument &argument, const PortalPair &pair) {
    argument.beginStructure();
    argument << pair.id << pair.value;
    argument.endStructure();
    return argument;
}
const QDBusArgument &operator>>(const QDBusArgument &argument, PortalPair &pair) {
    argument.beginStructure();
    argument >> pair.id >> pair.value;
    argument.endStructure();
    return argument;
}
QDBusArgument &operator<<(QDBusArgument &argument, const PortalChoice &choice) {
    argument.beginStructure();
    argument << choice.id << choice.label << choice.options << choice.selected;
    argument.endStructure();
    return argument;
}
const QDBusArgument &operator>>(const QDBusArgument &argument, PortalChoice &choice) {
    argument.beginStructure();
    argument >> choice.id >> choice.label >> choice.options >> choice.selected;
    argument.endStructure();
    return argument;
}

namespace {

QVariantMap filterMap(const PortalFilter &filter) {
    QStringList patterns, mimes;
    for (const PortalFilterRule &rule : filter.rules)
        (rule.type == 1 ? mimes : patterns) << rule.pattern;
    return {{"name", filter.name}, {"patterns", patterns}, {"mimes", mimes}};
}

PortalFilter filterFrom(const QVariantMap &map) {
    PortalFilter filter;
    filter.name = map.value("name").toString();
    for (const QString &pattern : map.value("patterns").toStringList())
        filter.rules << PortalFilterRule{0, pattern};
    for (const QString &mime : map.value("mimes").toStringList())
        filter.rules << PortalFilterRule{1, mime};
    return filter;
}

bool sameFilter(const QVariantMap &a, const QVariantMap &b) {
    return a.value("name") == b.value("name") && a.value("patterns") == b.value("patterns") && a.value("mimes") == b.value("mimes");
}

}

// ---------- ChooserRequest ----------

ChooserRequest::ChooserRequest(const QString &appId, const QVariantMap &options, QObject *parent)
    : QObject(parent), m_appId(appId), m_options(options), m_startFolder(startFolderFor(appId, options)) {}

QString ChooserRequest::settingsFile() {
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + "/omarchy-windows-like/file-chooser.ini";
}

QString ChooserRequest::rememberedFolder(const QString &appId) {
    QSettings settings(settingsFile(), QSettings::IniFormat);
    return settings.value("folders/" + QString(appId.isEmpty() ? "-" : appId).replace('/', '_')).toString();
}

void ChooserRequest::rememberFolder(const QString &appId, const QString &folder) {
    if (folder.isEmpty())
        return;
    QSettings settings(settingsFile(), QSettings::IniFormat);
    settings.setValue("folders/" + QString(appId.isEmpty() ? "-" : appId).replace('/', '_'), folder);
}

QString ChooserRequest::startFolderFor(const QString &appId, const QVariantMap &options) {
    const QString folder = options.value("currentFolder").toString();
    const auto isDir = [](const QString &path) {
        if (!Remote::is(path))
            return QFileInfo(path).isDir();
        const Remote::Hurry hurry;
        Remote::Item item;
        return Remote::find(path, &item, true) == Remote::Found::There && item.dir;
    };
    if (!folder.isEmpty() && isDir(folder))
        return QDir::cleanPath(folder);
    const QString file = options.value("currentFile").toString();
    if (!file.isEmpty() && isDir(QFileInfo(file).absolutePath()))
        return QFileInfo(file).absolutePath();
    const QString remembered = rememberedFolder(appId);
    if (!remembered.isEmpty() && isDir(remembered))
        return remembered;
    if (options.value("mode").toString() != "open") {
        const QString downloads = QStandardPaths::writableLocation(QStandardPaths::DownloadLocation);
        if (!downloads.isEmpty() && QFileInfo(downloads).isDir())
            return downloads;
    }
    return QDir::homePath();
}

void ChooserRequest::accept(const QStringList &paths, int filter, const QVariantMap &choices) {
    if (m_done)
        return;
    m_done = true;
    m_paths = paths;
    if (!paths.isEmpty()) {
        const QFileInfo first(paths.first());
        rememberFolder(m_appId, m_options.value("directory").toBool() || m_options.value("mode") == "saveFiles"
                                    ? (first.isDir() ? first.absoluteFilePath() : first.absolutePath())
                                    : first.absolutePath());
    }
    emit finished(0, FileChooserService::results(paths, m_options, filter, choices));
}

void ChooserRequest::cancel() {
    if (m_done)
        return;
    m_done = true;
    emit finished(1, {});
}

void ChooserRequest::close() {
    if (m_done)
        return;
    m_done = true;
    emit finished(2, {});
}

QObject *ChooserRequest::openWindow(QQmlEngine *engine, bool ownTools, QWindow *parent) {
    auto *context = new QQmlContext(engine->rootContext(), this);
    context->setContextProperty("folder", new FolderModel(context));
    if (ownTools) {
        context->setContextProperty("explorer", new Explorer(Explorer::defaultTools(), context));
        context->setContextProperty("drives", new Drives(Drives::defaultTools(), context));
    }
    context->setContextProperty("chooser", this);
    context->setContextProperty("startLocation", m_startFolder);
    QQmlComponent component(engine, QUrl("qrc:/FileExplorer.qml"));
    QObject *window = component.create(context);
    if (!window) {
        qWarning("the file dialog couldn't be made: %s", qPrintable(component.errorString()));
        cancel();
        return nullptr;
    }
    if (auto *quick = qobject_cast<QQuickWindow *>(window); quick && parent)
        quick->setTransientParent(parent);
    connect(this, &ChooserRequest::finished, window, [window] { window->deleteLater(); });
    return window;
}

// ---------- FileChooserService ----------

FileChooserService::FileChooserService(std::function<void(ChooserRequest *)> open, QObject *parent)
    : QObject(parent), m_opener(std::move(open)) {
    registerTypes();
    m_idle.setSingleShot(true);
    m_idle.setInterval(60000);
    connect(&m_idle, &QTimer::timeout, this, &FileChooserService::idle);
    m_idle.start();
}

void FileChooserService::registerTypes() {
    qDBusRegisterMetaType<PortalFilterRule>();
    qDBusRegisterMetaType<QList<PortalFilterRule>>();
    qDBusRegisterMetaType<PortalFilter>();
    qDBusRegisterMetaType<PortalFilters>();
    qDBusRegisterMetaType<PortalPair>();
    qDBusRegisterMetaType<PortalPairs>();
    qDBusRegisterMetaType<PortalChoice>();
    qDBusRegisterMetaType<PortalChoices>();
}

QString FileChooserService::pathFromBytes(const QByteArray &bytes) {
    QByteArray path = bytes;
    while (path.endsWith('\0'))
        path.chop(1);
    return QFile::decodeName(path);
}

QVariantMap FileChooserService::parseOptions(const QString &method, const QString &title, const QVariantMap &options) {
    registerTypes();
    QVariantMap out;
    out["mode"] = method == "SaveFile" ? "save" : method == "SaveFiles" ? "saveFiles" : "open";
    out["title"] = title;
    out["acceptLabel"] = options.value("accept_label").toString();
    out["modal"] = options.value("modal", true).toBool();
    out["multiple"] = method == "OpenFile" && options.value("multiple").toBool();
    out["directory"] = method == "OpenFile" && options.value("directory").toBool();

    QVariantList filters;
    if (options.contains("filters"))
        for (const PortalFilter &filter : qdbus_cast<PortalFilters>(options.value("filters")))
            filters << filterMap(filter);
    int current = -1;
    if (options.contains("current_filter")) {
        const QVariantMap wanted = filterMap(qdbus_cast<PortalFilter>(options.value("current_filter")));
        for (int i = 0; i < filters.size() && current < 0; ++i)
            if (sameFilter(filters[i].toMap(), wanted))
                current = i;
        // A filter not in the list is still the one to start with.
        if (current < 0 && !wanted.value("name").toString().isEmpty()) {
            filters << wanted;
            current = int(filters.size()) - 1;
        }
    }
    if (current < 0 && !filters.isEmpty())
        current = 0;
    out["filters"] = filters;
    out["currentFilter"] = current;

    QVariantList choices;
    if (options.contains("choices")) {
        for (const PortalChoice &choice : qdbus_cast<PortalChoices>(options.value("choices"))) {
            QVariantList list;
            for (const PortalPair &option : choice.options)
                list << QVariantMap{{"id", option.id}, {"label", option.value}};
            choices << QVariantMap{{"id", choice.id}, {"label", choice.label}, {"options", list}, {"selected", choice.selected}};
        }
    }
    out["choices"] = choices;

    out["currentName"] = options.value("current_name").toString();
    out["currentFolder"] = options.contains("current_folder") ? pathFromBytes(qdbus_cast<QByteArray>(options.value("current_folder"))) : QString();
    out["currentFile"] = options.contains("current_file") ? pathFromBytes(qdbus_cast<QByteArray>(options.value("current_file"))) : QString();
    QStringList files;
    if (options.contains("files"))
        for (const QByteArray &name : qdbus_cast<QByteArrayList>(options.value("files")))
            files << QFileInfo(pathFromBytes(name)).fileName();
    out["files"] = files;
    if (out["currentName"].toString().isEmpty() && !out["currentFile"].toString().isEmpty())
        out["currentName"] = QFileInfo(out["currentFile"].toString()).fileName();
    return out;
}

QVariantMap FileChooserService::results(const QStringList &paths, const QVariantMap &options, int filter, const QVariantMap &choices) {
    registerTypes();
    QStringList uris;
    for (const QString &path : paths)
        uris << QUrl::fromLocalFile(QDir::cleanPath(path)).toString(QUrl::FullyEncoded);
    QVariantMap out{{"uris", uris}};
    const QVariantList filters = options.value("filters").toList();
    if (filter >= 0 && filter < filters.size())
        out["current_filter"] = QVariant::fromValue(filterFrom(filters[filter].toMap()));
    PortalPairs picked;
    for (const QVariant &v : options.value("choices").toList()) {
        const QVariantMap choice = v.toMap();
        const QString id = choice.value("id").toString();
        picked << PortalPair{id, choices.contains(id) ? choices.value(id).toString() : choice.value("selected").toString()};
    }
    if (!picked.isEmpty())
        out["choices"] = QVariant::fromValue(picked);
    return out;
}

uint FileChooserService::OpenFile(const QDBusObjectPath &handle, const QString &appId, const QString &, const QString &title,
                                  const QVariantMap &options, QVariantMap &) {
    return start("OpenFile", handle, appId, title, options);
}

uint FileChooserService::SaveFile(const QDBusObjectPath &handle, const QString &appId, const QString &, const QString &title,
                                  const QVariantMap &options, QVariantMap &) {
    return start("SaveFile", handle, appId, title, options);
}

uint FileChooserService::SaveFiles(const QDBusObjectPath &handle, const QString &appId, const QString &, const QString &title,
                                   const QVariantMap &options, QVariantMap &) {
    return start("SaveFiles", handle, appId, title, options);
}

// The reply waits for the dialog: it is sent when the request finishes.
uint FileChooserService::start(const QString &method, const QDBusObjectPath &handle, const QString &appId, const QString &title,
                               const QVariantMap &options) {
    m_idle.stop();
    auto *request = new ChooserRequest(appId, parseOptions(method, title, options), this);
    auto *closer = new PortalRequestObject(request);
    QDBusConnection bus = connection();
    const QString path = handle.path();
    bus.registerObject(path, closer, QDBusConnection::ExportAllSlots);
    if (calledFromDBus()) {
        setDelayedReply(true);
        const QDBusMessage call = message();
        connect(request, &ChooserRequest::finished, this, [bus, call, path](uint response, const QVariantMap &results) mutable {
            bus.unregisterObject(path);
            bus.send(call.createReply(QVariantList{QVariant::fromValue(response), QVariant::fromValue(results)}));
        });
    }
    ++m_count;
    connect(request, &ChooserRequest::finished, this, [this, request] {
        request->deleteLater();
        if (--m_count == 0)
            m_idle.start();
    }, Qt::QueuedConnection);
    if (m_opener)
        m_opener(request);
    return 0;
}
