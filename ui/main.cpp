#include "backend.h"

#include <QDir>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImage>
#include <QMetaObject>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQmlError>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QTimer>

#include <cstdio>

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("asustuf"));
    QCoreApplication::setApplicationName(QStringLiteral("asustuf-control"));
    QGuiApplication::setApplicationDisplayName(QStringLiteral("TUF Control"));
    QQuickStyle::setStyle(QStringLiteral("org.kde.desktop"));

    const QStringList args = QCoreApplication::arguments();
    const bool smoke = args.contains(QStringLiteral("--smoke-test"));
    const int shotIdx = args.indexOf(QStringLiteral("--screenshot"));
    const QString shotPath = (shotIdx >= 0 && shotIdx + 1 < args.size()) ? args.at(shotIdx + 1) : QString();
    const int pageIdx = args.indexOf(QStringLiteral("--page"));
    const int page = (pageIdx >= 0 && pageIdx + 1 < args.size()) ? args.at(pageIdx + 1).toInt() : 0;

    Backend backend;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
    QObject::connect(&engine, &QQmlApplicationEngine::warnings, &app, [](const QList<QQmlError> &warnings) {
        for (const auto &w : warnings)
            fprintf(stderr, "QML: %s\n", qPrintable(w.toString()));
    });
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app, [](const QUrl &url) {
        fprintf(stderr, "falha ao criar objeto raiz: %s\n", qPrintable(url.toString()));
        QCoreApplication::exit(3);
    });

    const QString qml = backend.root() + QStringLiteral("/ui/qml/Main.qml");
    if (!QFileInfo::exists(qml)) {
        fprintf(stderr, "Main.qml nao encontrado em %s\n", qPrintable(qml));
        return 1;
    }
    engine.load(QUrl::fromLocalFile(qml));
    if (engine.rootObjects().isEmpty()) {
        fprintf(stderr, "falha ao carregar a interface\n");
        return 1;
    }

    if (!shotPath.isEmpty()) {
        QQuickWindow *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst());
        QTimer::singleShot(1200, &app, [window, page, shotPath, &app]() {
            if (window) {
                if (page > 0) {
                    window->setProperty("currentPage", page);
                    QCoreApplication::processEvents();
                }
                QTimer::singleShot(page > 0 ? 1400 : 200, &app, [window, shotPath, &app]() {
                    if (window) {
                        const QImage img = window->grabWindow();
                        const bool ok = !img.isNull() && img.save(shotPath);
                        fprintf(stderr, "screenshot %s: %s (%dx%d)\n", ok ? "OK" : "FALHOU",
                                qPrintable(shotPath), img.width(), img.height());
                    }
                    app.quit();
                });
            } else {
                app.quit();
            }
        });
    } else if (smoke) {
        QTimer::singleShot(3000, &app, [&app]() {
            fprintf(stderr, "SMOKE_OK\n");
            app.quit();
        });
    }
    return app.exec();
}
