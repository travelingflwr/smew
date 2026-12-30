#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQmlProperty>
#include <QQuickItem>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QScopedPointer>
#include <QTemporaryDir>
#include <QtTest>

#include "backend.h"
#include "theme.h"
#include "translator.h"

namespace {

bool write(const QString &path, const QByteArray &contents) {
    QFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(contents) == contents.size();
}

int lines(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll().count('\n') : 0;
}

// The window's item with this objectName. What a Repeater, ListView or Loader
// makes isn't a QObject child of the window, so findChild never finds it; walk
// the items instead. Popups aren't items: find those with findChild.
QQuickItem *item(QQuickItem *from, const QString &name) {
    for (auto *child : from->childItems()) {
        if (child->objectName() == name)
            return child;
        if (auto *found = item(child, name))
            return found;
    }
    return nullptr;
}

// A hyprctl that answers with response.json beside it and counts its calls.
QString fakeHyprctl(const QString &directory) {
    const QString command = directory + "/hyprctl";
    write(command, "#!/bin/bash\necho >> '" + directory.toUtf8() + "/calls'\ncat '" + directory.toUtf8()
                       + "/response.json'\n");
    QFile::setPermissions(command, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
    return command;
}

QJsonObject readCatalog(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(file.readAll()).object() : QJsonObject();
}

// The placeholders in a text, sorted: %1 to %99, and the count (%n, %Ln).
QStringList placeholders(const QString &text) {
    static const QRegularExpression placeholder("%L?(?:[1-9][0-9]?|n)");
    QStringList found;
    for (auto it = placeholder.globalMatch(text); it.hasNext();)
        found << it.next().captured();
    found.sort();
    return found;
}

// Every text the sources hand to qsTr() or tr(), and whether a call passes it
// a count. It walks the code a token at a time, so a string never hides a
// comment or the other way round, C++'s adjacent literals join, and QML's
// single quotes count. A text that isn't a literal can't be in a catalog.
QMap<QString, bool> translatables(const QString &folder, QStringList *problems) {
    QMap<QString, bool> found;
    for (const QFileInfo &info : QDir(folder).entryInfoList({"*.qml", "*.js", "*.cpp", "*.h"}, QDir::Files)) {
        QFile file(info.filePath());
        if (!file.open(QIODevice::ReadOnly))
            continue;
        const QString code = QString::fromUtf8(file.readAll());
        qsizetype i = 0;
        auto literal = [&](QString *text) {
            const QChar quote = code[i++];
            for (; i < code.size() && code[i] != quote; ++i) {
                if (code[i] == '\\' && i + 1 < code.size()) {
                    const QChar escaped = code[++i];
                    const int digits = escaped == 'u' ? 4 : escaped == 'x' ? 2 : 0;
                    bool hex = false;
                    const ushort unit = code.mid(i + 1, digits).toUShort(&hex, 16);
                    if (digits && hex) {
                        *text += QChar(unit);
                        i += digits;
                    } else {
                        *text += escaped == 'n' ? QChar('\n') : escaped == 't' ? QChar('\t') : escaped;
                    }
                } else {
                    *text += code[i];
                }
            }
            ++i;
        };
        auto skipSpace = [&] {
            while (i < code.size() && code[i].isSpace())
                ++i;
        };
        while (i < code.size()) {
            const QChar c = code[i];
            if (code.mid(i, 2) == "//") {
                i = code.indexOf('\n', i);
                if (i < 0)
                    break;
            } else if (code.mid(i, 2) == "/*") {
                i = code.indexOf("*/", i + 2);
                if (i < 0)
                    break;
                i += 2;
            } else if (c == '"' || c == '\'') {
                QString skipped;
                literal(&skipped);
            } else if (c.isLetter() || c == '_') {
                const qsizetype start = i;
                while (i < code.size() && (code[i].isLetterOrNumber() || code[i] == '_'))
                    ++i;
                const QString word = code.mid(start, i - start);
                skipSpace();
                if ((word != "qsTr" && word != "tr") || i >= code.size() || code[i] != '(')
                    continue;
                ++i;
                skipSpace();
                if (i >= code.size() || (code[i] != '"' && code[i] != '\'')) {
                    *problems << info.fileName() + ": not a literal: " + code.mid(start, 40);
                    continue;
                }
                QString text;
                do {
                    literal(&text);
                    skipSpace();
                } while (i < code.size() && code[i] == '"');
                // The arguments after the text, to the call's closing parenthesis.
                int depth = 0, commas = 0;
                while (i < code.size()) {
                    const QChar d = code[i];
                    if (d == '"' || d == '\'') {
                        QString skipped;
                        literal(&skipped);
                        continue;
                    }
                    if (d == '(' || d == '[' || d == '{')
                        ++depth;
                    else if ((d == ')' || d == ']' || d == '}') && depth-- == 0)
                        break;
                    else if (d == ',' && depth == 0)
                        ++commas;
                    ++i;
                }
                found[text] = found.value(text) || commas >= 2;
            } else {
                ++i;
            }
        }
    }
    return found;
}

} // namespace

class SmewTests : public QObject {
    Q_OBJECT

private slots:
    void initTestCase() { QQuickStyle::setStyle("Material"); }

