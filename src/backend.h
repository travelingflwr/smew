#pragma once

#include <QFileSystemWatcher>
#include <QJsonArray>
#include <QJsonObject>
#include <QObject>
#include <QProcess>
#include <QSet>
#include <QTimer>
#include <QVariantMap>
#include <functional>

#include "rowmodel.h"

// Things and the state they're in, with the mail behind them. The helper,
// smewmail, talks to HEY and to Claude; this decides what is shown and when
// what was decided is sent. Everything here is data: the words are in the QML.
class Backend : public QObject {
    Q_OBJECT
    Q_PROPERTY(RowModel *rows READ rows CONSTANT)
    Q_PROPERTY(QString view READ view WRITE setView NOTIFY viewChanged)
    Q_PROPERTY(bool loaded READ loaded NOTIFY statusChanged)
    Q_PROPERTY(bool sorting READ sorting NOTIFY statusChanged)
    Q_PROPERTY(QString trouble READ trouble NOTIFY statusChanged)
    Q_PROPERTY(QVariantMap counts READ counts NOTIFY countsChanged)
    Q_PROPERTY(QVariantMap held READ held NOTIFY heldChanged)
    Q_PROPERTY(QVariantMap letter READ letter NOTIFY letterChanged)
    Q_PROPERTY(QVariantMap costs READ costs NOTIFY costsChanged)

public:
    // `watcher` is the command that prints a line whenever HEY changes; without
    // one, mail is only fetched when asked. `state` is the helper's folder: what
    // another Smew (the bar's, or the one in Rex) clears or sorts shows here too.
    explicit Backend(const QString &helper, const QStringList &watcher = {}, const QString &state = {},
                     QObject *parent = nullptr);
    ~Backend() override;

    RowModel *rows() { return &m_rows; }
    QString view() const { return m_view; }
    void setView(const QString &view);
    bool loaded() const { return m_loaded; }
    bool sorting() const { return m_sorting; }
    // "": all is well. "helper": it can't be started. "hey": no mail from HEY.
    // "claude": it couldn't sort. "undone": what was decided wasn't done.
    // "news": some of it got new mail, so it was left alone.
    QString trouble() const { return m_trouble; }
    QVariantMap counts() const { return m_counts; }
    QVariantMap held() const;
    QVariantMap letter() const { return m_letter; }
    QVariantMap costs() const { return m_costs; }

    Q_INVOKABLE void refresh();
    // "seen" or "delete", for a row or everything under a heading. It leaves the
    // list now, and is sent after a while unless it's undone.
    Q_INVOKABLE void decide(const QString &verb, const QString &id);
    Q_INVOKABLE void undo();
    Q_INVOKABLE void toggle(const QString &fold);
    Q_INVOKABLE void open(const QString &id);
    Q_INVOKABLE void closeLetter();
    Q_INVOKABLE void fetchCosts();

    // Sends what is still held, and waits for what is on its way. For quitting.
    void finish();
    void setHoldTime(int ms) { m_holdTimer.setInterval(ms); }

    static QString html(const QString &text);

signals:
    void viewChanged();
    void statusChanged();
    void countsChanged();
    void heldChanged();
    void letterChanged();
    void costsChanged();

private:
    using Answer = std::function<void(bool ok, const QJsonObject &answer)>;
    QProcess *ask(const QStringList &words, int timeout, const Answer &then);
    void take(const QJsonObject &answer);
    void sortNew();
    void send();
    void rebuild();
    void setTrouble(const QString &trouble);
    void watch();
    void follow();
    void showLetter();

    QString m_helper;
    QStringList m_watcher;
    QString m_state;
    RowModel m_rows;
    QString m_view = "list";
    QJsonArray m_items, m_all;
    int m_left = 0;
    bool m_loaded = false, m_sorting = false, m_refreshing = false, m_again = false, m_missing = false;
    QString m_trouble;
    QVariantMap m_counts, m_letter, m_costs;
    QSet<QString> m_gone, m_open;
    QString m_heldVerb;
    QStringList m_heldMarks;
    QTimer m_holdTimer, m_soon, m_retrySort, m_retryWatch, m_fade;
    QList<QProcess *> m_sending;
    QProcess m_watch;
    QFileSystemWatcher m_files;
    struct Mail {
        QString topic, title, trouble;
        QVariantList parts;
        bool here = false;
    };
    QList<Mail> m_mails;
    int m_letterNumber = 0;
};
