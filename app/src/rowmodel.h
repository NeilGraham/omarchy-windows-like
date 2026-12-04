#pragma once

#include <QAbstractListModel>
#include <QVariantMap>

// A list of rows for a ListView, each a map with a "key". Setting the rows
// again changes only what differs (rows gone, new, moved, or with other
// values), so a list refreshed every second keeps its place and its selection.
class RowModel : public QAbstractListModel {
    Q_OBJECT
    Q_PROPERTY(int count READ count NOTIFY countChanged)

public:
    explicit RowModel(QObject *parent = nullptr) : QAbstractListModel(parent) {}

    int rowCount(const QModelIndex &parent = {}) const override { return parent.isValid() ? 0 : m_rows.size(); }
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override { return {{Qt::UserRole, "row"}}; }

    int count() const { return m_rows.size(); }
    const QList<QVariantMap> &rows() const { return m_rows; }
    void setRows(const QList<QVariantMap> &rows);

    // The row at an index (an empty map past the end), and where a key is (-1 if nowhere).
    Q_INVOKABLE QVariantMap get(int index) const { return m_rows.value(index); }
    Q_INVOKABLE int indexOf(const QString &key) const;

signals:
    void countChanged();

private:
    QList<QVariantMap> m_rows;
};
