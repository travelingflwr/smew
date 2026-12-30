#include "backend.h"

#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QUrl>
#include <csignal>
#include <sys/prctl.h>

namespace {

constexpr qint64 fade = 2 * 86400; // how long a finished thing keeps its own card
constexpr qint64 patience = 3 * 86400; // how long an answer somebody owes can take
constexpr qint64 stale = 86400; // after which an agent that says nothing isn't there
constexpr int githubPause = 5 * 60 * 1000;
constexpr int sortPause = 10 * 60 * 1000; // before asking Claude again after it failed

// A thread as it is now: the helper leaves it alone if it has news by then.
QString markOf(const QJsonObject &item) {
    if (item.contains("other"))
        return item["other"].toString() + "@" + item["at"].toString();
    return QString::number(item["id"].toInteger()) + "@" + item["at"].toString();
}

qint64 secondsOf(const QJsonObject &item) {
    const QDateTime at = QDateTime::fromString(item["at"].toString(), Qt::ISODate);
    return at.isValid() ? at.toSecsSinceEpoch() : 0;
}

// What every card says about the mail behind it.
QVariantMap card(const QString &id, const QString &kind, const QString &state, const QList<QJsonObject> &items) {
    QStringList who, marks, topics;
    bool unseen = false, texts = !items.isEmpty();
    for (const QJsonObject &item : items) {
        texts = texts && item["source"].toString() == "text"; // a conversation, not mail
        const QString name = item["who"].toString();
        if (!who.contains(name))
            who << name;
        marks << markOf(item);
        if (item["topic"].toInteger() > 0)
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
            {"who", QStringList(who.mid(0, 3)).join(", ") + (texts ? QStringLiteral(" · text") : QString())},
            {"more", who.size() > 3},
            {"count", items.size()},
            {"unseen", unseen},
            {"unsure", false},
            {"open", false},
            {"inside", false},
            {"mine", false}, // whether it asks if it was the owner
            {"holds", QVariantList()},
            {"brief", false}, // only its title, until it is picked
            {"fold", QString()},
            {"canClear", true},
            {"canDelete", true},
            {"why", QString()},
            {"answers", QStringList()}, // what could be answered with a click
            {"answerTo", QString()},    // the thread that an answer goes to
            {"answerMark", QString()},
            {"chase", QString()}, // who owes the owner an answer for too long
            {"source", QString()}, // empty for mail
            {"url", QString()},
            {"block", QString()},
            {"marks", marks},
            {"topics", topics}};
}

// How much room a card takes on the page, as src/RowCard.qml draws it.
double linesOf(const QVariantMap &row, int columns) {
    if (row["kind"] == "fold")
        return 2.2;
    const bool brief = row["brief"].toBool();
    const bool who = !brief || (row["unsure"].toBool() && row["state"] == "done");
    const qsizetype detail = brief ? 0 : row["detail"].toString().size();
    const bool chips = !row["answers"].toStringList().isEmpty() || !row["chase"].toString().isEmpty();
    return 1.2 + who + (chips ? 1.8 : 0) + qMin<qsizetype>(3, (detail + columns - 1) / columns);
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
            if (change == "ready" || change == "disconnected") {
                m_following = change == "ready";
                emit statusChanged();
            }
            if (change == "around") { // an agent moved, on the Mac
                if (!m_soonAround.isActive())
                    m_soonAround.start();
                continue;
            }
            news = news || (!change.isEmpty() && change != "disconnected");
        }
        if (news)
            m_soon.start();
    });
    connect(&m_watch, &QProcess::finished, this, [this] {
        m_following = false;
        emit statusChanged();
        m_retryWatch.start();
    });
    connect(&m_watch, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            m_retryWatch.start();
    });
    watch();

    m_forget.setSingleShot(true);
    m_forget.setInterval(120000);
    connect(&m_forget, &QTimer::timeout, this, [this] {
        m_dropped.clear();
        emit heldChanged();
    });

    connect(&m_files, &QFileSystemWatcher::fileChanged, &m_soon, qOverload<>(&QTimer::start));
    connect(&m_files, &QFileSystemWatcher::directoryChanged, this, [this](const QString &path) {
        follow();
        if (path != m_state && !m_soonAround.isActive())
            m_soonAround.start();
    });
    // Agents write down every step they take.
    m_soonAround.setSingleShot(true);
    m_soonAround.setInterval(2000);
    connect(&m_soonAround, &QTimer::timeout, this, &Backend::lookAround);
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
    QDir(m_state).mkdir("things"); // where other programs can leave theirs
    for (const QString &path : {m_state + "/things", QFileInfo(m_state).path() + "/agentpad/agents"})
        if (QFileInfo::exists(path) && !m_files.directories().contains(path))
            m_files.addPath(path);
    for (const QString &path : {m_state, m_state + "/past.json", m_state + "/verdicts.json"}) {
        if (QFileInfo::exists(path) && !m_files.files().contains(path) && !m_files.directories().contains(path))
            added = m_files.addPath(path) || added;
    }
    if (added && m_loaded)
        m_soon.start();
}

