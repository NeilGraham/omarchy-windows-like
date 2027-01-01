#pragma once

#include <QLocalServer>
#include <QObject>
#include <QPointer>
#include <QQuickWindow>
#include <functional>
#include <memory>
#include <vector>

class QQmlContext;
class QQmlEngine;
class Drives;
class Explorer;
class FileActions;
class FileTransfer;
class FolderModel;
class FolderTree;
class LauncherProgress;
class NetworkDrives;
class RecycleBin;
class TitleTabs;
class UndoHistory;

// One File Explorer window and all that is its own: the folder it shows, its
// copies and their progress, its undo, its tabs. Nothing of it is another
// window's, as when each was a program of its own.
class ExplorerWindow : public QObject {
    Q_OBJECT

public:
    // start: a folder, or home, this-pc or recycle-bin.
    ExplorerWindow(QQmlEngine *engine, const QString &start, std::unique_ptr<FileActions> actions, QObject *parent = nullptr);
    ~ExplorerWindow() override;
    QQuickWindow *window() const { return m_window; }

signals:
    // Closed, with no file under way.
    void done();

private:
    void look();

    // (Torn down from the last to the first.)
    std::unique_ptr<FileActions> m_actions;
    std::unique_ptr<Drives> m_drives;
    std::unique_ptr<Explorer> m_explorer;
    std::unique_ptr<FolderModel> m_folder;
    std::unique_ptr<RecycleBin> m_bin;
    std::unique_ptr<UndoHistory> m_undo;
    std::unique_ptr<LauncherProgress> m_progress;
    std::unique_ptr<TitleTabs> m_tabs;
    std::unique_ptr<NetworkDrives> m_network;
    std::unique_ptr<FolderTree> m_tree;
    std::unique_ptr<QQmlContext> m_context;
    std::unique_ptr<FileTransfer> m_transfer;
    QPointer<QQuickWindow> m_window;
    bool m_done = false;
};

// Every File Explorer window, in one program: one that is started while
// another runs hands its folder over and leaves, and the window opens there
// at once, for a fifth of the memory that a start of its own takes (Qt, the
// graphics driver, fonts and all the QML are there already).
//
// It doesn't hang on the one running: where that doesn't answer, was
// installed anew since, or can't show its windows, the new one opens its own.
class ExplorerWindows : public QObject {
    Q_OBJECT

public:
    // For main(), before there is an application: whether the one running
    // opened it.
    static bool handOver(const QString &start);

    ExplorerWindows(QQmlEngine *engine, std::function<std::unique_ptr<FileActions>()> actions, QObject *parent = nullptr);
    ~ExplorerWindows() override;

    bool open(const QString &start);
    // Opens what others hand over.
    void serve();

signals:
    // The last one is closed.
    void allDone();

private:
    static QByteArray socketPath();
    void answer(QLocalSocket *socket);

    QQmlEngine *m_engine;
    std::function<std::unique_ptr<FileActions>()> m_actions;
    std::vector<ExplorerWindow *> m_windows;
    std::unique_ptr<QLocalServer> m_server;
};
