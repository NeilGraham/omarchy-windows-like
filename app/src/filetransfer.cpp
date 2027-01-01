#include "filetransfer.h"

#include <QEvent>
#include <QFileInfo>
#include <QGuiApplication>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickWindow>
#include <cmath>

FileTransfer::FileTransfer(Explorer *explorer, FileActions *actions, QQmlEngine *engine, QObject *parent)
    : QObject(parent), m_explorer(explorer), m_actions(actions), m_engine(engine) {
    m_details = explorer->setting("transfer/details", false).toBool();
    // Nothing for what is over at once.
    m_soon.setSingleShot(true);
    m_soon.setInterval(500);
    connect(&m_soon, &QTimer::timeout, this, &FileTransfer::show);
    connect(explorer, &Explorer::jobChanged, this, &FileTransfer::sample);
    // The next in line starts right after: the window stays for it.
    auto over = [this] {
        QTimer::singleShot(0, this, [this] {
            if (!job())
                hide();
        });
    };
    connect(explorer, &Explorer::jobFinished, this, over);
    // An archive being made or opened, too.
    if (actions) {
        connect(actions, &FileActions::jobChanged, this, &FileTransfer::sample);
        connect(actions, &FileActions::finished, this, over);
    }
}

std::shared_ptr<Explorer::Job> FileTransfer::job() const {
    if (auto job = m_explorer->job())
        return job;
    return m_actions ? m_actions->job() : nullptr;
}

double FileTransfer::part() const {
    if (m_explorer->job())
        return m_explorer->jobProgress();
    const auto job = this->job();
    if (!job || job->total <= 0)
        return -1;
    return std::clamp(double(job->done) / double(job->total), 0.0, 1.0);
}

bool FileTransfer::paused() const {
    const auto job = this->job();
    return job && job->paused;
}

void FileTransfer::togglePause() {
    if (m_explorer->job()) {
        m_explorer->setPaused(!m_explorer->paused());
    } else if (const auto job = this->job()) {
        job->paused = !job->paused;
        emit changed();
    }
}

void FileTransfer::cancel() {
    if (m_explorer->job())
        m_explorer->cancelCurrent();
    else if (const auto job = this->job())
        job->cancel = true;
}

void FileTransfer::cancelAll() {
    m_explorer->cancel();
    if (const auto job = m_actions ? m_actions->job() : nullptr)
        job->cancel = true;
}

FileTransfer::~FileTransfer() { delete m_window; }

void FileTransfer::setOver(QWindow *window) {
    m_over = window;
    if (window)
        window->installEventFilter(this);
}

// ---------- What it says ----------

double FileTransfer::progress() const { return std::max(0.0, part()); }

// 100% is for when it is.
int FileTransfer::percent() const { return int(std::floor(progress() * 100)); }

bool FileTransfer::counting() const { return part() < 0; }

QString FileTransfer::name() const {
    const auto job = this->job();
    if (!job)
        return {};
    QMutexLocker lock(&job->mutex);
    return job->current;
}

QString FileTransfer::speedText() const {
    const auto job = this->job();
    const double speed = paused() ? 0 : std::max(0.0, m_speed);
    if (job && job->kind == Explorer::Job::Delete)
        return tr("Speed: %1 items/s").arg(qRound64(speed));
    return tr("Speed: %1/s").arg(m_explorer->formatSize(qint64(speed)));
}

namespace {
// (Not %n, whose "(s)" only a translation takes away.)
QString seconds_(qint64 n) { return n == 1 ? FileTransfer::tr("1 second") : FileTransfer::tr("%1 seconds").arg(n); }
QString minutes_(qint64 n) { return n == 1 ? FileTransfer::tr("1 minute") : FileTransfer::tr("%1 minutes").arg(n); }
QString hours_(qint64 n) { return n == 1 ? FileTransfer::tr("1 hour") : FileTransfer::tr("%1 hours").arg(n); }
} // namespace

QString FileTransfer::about(double seconds) {
    const qint64 s = std::max<qint64>(5, qint64(std::ceil(seconds / 5)) * 5);
    if (s < 60)
        return tr("About %1").arg(seconds_(s));
    if (s < 600)
        return s % 60 ? tr("About %1 and %2").arg(minutes_(s / 60), seconds_(s % 60)) : tr("About %1").arg(minutes_(s / 60));
    const qint64 minutes = (s + 30) / 60;
    if (minutes < 60)
        return tr("About %1").arg(minutes_(minutes));
    return minutes % 60 ? tr("About %1 and %2").arg(hours_(minutes / 60), minutes_(minutes % 60)) : tr("About %1").arg(hours_(minutes / 60));
}

QString FileTransfer::timeText() const {
    const auto job = this->job();
    // A guess after a moment only: the first seconds say little.
    if (!job || counting() || m_running < 2000 || m_speed <= 0)
        return tr("Calculating...");
    return about(double(job->total - job->done) / m_speed);
}

QString FileTransfer::itemsText() const {
    const auto job = this->job();
    if (!job || counting())
        return tr("Calculating...");
    // What is in an archive isn't known before it is out.
    if (job->kind == Explorer::Job::Extract)
        return m_explorer->formatSize(std::max<qint64>(0, job->total - job->done));
    if (job->kind == Explorer::Job::Compress)
        return tr("%1 (%2)").arg(QLocale().toString(qRound64(double(job->items) * (1 - progress()))), m_explorer->formatSize(std::max<qint64>(0, job->total - job->done)));
    const QString items = QLocale().toString(std::max<qint64>(0, job->items - job->itemsDone));
    if (job->kind == Explorer::Job::Delete)
        return items;
    return tr("%1 (%2)").arg(items, m_explorer->formatSize(std::max<qint64>(0, job->total - job->done)));
}

