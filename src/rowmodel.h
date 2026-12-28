#pragma once

#include <QAbstractListModel>
#include <QVariantMap>
#include <QVector>

// The list's rows, each a map with an "id". New rows are fitted into the old
// ones, so the list keeps its place and only what changed is drawn again.
class RowModel : public QAbstractListModel {
    Q_OBJECT
    Q_PROPERTY(int count READ size NOTIFY changed)

public:
    using QAbstractListModel::QAbstractListModel;

    int rowCount(const QModelIndex &parent = {}) const override { return parent.isValid() ? 0 : size(); }
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override { return {{Qt::UserRole, "row"}}; }

    int size() const { return int(m_rows.size()); }
    Q_INVOKABLE QVariantMap get(int at) const { return m_rows.value(at); }
    Q_INVOKABLE int indexOf(const QString &id) const;
    void fit(const QVector<QVariantMap> &rows);

signals:
    void changed();

private:
    QVector<QVariantMap> m_rows;
};
