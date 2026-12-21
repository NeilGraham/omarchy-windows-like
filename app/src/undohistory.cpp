#include "undohistory.h"

#include "recyclebin.h"

#include <QFileInfo>

namespace {
bool there(const QString &path) { return QFileInfo::exists(path) || QFileInfo(path).isSymLink(); }
}

UndoHistory::UndoHistory(Explorer *explorer, RecycleBin *bin, QObject *parent)
    : QObject(parent), m_explorer(explorer), m_bin(bin) {
    connect(explorer, &Explorer::changeMade, this, &UndoHistory::record);
    connect(bin, &RecycleBin::finished, this, [this](const QString &what, const QString &error) {
        if (what == "undo" && m_busy)
            done(error, m_from, m_to);
    });
}

QString UndoHistory::undoText() const {
    if (m_done.isEmpty())
        return tr("Undo");
    switch (m_done.last().kind) {
    case Explorer::Moved: return tr("Undo Move");
    case Explorer::Copied: return tr("Undo Copy");
    case Explorer::Renamed: return tr("Undo Rename");
    case Explorer::Made: return tr("Undo New");
    case Explorer::Deleted: return tr("Undo Delete");
    }
    return {};
}

QString UndoHistory::redoText() const {
    if (m_undone.isEmpty())
        return tr("Redo");
    switch (m_undone.last().kind) {
    case Explorer::Moved: return tr("Redo Move");
    case Explorer::Copied: return tr("Redo Copy");
    case Explorer::Renamed: return tr("Redo Rename");
    case Explorer::Made: return tr("Redo New");
    case Explorer::Deleted: return tr("Redo Delete");
    }
    return {};
}

void UndoHistory::record(Explorer::Change kind, const QStringList &from, const QStringList &to) {
    if (kind == Explorer::Deleted)
        m_bin->refresh();
    // What undoing itself does isn't a step of its own.
    if (m_asking) {
        m_from = from;
        m_to = to;
        return;
    }
    if (to.isEmpty())
        return;
    m_done << Step{kind, from, to, {}};
    if (m_done.size() > Limit)
        m_done.removeFirst();
    m_undone.clear();
    emit changed();
}

void UndoHistory::apply(bool undoing) {
    QList<Step> &stack = undoing ? m_done : m_undone;
    if (m_busy || stack.isEmpty())
        return;
    m_step = stack.takeLast();
    m_undoing = undoing;
    m_busy = true;
    m_from.clear();
    m_to.clear();
    emit changed();

    if (m_step.kind == Explorer::Moved) {
        m_from = undoing ? m_step.to : m_step.from;
        m_to = undoing ? m_step.from : m_step.to;
        m_explorer->moveExactly(m_from, m_to, this, [this](const QString &error) { done(error, m_from, m_to); });
        return;
    }
    if (m_step.kind == Explorer::Renamed) {
        const QString from = (undoing ? m_step.to : m_step.from).first(), to = (undoing ? m_step.from : m_step.to).first();
        QString error = tr("'%1' isn't where it was any more, so it was left alone.").arg(QFileInfo(from).fileName());
        if (there(from)) {
            m_asking = true;
            error = m_explorer->rename(from, QFileInfo(to).fileName());
            m_asking = false;
        }
        done(error, {from}, {to});
        return;
    }
    const bool deleted = m_step.kind == Explorer::Deleted;
    // Out of the trash: a delete undone, a copy or a new thing done again.
    if (deleted == undoing) {
        m_from = deleted ? m_step.to : m_step.bin;
        m_to = deleted ? m_step.from : m_step.to;
        m_bin->putBack(m_from);
        return;
    }
    // Into it.
    QStringList here, missing;
    for (const QString &path : deleted ? m_step.from : m_step.to)
        (there(path) ? here : missing) << path;
    m_asking = true;
    const QStringList failed = m_explorer->trash(here);
    m_asking = false;
    QString error;
    if (!missing.isEmpty())
        error = tr("'%1' isn't where it was any more, so it was left alone.").arg(QFileInfo(missing.first()).fileName());
    else if (!failed.isEmpty())
        error = tr("'%1' can't go to the Recycle Bin, so it was left where it is.").arg(QFileInfo(failed.first()).fileName());
    done(error, m_from, m_to);
}

// What did go back can be done again; the rest is left as it is, and out of
// the history.
void UndoHistory::done(const QString &error, const QStringList &from, const QStringList &to) {
    Step back;
    back.kind = m_step.kind;
    QStringList gone, now;
    for (qsizetype i = 0; i < from.size() && i < to.size(); ++i) {
        if (!there(to[i]) || there(from[i]))
            continue;
        gone << from[i];
        now << to[i];
    }
    const QStringList &before = m_undoing ? now : gone, &after = m_undoing ? gone : now;
    if (back.kind == Explorer::Copied || back.kind == Explorer::Made) {
        // Undone, they are in the trash; done again, where they were made.
        back.to = after;
        back.bin = before;
    } else {
        back.from = before;
        back.to = after;
    }
    if (!gone.isEmpty())
        (m_undoing ? m_undone : m_done) << back;
    m_busy = false;
    emit changed();
    emit finished(error, gone, now);
}
