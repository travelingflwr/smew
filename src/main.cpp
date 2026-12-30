// Smew: what needs you, and what you can let go of. The rows are things and
// their state; the emails are the evidence behind them.
//
//   smew           the window
//   smew --watch   no window: a line of JSON with how many things are in each
//                  state, now and whenever it changes, for the icon in the bar

#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QFontDatabase>
#include <QFontInfo>
#include <QGuiApplication>
#include <QIcon>
#include <QJsonDocument>
#include <QJsonObject>
#include <QKeySequence>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QTimer>
#include <QUrl>
#include <cstdio>
#include <cstring>

#include "backend.h"
#include "theme.h"
#include "translator.h"

namespace {

constexpr auto version = "0.1.0";

// Once this computer is paired with the owner's Mac (`smew-link pair`), the Mac reads,
// sorts and sends, and this is another window on the same page.
QString link() {
    const QString config = qEnvironmentVariable("XDG_CONFIG_HOME", QDir::homePath() + "/.config");
    if (!QFileInfo::exists(config + "/smew/mac.json"))
        return {};
    const QString here = QCoreApplication::applicationDirPath();
    for (const QString &path : {here + "/../lib/smew/smew-link", here + "/../link/smew-link"})
        if (QFileInfo(path).isExecutable())
            return path;
    return {};
}

// SMEW_HELPER stands in for the helper with made-up mail, and then there is
// no HEY to follow either.
QString helper() {
    if (const QString other = qEnvironmentVariable("SMEW_HELPER"); !other.isEmpty())
        return other;
    if (const QString mac = link(); !mac.isEmpty())
        return mac;
    const QString here = QCoreApplication::applicationDirPath();
    for (const QString &path : {here + "/../lib/smew/smewmail", here + "/../helper/smewmail"})
        if (QFileInfo(path).isExecutable())
            return path;
    return "smewmail";
}

QStringList watcher() {
    if (qEnvironmentVariableIsSet("SMEW_HELPER"))
        return {};
    if (const QString mac = link(); !mac.isEmpty())
        return {mac, "watch"};
    return {"hey", "watch", "--box", "imbox", "--json"};
}

QString state() {
    if (qEnvironmentVariableIsSet("SMEW_HELPER"))
        return {};
    return QDir::homePath() + "/.local/state/smew";
}

int watch(int argc, char *argv[]) {
    QCoreApplication app(argc, argv);
    Backend backend(helper(), watcher(), state());
    QByteArray last;
    auto say = [&] {
        QJsonObject now = QJsonObject::fromVariantMap(backend.counts());
        now["on"] = backend.loaded() && backend.trouble() != "hey" && backend.trouble() != "helper" && backend.trouble() != "away";
        const QByteArray line = QJsonDocument(now).toJson(QJsonDocument::Compact) + '\n';
        if (line == last)
            return;
        last = line;
        // Whoever was listening is gone when this fails.
        if (std::fwrite(line.constData(), 1, size_t(line.size()), stdout) != size_t(line.size()) || std::fflush(stdout) != 0)
            QCoreApplication::exit(1);
    };
    QObject::connect(&backend, &Backend::countsChanged, &app, say);
    QObject::connect(&backend, &Backend::statusChanged, &app, say);
    backend.refresh();
    return app.exec();
}

} // namespace

int main(int argc, char *argv[]) {
    // These need no display, which QGuiApplication can't start without.
    if (argc > 1 && std::strcmp(argv[1], "--watch") == 0)
        return watch(argc, argv);
    if (argc > 1 && std::strcmp(argv[1], "--version") == 0) {
        std::printf("smew %s\n", version);
        return 0;
    }
    if (argc > 1) {
        const bool help = std::strcmp(argv[1], "--help") == 0;
        std::fputs("usage: smew [--watch | --version | --help]\n", help ? stdout : stderr);
        return help ? 0 : 2;
    }

    QGuiApplication app(argc, argv);
    app.setApplicationName("smew");
    app.setApplicationVersion(version);

    // Matches the window to smew.desktop, so the compositor (Wayland app_id)
    // and the launcher pick up the installed icon. The compiled-in copy covers
    // a run from build/, and needs qt6-svg's icon engine.
    app.setDesktopFileName("smew");
    app.setWindowIcon(QIcon::fromTheme("smew", QIcon(":/smew.svg")));

    QQuickStyle::setStyle("Material");

    // Installed before anything is translated, and every qsTr() binding is
    // re-evaluated when the Omarchy language changes.
    Translator translator;
    app.installTranslator(&translator);

    Theme theme;
    Backend backend(helper(), watcher(), state());
    // What was just deleted or seen is still to be sent when the window goes.
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &backend, &Backend::finish);

    QQmlApplicationEngine engine;
    QObject::connect(&translator, &Translator::changed, &engine, &QQmlEngine::retranslate);
    engine.rootContext()->setContextProperty("translator", &translator);
    engine.rootContext()->setContextProperty("theme", &theme);
    engine.rootContext()->setContextProperty("backend", &backend);
    engine.rootContext()->setContextProperty("defaultFamily", QFontInfo(QFontDatabase::systemFont(QFontDatabase::FixedFont)).family());
    engine.load(QUrl("qrc:/Main.qml"));
    if (engine.rootObjects().isEmpty())
        return 1;

    // `omarchy agent look app` runs the app offscreen with these set, to see
    // the window without a display: size it to OMARCHY_LOOK_SIZE when given,
    // press the keys in OMARCHY_LOOK_KEYS through the window's Shortcuts,
    // save it once it has settled, and quit.
    if (const QString shot = qEnvironmentVariable("OMARCHY_LOOK_SCREENSHOT"); !shot.isEmpty()) {
        const QStringList size = qEnvironmentVariable("OMARCHY_LOOK_SIZE").split('x');
        if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst()); window && size.size() == 2)
            window->resize(size[0].toInt(), size[1].toInt());
        const QStringList keys = qEnvironmentVariable("OMARCHY_LOOK_KEYS").split(' ', Qt::SkipEmptyParts);
        for (int i = 0; i < keys.size(); ++i) {
            QTimer::singleShot(800 + i * 300, &app, [&engine, key = QKeySequence(keys[i])] {
                for (QObject *shortcut : engine.rootObjects().constFirst()->findChildren<QObject *>()) {
                    if (qstrcmp(shortcut->metaObject()->className(), "QQuickShortcut") == 0
                        && shortcut->property("enabled").toBool()
                        && (QKeySequence(shortcut->property("sequence").toString()) == key
                            || shortcut->property("sequences").toStringList().contains(key.toString()))) {
                        QMetaObject::invokeMethod(shortcut, "activated");
                        break;
                    }
                }
            });
        }
        const int delay = qEnvironmentVariableIsSet("OMARCHY_LOOK_DELAY_MS") ? qEnvironmentVariableIntValue("OMARCHY_LOOK_DELAY_MS") : 1500;
        QTimer::singleShot(800 + keys.size() * 300 + delay, &app, [&engine, shot] {
            if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst()))
                window->grabWindow().save(shot);
            // The letter is in a window of its own: beside the first, as NAME.letter.png.
            for (QWindow *other : QGuiApplication::topLevelWindows())
                if (auto *letter = qobject_cast<QQuickWindow *>(other); letter && letter->objectName() == "letter" && letter->isVisible())
                    letter->grabWindow().save(shot + ".letter.png");
            QCoreApplication::quit();
        });
    }

    return app.exec();
}