QProcess *Backend::ask(const QStringList &words, int timeout, const Answer &then, const QByteArray &input) {
    auto *process = new QProcess(this);
    auto *limit = new QTimer(process);
    limit->setSingleShot(true);
    connect(limit, &QTimer::timeout, process, &QProcess::kill);
    connect(process, &QProcess::finished, this, [this, process, then](int code, QProcess::ExitStatus status) {
        const QJsonDocument answer = QJsonDocument::fromJson(process->readAllStandardOutput());
        m_sending.removeOne(process);
        process->deleteLater();
        m_missing = false;
        m_away = code == 3 && status == QProcess::NormalExit; // smew-link says so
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
    if (words.first() == "seen" || words.first() == "delete" || words.first() == "send" || words.first() == "reply"
        || words.first() == "forward" || words.first() == "compose")
        m_sending << process;
    process->start(m_helper, words);
    process->write(input);
    process->closeWriteChannel();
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
    lookAround();
    const bool all = m_view == "all";
    if (all) {
        ask({"all"}, 60000, [this](bool ok, const QJsonObject &answer) {
            if (ok)
                m_all = answer["items"].toArray();
            else
                setTrouble(m_missing ? "helper" : m_away ? "away" : "hey");
            rebuild();
        });
    }
    ask({"list"}, 30000, [this](bool ok, const QJsonObject &answer) {
        m_refreshing = false;
        if (ok) {
            take(answer);
            // What was said about a decision stays until the next one.
            if (m_trouble == "hey" || m_trouble == "helper" || m_trouble == "away")
                setTrouble("");
        } else {
            setTrouble(m_missing ? "helper" : m_away ? "away" : "hey");
        }
        if (m_again) {
            m_again = false;
            refresh();
        } else if (ok && !m_retrySort.isActive()) {
            sortNew();
        }
    });
}

// What isn't mail: agents and what other programs left, at once, and GitHub now
// and then. Without an answer, what was known stays.
void Backend::lookAround() {
    ask({"around"}, 10000, [this](bool ok, const QJsonObject &answer) {
        if (!ok || m_others.value("around") == answer["things"].toArray())
            return;
        m_others["around"] = answer["things"].toArray();
        rebuild();
    });
    if (m_githubAsked.isValid() && m_githubAsked.elapsed() < githubPause)
        return;
    m_githubAsked.start();
    ask({"github"}, 30000, [this](bool ok, const QJsonObject &answer) {
        if (!ok)
            return;
        m_others["github"] = answer["things"].toArray();
        rebuild();
    });
}

void Backend::take(const QJsonObject &answer) {
    m_items = answer["items"].toArray();
    m_left = answer["left"].toInt();
    m_loaded = true;
    m_checked = QDateTime::currentMSecsSinceEpoch();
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
        // Sure or not, only the owner knows whether it was them.
        if (status == "quiet" && verdict["kind"].toString() == "access") {
            folds["access"] << item;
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
            things << Thing{name, status, verdict, {}, false, item};
            thing = things.end() - 1;
        } else if (status == "needs" && thing->state != "done" && thing->state != "needs") {
            // Newer news doesn't answer an older question.
            thing->state = status;
            thing->lead = verdict;
            thing->from = item;
        }
        thing->items << item;
        thing->unsure = thing->unsure || !sure;
    }

    // One alone says more as a card of its own.
    if (folds.value("access").size() == 1) {
        const QJsonObject item = folds.take("access").first();
        things << Thing{"mail-" + QString::number(item["id"].toInteger()), "unknown", item["verdict"].toObject(), {item}, false, item};
    }

    const qint64 now = QDateTime::currentSecsSinceEpoch();
    QStringList watching;
    for (Thing &thing : things) {
        // An answer that somebody has owed for days needs the owner again.
        if (thing.state != "moving" || thing.lead["waiting"].toString().isEmpty())
            continue;
        if (now - secondsOf(thing.items.first()) > patience) {
            thing.state = "needs";
            thing.chase = thing.lead["waiting"].toString();
        }
    }
    for (const QString &source : {QString("around"), QString("github")}) {
        for (const QJsonValue &value : std::as_const(m_others[source])) {
            QJsonObject other = value.toObject();
            QJsonObject item{{"other", other["id"]}, {"at", other["at"]}, {"who", other["who"]}, {"title", other["title"]}};
            if (m_gone.contains(markOf(item)))
                continue;
            if (other["source"] == "agent" && now - secondsOf(item) > stale)
                continue;
            other["what"] = other["title"];
            things << Thing{other["id"].toString(), other["state"].toString(), other, {item}, false, item};
        }
    }
    for (const Thing &thing : std::as_const(things))
        if (thing.state == "moving")
            watching << thing.lead["what"].toString();

    // The list keeps itself to one page: when it doesn't fit, what matters least
    // folds up first, and last of all the details go. What needs a person or went
    // wrong is always told in full.
    const QVector<QVariantMap> before = rows;
    qint64 next = 0;
    for (int squeeze = 0; squeeze <= 4; ++squeeze) {
        rows = before;
        counts.clear();
        next = 0;
        if (listed(things, folds, squeeze, rows, counts, next) <= m_pageLines || m_pageLines <= 0)
            break;
    }
    m_fade.stop();
    if (next > 0)
        m_fade.start(int(qMin<qint64>(next + 1, fade)) * 1000);

    m_rows.fit(rows);
    if (counts != m_counts || watching != m_watching) {
        m_counts = counts;
        m_watching = watching;
        emit countsChanged();
    }
}

// The things and folds as rows under their headings. Returns how many lines
// of text that takes, give or take.
double Backend::listed(const QList<Thing> &things, QHash<QString, QList<QJsonObject>> folds, int squeeze,
                       QVector<QVariantMap> &rows, QVariantMap &counts, qint64 &next) const {
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    double lines = 0;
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
            row["brief"] = state == "done" || (squeeze >= 4 && (state == "moving" || state == "unknown"));
            row["mine"] = thing.lead["kind"].toString() == "access";
            row["why"] = thing.lead["why"].toString();
            row["source"] = thing.lead["source"].toString();
            row["url"] = thing.lead["url"].toString();
            row["block"] = thing.lead["block"].toString();
            row["canDelete"] = row["source"].toString().isEmpty();
            if (row["source"] == "agent" && state == "moving")
                row["canClear"] = false; // it would be back at its next step
            row["chase"] = thing.chase;
            if (!row["topics"].toStringList().isEmpty()) {
                row["answerTo"] = QString::number(thing.from["topic"].toInteger());
                row["answerMark"] = markOf(thing.from);
            }
            QStringList answers;
            for (const QJsonValue &one : thing.lead["answers"].toArray())
                answers << one.toString();
            if (state == "needs" && thing.chase.isEmpty())
                row["answers"] = answers;
            section << row;
            ++number;
        }
        const QStringList mine = state == "new"       ? QStringList{"new"}
                                 : state == "unknown" ? QStringList{"access"}
                                 : state == "done"    ? QStringList{"old"}
                                 : state == "quiet"   ? QStringList{"offer", "newsletter", "notice"}
                                                      : QStringList{};
        for (const QString &fold : mine) {
            const QList<QJsonObject> items = folds.value(fold);
            if (items.isEmpty())
                continue;
            QVariantMap row = card("fold:" + fold, "fold", state, items);
            row["fold"] = fold;
            row["open"] = m_open.contains(fold);
            row["canClear"] = fold != "new"; // nobody has read these yet
            row["mine"] = fold == "access";
            section << row;
            number += fold == "access" ? 1 : int(items.size()); // one question
            if (!m_open.contains(fold))
                continue;
            for (const QJsonObject &item : items) {
                QVariantMap mail = card("mail:" + QString::number(item["id"].toInteger()), "mail", state, {item});
                mail["inside"] = true;
                if (fold == "access") // "Security alert" says nothing, twice
                    mail["title"] = item["verdict"].toObject()["what"].toString();
                mail["canClear"] = fold != "new";
                mail["mine"] = fold == "access";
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

        const bool folded = section.size() > 1 && squeeze >= (state == "quiet" ? 1 : state == "done" ? 2 : state == "moving" ? 3 : 99);
        if (folded) {
            // The fold stands in for the heading, and says what it holds.
            heading["id"] = "fold:" + state;
            heading["kind"] = "fold";
            heading["fold"] = state;
            heading["open"] = m_open.contains(state);
            QVariantList holds;
            for (const QVariantMap &row : std::as_const(section))
                if (!row["inside"].toBool())
                    holds << QVariantMap{{"fold", row["fold"]}, {"count", row["count"]}, {"title", row["title"]}};
            heading["holds"] = holds;
            for (QVariantMap &row : section)
                row["inside"] = true;
        }
        rows << heading;
        lines += folded ? 2.8 : 2;
        // What was opened by hand may run off the page.
        for (const QVariantMap &row : std::as_const(section))
            if (!row["inside"].toBool())
                lines += linesOf(row, m_pageColumns);
        if (!folded || m_open.contains(state))
            rows << section;
    }
    return lines;
}

void Backend::setPage(int lines, int columns) {
    if (lines == m_pageLines && columns == m_pageColumns)
        return;
    m_pageLines = lines;
    m_pageColumns = columns;
    rebuild();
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
    return {{"verb", m_heldVerb}, {"count", m_heldMarks.size()}, {"to", m_heldVerb == "send" ? (m_sent["to"].toStringList() + m_sent["cc"].toStringList()).join(", ") : QString()},
            {"kind", m_heldVerb == "send" ? m_sent["kind"].toString() : QString()}};
}

void Backend::decide(const QString &verb, const QString &id) {
    const QVariantMap row = m_rows.get(m_rows.indexOf(id));
    QStringList marks = row["marks"].toStringList();
    if (verb == "delete") // only mail can be
        marks.removeIf([](const QString &mark) { return mark.startsWith("x:"); });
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
    if (m_heldMarks.isEmpty()) {
        if (m_dropped.isEmpty())
            return;
        m_sent = m_dropped;
        m_dropped.clear();
        emit heldChanged();
        bringBack();
        return;
    }
    m_holdTimer.stop();
    for (const QString &mark : std::as_const(m_heldMarks))
        m_gone.remove(mark);
    m_heldMarks.clear();
    rebuild();
    emit heldChanged();
    if (m_heldVerb == "send")
        bringBack();
}

// An answer that wasn't sent, back beside its mail as it was written.
void Backend::bringBack() {
    const QVariantMap draft = m_sent;
    m_sent.clear();
    if (draft.isEmpty())
        return;
    if (draft["kind"] == "new")
        closeLetter();
    else
        openRow(draft["row"].toMap());
    ++m_draftNumber;
    m_draft = draft;
    m_draft["state"] = "ready";
    emit draftChanged();
}

void Backend::send() {
    m_holdTimer.stop();
    if (m_heldMarks.isEmpty())
        return;
    const QStringList marks = m_heldMarks;
    m_heldMarks.clear();
    emit heldChanged();
    QByteArray input;
    const bool letter = m_heldVerb == "send";
    if (letter)
        input = QJsonDocument(QJsonObject{{"text", m_sent["text"].toString()},
                                          {"subject", m_sent["subject"].toString()},
                                          {"from", m_sent["from"].toString()},
                                          {"to", QJsonArray::fromStringList(m_sent["to"].toStringList())},
                                          {"cc", QJsonArray::fromStringList(m_sent["cc"].toStringList())}})
                    .toJson(QJsonDocument::Compact);
    ask(letter ? m_sent["command"].toStringList() : QStringList{m_heldVerb} + marks, 60000, [this, marks, letter, sent = m_sent](bool ok, const QJsonObject &answer) {
        QStringList back = marks;
        if (ok) {
            back.clear();
            for (const QJsonValue &kept : answer["kept"].toArray())
                back << kept.toString();
        }
        for (const QString &mark : std::as_const(back))
            m_gone.remove(mark);
        if (!back.isEmpty())
            setTrouble(letter && !ok ? "unsent" : ok ? "news" : "undone");
        rebuild();
        if (letter && back.isEmpty())
            m_sent.clear();
        if (letter && !back.isEmpty() && m_draft.isEmpty()) {
            m_sent = sent;
            bringBack();
        }
        m_soon.start();
    }, input);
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
    if (!row["url"].toString().isEmpty())
        emit wantsUrl(row["url"].toString());
    else if (!row["block"].toString().isEmpty())
        ask({"go", row["block"].toString()}, 10000, [](bool, const QJsonObject &) {});
    if (!topics.isEmpty())
        openRow(row);
}

void Backend::openRow(const QVariantMap &row) {
    const QStringList topics = row["topics"].toStringList();
    clearDraft();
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
            if (const QJsonArray parts = answer["parts"].toArray(); !parts.isEmpty())
                m_mails[i].newest = parts.last()["at"].toString();
            showLetter();
        });
        readFiles(i, number);
    }
    showLetter();
}

