#pragma once

#include "foldermodel.h"

#include <QAbstractListModel>
#include <QCollator>
#include <QDateTime>
#include <QRectF>
#include <QVariantMap>

// Group by, as Windows 11 has it: which group a file is in, in what order the
// groups come, and what their headings say.
class FolderGrouper {
public:
    // key: name, modified, type or size. now: when "Today" is.
    explicit FolderGrouper(const QString &key, const QDateTime &now = QDateTime::currentDateTime());

    // The group's own number, in ascending order (types: 0, they go by name).
    int rank(const FolderModel::Entry &entry) const;
    // What tells the group from the others, folded or not, and its heading.
    QString id(const FolderModel::Entry &entry) const;
    QString label(const FolderModel::Entry &entry) const;
    // < 0, 0 or > 0, as the groups go in ascending order.
    int compare(const FolderModel::Entry &a, const FolderModel::Entry &b) const;

private:
    enum Kind { Name, Modified, Type, Size } m_kind = Name;
    QCollator m_collator;
    // Where each stretch of time starts, newest first.
    QList<QDateTime> m_since;
};

// Where a grouped folder's headings and files are: every view's files in rows
// of so many across, a heading over each group, folded ones with nothing
// under them. Everything is reckoned from the groups' sizes, so a folder of
// any length is as quick as a short one. As a model it is only the files on
// screen: a fixed number of places, handed on to other files as it scrolls,
// with FolderModel's own roles, so the views' delegates work on it as they are.
class GroupLayout : public QAbstractListModel {
    Q_OBJECT
    // {id, label, count, folded, y}
    Q_PROPERTY(QVariantList groups READ groups NOTIFY changed)
    Q_PROPERTY(int groupCount READ groupCount NOTIFY changed)
    Q_PROPERTY(qreal height READ height NOTIFY changed)

public:
    explicit GroupLayout(FolderModel *folder);

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    QVariantList groups() const;
    int groupCount() const { return int(m_groups.size()); }
    qreal height() const { return m_height; }

    // How the view draws: files across, each one's size, a heading's height.
    Q_INVOKABLE void arrange(int columns, qreal cellWidth, qreal cellHeight, qreal headingHeight);
    // What part of it is on screen.
    Q_INVOKABLE void look(qreal top, qreal height);

    // In all of these a row is FolderModel's; -1 for none.
    Q_INVOKABLE int rowAtPlace(int place) const { return m_places.value(place, -1); }
    Q_INVOKABLE int placeOf(int row) const { return int(m_places.indexOf(row)); }
    // Empty for a file in a folded group.
    Q_INVOKABLE QRectF itemRect(int row) const;
    Q_INVOKABLE int rowAt(qreal x, qreal y) const;
    Q_INVOKABLE int headingAt(qreal y) const;
    Q_INVOKABLE QRectF headingRect(int group) const;
    // The files a box touches; only as far across as right goes, if given.
    Q_INVOKABLE QList<int> rowsIn(const QRectF &box) const;
    Q_INVOKABLE QList<int> rowsOf(int group) const;
    Q_INVOKABLE int groupOf(int row) const;
    Q_INVOKABLE int groupOfId(const QString &id) const;

    Q_INVOKABLE bool folded(int row) const;
    Q_INVOKABLE void fold(int group, bool folded);
    Q_INVOKABLE void foldAll(bool folded);

    // Where the keys go from a file or (row -1) a heading: {row, group}, one
    // of them -1. way: up, down, left, right, home, end, pageup, pagedown.
    Q_INVOKABLE QVariantMap step(const QString &way, int row, int group, qreal page) const;

signals:
    void changed();
    // The places have other files, or are elsewhere: put them there.
    void placed();

private:
    struct Group {
        int start = 0, count = 0;
        QString id;
        qreal y = 0;
        bool folded = false;
        int lines(int columns) const { return folded ? 0 : (count + columns - 1) / columns; }
    };
    void relayout();
    void place(bool fresh);
    int groupAt(qreal y) const;

    FolderModel *m_folder;
    QList<Group> m_groups;
    QSet<QString> m_folded;
    QString m_path;
    QList<int> m_places;
    int m_columns = 1;
    qreal m_cellWidth = 100, m_cellHeight = 32, m_heading = 34, m_height = 0;
    qreal m_top = 0, m_view = 0;
};