    // The helper's made-up mail, in a folder of its own that logs what reaches HEY.
    void init() {
        m_dir.reset(new QTemporaryDir);
        qputenv("SMEW_LOG", (m_dir->path() + "/log").toUtf8());
        qputenv("XDG_CONFIG_HOME", m_dir->path().toUtf8());
        qunsetenv("SMEW_FAKE");
    }

    void rowsAreThingsUnderTheirState() {
        Backend backend(fakeHelper());
        QCOMPARE(ids(backend), QStringList());
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        QCOMPARE(ids(backend), (QStringList{"heading:needs", "thing:cabin", "heading:trouble", "thing:bill-power",
                                            "heading:moving", "thing:package-boots", "heading:unknown", "thing:mail-6",
                                            "heading:done", "thing:refund", "fold:old", "heading:quiet", "fold:offer",
                                            "fold:newsletter"}));
        const QVariantMap boots = row(backend, "thing:package-boots");
        QCOMPARE(boots["count"].toInt(), 2);
        QCOMPARE(boots["title"].toString(), QString("Boots arrive Tuesday"));
        QCOMPARE(row(backend, "heading:quiet")["marks"].toStringList().size(), 3);
        QCOMPARE(backend.counts()["needs"].toInt(), 1);

        backend.toggle("offer");
        QVERIFY(ids(backend).contains("mail:10"));
        QCOMPARE(row(backend, "heading:quiet")["marks"].toStringList().size(), 3);
        backend.toggle("offer");
        QVERIFY(!ids(backend).contains("mail:10"));
    }

    // A click writes an answer to look at. Only sendDraft() sends, after a while.
    void anAnswerIsWrittenShownAndThenSent() {
        qputenv("SMEW_FAKE", "answers");
        Backend backend(fakeHelper());
        backend.setHoldTime(300);
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        QCOMPARE(row(backend, "thing:cabin")["answers"].toStringList().size(), 2);
        backend.answer("thing:cabin", "Saturday works");
        QCOMPARE(backend.draft()["state"].toString(), QString("writing"));
        QCOMPARE(backend.letter()["id"].toString(), QString("thing:cabin"));
        QTRY_COMPARE(backend.draft()["state"].toString(), QString("ready"));
        QTest::qWait(500);
        QCOMPARE(log(), QStringList{"draft 103 Saturday works"});

        // Taken back, it's as it was written.
        backend.sendDraft("Saturday, 10 o'clock.");
        QVERIFY(backend.draft().isEmpty());
        QVERIFY(!ids(backend).contains("thing:cabin"));
        QCOMPARE(backend.held()["to"].toString(), QString("Maren Holt <maren@example.com>"));
        backend.undo();
        QCOMPARE(backend.draft()["text"].toString(), QString("Saturday, 10 o'clock."));
        QVERIFY(ids(backend).contains("thing:cabin"));
        QTest::qWait(500);
        QCOMPARE(log().size(), 1);

        backend.sendDraft("Saturday it is.");
        QTRY_COMPARE(log().size(), 2);
        QCOMPARE(log().last(), QString("send 3 Maren Holt <maren@example.com> Saturday it is."));
        QTest::qWait(500);
        QCOMPARE(log().size(), 2); // once
    }

    void anAnswerThatWasNotSentComesBack() {
        qputenv("SMEW_FAKE", "unsent");
        Backend backend(fakeHelper());
        backend.setHoldTime(50);
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        backend.answer("thing:cabin", "Saturday works");
        QTRY_COMPARE(backend.draft()["state"].toString(), QString("ready"));
        backend.sendDraft("My own words.");
        QTRY_COMPARE(backend.trouble(), QString("unsent"));
        QTRY_COMPARE(backend.draft()["text"].toString(), QString("My own words."));
        // An answer that was dropped can't be sent, nor one without text.
        backend.sendDraft("  ");
        backend.dropDraft();
        backend.sendDraft("Again");
        QTest::qWait(300);
        QCOMPARE(log().filter("send").size(), 1);
    }

    // Any mail can be answered or passed on, but only the message that was on the screen.
    void anyMailCanBeAnsweredByHandAndPassedOn() {
        qputenv("SMEW_FAKE", "answers");
        Backend backend(fakeHelper());
        backend.setHoldTime(50);
        backend.setView("all");
        QTRY_VERIFY(ids(backend).contains("all:150"));
        backend.open("all:150");
        QCOMPARE(backend.letter()["canForward"].toBool(), false); // it isn't here yet
        QTRY_COMPARE(backend.letter()["canForward"].toBool(), true);
        backend.answerByHand();
        QTRY_COMPARE(backend.draft()["state"].toString(), QString("ready"));
        QCOMPARE(backend.draft()["to"].toStringList(), QStringList{"Maren Holt <maren@example.com>"});
        backend.sendDraft("By hand");
        QTRY_COMPARE(log().size(), 1);
        QVERIFY2(log()[0].startsWith("reply 150@2") && log()[0].endsWith("| By hand"), qPrintable(log()[0]));

        backend.open("all:150");
        QTRY_COMPARE(backend.letter()["canForward"].toBool(), true);
        backend.forward();
        backend.sendDraft(""); // to nobody
        QCOMPARE(backend.held()["count"].toInt(), 0);
        backend.sendDraft(QVariantMap{{"to", QStringList{"sam@example.com"}}});
        QCOMPARE(backend.held()["kind"].toString(), QString("forward"));
        QTRY_COMPARE(log().size(), 2);
        QVERIFY(log()[1].startsWith("forward 150@2") && log()[1].contains(" sam@example.com "));
    }