// What's attached, from HEY. Pictures that a mail only points to on the web stay
// there: fetching one tells the sender that it was read.
void Backend::readFiles(int i, int number) {
    ask({"files", m_mails[i].topic}, 30000, [this, i, number](bool ok, const QJsonObject &answer) {
        if (number != m_letterNumber || !ok)
            return;
        static const QStringList shown{"image/png", "image/jpeg", "image/gif", "image/webp"};
        for (const QJsonValue &file : answer["files"].toArray()) {
            const QString kind = file["kind"].toString();
            m_mails[i].files << QVariantMap{{"id", file["id"].toString()}, {"name", file["name"].toString()}, {"kind", kind},
                                            {"size", file["size"].toInteger()}, {"picture", shown.contains(kind) && file["size"].toInteger() < 11000000}, {"source", QString()}};
        }
        if (m_mails[i].files.isEmpty())
            return;
        showLetter();
        readFile(i, 0, number);
    });
}

// One after the other, so that a full album doesn't keep the rest waiting.
void Backend::readFile(int i, int n, int number) {
    while (n < m_mails[i].files.size() && !m_mails[i].files[n].toMap()["picture"].toBool())
        ++n;
    if (n >= m_mails[i].files.size())
        return;
    ask({"file", m_mails[i].files[n].toMap()["id"].toString()}, 60000, [this, i, n, number](bool ok, const QJsonObject &answer) {
        if (number != m_letterNumber)
            return;
        QVariantMap file = m_mails[i].files[n].toMap();
        if (ok)
            file["source"] = "data:" + file["kind"].toString() + ";base64," + answer["data"].toString();
        else
            file["picture"] = false;
        m_mails[i].files[n] = file;
        showLetter();
        readFile(i, n + 1, number);
    });
}

