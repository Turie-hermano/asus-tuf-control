#include "backend.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QDBusVariant>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QUrl>
#include <QVariantList>
#include <QJsonDocument>
#include <QJsonObject>

static QString findRoot()
{
    const QString env = qEnvironmentVariable("ASUSTUF_ROOT");
    if (!env.isEmpty() && QFileInfo::exists(env + "/gamevisual/index.json"))
        return QDir(env).canonicalPath();
    QDir dir(QCoreApplication::applicationDirPath());
    for (int i = 0; i < 5; ++i) {
        if (QFileInfo::exists(dir.absoluteFilePath("gamevisual/index.json")))
            return dir.canonicalPath();
        if (!dir.cdUp())
            break;
    }
    QString cwd = QDir::currentPath();
    if (QFileInfo::exists(cwd + "/gamevisual/index.json"))
        return QDir(cwd).canonicalPath();
    return QStringLiteral("/usr/local/lib/asustuf");
}

Backend::Backend(QObject *parent)
    : QObject(parent)
    , m_root(findRoot())
{
}

QString Backend::errorJson(const QString &message) const
{
    QJsonObject o;
    o.insert(QStringLiteral("ok"), false);
    o.insert(QStringLiteral("error"), message);
    return QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Compact));
}

QString Backend::callDaemon(const QString &method, const QVariantList &args, int timeoutMs)
{
    QDBusInterface iface(QStringLiteral("org.asustuf.Control"),
                         QStringLiteral("/org/asustuf/Control"),
                         QStringLiteral("org.asustuf.Control"),
                         QDBusConnection::sessionBus());
    iface.setTimeout(timeoutMs);
    QDBusMessage msg = iface.callWithArgumentList(QDBus::Block, method, args);
    if (msg.type() == QDBusMessage::ErrorMessage) {
        return errorJson(QStringLiteral("daemon indisponível (%1): %2")
                             .arg(method, msg.errorMessage()));
    }
    if (msg.arguments().isEmpty())
        return errorJson(QStringLiteral("resposta vazia do daemon em %1").arg(method));
    const QString s = msg.arguments().constFirst().toString();
    if (s.trimmed().isEmpty())
        return errorJson(QStringLiteral("resposta vazia do daemon em %1").arg(method));
    return s;
}

QString Backend::status()
{
    return callDaemon(QStringLiteral("GetStatus"), {});
}

QString Backend::monitoring()
{
    return callDaemon(QStringLiteral("GetMonitoring"), {});
}

QString Backend::audio()
{
    return callDaemon(QStringLiteral("GetAudio"), {}, 45000);
}

QString Backend::checkWake()
{
    return callDaemon(QStringLiteral("CheckWake"), {});
}

QString Backend::checkUpdates()
{
    return callDaemon(QStringLiteral("CheckUpdates"), {}, 120000);
}

QString Backend::gamevisualModes()
{
    return callDaemon(QStringLiteral("ListGameVisualModes"), {});
}

QString Backend::gamevisualProfile(const QString &id)
{
    // Lê direto do disco (arquivo versionado), sem passar pelo daemon.
    static const QRegularExpression re(QStringLiteral("^[a-z0-9-]+$"));
    if (!re.match(id).hasMatch())
        return errorJson(QStringLiteral("id inválido"));
    QFile f(m_root + "/gamevisual/profiles/" + id + ".json");
    if (!f.open(QIODevice::ReadOnly))
        return errorJson(QStringLiteral("perfil não encontrado: %1").arg(id));
    return QString::fromUtf8(f.readAll());
}

QString Backend::applyGameVisual(const QString &mode, const QString &tradeoff)
{
    return callDaemon(QStringLiteral("ApplyGameVisual"), {mode, tradeoff}, 45000);
}

QString Backend::revertGameVisual()
{
    return callDaemon(QStringLiteral("RevertGameVisual"), {}, 45000);
}

QString Backend::loadAudioPreset(const QString &preset)
{
    return callDaemon(QStringLiteral("LoadAudioPreset"), {preset}, 60000);
}

QString Backend::setAudioBypass(bool bypass)
{
    return callDaemon(QStringLiteral("SetAudioBypass"), {bypass}, 60000);
}

QString Backend::runHelper(const QStringList &args)
{
    const QString helper = m_root + "/daemon/target/release/asustuf-helper";
    if (!QFileInfo::exists(helper))
        return errorJson(QStringLiteral("helper não compilado: %1 (rode bin/asustuf-build-all)").arg(helper));
    const QString pkexec = QStandardPaths::findExecutable(QStringLiteral("pkexec"));
    if (pkexec.isEmpty())
        return errorJson(QStringLiteral("pkexec não encontrado"));
    QString user = qEnvironmentVariable("ASUSTUF_USER");
    if (user.isEmpty())
        user = qEnvironmentVariable("USER");
    if (user.isEmpty())
        user = QStringLiteral("turie");

    QStringList envArgs;
    envArgs << QStringLiteral("ASUSTUF_ROOT=") + m_root
            << QStringLiteral("ASUSTUF_USER=") + user
            << QStringLiteral("ASUSTUF_HOME=") + QDir::homePath()
            << QStringLiteral("PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin");
    QStringList prog;
    prog << QStringLiteral("/usr/bin/env") << envArgs << helper << args;

    QProcess proc;
    proc.setProcessChannelMode(QProcess::SeparateChannels);
    proc.start(pkexec, prog);
    if (!proc.waitForStarted(5000))
        return errorJson(QStringLiteral("falha ao iniciar pkexec: %1").arg(proc.errorString()));
    if (!proc.waitForFinished(240000)) {
        proc.kill();
        proc.waitForFinished(2000);
        return errorJson(QStringLiteral("tempo esgotado aguardando o helper (autenticação ou operação)"));
    }
    const QString out = QString::fromUtf8(proc.readAllStandardOutput()).trimmed();
    const QString err = QString::fromUtf8(proc.readAllStandardError()).trimmed();
    if (out.startsWith('{'))
        return out;
    QJsonObject o;
    o.insert(QStringLiteral("ok"), false);
    o.insert(QStringLiteral("error"), proc.exitCode() == 126 || proc.exitCode() == 127
                                         ? QStringLiteral("autenticação cancelada/negada ou pkexec indisponível")
                                         : QStringLiteral("helper não retornou JSON"));
    o.insert(QStringLiteral("rc"), proc.exitCode());
    o.insert(QStringLiteral("stdout"), out);
    o.insert(QStringLiteral("stderr"), err);
    return QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Compact));
}

QString Backend::openLogs()
{
    const QString path = QStringLiteral("/var/log/asustuf-lab/latest");
    if (!QFileInfo::exists(path))
        return errorJson(QStringLiteral("nenhum log de laboratório em %1").arg(path));
    QDesktopServices::openUrl(QUrl::fromLocalFile(path));
    QJsonObject o;
    o.insert(QStringLiteral("ok"), true);
    o.insert(QStringLiteral("path"), path);
    return QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Compact));
}
