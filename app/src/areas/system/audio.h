#pragma once

#include <QObject>
#include <QProcess>
#include <QStringList>
#include <QTimer>
#include <QVariant>
#include <functional>

// Sound, for the Sound page (`audio`): the outputs and inputs PipeWire has
// (through its PulseAudio side, `pactl -f json`), which is the default, how
// loud each is and whether it is muted. Changes go the way Omarchy makes
// them: the default through omarchy-audio-{output,input}-set-default (which
// also moves what is playing), mute of the default through Omarchy's own
// commands (its OSD, the mic-mute light), volume through pactl.
//
// While `active` (the page is in front) `pactl subscribe` keeps it live.
class Audio : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool available READ available NOTIFY changed)
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    Q_PROPERTY(QVariantList outputs READ outputs NOTIFY changed)
    Q_PROPERTY(QVariantList inputs READ inputs NOTIFY changed)
    Q_PROPERTY(QString defaultOutput READ defaultOutput NOTIFY changed)
    Q_PROPERTY(QString defaultInput READ defaultInput NOTIFY changed)
    // The sink whose volume the default output really uses (a speaker tuning
    // or EasyEffects sits in front of the real one): omarchy-audio-output-sink.
    Q_PROPERTY(QString volumeOutput READ volumeOutput NOTIFY changed)

public:
    explicit Audio(bool dryRun = false, QObject *parent = nullptr);
    ~Audio() override;

    bool available() const { return m_available; }
    bool active() const { return m_active; }
    void setActive(bool active);
    QVariantList outputs() const { return m_outputs; }
    QVariantList inputs() const { return m_inputs; }
    QString defaultOutput() const { return m_defaultOutput; }
    QString defaultInput() const { return m_defaultInput; }
    QString volumeOutput() const { return m_volumeOutput; }

    Q_INVOKABLE void refresh();
    // kind is "output" or "input"; percent 0-150.
    Q_INVOKABLE void setVolume(const QString &kind, const QString &name, int percent);
    Q_INVOKABLE void setMuted(const QString &kind, const QString &name, bool muted);
    Q_INVOKABLE void setDefault(const QString &kind, const QVariantMap &device);

    // `pactl -f json list sinks` (or sources) as the page lists them: monitors
    // of outputs left out, each with its volume as a percent and a kind for
    // its icon (headphones, speakers, display, bluetooth, usb, virtual,
    // microphone, camera).
    static QVariantList parseDevices(const QByteArray &json, const QString &defaultName, bool inputs);
    // Which pactl events mean the list may have changed.
    static bool eventMatters(const QString &line);

signals:
    void changed();
    void activeChanged();

private:
    void run(const QStringList &command, std::function<void(int, const QByteArray &)> done);
    void runVolume(const QString &key);

    bool m_dryRun;
    bool m_available = false;
    bool m_active = false;
    bool m_refreshing = false;
    bool m_again = false;
    QVariantList m_outputs, m_inputs;
    QString m_defaultOutput, m_defaultInput, m_volumeOutput;
    QProcess *m_subscribe = nullptr;
    QTimer m_debounce;
    // A slider sends many values: one pactl at a time per device, the last
    // value waiting.
    QHash<QString, QStringList> m_pendingVolume;
    QSet<QString> m_volumeRunning;
};