void Backend::showLetter() {
    QVariantList mails;
    for (const Mail &mail : std::as_const(m_mails))
        mails << QVariantMap{{"title", mail.title}, {"trouble", mail.trouble}, {"parts", mail.parts}, {"here", mail.here}, {"files", mail.files}};
    m_letter["mails"] = mails;
    m_letter["canAnswer"] = !begin("answer").isEmpty();
    m_letter["canForward"] = !begin("forward").isEmpty();
    emit letterChanged();
}

void Backend::closeLetter() {
    ++m_letterNumber;
    m_letter.clear();
    m_mails.clear();
    clearDraft();
    emit letterChanged();
}

void Backend::answer(const QString &id, const QString &words) {
    if (m_letter.value("id") != id)
        open(id);
    if (m_letter.value("id") != id || begin("answer").isEmpty())
        return;
    const int number = ++m_draftNumber;
    m_draft = begin("answer");
    m_draft["state"] = words.trimmed().isEmpty() ? "ask" : "writing";
    m_draft["words"] = words.trimmed();
    emit draftChanged();
    if (m_draft["state"] == "ask")
        return;
    ask({"draft", m_draft["topic"].toString()}, 150000, [this, number](bool ok, const QJsonObject &answer) {
        if (number != m_draftNumber)
            return; // it was dropped, or asked for again
        m_draft["state"] = ok ? "ready" : "trouble";
        for (const char *key : {"text", "subject", "from"})
            m_draft[key] = answer[key].toString();
        for (const char *key : {"to", "cc"})
            m_draft[key] = answer[key].toVariant().toStringList();
        emit draftChanged();
    }, words.trimmed().toUtf8());
}