    void aNewLetterIsWrittenPutAwayTakenBackAndSent() {
        qputenv("SMEW_FAKE", "answers");
        Backend backend(fakeHelper());
        backend.setHoldTime(300);
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        backend.compose();
        QTRY_COMPARE(backend.senders().value(0), QString("me@example.com"));
        QCOMPARE(backend.suggest("bo"), QStringList{"Boot Store <boots@example.com>"});
        QCOMPARE(backend.suggest("Ann <a@example.com>, re"), QStringList{"Sam Reed <sam@example.com>"});
        QCOMPARE(backend.complete("Ann <a@example.com>, re", "Sam Reed <sam@example.com>"), QString("Ann <a@example.com>, Sam Reed <sam@example.com>, "));
        QCOMPARE(backend.lacking({}), QString("people"));
        QCOMPARE(backend.lacking({{"to", QStringList{"Ann"}}}), QString("address"));
        const QStringList ann{"Ann <ann@example.com>"};
        QCOMPARE(backend.lacking({{"to", ann}}), QString("subject"));
        backend.write("the boat is ready", {{"to", ann}});
        QTRY_COMPARE(backend.draft()["state"].toString(), QString("ready"));
        QCOMPARE(backend.draft()["to"].toStringList(), ann);
        QCOMPARE(backend.draft()["subject"].toString(), QString("About that"));
        const QVariantMap now{{"to", ann}, {"cc", QStringList()}, {"subject", "About that"}, {"text", "My words"}};
        backend.dropDraft(now);
        QVERIFY(backend.dropped() && backend.draft().isEmpty());
        backend.undo();
        QCOMPARE(backend.draft()["text"].toString(), QString("My words"));
        backend.sendDraft(now);
        backend.undo();
        QTest::qWait(500);
        QCOMPARE(log().size(), 1); // only what Claude was asked
        QCOMPARE(backend.draft()["text"].toString(), QString("My words"));
        backend.sendDraft(now);
        QTRY_COMPARE(log().size(), 2);
        QCOMPARE(log()[1], QString("compose Ann <ann@example.com> About that | My words"));
    }

    void addresses() {
        for (const char *good : {"ann@example.com", "Ann <ann@example.com>"}) QVERIFY2(Backend::address(good), good);
        for (const char *bad : {"", "Ann", "ann@", "@example.com", "ann@example", "-a@example.com", "a b@example.com", "Ann <ann>", "a@b@example.com", "Ann <ann@example.com"})
            QVERIFY2(!Backend::address(bad), bad);
    }

    void picturesComeWithTheMail() {
        qputenv("SMEW_FAKE", "answers");
        Backend backend(fakeHelper());
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        backend.open("thing:cabin");
        auto files = [&] { return backend.letter()["mails"].toList().value(0).toMap()["files"].toList(); };
        QTRY_VERIFY(files().size() == 2 && files()[0].toMap()["source"].toString().startsWith("data:image/png;base64,"));
        QCOMPARE(files()[1].toMap()["picture"].toBool(), false);
    }

    void whoOwesAnAnswerForDaysNeedsYou() {
        qputenv("SMEW_FAKE", "answers");
        Backend backend(fakeHelper());
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        QCOMPARE(row(backend, "thing:roof-quote")["state"].toString(), QString("needs"));
        QCOMPARE(row(backend, "thing:roof-quote")["chase"].toString(), QString("Sam"));
        QCOMPARE(row(backend, "thing:keys")["state"].toString(), QString("moving"));
        QVERIFY(backend.watching().contains("Kim is bringing the keys"));
    }

    // Agents and pull requests are things too, but they aren't mail.
    void notOnlyMailIsOnTheList() {
        qputenv("SMEW_FAKE", "answers");
        Backend backend(fakeHelper());
        backend.setHoldTime(50);
        QSignalSpy urls(&backend, &Backend::wantsUrl);
        backend.refresh();
        QTRY_VERIFY(ids(backend).contains("thing:x:agent-1"));
        QTRY_VERIFY(ids(backend).contains("thing:x:github-ann/kit-5"));
        QVERIFY(!ids(backend).contains("thing:x:agent-2")); // silent for days
        const QVariantMap pull = row(backend, "thing:x:github-ann/kit-5");
        QCOMPARE(pull["state"].toString(), QString("trouble"));
        backend.open(pull["id"].toString());
        QCOMPARE(urls.size(), 1);
        QVERIFY(backend.letter().isEmpty());
        backend.open("thing:x:agent-1");
        QTRY_VERIFY(log().contains("go block:1"));
        backend.answer("thing:x:agent-1", "hello");
        QVERIFY(backend.draft().isEmpty());
        backend.decide("delete", pull["id"].toString()); // can't be
        QVERIFY(ids(backend).contains("thing:x:github-ann/kit-5"));
        backend.decide("seen", pull["id"].toString());
        QVERIFY(!ids(backend).contains("thing:x:github-ann/kit-5"));
        QTRY_VERIFY(!log().filter("seen x:github").isEmpty());
        QVERIFY(log().filter("draft").isEmpty());
    }

    void rulesAreKeptAndForgotten() {
        Backend backend(fakeHelper());
        backend.teach("  ");
        backend.teach("Receipts are never news", "The \"Shop\"");
        QTRY_COMPARE(backend.rules(), QStringList{"Receipts are never news (said about mail from \"The Shop\")"});
        backend.forget(0);
        QTRY_COMPARE(backend.rules(), QStringList());
    }

