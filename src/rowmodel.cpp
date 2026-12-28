#include "rowmodel.h"

#include <QSet>

QVariant RowModel::data(const QModelIndex &index, int role) const {
    return role == Qt::UserRole ? QVariant(m_rows.value(index.row())) : QVariant();
}

int RowModel::indexOf(const QString &id) const {
    for (int i = 0; i < size(); ++i)
        if (m_rows[i].value("id") == id)
            return i;
    return -1;
}

void RowModel::fit(const QVector<QVariantMap> &rows) {
    QSet<QString> wanted;
    for (const QVariantMap &row : rows)
        wanted << row.value("id").toString();
    for (int i = size() - 1; i >= 0; --i) {
        if (wanted.contains(m_rows[i].value("id").toString()))
            continue;
        beginRemoveRows({}, i, i);
        m_rows.removeAt(i);
        endRemoveRows();
    }
    for (int i = 0; i < rows.size(); ++i) {
        const int from = indexOf(rows[i].value("id").toString());
        if (from < 0) {
            beginInsertRows({}, i, i);
            m_rows.insert(i, rows[i]);
            endInsertRows();
            continue;
        }
        if (from != i) {
            beginMoveRows({}, from, from, {}, i);
            m_rows.move(from, i);
            endMoveRows();
        }
        if (m_rows[i] != rows[i]) {
            m_rows[i] = rows[i];
            emit dataChanged(index(i), index(i));
        }
    }
    emit changed();
}
