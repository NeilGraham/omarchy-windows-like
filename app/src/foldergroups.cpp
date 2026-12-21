#include "foldergroups.h"

#include <QLocale>
#include <algorithm>

// ---------- Which group ----------

FolderGrouper::FolderGrouper(const QString &key, const QDateTime &now) : m_collator(FolderModel::collator()) {
    m_kind = key == "modified" ? Modified : key == "type" ? Type : key == "size" ? Size : Name;
    const QDate today = now.date();
    const int intoWeek = (today.dayOfWeek() - QLocale().firstDayOfWeek() + 7) % 7;
    const QDate week = today.addDays(-intoWeek), month(today.year(), today.month(), 1);
    // Newest first: a file is in the first one it isn't older than. Early in a
    // week or a month some are empty, or reach back past the next.
    for (const QDate &since : {today, today.addDays(-1), week, week.addDays(-7), month, month.addMonths(-1), QDate(today.year(), 1, 1)})
        m_since << since.startOfDay();
}

int FolderGrouper::rank(const FolderModel::Entry &entry) const {
    if (m_kind == Modified) {
        if (!entry.modified.isValid())
            return -1;
        for (int i = 0; i < m_since.size(); ++i)
            if (entry.modified >= m_since.at(i))
                return int(m_since.size()) - i;
        return 0;
    }
    if (m_kind == Size) {
        constexpr qint64 K = 1024, M = K * K, G = M * K;
        if (entry.dir || entry.size < 0)
            return -1;
        if (entry.size == 0)
            return 0;
        int rank = 1;
        for (const qint64 limit : {16 * K, 1 * M, 128 * M, 1 * G, 4 * G}) {
            if (entry.size <= limit)
                return rank;
            ++rank;
        }
        return rank;
    }
    if (m_kind == Name) {
        // Its first letter without its accent: É is with E.
        const QString first = entry.name.left(2).normalized(QString::NormalizationForm_KD).toUpper();
        const char16_t c = first.isEmpty() ? u' ' : first.at(0).unicode();
        return c >= '0' && c <= '9' ? 0 : c >= 'A' && c <= 'H' ? 1 : c >= 'I' && c <= 'P' ? 2 : c >= 'Q' && c <= 'Z' ? 3 : 4;
    }
    return 0;
}

QString FolderGrouper::id(const FolderModel::Entry &entry) const {
    return m_kind == Type ? entry.typeText : QString::number(rank(entry));
}

QString FolderGrouper::label(const FolderModel::Entry &entry) const {
    if (m_kind == Type)
        return entry.typeText;
    const int r = rank(entry);
    if (r < 0)
        return FolderModel::tr("Unspecified");
    if (m_kind == Modified)
        return QStringList{FolderModel::tr("A long time ago"), FolderModel::tr("Earlier this year"), FolderModel::tr("Last month"),
                           FolderModel::tr("Earlier this month"), FolderModel::tr("Last week"), FolderModel::tr("Earlier this week"),
                           FolderModel::tr("Yesterday"), FolderModel::tr("Today")}.value(r);
    if (m_kind == Size)
        return QStringList{FolderModel::tr("Empty (0 KB)"), FolderModel::tr("Tiny (0 – 16 KB)"), FolderModel::tr("Small (16 KB – 1 MB)"),
                           FolderModel::tr("Medium (1 – 128 MB)"), FolderModel::tr("Large (128 MB – 1 GB)"),
                           FolderModel::tr("Huge (1 – 4 GB)"), FolderModel::tr("Gigantic (> 4 GB)")}.value(r);
    return QStringList{FolderModel::tr("0 – 9"), FolderModel::tr("A – H"), FolderModel::tr("I – P"), FolderModel::tr("Q – Z"),
                       FolderModel::tr("Other")}.value(r);
}

int FolderGrouper::compare(const FolderModel::Entry &a, const FolderModel::Entry &b) const {
    if (m_kind != Type)
        return rank(a) - rank(b);
    if (a.typeText == b.typeText)
        return 0;
    const int order = m_collator.compare(a.typeText, b.typeText);
    return order != 0 ? order : QString::compare(a.typeText, b.typeText);
}

// ---------- Where everything is ----------

GroupLayout::GroupLayout(FolderModel *folder) : QAbstractListModel(folder), m_folder(folder) {
    connect(folder, &QAbstractItemModel::modelReset, this, &GroupLayout::relayout);
    connect(folder, &QAbstractItemModel::dataChanged, this, [this] { place(true); });
}

int GroupLayout::rowCount(const QModelIndex &parent) const { return parent.isValid() ? 0 : int(m_places.size()); }

QVariant GroupLayout::data(const QModelIndex &index, int role) const {
    const int row = m_places.value(index.row(), -1);
    if (row >= 0 && row < m_folder->count())
        return m_folder->data(m_folder->index(row), role);
    // A place with no file (yet): nothing, of the kind the delegates want.
    switch (role) {
    case FolderModel::IsDirRole: case FolderModel::IsLinkRole: case FolderModel::HiddenRole: case FolderModel::IsImageRole: return false;
    case FolderModel::SizeRole: return -1;
    default: return QString();
    }
}

