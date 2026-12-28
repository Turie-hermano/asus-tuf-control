#pragma once

#include <QObject>
#include <QString>
#include <QStringList>

class Backend : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString root READ root CONSTANT)
public:
    explicit Backend(QObject *parent = nullptr);
    QString root() const { return m_root; }

    Q_INVOKABLE QString status();
    Q_INVOKABLE QString monitoring();
    Q_INVOKABLE QString audio();
    Q_INVOKABLE QString checkWake();
    Q_INVOKABLE QString checkUpdates();
    Q_INVOKABLE QString gamevisualModes();
    Q_INVOKABLE QString gamevisualProfile(const QString &id);
    Q_INVOKABLE QString applyGameVisual(const QString &mode, const QString &tradeoff);
    Q_INVOKABLE QString revertGameVisual();
    Q_INVOKABLE QString loadAudioPreset(const QString &preset);
    Q_INVOKABLE QString setAudioBypass(bool bypass);
    Q_INVOKABLE QString runHelper(const QStringList &args);
    Q_INVOKABLE QString openLogs();

private:
    QString callDaemon(const QString &method, const QVariantList &args, int timeoutMs = 30000);
    QString errorJson(const QString &message) const;
    QString m_root;
};