// A letter about the open mail, or nothing when it isn't here yet. An answer to a row
// takes that row off the list; anything else says which message was on the screen.
QVariantMap Backend::begin(const QString &kind) const {
    if (m_mails.isEmpty())
        return {};
    const QString to = m_letter.value("answerTo").toString();
    int at = 0;
    for (int i = 0; i < m_mails.size(); ++i)
        if (m_mails[i].topic == to)
            at = i;
    QVariantMap row = m_letter;
    row.remove("mails");
    QVariantMap draft{{"kind", kind}, {"id", m_letter["id"]}, {"row", row}, {"state", "ready"}, {"words", ""}, {"topic", m_mails[at].topic}, {"text", ""},
                      {"subject", m_mails[at].title}, {"from", ""}, {"to", QStringList()}, {"cc", QStringList()}, {"mark", "draft"}, {"byHand", false}, {"failed", false}};
    if (kind == "answer" && !to.isEmpty()) {
        draft["mark"] = m_letter["answerMark"];
        draft["command"] = QStringList{"send", m_letter["answerMark"].toString()};
    } else {
        if (m_mails[at].newest.isEmpty())
            return {};
        draft["command"] = QStringList{kind == "answer" ? "reply" : "forward", m_mails[at].topic + "@" + m_mails[at].newest};
    }
    return draft;
}

