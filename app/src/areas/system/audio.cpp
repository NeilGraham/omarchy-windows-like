#include "audio.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>
#include <QStandardPaths>
#include <cmath>

Audio::Audio(bool dryRun, QObject *parent) : QObject(parent), m_dryRun(dryRun) {
    m_debounce.setSingleShot(true);
    m_debounce.setInterval(150);
    connect(&m_debounce, &QTimer::timeout, this, &Audio::refresh);
}

Audio::~Audio() {
    if (m_subscribe) {
        m_subscribe->disconnect(this);
        m_subscribe->kill();
        m_subscribe->waitForFinished(500);
    }
}

void Audio::setActive(bool active) {
    if (active == m_active)
        return;
    m_active = active;
    emit activeChanged();
    if (m_dryRun)
        return;
    if (active) {
        refresh();
        if (!m_subscribe && !QStandardPaths::findExecutable("pactl").isEmpty()) {
            m_subscribe = new QProcess(this);
            m_subscribe->setProcessChannelMode(QProcess::SeparateChannels);
            connect(m_subscribe, &QProcess::readyReadStandardOutput, this, [this] {
                while (m_subscribe && m_subscribe->canReadLine())
                    if (eventMatters(QString::fromUtf8(m_subscribe->readLine())))
                        m_debounce.start();
            });
            m_subscribe->start("pactl", {"subscribe"});
        }
    } else if (m_subscribe) {
        m_subscribe->disconnect(this);
        m_subscribe->kill();
        m_subscribe->waitForFinished(500);
        m_subscribe->deleteLater();
        m_subscribe = nullptr;
    }
}

bool Audio::eventMatters(const QString &line) {
    // "Event 'change' on sink #117", "... on source-output #12", "... on server -1"
    static const QRegularExpression event(R"(^Event '[a-z]+' on (sink|source|server|card)( |$))");
    return event.match(line.trimmed()).hasMatch();
}

void Audio::run(const QStringList &command, std::function<void(int, const QByteArray &)> done) {
    auto *process = new QProcess(this);
    process->setProcessChannelMode(QProcess::SeparateChannels);
    // pactl translates some of what it prints; JSON keys aren't, but be sure.
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert("LC_ALL", "C");
    process->setProcessEnvironment(env);
    connect(process, &QProcess::finished, this, [process, done](int code, QProcess::ExitStatus status) {
        done(status == QProcess::NormalExit ? code : -1, process->readAllStandardOutput());
        process->deleteLater();
    });
    connect(process, &QProcess::errorOccurred, this, [process, done](QProcess::ProcessError error) {
        if (error != QProcess::FailedToStart)
            return;
        done(-1, {});
        process->deleteLater();
    });
    process->start(command.first(), command.mid(1));
}

void Audio::refresh() {
    if (m_dryRun)
        return;
    if (m_refreshing) {
        m_again = true;
        return;
    }
    m_refreshing = true;
    // Defaults first, then both lists, then where the default's volume lives.
    run({"pactl", "get-default-sink"}, [this](int, const QByteArray &sink) {
        const QString defaultSink = QString::fromUtf8(sink).trimmed();
        run({"pactl", "get-default-source"}, [this, defaultSink](int, const QByteArray &source) {
            const QString defaultSource = QString::fromUtf8(source).trimmed();
            run({"pactl", "-f", "json", "list", "sinks"}, [this, defaultSink, defaultSource](int code, const QByteArray &sinks) {
                const bool ok = code == 0;
                const QVariantList outputs = ok ? parseDevices(sinks, defaultSink, false) : QVariantList();
                run({"pactl", "-f", "json", "list", "sources"}, [this, ok, outputs, defaultSink, defaultSource](int, const QByteArray &sources) {
                    const QVariantList inputs = ok ? parseDevices(sources, defaultSource, true) : QVariantList();
                    auto finish = [this, ok, outputs, inputs, defaultSink, defaultSource](const QString &volumeSink) {
                        m_available = ok;
                        m_outputs = outputs;
                        m_inputs = inputs;
                        m_defaultOutput = defaultSink;
                        m_defaultInput = defaultSource;
                        m_volumeOutput = volumeSink.isEmpty() ? defaultSink : volumeSink;
                        emit changed();
                        m_refreshing = false;
                        if (m_again) {
                            m_again = false;
                            refresh();
                        }
                    };
                    if (QStandardPaths::findExecutable("omarchy-audio-output-sink").isEmpty())
                        finish(defaultSink);
                    else
                        run({"omarchy-audio-output-sink"}, [finish](int code, const QByteArray &out) {
                            finish(code == 0 ? QString::fromUtf8(out).trimmed() : QString());
                        });
                });
            });
        });
    });
}

