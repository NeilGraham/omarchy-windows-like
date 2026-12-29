#pragma once

#include <QFileSystemWatcher>
#include <QHash>
#include <QObject>
#include <QTimer>
#include <QVariantList>

// The folders in a folder, for the navigation pane's tree: read in the
// background, as a drive that sleeps or a server takes its time, and again
// when one that is open changes.
class FolderTree : public QObject {
    Q_OBJECT

public:
    explicit FolderTree(QObject *parent = nullptr);

    // Then listed(path, …), and again with every change until close(path).
    Q_INVOKABLE void open(const QString &path, bool hidden);
    Q_INVOKABLE void close(const QString &path);
    // Now, if it is open (a server says nothing of its own accord).
    Q_INVOKABLE void again(const QString &path);

    // {name, path, folders: whether there are any in it}, as people sort them.
    static QVariantList foldersIn(const QString &path, bool hidden, bool *there);

signals:
    // there: false when the folder is gone or can't be read.
    void listed(const QString &path, const QVariantList &folders, bool there);

private:
    void read(const QString &path);

    QHash<QString, bool> m_open; // and whether hidden ones show
    QHash<QString, int> m_asked;
    QStringList m_changed;
    QFileSystemWatcher m_watcher;
    QTimer m_soon;
};
