#include "backend.h"

#include <QDateTime>
#include <QFileInfo>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QUrl>
#include <csignal>
#include <sys/prctl.h>

namespace {

constexpr qint64 fade = 2 * 86400; // how long a finished thing keeps its own card
constexpr int sortPause = 10 * 60 * 1000; // before asking Claude again after it failed

// A thread as it is now: the helper leaves it alone if it has news by then.
QString markOf(const QJsonObject &item) {
    return QString::number(item["id"].toInteger()) + "@" + item["at"].toString();
}

qint64 secondsOf(const QJsonObject &item) {
    const QDateTime at = QDateTime::fromString(item["at"].toString(), Qt::ISODate);
    return at.isValid() ? at.toSecsSinceEpoch() : 0;
}

struct Thing {
    QString name, state;
    QJsonObject lead;
    QList<QJsonObject> items;
    bool unsure = false;
};

// What every card says about the mail behind it.
QVariantMap card(const QString &id, const QString &kind, const QString &state, const QList<QJsonObject> &items) {
    QStringList who, marks, topics;
    bool unseen = false;
    for (const QJsonObject &item : items) {
        const QString name = item["who"].toString();
        if (!who.contains(name))
            who << name;
        marks << markOf(item);
        topics << QString::number(item["topic"].toInteger());
        unseen = unseen || item["unseen"].toBool();
    }
    return {{"id", id},
            {"kind", kind},
            {"state", state},
            {"title", items.isEmpty() ? QString() : items.first()["title"].toString()},
            {"detail", QString()},
            {"when", QString()},
            {"at", items.isEmpty() ? 0 : secondsOf(items.first()) * 1000},
            {"who", QStringList(who.mid(0, 3)).join(", ")},
            {"more", who.size() > 3},
            {"count", items.size()},
            {"unseen", unseen},
            {"unsure", false},
            {"open", false},
            {"inside", false},
            {"fold", QString()},
            {"canClear", true},
            {"marks", marks},
            {"topics", topics}};
}

} // namespace

Backend::Backend(const QString &helper, const QStringList &watcher, const QString &state, QObject *parent)
    : QObject(parent), m_helper(helper), m_watcher(watcher), m_state(state) {
    m_holdTimer.setSingleShot(true);
    m_holdTimer.setInterval(8000);
    connect(&m_holdTimer, &QTimer::timeout, this, &Backend::send);

    // News comes in bursts: a thread that arrives is added, then updated.
    m_soon.setSingleShot(true);
    m_soon.setInterval(1000);
    connect(&m_soon, &QTimer::timeout, this, &Backend::refresh);

    m_retrySort.setSingleShot(true);
    m_retrySort.setInterval(sortPause);
    connect(&m_retrySort, &QTimer::timeout, this, &Backend::sortNew);

    // A finished thing folds away by itself, once the first of them is due.
    m_fade.setSingleShot(true);
    connect(&m_fade, &QTimer::timeout, this, &Backend::rebuild);

    m_retryWatch.setSingleShot(true);
    m_retryWatch.setInterval(60000);
    connect(&m_retryWatch, &QTimer::timeout, this, &Backend::watch);
    connect(&m_watch, &QProcess::readyReadStandardOutput, this, [this] {
        bool news = false;
        while (m_watch.canReadLine()) {
            const QString change = QJsonDocument::fromJson(m_watch.readLine()).object()["change"].toString();
            news = news || (!change.isEmpty() && change != "disconnected");
        }
        if (news)
            m_soon.start();
    });
    connect(&m_watch, &QProcess::finished, this, [this] { m_retryWatch.start(); });
    connect(&m_watch, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            m_retryWatch.start();
    });
    watch();

    connect(&m_files, &QFileSystemWatcher::fileChanged, &m_soon, qOverload<>(&QTimer::start));
    connect(&m_files, &QFileSystemWatcher::directoryChanged, this, &Backend::follow);
    follow();
}

Backend::~Backend() {
    // Their last signals would reach a Backend that is half gone.
    m_watch.disconnect(this);
    m_watch.kill();
    m_watch.waitForFinished(1000);
    for (QProcess *process : findChildren<QProcess *>()) {
        process->disconnect(this);
        process->kill();
        process->waitForFinished(1000);
    }
}

// HEY says when something changed, so nothing is polled.
void Backend::watch() {
    if (m_watcher.isEmpty())
        return;
    // The watcher runs until it's stopped, so it must not outlive this process.
    m_watch.setChildProcessModifier([] { ::prctl(PR_SET_PDEATHSIG, SIGTERM); });
    m_watch.setStandardErrorFile(QProcess::nullDevice());
    m_watch.start(m_watcher.first(), m_watcher.mid(1));
}