QString FileTransfer::heading(const QString &linkColor) const {
    const auto job = this->job();
    if (!job)
        return {};
    auto link = [&](const QString &path) {
        QString name = m_explorer->nameOf(path);
        if (name.isEmpty())
            name = path;
        // Both have to fit on the line.
        if (name.size() > 22)
            name = name.left(12) + QChar(0x2026) + name.right(9);
        return QString("<a href=\"%1\" style=\"text-decoration:none; color:%2\">%3</a>")
            .arg(QString::fromLatin1(path.toUtf8().toPercentEncoding("/")), linkColor, name.toHtmlEscaped());
    };
    // Where from, when that is one place.
    QString from = QFileInfo(job->sources.value(0)).absolutePath();
    for (const QString &source : std::as_const(job->sources))
        if (QFileInfo(source).absolutePath() != from)
            from.clear();
    const qint64 n = job->items > 0 ? job->items.load() : job->sources.size();
    const QString what = n == 1 ? tr("1 item") : tr("%1 items").arg(QLocale().toString(n));
    const QString to = link(job->folder), origin = link(from);
    if (job->kind == Explorer::Job::Extract)
        return tr("Extracting to %1").arg(to);
    if (job->kind == Explorer::Job::Compress)
        return tr("Compressing %1 in %2").arg(what, to);
    if (job->kind == Explorer::Job::Delete)
        return from.isEmpty() ? tr("Deleting %1").arg(what) : tr("Deleting %1 from %2").arg(what, origin);
    if (job->kind == Explorer::Job::Move)
        return from.isEmpty() ? tr("Moving %1 to %2").arg(what, to) : tr("Moving %1 from %2 to %3").arg(what, origin, to);
    return from.isEmpty() ? tr("Copying %1 to %2").arg(what, to) : tr("Copying %1 from %2 to %3").arg(what, origin, to);
}

// ---------- The graph ----------

// The fastest it has been is half way up, as in Windows' own.
double FileTransfer::level() const { return m_peak > 0 && m_speed > 0 ? m_speed / m_peak / 2 : 0; }

QVariantList FileTransfer::graph() const {
    QVariantList out;
    for (const Point &p : m_points)
        out << QVariantMap{{"x", p.at}, {"y", m_peak > 0 ? p.speed / m_peak / 2 : 0}};
    return out;
}

// With every jobChanged: a few times a second while a job runs.
void FileTransfer::sample() {
    const auto job = this->job();
    if (!job) {
        m_soon.stop();
        return;
    }
    if (m_job.lock() != job) {
        m_job = job;
        m_points.clear();
        m_speed = -1;
        m_peak = 0;
        m_running = 0;
        m_last = 0;
        m_clock.start();
        if (!m_window || !m_window->isVisible())
            m_soon.start();
    }
    const qint64 ms = m_clock.elapsed();
    if (job->paused || job->total < 0) {
        m_clock.restart();
        m_last = job->done;
    } else if (ms >= 100) {
        const qint64 done = job->done;
        const double now = double(done - m_last) * 1000 / double(ms);
        // Smoothed over about a second.
        const double share = std::min(1.0, double(ms) / 900);
        m_speed = m_speed < 0 ? now : m_speed + (now - m_speed) * share;
        m_peak = std::max(m_peak, m_speed);
        m_last = done;
        m_running += ms;
        m_clock.restart();
        // One for each pixel or so of the way.
        const double at = progress();
        if (m_points.isEmpty() || at - m_points.last().at >= 0.0025)
            m_points << Point{at, m_speed};
        else
            m_points.last().speed = m_speed;
    }
    emit changed();
}

// ---------- The window ----------

void FileTransfer::setDetails(bool details) {
    if (details == m_details)
        return;
    m_details = details;
    m_explorer->setSetting("transfer/details", details);
    emit detailsChanged();
}

void FileTransfer::show() {
    if (!job() || !m_engine)
        return;
    if (!m_window) {
        auto *context = new QQmlContext(m_engine->rootContext(), this);
        context->setContextProperty("transfer", this);
        QQmlComponent component(m_engine, QUrl("qrc:/FeTransfer.qml"));
        QObject *made = component.create(context);
        m_window = qobject_cast<QQuickWindow *>(made);
        if (!m_window) {
            qWarning("the transfer window couldn't be made: %s", qPrintable(component.errorString()));
            delete made;
            return;
        }
        context->setParent(m_window);
    }
    // Over the window it was asked from, which Hyprland then centres it on.
    m_window->setTransientParent(m_over && m_over->isVisible() ? m_over.data() : nullptr);
    // File Explorer's on the taskbar, the desktop's too. (Read by Qt as the
    // window's surface is made.)
    const QString app = QGuiApplication::desktopFileName();
    QGuiApplication::setDesktopFileName("windows-like-file-explorer");
    m_window->show();
    QGuiApplication::setDesktopFileName(app);
}

void FileTransfer::hide() {
    m_soon.stop();
    if (!m_window)
        return;
    // Made anew for the next one: another place, another surface.
    // (Gone at once: asked to close as the program quits, it would refuse.)
    m_window->hide();
    delete m_window;
    // The File Explorer window was closed while it went on.
    if (m_alone) {
        m_alone = false;
        emit finishedAlone();
    }
}

bool FileTransfer::eventFilter(QObject *watched, QEvent *event) {
    // The File Explorer window is closed with files under way: they go on, and
    // this is what keeps the program running until they are there.
    if (watched == m_over && event->type() == QEvent::Close && job()) {
        if (!m_window || !m_window->isVisible())
            show();
        if (m_window)
            m_window->setTransientParent(nullptr);
        m_alone = m_window != nullptr;
        m_over = nullptr;
    }
    return QObject::eventFilter(watched, event);
}