QHash<int, QByteArray> GroupLayout::roleNames() const { return m_folder->roleNames(); }

QVariantList GroupLayout::groups() const {
    QVariantList out;
    for (int i = 0; i < m_groups.size(); ++i) {
        const Group &g = m_groups.at(i);
        out << QVariantMap{{"id", g.id}, {"label", m_folder->groups().value(i).label}, {"count", g.count}, {"folded", g.folded}, {"y", g.y}};
    }
    return out;
}

void GroupLayout::relayout() {
    // What was folded in one folder isn't in the next.
    if (m_folder->path() != m_path) {
        m_path = m_folder->path();
        m_folded.clear();
    }
    m_groups.clear();
    qreal y = 0;
    for (const FolderModel::Group &group : m_folder->groups()) {
        m_groups << Group{group.start, group.count, group.id, y, m_folded.contains(group.id)};
        y += m_heading + m_groups.last().lines(m_columns) * m_cellHeight;
    }
    m_height = y;
    emit changed();
    place(true);
}

void GroupLayout::arrange(int columns, qreal cellWidth, qreal cellHeight, qreal headingHeight) {
    columns = std::max(1, columns);
    if (columns == m_columns && cellWidth == m_cellWidth && cellHeight == m_cellHeight && headingHeight == m_heading)
        return;
    m_columns = columns;
    m_cellWidth = cellWidth;
    m_cellHeight = std::max<qreal>(1, cellHeight);
    m_heading = headingHeight;
    relayout();
}

void GroupLayout::look(qreal top, qreal height) {
    if (top == m_top && height == m_view)
        return;
    m_top = top;
    m_view = height;
    place(false);
}

// The files on screen, each to a place: those still on it keep theirs, so
// scrolling only fills the places left by what went off.
void GroupLayout::place(bool fresh) {
    QList<int> wanted;
    if (m_view > 0 && !m_groups.isEmpty()) {
        const qreal bottom = m_top + m_view;
        for (int g = std::max(0, groupAt(m_top)); g < m_groups.size() && m_groups.at(g).y < bottom; ++g) {
            const Group &group = m_groups.at(g);
            const int lines = group.lines(m_columns);
            const qreal start = group.y + m_heading;
            const int from = std::clamp(int((m_top - start) / m_cellHeight), 0, lines);
            const int to = std::clamp(int((bottom - start) / m_cellHeight) + 1, 0, lines);
            for (int row = group.start + from * m_columns; row < std::min(group.start + to * m_columns, group.start + group.count); ++row)
                wanted << row;
        }
    }
    const QSet<int> want(wanted.begin(), wanted.end());
    QSet<int> kept;
    QList<int> next = m_places;
    for (int &row : next) {
        if (want.contains(row))
            kept.insert(row);
        else
            row = -1;
    }
    qsizetype free = 0;
    const qsizetype before = m_places.size();
    for (const int row : std::as_const(wanted)) {
        if (kept.contains(row))
            continue;
        while (free < next.size() && next.at(free) != -1)
            ++free;
        if (free < next.size())
            next[free] = row;
        else
            next << row;
    }
    const QList<int> old = m_places;
    m_places = next.mid(0, before);
    for (int i = 0; i < before; ++i)
        if (fresh || m_places.at(i) != old.at(i))
            emit dataChanged(index(i), index(i));
    if (next.size() > before) {
        beginInsertRows({}, int(before), int(next.size()) - 1);
        m_places = next;
        endInsertRows();
    }
    emit placed();
}

int GroupLayout::groupAt(qreal y) const {
    const auto it = std::upper_bound(m_groups.begin(), m_groups.end(), y, [](qreal at, const Group &g) { return at < g.y; });
    return int(it - m_groups.begin()) - 1;
}

int GroupLayout::groupOf(int row) const {
    const auto it = std::upper_bound(m_groups.begin(), m_groups.end(), row, [](int r, const Group &g) { return r < g.start; });
    const int group = int(it - m_groups.begin()) - 1;
    return group >= 0 && row < m_groups.at(group).start + m_groups.at(group).count ? group : -1;
}

int GroupLayout::groupOfId(const QString &id) const {
    for (int i = 0; i < m_groups.size(); ++i)
        if (m_groups.at(i).id == id)
            return i;
    return -1;
}

QRectF GroupLayout::itemRect(int row) const {
    const int g = groupOf(row);
    if (g < 0 || m_groups.at(g).folded)
        return {};
    const int at = row - m_groups.at(g).start;
    return {(at % m_columns) * m_cellWidth, m_groups.at(g).y + m_heading + (at / m_columns) * m_cellHeight, m_cellWidth, m_cellHeight};
}

QRectF GroupLayout::headingRect(int group) const {
    return group < 0 || group >= m_groups.size() ? QRectF() : QRectF(0, m_groups.at(group).y, m_columns * m_cellWidth, m_heading);
}

int GroupLayout::headingAt(qreal y) const {
    const int g = groupAt(y);
    return g >= 0 && y < m_groups.at(g).y + m_heading ? g : -1;
}