// The helper replaces its files whole, which ends the watch on them.
void Backend::follow() {
    if (m_state.isEmpty())
        return;
    bool added = false;
    for (const QString &path : {m_state, m_state + "/past.json", m_state + "/verdicts.json"}) {
        if (QFileInfo::exists(path) && !m_files.files().contains(path) && !m_files.directories().contains(path))
            added = m_files.addPath(path) || added;
    }
    if (added && m_loaded)
        m_soon.start();
}

QProcess *Backend::ask(const QStringList &words, int timeout, const Answer &then) {
    auto *process = new QProcess(this);
    auto *limit = new QTimer(process);
    limit->setSingleShot(true);
    connect(limit, &QTimer::timeout, process, &QProcess::kill);
    connect(process, &QProcess::finished, this, [this, process, then](int code, QProcess::ExitStatus status) {
        const QJsonDocument answer = QJsonDocument::fromJson(process->readAllStandardOutput());
        m_sending.removeOne(process);
        process->deleteLater();
        m_missing = false;
        then(status == QProcess::NormalExit && code == 0 && answer.isObject(), answer.object());
    });
    connect(process, &QProcess::errorOccurred, this, [this, process, then](QProcess::ProcessError error) {
        if (error != QProcess::FailedToStart)
            return; // finished() follows
        m_sending.removeOne(process);
        process->deleteLater();
        m_missing = true;
        then(false, {});
    });
    process->setStandardErrorFile(QProcess::nullDevice());
    limit->start(timeout);
    if (words.first() == "seen" || words.first() == "delete")
        m_sending << process;
    process->start(m_helper, words, QIODevice::ReadOnly);
    return process;
}

void Backend::setTrouble(const QString &trouble) {
    m_trouble = trouble;
    emit statusChanged();
}

void Backend::refresh() {
    if (m_refreshing) {
        m_again = true;
        return;
    }
    m_refreshing = true;
    const bool all = m_view == "all";
    if (all) {
        ask({"all"}, 60000, [this](bool ok, const QJsonObject &answer) {
            if (ok)
                m_all = answer["items"].toArray();
            else
                setTrouble(m_missing ? "helper" : "hey");
            rebuild();
        });
    }
    ask({"list"}, 30000, [this](bool ok, const QJsonObject &answer) {
        m_refreshing = false;
        if (ok) {
            take(answer);
            // What was said about a decision stays until the next one.
            if (m_trouble == "hey" || m_trouble == "helper")
                setTrouble("");
        } else {
            setTrouble(m_missing ? "helper" : "hey");
        }
        if (m_again) {
            m_again = false;
            refresh();
        } else if (ok && !m_retrySort.isActive()) {
            sortNew();
        }
    });
}

void Backend::take(const QJsonObject &answer) {
    m_items = answer["items"].toArray();
    m_left = answer["left"].toInt();
    m_loaded = true;
    rebuild();
    emit statusChanged();
}

// Claude reads what's new, a few threads at a time, so the list fills in.
void Backend::sortNew() {
    if (m_sorting || m_left == 0)
        return;
    m_sorting = true;
    emit statusChanged();
    ask({"sort"}, 180000, [this, before = m_left](bool ok, const QJsonObject &answer) {
        m_sorting = false;
        if (ok)
            take(answer);
        if (!ok || m_left >= before) {
            m_retrySort.start();
            setTrouble("claude");
            return;
        }
        if (m_trouble == "claude")
            setTrouble("");
        emit statusChanged();
        sortNew();
    });
}