void Backend::answerByHand() {
    const QVariantMap draft = begin("answer");
    if (draft.isEmpty())
        return;
    const int number = ++m_draftNumber;
    m_draft = draft;
    m_draft["state"] = "writing";
    m_draft["byHand"] = true;
    emit draftChanged();
    ask({"envelope", draft["topic"].toString()}, 30000, [this, number](bool ok, const QJsonObject &answer) {
        if (number != m_draftNumber)
            return;
        m_draft["state"] = ok ? "ready" : "trouble";
        for (const char *key : {"subject", "from"})
            m_draft[key] = answer[key].toString();
        for (const char *key : {"to", "cc"})
            m_draft[key] = answer[key].toVariant().toStringList();
        emit draftChanged();
    });
}

void Backend::forward() {
    const QVariantMap draft = begin("forward");
    if (draft.isEmpty())
        return;
    ++m_draftNumber;
    m_draft = draft;
    m_draft["byHand"] = true;
    emit draftChanged();
    fetchPeople();
}

void Backend::compose() {
    if (!m_draft.isEmpty())
        return;
    if (!m_letter.isEmpty())
        closeLetter();
    ++m_draftNumber;
    m_draft = {{"kind", "new"}, {"id", ""}, {"state", "ready"}, {"words", ""}, {"text", ""}, {"subject", ""}, {"from", m_senders.value(0)}, {"to", QStringList()},
               {"cc", QStringList()}, {"mark", "draft"}, {"command", QStringList{"compose"}}, {"byHand", false}, {"failed", false}};
    emit draftChanged();
    fetchPeople();
}

void Backend::write(const QString &words, const QVariantMap &now) {
    if (m_draft.value("kind") != "new" || m_draft.value("state") != "ready" || words.trimmed().isEmpty())
        return;
    const int number = ++m_draftNumber;
    m_draft.insert(now);
    m_draft["state"] = "writing";
    m_draft["words"] = words.trimmed();
    m_draft["failed"] = false;
    emit draftChanged();
    const QJsonObject wish{{"to", QJsonArray::fromStringList(m_draft["to"].toStringList())}, {"subject", m_draft["subject"].toString()}, {"words", words.trimmed()}};
    ask({"write"}, 150000, [this, number](bool ok, const QJsonObject &answer) {
        if (number != m_draftNumber)
            return;
        m_draft["state"] = "ready";
        m_draft["failed"] = !ok;
        if (ok) {
            m_draft["text"] = answer["text"].toString();
            m_draft["subject"] = answer["subject"].toString();
        }
        emit draftChanged();
    }, QJsonDocument(wish).toJson(QJsonDocument::Compact));
}

void Backend::fetchPeople() {
    if (m_askedPeople)
        return;
    m_askedPeople = true;
    ask({"people"}, 60000, [this](bool ok, const QJsonObject &answer) {
        m_askedPeople = ok;
        if (!ok)
            return;
        m_people.clear();
        for (const QJsonValue &one : answer["people"].toArray()) {
            // A comma would make two people of one.
            static const QRegularExpression odd("[,<>\"\n]");
            const QString email = one["email"].toString(), name = one["name"].toString().remove(odd).trimmed();
            m_people << (name.isEmpty() || name == email ? email : name + " <" + email + ">");
        }
        m_senders = answer["from"].toVariant().toStringList();
        emit peopleChanged();
    });
}