static QString deviceKind(const QJsonObject &device, bool input) {
    const QJsonObject p = device.value("properties").toObject();
    const QString name = device.value("name").toString().toLower();
    const QString form = p.value("device.form_factor").toString();
    const QString bus = p.value("device.bus").toString();
    const QString icon = p.value("device.icon_name").toString();
    const QString port = device.value("active_port").toString().toLower();
    const QString factory = p.value("factory.name").toString();
    if (input) {
        if (form == "webcam" || icon.contains("camera") || name.contains("webcam") || name.contains("insta360") || name.contains("camera"))
            return "camera";
        if (bus == "bluetooth" || name.startsWith("bluez_"))
            return "bluetooth";
        return "microphone";
    }
    if (form == "headphone" || form == "headset" || port.contains("headphone") || icon.contains("headphone") || icon.contains("headset"))
        return "headphones";
    if (bus == "bluetooth" || name.startsWith("bluez_"))
        return "bluetooth";
    if (name.contains("hdmi") || port.contains("hdmi") || name.contains("displayport") || port.contains("[out] dp") || name.contains(".dp"))
        return "display";
    if (factory.contains("null-audio-sink") || factory.contains("filter-chain") || !name.startsWith("alsa_"))
        return "virtual";
    if (bus == "usb")
        return "usb";
    return "speakers";
}

QVariantList Audio::parseDevices(const QByteArray &json, const QString &defaultName, bool inputs) {
    QVariantList out;
    const QJsonArray all = QJsonDocument::fromJson(json).array();
    for (const QJsonValue &value : all) {
        const QJsonObject d = value.toObject();
        const QString name = d.value("name").toString();
        if (name.isEmpty())
            continue;
        // A source that is only an output heard back isn't a microphone.
        const QJsonObject p = d.value("properties").toObject();
        if (inputs && (name.endsWith(".monitor") || p.value("device.class").toString() == "monitor"))
            continue;
        // Volume: the loudest channel, as a percent of normal (65536).
        double loudest = 0;
        const QJsonObject volume = d.value("volume").toObject();
        for (auto it = volume.begin(); it != volume.end(); ++it)
            loudest = std::max(loudest, it.value().toObject().value("value").toDouble());
        QString description = d.value("description").toString();
        if (description.isEmpty())
            description = p.value("node.description").toString(name);
        QVariantList ports;
        for (const QJsonValue &portValue : d.value("ports").toArray()) {
            const QJsonObject port = portValue.toObject();
            ports << QVariantMap{{"name", port.value("name").toString()},
                                 {"description", port.value("description").toString()},
                                 {"available", port.value("availability").toString() != "not available"}};
        }
        out << QVariantMap{
            {"index", d.value("index").toInt()},
            {"objectId", p.value("object.id").toString()},
            {"name", name},
            {"description", description},
            {"volume", int(std::lround(loudest * 100.0 / 65536.0))},
            {"muted", d.value("mute").toBool()},
            {"isDefault", name == defaultName},
            {"kind", deviceKind(d, inputs)},
            {"state", d.value("state").toString().toLower()},
            {"bus", p.value("device.bus").toString()},
            {"card", p.value("alsa.card_name").toString()},
            {"activePort", d.value("active_port").toString()},
            {"ports", ports},
        };
    }
    return out;
}

void Audio::setVolume(const QString &kind, const QString &name, int percent) {
    if (m_dryRun || name.isEmpty())
        return;
    percent = std::clamp(percent, 0, 150);
    const QString verb = kind == "input" ? "set-source-volume" : "set-sink-volume";
    const QString key = kind + ":" + name;
    m_pendingVolume[key] = {"pactl", verb, name, QString::number(percent) + "%"};
    runVolume(key);
}

void Audio::runVolume(const QString &key) {
    if (m_volumeRunning.contains(key) || !m_pendingVolume.contains(key))
        return;
    const QStringList command = m_pendingVolume.take(key);
    m_volumeRunning.insert(key);
    run(command, [this, key](int, const QByteArray &) {
        m_volumeRunning.remove(key);
        if (m_pendingVolume.contains(key))
            runVolume(key);
        else if (!m_subscribe)
            m_debounce.start();
    });
}

void Audio::setMuted(const QString &kind, const QString &name, bool muted) {
    if (m_dryRun || name.isEmpty())
        return;
    const bool input = kind == "input";
    const QVariantList &list = input ? m_inputs : m_outputs;
    bool current = muted;
    for (const QVariant &v : list)
        if (v.toMap().value("name").toString() == name)
            current = v.toMap().value("muted").toBool();
    auto done = [this](int, const QByteArray &) { m_debounce.start(); };
    // The default ones as Omarchy's keys do it: its OSD, the mic-mute light.
    if (current != muted && input && name == m_defaultInput && !QStandardPaths::findExecutable("omarchy-audio-input-mute").isEmpty())
        run({"omarchy-audio-input-mute"}, done);
    else if (current != muted && !input && name == m_volumeOutput && !QStandardPaths::findExecutable("omarchy-audio-output-volume").isEmpty())
        run({"omarchy-audio-output-volume", "mute-toggle"}, done);
    else
        run({"pactl", input ? "set-source-mute" : "set-sink-mute", name, muted ? "1" : "0"}, done);
}

void Audio::setDefault(const QString &kind, const QVariantMap &device) {
    if (m_dryRun)
        return;
    const bool input = kind == "input";
    const QString name = device.value("name").toString();
    const QString id = device.value("objectId").toString();
    if (name.isEmpty())
        return;
    auto done = [this](int, const QByteArray &) { m_debounce.start(); };
    const QString omarchy = input ? "omarchy-audio-input-set-default" : "omarchy-audio-output-set-default";
    if (!id.isEmpty() && !QStandardPaths::findExecutable(omarchy).isEmpty())
        run({omarchy, id, name}, done);
    else
        run({"pactl", input ? "set-default-source" : "set-default-sink", name}, done);
}