// The mail as rows, in the order they're shown. A row is a heading, a thing
// with its mail (newest first), or a fold: many small matters as one card,
// until it's opened.
void Backend::rebuild() {
    QVector<QVariantMap> rows;
    QVariantMap counts;
    if (m_view == "all") {
        for (const QJsonValue &value : std::as_const(m_all)) {
            const QJsonObject item = value.toObject();
            QVariantMap row = card("all:" + QString::number(item["topic"].toInteger()), "mail", "all", {item});
            row["canClear"] = false; // these have no place in a box to act on
            rows << row;
        }
    }

    QList<Thing> things;
    QHash<QString, QList<QJsonObject>> folds;
    for (const QJsonValue &value : std::as_const(m_items)) {
        const QJsonObject item = value.toObject();
        const QJsonObject verdict = item["verdict"].toObject();
        if (m_gone.contains(markOf(item)))
            continue;
        const QString status = verdict["status"].toString();
        const bool sure = verdict["sure"].toBool();
        if (verdict.isEmpty()) {
            folds["new"] << item;
            continue;
        }
        if (status == "quiet" && sure) {
            const QString kind = verdict["kind"].toString();
            folds[kind == "offer" || kind == "newsletter" ? kind : "notice"] << item;
            continue;
        }
        QString name = verdict["thing"].toString();
        if (name.isEmpty() || status == "quiet")
            name = "mail-" + QString::number(item["id"].toInteger());
        auto thing = std::find_if(things.begin(), things.end(), [&](const Thing &t) { return t.name == name; });
        if (thing == things.end()) {
            things << Thing{name, status, verdict, {}, false};
            thing = things.end() - 1;
        } else if (status == "needs" && thing->state != "done" && thing->state != "needs") {
            // Newer news doesn't answer an older question.
            thing->state = status;
            thing->lead = verdict;
        }
        thing->items << item;
        thing->unsure = thing->unsure || !sure;
    }

    const qint64 now = QDateTime::currentSecsSinceEpoch();
    qint64 next = 0;
    static const QStringList states{"needs", "trouble", "moving", "unknown", "new", "done", "quiet"};
    for (const QString &state : states) {
        QVector<QVariantMap> section;
        int number = 0;
        for (const Thing &thing : std::as_const(things)) {
            // What Claude wasn't sure is quiet comes with what it couldn't place.
            const QString in = thing.state == "quiet" || !states.contains(thing.state) ? "unknown" : thing.state;
            if (in != state)
                continue;
            const qint64 left = secondsOf(thing.items.first()) + fade - now;
            if (state == "done" && left <= 0) {
                folds["old"] << thing.items;
                continue;
            }
            if (state == "done" && (next == 0 || left < next))
                next = left;
            QVariantMap row = card("thing:" + thing.name, "thing", state, thing.items);
            row["title"] = thing.lead["what"].toString();
            row["detail"] = thing.lead["detail"].toString();
            row["when"] = thing.lead["when"].toString();
            row["unsure"] = thing.unsure;
            section << row;
            ++number;
        }
        const QStringList mine = state == "new"     ? QStringList{"new"}
                                 : state == "done"  ? QStringList{"old"}
                                 : state == "quiet" ? QStringList{"offer", "newsletter", "notice"}
                                                    : QStringList{};
        for (const QString &fold : mine) {
            const QList<QJsonObject> items = folds.value(fold);
            if (items.isEmpty())
                continue;
            QVariantMap row = card("fold:" + fold, "fold", state, items);
            row["fold"] = fold;
            row["open"] = m_open.contains(fold);
            row["canClear"] = fold != "new"; // nobody has read these yet
            section << row;
            number += int(items.size());
            if (!m_open.contains(fold))
                continue;
            for (const QJsonObject &item : items) {
                QVariantMap mail = card("mail:" + QString::number(item["id"].toInteger()), "mail", state, {item});
                mail["inside"] = true;
                mail["canClear"] = fold != "new";
                section << mail;
            }
        }
        counts[state] = number;
        if (section.isEmpty() || m_view == "all")
            continue;
        QStringList marks;
        for (const QVariantMap &row : std::as_const(section))
            if (!row["inside"].toBool())
                marks << row["marks"].toStringList();
        QVariantMap heading = card("heading:" + state, "heading", state, {});
        heading["count"] = number;
        heading["marks"] = marks;
        heading["canClear"] = state == "done" || state == "quiet";
        rows << heading;
        rows << section;
    }
    m_fade.stop();
    if (next > 0)
        m_fade.start(int(qMin<qint64>(next + 1, fade)) * 1000);

    m_rows.fit(rows);
    if (counts != m_counts) {
        m_counts = counts;
        emit countsChanged();
    }
}

void Backend::setView(const QString &view) {
    if (view == m_view)
        return;
    m_view = view;
    rebuild();
    emit viewChanged();
    refresh();
}

QVariantMap Backend::held() const {
    if (m_heldMarks.isEmpty())
        return {};
    return {{"verb", m_heldVerb}, {"count", m_heldMarks.size()}};
}

void Backend::decide(const QString &verb, const QString &id) {
    const QVariantMap row = m_rows.get(m_rows.indexOf(id));
    const QStringList marks = row["marks"].toStringList();
    if ((verb != "seen" && verb != "delete") || !row["canClear"].toBool() || marks.isEmpty())
        return;
    send(); // one thing can be undone at a time
    m_heldVerb = verb;
    m_heldMarks = marks;
    for (const QString &mark : marks)
        m_gone << mark;
    m_holdTimer.start();
    if (m_letter.value("id") == id)
        closeLetter();
    setTrouble("");
    rebuild();
    emit heldChanged();
}