    // On a short page the least important folds first, and what needs you never does.
    void theListKeepsToOnePage() {
        Backend backend(fakeHelper());
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        const QStringList whole = ids(backend);
        backend.setPage(200, 100);
        QCOMPARE(ids(backend), whole);
        backend.setPage(28, 100);
        QVERIFY(ids(backend).contains("fold:quiet"));
        QVERIFY(!ids(backend).contains("heading:quiet"));
        QVERIFY(ids(backend).contains("thing:refund"));
        QCOMPARE(row(backend, "fold:quiet")["marks"].toStringList().size(), 3);
        QCOMPARE(row(backend, "fold:quiet")["holds"].toList().size(), 2);
        backend.setPage(3, 100);
        QVERIFY(ids(backend).contains("fold:done"));
        for (const char *stays : {"thing:cabin", "thing:bill-power", "thing:package-boots", "thing:mail-6"})
            QVERIFY(ids(backend).contains(stays));
        QCOMPARE(backend.counts()["quiet"].toInt(), 3);
        QVERIFY(row(backend, "thing:package-boots")["brief"].toBool());
        QVERIFY(!row(backend, "thing:cabin")["brief"].toBool());
        QVERIFY(!row(backend, "thing:bill-power")["brief"].toBool());
        // Opening one shows what it holds, and squeezes nothing else.
        backend.toggle("quiet");
        QVERIFY(ids(backend).contains("fold:offer"));
        backend.toggle("offer");
        QVERIFY(ids(backend).contains("mail:10"));
        backend.setPage(200, 100);
        QVERIFY(ids(backend).contains("heading:quiet"));
    }

    void signInsAreOneQuestion() {
        qputenv("SMEW_FAKE", "access");
        Backend backend(fakeHelper());
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        const QVariantMap all = row(backend, "fold:access");
        QCOMPARE(all["state"].toString(), QString("unknown"));
        QCOMPARE(all["marks"].toStringList().size(), 2);
        // One that looks wrong is never in there.
        QCOMPARE(row(backend, "thing:bank-signin")["state"].toString(), QString("trouble"));
        backend.toggle("access");
        QCOMPARE(row(backend, "mail:12")["title"].toString(), QString("Sign-in from Phoenix"));

        qputenv("SMEW_FAKE", "access-one");
        Backend other(fakeHelper());
        other.refresh();
        QTRY_VERIFY(other.loaded());
        QVERIFY(!ids(other).contains("fold:access"));
        QCOMPARE(row(other, "thing:mail-11")["title"].toString(), QString("An app got access to your calendar"));
    }

    void whatIsDecidedWaitsAndCanBeUndone() {
        Backend backend(fakeHelper());
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        backend.setHoldTime(400);
        backend.decide("delete", "thing:package-boots");
        QCOMPARE(backend.held()["count"].toInt(), 2);
        QVERIFY(!ids(backend).contains("thing:package-boots"));
        backend.undo();
        QVERIFY(ids(backend).contains("thing:package-boots"));
        QTest::qWait(600);
        QCOMPARE(log(), QStringList());

        // Another decision sends the first; the last goes after the wait.
        backend.decide("seen", "thing:package-boots");
        backend.decide("delete", "heading:quiet");
        QTRY_COMPARE(log(), QStringList{"seen 2 5"});
        QTRY_COMPARE(log(), (QStringList{"seen 2 5", "delete 1 10 9"}));
        QCOMPARE(backend.trouble(), QString());
    }

    void onlyWhatMayBeClearedIs() {
        qputenv("SMEW_FAKE", "slow");
        Backend backend(fakeHelper());
        backend.setHoldTime(0);
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        QVERIFY(ids(backend).contains("fold:new"));
        QVERIFY(backend.sorting());
        for (const char *id : {"fold:new", "heading:new", "heading:moving", "nothing"})
            backend.decide("delete", id);
        backend.decide("explode", "thing:refund");
        QCOMPARE(backend.held(), QVariantMap());
        QTest::qWait(100);
        QCOMPARE(log(), QStringList());
    }

    void whatHeyRefusesComesBack() {
        qputenv("SMEW_FAKE", "refuse");
        Backend backend(fakeHelper());
        backend.setHoldTime(0);
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        backend.decide("delete", "thing:refund");
        QTRY_COMPARE(backend.trouble(), QString("undone"));
        QVERIFY(ids(backend).contains("thing:refund"));
        // The helper leaves a thread alone that has news.
        qunsetenv("SMEW_FAKE");
        backend.decide("delete", "thing:bill-power");
        QTRY_COMPARE(backend.trouble(), QString("news"));
        QVERIFY(ids(backend).contains("thing:bill-power"));
    }

    void quittingSendsWhatWasDecided() {
        Backend backend(fakeHelper());
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        backend.decide("delete", "thing:refund");
        backend.finish();
        QCOMPARE(log(), QStringList{"delete 7"});
    }

    void aMissingHelperIsSaid() {
        Backend backend(m_dir->path() + "/none");
        backend.refresh();
        QTRY_COMPARE(backend.trouble(), QString("helper"));
        QVERIFY(!backend.loaded());
        backend.finish();
    }