int GroupLayout::rowAt(qreal x, qreal y) const {
    const int g = groupAt(y);
    if (g < 0 || x < 0 || x >= m_columns * m_cellWidth || y < m_groups.at(g).y + m_heading || m_groups.at(g).folded)
        return -1;
    const Group &group = m_groups.at(g);
    const int at = int((y - group.y - m_heading) / m_cellHeight) * m_columns + int(x / m_cellWidth);
    return at < group.count ? group.start + at : -1;
}

QList<int> GroupLayout::rowsIn(const QRectF &box) const {
    QList<int> out;
    const int left = std::max(0, int(box.left() / m_cellWidth)), right = std::min(m_columns - 1, int(box.right() / m_cellWidth));
    for (int g = std::max(0, groupAt(box.top())); g < m_groups.size() && m_groups.at(g).y <= box.bottom(); ++g) {
        const Group &group = m_groups.at(g);
        const qreal start = group.y + m_heading;
        if (box.bottom() < start)
            break;
        const int lines = group.lines(m_columns);
        const int from = std::max(0, int((box.top() - start) / m_cellHeight)), to = std::min(lines - 1, int((box.bottom() - start) / m_cellHeight));
        for (int line = from; line <= to; ++line)
            for (int c = left; c <= right && line * m_columns + c < group.count; ++c)
                out << group.start + line * m_columns + c;
    }
    return out;
}

QList<int> GroupLayout::rowsOf(int group) const {
    QList<int> out;
    if (group >= 0 && group < m_groups.size())
        for (int i = 0; i < m_groups.at(group).count; ++i)
            out << m_groups.at(group).start + i;
    return out;
}

bool GroupLayout::folded(int row) const {
    const int g = groupOf(row);
    return g >= 0 && m_groups.at(g).folded;
}

void GroupLayout::fold(int group, bool folded) {
    if (group < 0 || group >= m_groups.size() || m_groups.at(group).folded == folded)
        return;
    if (folded)
        m_folded.insert(m_groups.at(group).id);
    else
        m_folded.remove(m_groups.at(group).id);
    relayout();
}

void GroupLayout::foldAll(bool folded) {
    m_folded.clear();
    if (folded)
        for (const Group &group : std::as_const(m_groups))
            m_folded.insert(group.id);
    relayout();
}

QVariantMap GroupLayout::step(const QString &way, int row, int group, qreal page) const {
    const auto to = [](int r, int g) { return QVariantMap{{"row", r}, {"group", g}}; };
    const int last = int(m_groups.size()) - 1;
    if (last < 0)
        return to(-1, -1);
    const int here = row >= 0 ? groupOf(row) : std::clamp(group, 0, last);
    if (way == "home")
        return m_groups.first().folded ? to(-1, 0) : to(m_groups.first().start, -1);
    if (way == "end")
        return m_groups.last().folded ? to(-1, last) : to(m_groups.last().start + m_groups.last().count - 1, -1);
    if (here < 0)
        return to(-1, 0);
    const Group &g = m_groups.at(here);
    // The end of the group before, or its heading when it is folded.
    const auto before = [&](int column) {
        if (here == 0)
            return row >= 0 ? to(row, -1) : to(-1, 0);
        const Group &p = m_groups.at(here - 1);
        return p.folded ? to(-1, here - 1) : to(p.start + std::min((p.lines(m_columns) - 1) * m_columns + column, p.count - 1), -1);
    };
    if (way == "pageup" || way == "pagedown") {
        // The file nearest to a page away; past either end, the first or last.
        const QRectF at = row >= 0 && !g.folded ? itemRect(row) : headingRect(here);
        const qreal y = at.center().y() + (way == "pageup" ? -page : page);
        if (y < m_heading || y >= m_height)
            return step(y < m_heading ? "home" : "end", row, group, page);
        const int target = groupAt(y);
        const Group &t = m_groups.at(target);
        if (t.folded)
            return to(-1, target);
        const int line = std::clamp(int((y - t.y - m_heading) / m_cellHeight), 0, t.lines(m_columns) - 1);
        const int column = row >= 0 ? (row - g.start) % m_columns : 0;
        return to(t.start + std::min(line * m_columns + column, t.count - 1), -1);
    }
    if (row < 0 || g.folded) {
        if (way == "down" || way == "right")
            return !g.folded ? to(g.start, -1) : to(-1, std::min(here + 1, last));
        return before(0);
    }
    const int at = row - g.start, line = at / m_columns;
    if (way == "right")
        return at + 1 < g.count ? to(row + 1, -1) : here < last ? to(-1, here + 1) : to(row, -1);
    if (way == "left")
        return at > 0 ? to(row - 1, -1) : to(-1, here);
    if (way == "down")
        return line + 1 < g.lines(m_columns) ? to(g.start + std::min(at + m_columns, g.count - 1), -1)
             : here < last ? to(-1, here + 1) : to(row, -1);
    return line > 0 ? to(row - m_columns, -1) : to(-1, here);
}
