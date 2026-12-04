#include "rowmodel.h"

#include <QSet>

QVariant RowModel::data(const QModelIndex &index, int role) const {
    if (role != Qt::UserRole || index.row() < 0 || index.row() >= m_rows.size())
        return {};
    return m_rows.at(index.row());
}

int RowModel::indexOf(const QString &key) const {
    for (int i = 0; i < m_rows.size(); ++i)
        if (m_rows.at(i).value("key").toString() == key)
            return i;
    return -1;
}

void RowModel::setRows(const QList<QVariantMap> &rows) {
    const int before = m_rows.size();
    QSet<QString> wanted;
    wanted.reserve(rows.size());
    for (const auto &row : rows)
        wanted.insert(row.value("key").toString());

    // Gone.
    for (int i = m_rows.size() - 1; i >= 0; --i) {
        if (wanted.contains(m_rows.at(i).value("key").toString()))
            continue;
        beginRemoveRows({}, i, i);
        m_rows.removeAt(i);
        endRemoveRows();
    }
    // Moved or new, front to back: everything before i is already in place.
    for (int i = 0; i < rows.size(); ++i) {
        const QString key = rows.at(i).value("key").toString();
        if (i < m_rows.size() && m_rows.at(i).value("key").toString() == key)
            continue;
        int from = -1;
        for (int j = i + 1; j < m_rows.size(); ++j) {
            if (m_rows.at(j).value("key").toString() == key) {
                from = j;
                break;
            }
        }
        if (from >= 0) {
            beginMoveRows({}, from, from, {}, i);
            m_rows.move(from, i);
            endMoveRows();
        } else {
            beginInsertRows({}, i, i);
            m_rows.insert(i, rows.at(i));
            endInsertRows();
        }
    }
    // Changed, told in runs.
    int first = -1;
    for (int i = 0; i <= rows.size(); ++i) {
        const bool changed = i < rows.size() && m_rows.at(i) != rows.at(i);
        if (changed) {
            m_rows[i] = rows.at(i);
            if (first < 0)
                first = i;
        } else if (first >= 0) {
            emit dataChanged(index(first), index(i - 1), {Qt::UserRole});
            first = -1;
        }
    }
    if (m_rows.size() != before)
        emit countChanged();
}
