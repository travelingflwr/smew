#pragma once

#include <QElapsedTimer>
#include <QFileSystemWatcher>
#include <QHash>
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
// Mail about the same thing, newest first.
struct Thing {
    QString name, state;
    QJsonObject lead;
    QList<QJsonObject> items;
    bool unsure = false;
    QJsonObject from = {}; // the mail that `lead` is about
    QString chase = {};    // who has owed an answer for too long
};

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
    Q_PROPERTY(QVariantMap draft READ draft NOTIFY draftChanged)
    Q_PROPERTY(QStringList rules READ rules NOTIFY rulesChanged)
    Q_PROPERTY(QStringList watching READ watching NOTIFY countsChanged)
    Q_PROPERTY(double checked READ checked NOTIFY statusChanged)
    Q_PROPERTY(bool following READ following NOTIFY statusChanged)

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
    // "news": some of it got new mail, so it was left alone. "unsent": HEY didn't
    // say that an answer was sent. "rules": a rule wasn't kept.
    QString trouble() const { return m_trouble; }
    QVariantMap counts() const { return m_counts; }
    QVariantMap held() const;
    QVariantMap letter() const { return m_letter; }
    QVariantMap costs() const { return m_costs; }
    // The answer being written: "state" is ask, writing, ready or trouble.
    QVariantMap draft() const { return m_draft; }
    QStringList rules() const { return m_rules; }
    QStringList watching() const { return m_watching; } // what's under way, by title
    double checked() const { return m_checked; }        // when HEY last answered
    bool following() const { return m_following; }      // HEY tells of news at once

    Q_INVOKABLE void refresh();
    // "seen" or "delete", for a row or everything under a heading. It leaves the
    // list now, and is sent after a while unless it's undone.
    Q_INVOKABLE void decide(const QString &verb, const QString &id);
    Q_INVOKABLE void undo();
    Q_INVOKABLE void toggle(const QString &fold);
    // How much text fits in the window, for the list to keep to. 0 is no limit.
    Q_INVOKABLE void setPage(int lines, int columns);
    Q_INVOKABLE void open(const QString &id);
    Q_INVOKABLE void closeLetter();
    Q_INVOKABLE void fetchCosts();
    // Has Claude write an answer from a few words, beside the mail it answers.
    // Without words it only asks for them. Nothing is sent before sendDraft().
    Q_INVOKABLE void answer(const QString &id, const QString &words = {});
    Q_INVOKABLE void sendDraft(const QString &text);
    Q_INVOKABLE void dropDraft();
    // A rule in the owner's words, after which all mail is sorted again.
    Q_INVOKABLE void teach(const QString &rule, const QString &about = {});
    Q_INVOKABLE void forget(int rule);
    Q_INVOKABLE void fetchRules();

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
    void draftChanged();
    void rulesChanged();
    void wantsUrl(const QString &url); // a thing that is somewhere on the web

private:
    using Answer = std::function<void(bool ok, const QJsonObject &answer)>;
    QProcess *ask(const QStringList &words, int timeout, const Answer &then,
                  const QByteArray &input = {});
    void take(const QJsonObject &answer);
    void sortNew();
    void send();
    void rebuild();
    double listed(const QList<Thing> &things, QHash<QString, QList<QJsonObject>> folds, int squeeze,
                  QVector<QVariantMap> &rows, QVariantMap &counts, qint64 &next) const;
    int m_pageLines = 0;
    int m_pageColumns = 80;
    void setTrouble(const QString &trouble);
    void watch();
    void follow();
    void showLetter();
    void bringBack();
    void lookAround();
    void takeRules(bool ok, const QJsonObject &answer);

    QString m_helper;
    QStringList m_watcher;
    QString m_state;
    RowModel m_rows;
    QString m_view = "list";
    QJsonArray m_items, m_all;
    QHash<QString, QJsonArray> m_others; // things that aren't mail, by where they're from
    QElapsedTimer m_githubAsked;
    QVariantMap m_draft, m_sent; // the second waits to be sent, and can come back
    QStringList m_rules, m_watching;
    double m_checked = 0;
    bool m_following = false;
    int m_draftNumber = 0;
    int m_left = 0;
    bool m_loaded = false, m_sorting = false, m_refreshing = false, m_again = false, m_missing = false;
    QString m_trouble;
    QVariantMap m_counts, m_letter, m_costs;
    QSet<QString> m_gone, m_open;
    QString m_heldVerb;
    QStringList m_heldMarks;
    QTimer m_holdTimer, m_soon, m_retrySort, m_retryWatch, m_fade, m_soonAround;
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