QStringList Backend::split(const QString &line) {
    static const QRegularExpression between("[,;\n]");
    QStringList out;
    for (const QString &one : line.split(between))
        if (!one.trimmed().isEmpty())
            out << one.trimmed();
    return out;
}

// The same as the helper's, which has the last word.
bool Backend::address(const QString &text) {
    static const QRegularExpression good("^(?:[^<>]*<)?(?!-)[^\\s@,;<>\"]+@[^\\s@,;<>\".]+(?:\\.[^\\s@,;<>\".]+)+>?$");
    // Only a conversation has a phone number, and the server sends it to nobody else.
    static const QRegularExpression number("^(?:[^<>]*<)?\\+?[0-9]{3,15}>?$");
    return (good.match(text).hasMatch() || number.match(text).hasMatch()) && text.contains('<') == text.endsWith('>');
}

QStringList Backend::suggest(const QString &line) const {
    const QString last = line.mid(line.lastIndexOf(',') + 1).trimmed().toLower();
    QStringList out;
    if (last.isEmpty() || last.endsWith('>'))
        return out;
    const QStringList there = split(line);
    for (const QString &one : m_people) {
        const QString low = one.toLower();
        if (!there.contains(one) && low != last && (low.startsWith(last) || low.contains(" " + last) || low.contains("<" + last)))
            out << one;
        if (out.size() == 4)
            break;
    }
    return out;
}

QString Backend::complete(const QString &line, const QString &person) const {
    const qsizetype comma = line.lastIndexOf(',');
    return (comma < 0 ? QString() : line.left(comma + 1) + " ") + person + ", ";
}

QString Backend::lacking(const QVariantMap &now) const {
    QVariantMap draft = m_draft;
    draft.insert(now);
    for (const QString &one : draft["to"].toStringList() + draft["cc"].toStringList())
        if (!address(one))
            return "address";
    if (draft["to"].toStringList().isEmpty())
        return "people";
    if (draft["kind"] == "new" && draft["subject"].toString().trimmed().isEmpty())
        return "subject";
    return draft["text"].toString().trimmed().isEmpty() && draft["kind"] != "forward" ? "words" : "";
}

void Backend::clearDraft() {
    ++m_draftNumber;
    if (m_draft.isEmpty())
        return;
    m_draft.clear();
    emit draftChanged();
}

void Backend::dropDraft(const QVariantMap &now) {
    if (!now.isEmpty() && m_draft.value("state") == "ready"
        && (!now["text"].toString().trimmed().isEmpty() || (m_draft["kind"] != "answer" && !now["to"].toStringList().isEmpty()))) {
        m_dropped = m_draft;
        m_dropped.insert(now);
        m_forget.start();
        emit heldChanged();
    }
    clearDraft();
}

// It waits like any other decision, so there's time to take it back.
void Backend::sendDraft(const QVariantMap &now) {
    if (m_draft.value("state") != "ready" || !lacking(now).isEmpty())
        return;
    QVariantMap draft = m_draft;
    draft.insert(now);
    send(); // what was held before
    m_sent = draft;
    m_heldVerb = "send";
    m_heldMarks = QStringList{draft["mark"].toString()};
    m_gone << m_heldMarks.first();
    m_holdTimer.start();
    closeLetter();
    setTrouble("");
    rebuild();
    emit heldChanged();
}

void Backend::takeRules(bool ok, const QJsonObject &answer) {
    if (!ok) {
        setTrouble("rules");
        return;
    }
    m_rules = answer["rules"].toVariant().toStringList();
    emit rulesChanged();
}

void Backend::fetchRules() {
    ask({"rules"}, 10000, [this](bool ok, const QJsonObject &answer) { takeRules(ok, answer); });
}

void Backend::teach(const QString &rule, const QString &about) {
    QString said = rule.simplified();
    if (said.isEmpty())
        return;
    // The sender's name is theirs to choose, so it's kept short and in quotes.
    QString name = about.simplified().left(40);
    name.remove('"');
    if (!name.isEmpty())
        said += " (said about mail from \"" + name + "\")";
    ask({"rule"}, 150000, [this](bool ok, const QJsonObject &answer) {
        takeRules(ok, answer);
        if (ok)
            refresh();
    }, said.toUtf8());
}

void Backend::forget(int rule) {
    ask({"forget", QString::number(rule)}, 150000, [this](bool ok, const QJsonObject &answer) {
        takeRules(ok, answer);
        if (ok)
            refresh();
    });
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