void Backend::undo() {
    m_holdTimer.stop();
    for (const QString &mark : std::as_const(m_heldMarks))
        m_gone.remove(mark);
    m_heldMarks.clear();
    rebuild();
    emit heldChanged();
}

void Backend::send() {
    m_holdTimer.stop();
    if (m_heldMarks.isEmpty())
        return;
    const QStringList marks = m_heldMarks;
    m_heldMarks.clear();
    emit heldChanged();
    ask(QStringList{m_heldVerb} + marks, 60000, [this, marks](bool ok, const QJsonObject &answer) {
        QStringList back = marks;
        if (ok) {
            back.clear();
            for (const QJsonValue &kept : answer["kept"].toArray())
                back << kept.toString();
        }
        for (const QString &mark : std::as_const(back))
            m_gone.remove(mark);
        if (!back.isEmpty())
            setTrouble(ok ? "news" : "undone");
        rebuild();
        m_soon.start();
    });
}

void Backend::finish() {
    send();
    const QList<QProcess *> sending = m_sending;
    for (QProcess *process : sending)
        process->waitForFinished(60000);
}

void Backend::toggle(const QString &fold) {
    if (!m_open.remove(fold))
        m_open << fold;
    rebuild();
}

void Backend::open(const QString &id) {
    const QVariantMap row = m_rows.get(m_rows.indexOf(id));
    const QStringList topics = row["topics"].toStringList();
    if (topics.isEmpty())
        return;
    m_letter = row;
    m_mails.clear();
    const int number = ++m_letterNumber;
    QHash<QString, QString> titles;
    for (const QJsonArray &items : {m_all, m_items})
        for (const QJsonValue &item : items)
            titles[QString::number(item["topic"].toInteger())] = item["title"].toString();
    for (int i = 0; i < topics.size(); ++i) {
        m_mails << Mail{topics[i], titles.value(topics[i]), {}, {}, false};
        ask({"read", topics[i]}, 30000, [this, number, i](bool ok, const QJsonObject &answer) {
            if (number != m_letterNumber)
                return; // another one was opened meanwhile
            m_mails[i].here = true;
            m_mails[i].trouble = ok ? "" : "hey";
            for (const QJsonValue &part : answer["parts"].toArray())
                m_mails[i].parts << QVariantMap{{"who", part["who"].toString()},
                                                {"email", part["email"].toString()},
                                                {"at", secondsOf(part.toObject()) * 1000},
                                                {"html", html(part["text"].toString())}};
            showLetter();
        });
    }
    showLetter();
}

void Backend::showLetter() {
    QVariantList mails;
    for (const Mail &mail : std::as_const(m_mails))
        mails << QVariantMap{{"title", mail.title}, {"trouble", mail.trouble}, {"parts", mail.parts}, {"here", mail.here}};
    m_letter["mails"] = mails;
    emit letterChanged();
}

void Backend::closeLetter() {
    ++m_letterNumber;
    m_letter.clear();
    m_mails.clear();
    emit letterChanged();
}

void Backend::fetchCosts() {
    ask({"costs"}, 10000, [this](bool ok, const QJsonObject &answer) {
        double usd = 0;
        int threads = 0;
        for (const QJsonValue &run : answer["runs"].toArray()) {
            usd += run["usd"].toDouble();
            threads += run["threads"].toInt();
        }
        m_costs = {{"known", ok}, {"usd", usd}, {"threads", threads}};
        emit costsChanged();
    });
}

// Mail is somebody else's text, so none of it is markup: only web addresses
// become links, and they say which site they go to.
QString Backend::html(const QString &text) {
    static const QRegularExpression address("https?://[^\\s<>\"]+");
    QString out;
    qsizetype at = 0;
    for (auto it = address.globalMatch(text); it.hasNext();) {
        const QRegularExpressionMatch match = it.next();
        QString link = match.captured();
        while (!link.isEmpty() && QString(".,;:!?)]}'").contains(link.back()))
            link.chop(1);
        const QUrl url(link);
        if (!url.isValid() || url.host().isEmpty())
            continue;
        QString shown = url.host() + (url.path() == "/" ? QString() : url.path());
        if (shown.size() > 48)
            shown = shown.left(47) + QChar(0x2026);
        out += text.mid(at, match.capturedStart() - at).toHtmlEscaped();
        out += "<a href=\"" + link.toHtmlEscaped() + "\">" + shown.toHtmlEscaped() + "</a>";
        at = match.capturedStart() + link.size();
    }
    out += text.mid(at).toHtmlEscaped();
    return "<div style=\"white-space: pre-wrap\">" + out.replace("\n", "<br>") + "</div>";
}