    void newsFromHeyIsFetched() {
        // It prints one line, then waits to be stopped, as `hey watch` does.
        QVERIFY(write(m_dir->path() + "/news", "echo '{\"change\":\"ready\"}'\nexec sleep 60\n"));
        Backend backend(fakeHelper(), {"bash", m_dir->path() + "/news"});
        QTRY_VERIFY(backend.loaded());
    }

    void openingReadsEveryThread() {
        Backend backend(fakeHelper());
        backend.refresh();
        QTRY_VERIFY(backend.loaded());
        backend.open("thing:package-boots");
        QTRY_VERIFY(mail(backend, 0)["here"].toBool() && mail(backend, 1)["here"].toBool());
        QCOMPARE(mail(backend, 0)["title"].toString(), QString("Out for delivery"));
        QVERIFY(mail(backend, 1)["parts"].toList()[0].toMap()["html"].toString().contains("Hello from 105"));
        backend.open("thing:bill-power");
        QTRY_COMPARE(mail(backend, 0)["trouble"].toString(), QString("hey"));
        QVERIFY(log().isEmpty()); // reading marks nothing as seen
        backend.setView("all");
        QTRY_VERIFY(ids(backend).contains("all:150"));
        QVERIFY(!ids(backend).contains("heading:needs"));
        backend.open("all:150");
        QTRY_VERIFY(mail(backend, 0)["here"].toBool());
        QCOMPARE(mail(backend, 0)["title"].toString(), QString("An old letter"));
    }

    void mailIsNeverMarkup() {
        const QString html = Backend::html("<img src=\"https://x.example/t\"> a & b\nhttps://shop.example/" + QString(80, 'a')
                                           + "?t=1&u=\"2, (http://a.example). javascript:alert(1)");
        QVERIFY(!html.contains("<img"));
        QVERIFY(html.contains("a &amp; b<br>"));
        QVERIFY(html.contains("<a href=\"http://a.example\">a.example</a>)."));
        QVERIFY(html.contains("?t=1&amp;u=\">shop.example/aaa"));
        QVERIFY(!html.contains("href=\"javascript"));
    }

    void themeFallsBack() {
        QTemporaryDir dir;
        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QColor("#FFD60A"));
        QCOMPARE(theme.accentForeground(), QColor("black"));
        QVERIFY(!theme.light());
        QCOMPARE(theme.radius(), 0);
    }

