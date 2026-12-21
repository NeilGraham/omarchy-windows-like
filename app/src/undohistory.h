#pragma once

#include "explorer.h"

class RecycleBin;

// Undo and redo (Ctrl + Z, Ctrl + Y) of what this window did to files: moves,
// copies, renames, new things and deletes, as Explorer says they are done, so
// whoever asked for them (a paste, a drag, a menu) they are here.
//
// Nothing is lost by undoing: a copy or a new file goes to the Recycle Bin
// (and comes back from there with redo), and what has gone from its place, or
// whose old name something else has by now, is left alone and said.
class UndoHistory : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool canUndo READ canUndo NOTIFY changed)
    Q_PROPERTY(bool canRedo READ canRedo NOTIFY changed)
    // "Undo Move", "Redo Rename": the menus' lines.
    Q_PROPERTY(QString undoText READ undoText NOTIFY changed)
    Q_PROPERTY(QString redoText READ redoText NOTIFY changed)

public:
    static constexpr int Limit = 50;

    UndoHistory(Explorer *explorer, RecycleBin *bin, QObject *parent = nullptr);

    bool canUndo() const { return !m_busy && !m_done.isEmpty(); }
    bool canRedo() const { return !m_busy && !m_undone.isEmpty(); }
    QString undoText() const;
    QString redoText() const;

    Q_INVOKABLE void undo() { apply(true); }
    Q_INVOKABLE void redo() { apply(false); }

signals:
    void changed();
    // Undone or redone: what couldn't be, and what is where again (from[i]
    // is to[i] now; none for what went to the bin).
    void finished(const QString &error, const QStringList &from, const QStringList &to);

private:
    // from[i] became to[i]: for a delete, to is in the trash; for a copy or a
    // new thing that was undone, bin is where in the trash it is.
    struct Step {
        Explorer::Change kind = Explorer::Moved;
        QStringList from, to, bin;
    };
    void record(Explorer::Change kind, const QStringList &from, const QStringList &to);
    void apply(bool undoing);
    void done(const QString &error, const QStringList &from, const QStringList &to);

    Explorer *m_explorer;
    RecycleBin *m_bin;
    QList<Step> m_done, m_undone;
    Step m_step; // the one being undone or redone
    bool m_busy = false, m_undoing = false;
    // While Explorer is asked to change something for it: noted here instead.
    bool m_asking = false;
    QStringList m_from, m_to; // what goes back: from[i] to to[i]
};