    void themeReadsThePalette() {
        QTemporaryDir dir;
        QVERIFY(QDir(dir.path()).mkpath("theme"));
        QVERIFY(write(dir.path() + "/theme/colors.toml", "mode = \"light\"\n"
                                                         "theme_type = \"dark\"\n"
                                                         "accent = \"#112233\"\n"
                                                         "bg = #fafafa # paper\n"
                                                         "foreground = '#202020'\n"
                                                         "color1 = \"#aa0000\"\n"));

        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QColor("#112233"));
        QCOMPARE(theme.accentForeground(), QColor("white"));
        QCOMPARE(theme.background(), QColor("#fafafa"));
        QCOMPARE(theme.foreground(), QColor("#202020"));
        QCOMPARE(theme.colors().value("red").value<QColor>(), QColor("#aa0000"));
        QVERIFY(theme.light());
    }

    void themeAsksHyprlandAgainOnlyWhenItReloads() {
        // The fake Hyprland lives outside the theme directory, whose changes
        // the Theme also follows.
        QTemporaryDir dir, hypr;
        const QString command = fakeHyprctl(hypr.path());
        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":4}"));
        QLocalServer events;
        QVERIFY(events.listen(hypr.filePath("events.sock")));

        // Once on start, and once more when the event socket connects.
        Theme theme(dir.path(), nullptr, command, events.fullServerName());
        QTRY_VERIFY(events.hasPendingConnections());
        QLocalSocket *hyprland = events.nextPendingConnection();
        QTRY_COMPARE(lines(hypr.filePath("calls")), 2);
        QTRY_COMPARE(theme.radius(), 4);

        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":10}"));
        QTest::qWait(300);
        QCOMPARE(lines(hypr.filePath("calls")), 2);
        // Events arrive in pieces; only a whole configreloaded line counts.
        hyprland->write("activewindow>>kitty,~\nconfigrel");
        hyprland->flush();
        QTest::qWait(100);
        QCOMPARE(lines(hypr.filePath("calls")), 2);
        hyprland->write("oaded>>\n");
        QTRY_COMPARE(theme.radius(), 10);
        QCOMPARE(lines(hypr.filePath("calls")), 3);
    }

    void themeReachesHyprlandOnceItListens() {
        QTemporaryDir dir, hypr;
        const QString command = fakeHyprctl(hypr.path());
        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":4}"));
        Theme theme(dir.path(), nullptr, command, hypr.filePath("events.sock"));
        QTRY_COMPARE(theme.radius(), 4);

        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":8}"));
        QLocalServer events;
        QVERIFY(events.listen(hypr.filePath("events.sock")));
        QTRY_VERIFY_WITH_TIMEOUT(events.hasPendingConnections(), 5000);
        QTRY_COMPARE(theme.radius(), 8);
    }

    void translatorFallsBackToEnglish() {
        QTemporaryDir dir;
        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("en"));
        QVERIFY(translator.translate("Main", "Save").isNull());
    }

    void translatorFollowsTheLanguageFile() {
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/language", "pt-BR\n"));
        QVERIFY(write(dir.path() + "/pt.json", R"({"Save": "Guardar", "Open": "Abrir"})"));
        QVERIFY(write(dir.path() + "/pt-BR.json", R"({"Save": "Salvar"})"));

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("pt-BR"));
        QCOMPARE(translator.translate("Main", "Save"), QString("Salvar"));
        QCOMPARE(translator.translate("Main", "Open"), QString("Abrir"));
        QVERIFY(translator.translate("Main", "Quit").isNull());
    }

    void translatorSeesAFirstPick() {
        // Before the first pick there is no ~/.config/omarchy to watch.
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/da.json", R"({"Save": "Gem"})"));
        Translator translator(dir.path() + "/omarchy/language", dir.path());
        QVERIFY(QDir(dir.path()).mkpath("omarchy"));
        QVERIFY(write(dir.path() + "/omarchy/language", "da\n"));
        QTRY_COMPARE(translator.translate("Main", "Save"), QString("Gem"));
    }

    void translatorPicksPluralForms() {
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/language", "ru\n"));
        QVERIFY(write(dir.path() + "/en.json", R"({"%n clips": {"one": "%n clip", "other": "%n clips"},
                                                   "%n files": {"one": "%n file", "other": "%n files"}})"));
        QVERIFY(write(dir.path() + "/ru.json", R"({"%n clips": {"one": "%n клип", "few": "%n клипа", "many": "%n клипов", "other": "%n клипа"}})"));

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 21), QString("%n клип"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 22), QString("%n клипа"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 25), QString("%n клипов"));
        // An untranslated counted string falls back to English, with English rules.
        QCOMPARE(translator.translate("Main", "%n files", nullptr, 21), QString("%n files"));
    }

    void englishCatalogListsEveryString() {
        // en.json is what translators work from: every text the sources
        // translate is in it, as itself or, when counted, as its English
        // plural forms, and nothing else is.
        const QString sources = QFileInfo(QFINDTESTDATA("../src/Main.qml")).absolutePath();
        QStringList problems;
        const QMap<QString, bool> used = translatables(sources, &problems);
        const QJsonObject english = readCatalog(sources + "/i18n/en.json");
        for (auto it = used.begin(); it != used.end(); ++it) {
            const QJsonValue value = english.value(it.key());
            if (value.isUndefined())
                problems << "missing from en.json: " + it.key();
            else if (it.value() && (value.toObject().keys() != QStringList{"one", "other"}
                                    || value.toObject().value("other").toString() != it.key()))
                problems << "counted, so needs its one and other forms: " + it.key();
            else if (!it.value() && value.toString() != it.key())
                problems << "should be itself: " + it.key();
        }
        for (const QString &key : english.keys())
            if (!used.contains(key))
                problems << "in en.json but no source translates it: " + key;
        QVERIFY2(problems.isEmpty(), qPrintable(problems.join('\n')));
    }

    void catalogsMatchTheEnglishOne() {
        // A catalog may lack a string (it shows in English meanwhile), but what
        // it has translates something in en.json, with the same placeholders,
        // and a counted string has every form its language uses.
        const QString folder = QFileInfo(QFINDTESTDATA("../src/i18n/en.json")).absolutePath();
        const QJsonObject english = readCatalog(folder + "/en.json");
        QStringList problems;
        for (const QFileInfo &file : QDir(folder).entryInfoList({"*.json"}, QDir::Files)) {
            const QString code = file.completeBaseName();
            const QJsonObject catalog = readCatalog(file.filePath());
            if (catalog.isEmpty())
                problems << code + ": not a JSON object, or empty";
            // Some languages reach a form only at a million ("many" in French).
            QSet<QString> categories{"other", Translator::pluralCategory(code, 1000000)};
            for (long long n = 0; n <= 1000; ++n)
                categories << Translator::pluralCategory(code, n);
            for (auto it = catalog.begin(); it != catalog.end(); ++it) {
                const QString where = code + ": " + it.key() + ": ";
                const QJsonValue source = english.value(it.key());
                if (source.isUndefined()) {
                    problems << where + "not in en.json";
                } else if (source.isString()) {
                    if (!it.value().isString() || it.value().toString().isEmpty())
                        problems << where + "needs a translation";
                    else if (placeholders(it.value().toString()) != placeholders(it.key()))
                        problems << where + "has other placeholders than the English";
                } else {
                    const QJsonObject forms = it.value().toObject();
                    const QStringList wanted = placeholders(source.toObject().value("other").toString());
                    for (const QString &category : categories)
                        if (forms.value(category).toString().isEmpty())
                            problems << where + "needs its " + category + " form";
                    // A form other than "other" may say its number in words.
                    for (auto form = forms.begin(); form != forms.end(); ++form) {
                        const QStringList has = placeholders(form.value().toString());
                        QStringList needed = wanted;
                        if (form.key() != "other")
                            needed.removeIf([&](const QString &p) { return p.endsWith('n') && !has.contains(p); });
                        if (has != needed)
                            problems << where + form.key() + " has other placeholders than the English";
                    }
                }
            }
        }
        QVERIFY2(problems.isEmpty(), qPrintable(problems.join('\n')));
    }

    void windowWorksWithTheMouseAndTheKeys() {
        // A temp language and theme, so the test never depends on the desktop's.
        QTemporaryDir dir;
        Translator translator(dir.path() + "/language");
        QCoreApplication::installTranslator(&translator);
        Theme theme(dir.path());
        Backend backend(fakeHelper());

        QQmlApplicationEngine engine;
        QStringList warnings;
        connect(&engine, &QQmlEngine::warnings, this, [&](const QList<QQmlError> &errors) {
            for (const auto &error : errors)
                warnings << error.toString();
        });
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.rootContext()->setContextProperty("defaultFamily", "monospace");
        engine.load(QUrl("qrc:/Main.qml"));
        QVERIFY(!engine.rootObjects().isEmpty());
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));
        auto *root = window->contentItem();
        auto text = [&](const QString &name) { auto *found = item(root, name); return found ? found->property("text").toString() : QString("none"); };
        auto centre = [](QQuickItem *of) { return of->mapToScene({of->width() / 2, of->height() / 2}).toPoint(); };
        auto click = [&](QQuickItem *of) { QTest::mouseMove(window, centre(of)); QTest::mouseClick(window, Qt::LeftButton, {}, centre(of)); };
        QTRY_VERIFY(item(root, "row:heading:quiet"));

        // What can be done shows on what is pointed at, and says how many emails go.
        auto *boots = item(root, "row:thing:package-boots");
        QVERIFY(!item(boots, "actions")->isVisible());
        QTest::mouseMove(window, centre(boots));
        QTRY_VERIFY(item(boots, "actions")->isVisible());
        QCOMPARE(item(boots, "deleteAction")->property("text").toString(), QString("delete 2"));
        auto *quiet = item(root, "row:heading:quiet");
        QTest::mouseMove(window, centre(quiet));
        QTRY_VERIFY(item(quiet, "actions")->isVisible());
        QCOMPARE(item(quiet, "deleteAction")->property("text").toString(), QString("delete all 3"));
        auto *moving = item(root, "row:heading:moving");
        QTest::mouseMove(window, centre(moving));
        QTRY_VERIFY(!item(quiet, "actions")->isVisible());
        QVERIFY(!item(moving, "actions")->isVisible());

        // An action does only that: it doesn't also open the row.
        QTest::mouseMove(window, centre(boots));
        QTRY_VERIFY(item(boots, "deleteAction")->isVisible());
        click(item(boots, "deleteAction"));
        QTRY_COMPARE(text("note"), QString("Deleted 2 emails."));
        QVERIFY(backend.letter().isEmpty());
        QTRY_VERIFY(!item(root, "row:thing:package-boots"));
        click(item(root, "undo"));
        QTRY_VERIFY(item(root, "row:thing:package-boots"));

        // A click opens it in a window of its own.
        auto *letter = window->findChild<QQuickWindow *>("letter");
        QVERIFY(letter && !letter->isVisible());
        QCOMPARE(letter->transientParent(), window);
        QTRY_VERIFY(item(root, "row:thing:cabin"));
        click(item(root, "row:thing:cabin"));
        QTRY_VERIFY(letter->isVisible());
        QTRY_VERIFY(item(letter->contentItem(), "body"));
        QCOMPARE(item(letter->contentItem(), "letterTitle")->property("text").toString(), QString("Maren wants a day for the cabin"));
        QVERIFY(QTest::qWaitForWindowActive(letter));
        QTest::keyClick(letter, Qt::Key_Escape);
        QTRY_VERIFY(!letter->isVisible());
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));

        // The keys: pick, clear, and the next is picked.
        QTest::keyClick(window, Qt::Key_J);
        QCOMPARE(window->property("picked").toString(), QString("thing:cabin"));
        QTest::keyClick(window, Qt::Key_Down);
        QTest::keyClick(window, Qt::Key_Down);
        QTest::keyClick(window, Qt::Key_Down);
        QTest::keyClick(window, Qt::Key_Down);
        QCOMPARE(window->property("picked").toString(), QString("heading:done"));
        QTest::keyClick(window, Qt::Key_J);
        QCOMPARE(window->property("picked").toString(), QString("thing:refund"));
        QTest::keyClick(window, Qt::Key_S);
        QTRY_COMPARE(text("note"), QString("1 email seen, now in All Mail."));
        QCOMPARE(window->property("picked").toString(), QString("fold:old"));
        QTest::keyClick(window, Qt::Key_U);
        QTRY_COMPARE(text("note"), QString());
        QVERIFY(log().isEmpty());

        // The menu, by mouse.
        click(item(root, "menuButton"));
        auto *menu = window->findChild<QObject *>("menu");
        QTRY_VERIFY(menu->property("opened").toBool());
        auto *entry = item(QQmlProperty(menu, "contentItem").read().value<QQuickItem *>(), "menu:A");
        QVERIFY(entry);
        click(entry);
        QTRY_COMPARE(backend.view(), QString("all"));
        QTRY_VERIFY(!menu->property("visible").toBool());
        QTRY_VERIFY(item(root, "row:all:150"));
        click(item(root, "back"));
        QTRY_VERIFY(item(root, "row:thing:cabin"));

        // Fonts, and the size of the text.
        QTest::keyClick(window, Qt::Key_F);
        auto *fonts = window->findChild<QObject *>("fonts");
        QTRY_VERIFY(fonts->property("opened").toBool());
        QTest::keyClick(window, Qt::Key_Escape);
        QTRY_VERIFY(!fonts->property("visible").toBool());
        QTest::keyClick(window, Qt::Key_Minus, Qt::ControlModifier);
        QCOMPARE(window->property("textSize").toInt(), 10);

        auto *help = window->findChild<QObject *>("help");
        QTest::keyClick(window, '?');
        QTRY_VERIFY(help->property("opened").toBool());
        QTest::keyClick(window, Qt::Key_Escape);
        QTRY_VERIFY(!help->property("visible").toBool());

        // An answer by mouse: the chip, the draft beside its mail, and typing in it
        // doesn't work the window's keys.
        auto type = [](QWindow *into, const QByteArray &keys) { for (const char key : keys) QTest::keyClick(into, key); };
        const QString pictures = qEnvironmentVariable("SMEW_TEST_PICTURES");
        qputenv("SMEW_FAKE", "answers");
        backend.setHoldTime(600);
        QTest::keyClick(window, Qt::Key_0, Qt::ControlModifier);
        QCOMPARE(window->property("textSize").toInt(), 11);
        backend.refresh();
        QTRY_VERIFY(item(root, "answer:0") && item(root, "answer:0")->isVisible());
        QTRY_VERIFY(item(root, "nudge") && !item(root, "calm")->isVisible());
        if (!pictures.isEmpty())
            window->grabWindow().save(pictures + "/list.png");
        click(item(root, "answer:0"));
        QTRY_VERIFY(letter->isVisible());
        auto *sheet = letter->contentItem();
        QTRY_VERIFY(item(sheet, "reply")->isVisible());
        QCOMPARE(item(sheet, "recipients")->property("text").toString(), QString("To Maren Holt <maren@example.com>"));
        QVERIFY(QTest::qWaitForWindowActive(letter));
        QTRY_VERIFY(item(sheet, "reply")->hasActiveFocus());
        type(letter, "sdqja ");
        QVERIFY(letter->isVisible());
        QVERIFY(item(sheet, "reply")->property("text").toString().startsWith("sdqja Saturday works."));
        QVERIFY(backend.held().isEmpty());
        // All of it is inside the window, also when the mail is long.
        auto *send = item(sheet, "send");
        QVERIFY(send->mapToScene({send->width(), send->height()}).y() <= letter->height());
        QVERIFY(send->mapToScene({send->width(), 0}).x() <= letter->width());
        if (!pictures.isEmpty())
            letter->grabWindow().save(pictures + "/letter.png");
        QTest::keyClick(letter, Qt::Key_Return, Qt::ControlModifier);
        QTRY_VERIFY(!letter->isVisible());
        QTRY_COMPARE(text("note"), QString("Sending to Maren Holt <maren@example.com>."));
        QTRY_COMPARE(log().filter("send 3").size(), 1);
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));

        // Why, and a rule.
        window->setProperty("picked", "thing:x:agent-1");
        QTest::keyClick(window, Qt::Key_W);
        auto *why = window->findChild<QObject *>("why");
        QTRY_VERIFY(why->property("opened").toBool());
        QTest::keyClick(window, Qt::Key_Escape);
        QTRY_VERIFY(!why->property("visible").toBool());
        window->setProperty("picked", "thing:roof-quote");
        QTest::keyClick(window, Qt::Key_W);
        QTRY_VERIFY(why->property("opened").toBool());
        type(window, "Sam is always slow");
        if (!pictures.isEmpty())
            window->grabWindow().save(pictures + "/why.png");
        QTest::keyClick(window, Qt::Key_Return);
        QTRY_COMPARE(backend.rules().size(), 1);
        QVERIFY(backend.rules().first().startsWith("Sam is always slow (said"));
        QTRY_VERIFY(!why->property("visible").toBool());

        // Nothing needs you: it says so, and what it watches.
        qputenv("SMEW_FAKE", "calm");
        backend.refresh();
        QTRY_VERIFY(item(root, "calm")->isVisible());
        QTRY_VERIFY(text("calmDetail").contains("Boots arrive Tuesday"));
        if (!pictures.isEmpty())
            window->grabWindow().save(pictures + "/calm.png");
        QVERIFY(!item(root, "feather")->isVisible());

        // Nothing is left at all: a feather.
        qputenv("SMEW_FAKE", "empty");
        backend.refresh();
        QTRY_VERIFY(item(root, "feather")->isVisible());
        QTRY_VERIFY(item(root, "saying")->isVisible());
        if (!pictures.isEmpty())
            window->grabWindow().save(pictures + "/empty.png");

        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join('\n')));
        QCoreApplication::removeTranslator(&translator);
    }

private:
    QScopedPointer<QTemporaryDir> m_dir;

    static QString fakeHelper() { return QFINDTESTDATA("../rex/test/fake_helper"); }
    QStringList log() const {
        QFile file(m_dir->path() + "/log");
        return file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()).split('\n', Qt::SkipEmptyParts) : QStringList();
    }
    static QVariantMap row(Backend &backend, const QString &id) { return backend.rows()->get(backend.rows()->indexOf(id)); }
    static QVariantMap mail(Backend &backend, int at) { return backend.letter()["mails"].toList().value(at).toMap(); }
    static QStringList ids(Backend &backend) {
        QStringList all;
        for (int i = 0; i < backend.rows()->size(); ++i)
            all << backend.rows()->get(i)["id"].toString();
        return all;
    }
};

QTEST_MAIN(SmewTests)
#include "smew_tests.moc"
