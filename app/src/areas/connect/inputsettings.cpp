#include "inputsettings.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSaveFile>
#include <cmath>

namespace {

const QString BlockBegin = QStringLiteral("-- BEGIN Windows-like Settings");
const QString BlockEnd = QStringLiteral("-- END Windows-like Settings");

struct Spec {
    const char *key;
    const char *kind;
    double min;
    double max;
};

// What Settings may change, and the values each can take.
const Spec Specs[] = {
    {"sensitivity", "float", -1, 1},
    {"accel_profile", "string", 0, 0},
    {"left_handed", "bool", 0, 0},
    {"natural_scroll", "bool", 0, 0},
    {"scroll_factor", "float", 0.05, 10},
    {"repeat_rate", "int", 1, 200},
    {"repeat_delay", "int", 50, 3000},
    {"numlock_by_default", "bool", 0, 0},
    {"touchpad.natural_scroll", "bool", 0, 0},
    {"touchpad.tap_to_click", "bool", 0, 0},
    {"touchpad.disable_while_typing", "bool", 0, 0},
    {"touchpad.scroll_factor", "float", 0.05, 10},
    {"touchpad.clickfinger_behavior", "bool", 0, 0},
    {"touchpad.tap_and_drag", "bool", 0, 0},
    {"touchpad.middle_button_emulation", "bool", 0, 0},
};

const Spec *spec(const QString &key) {
    for (const Spec &s : Specs)
        if (key == QLatin1String(s.key))
            return &s;
    return nullptr;
}

// 0.35, not 0.350000; 1, not 1.0.
QString number(double value) {
    QString text = QString::number(value, 'f', 3);
    while (text.contains('.') && text.endsWith('0'))
        text.chop(1);
    if (text.endsWith('.'))
        text.chop(1);
    return text == "-0" ? "0" : text;
}

QString luaValue(const QString &key, const QVariant &value) {
    const QString k = InputSettings::kind(key);
    if (k == "bool")
        return value.toBool() ? "true" : "false";
    if (k == "int")
        return QString::number(value.toInt());
    if (k == "float")
        return number(value.toDouble());
    QString escaped = value.toString();
    escaped.replace("\\", "\\\\").replace("\"", "\\\"");
    return "\"" + escaped + "\"";
}

QVariant parseLuaValue(const QString &key, QString text) {
    text = text.trimmed();
    if (text.endsWith(','))
        text.chop(1);
    text = text.trimmed();
    const QString k = InputSettings::kind(key);
    if (k == "bool")
        return text == "true" ? QVariant(true) : text == "false" ? QVariant(false) : QVariant();
    if (k == "string") {
        if (text.size() < 2 || !text.startsWith('"') || !text.endsWith('"'))
            return {};
        QString inner = text.mid(1, text.size() - 2);
        inner.replace("\\\"", "\"").replace("\\\\", "\\");
        return inner;
    }
    bool ok = false;
    const double number = text.toDouble(&ok);
    if (!ok)
        return {};
    return InputSettings::normalized(key, number);
}

} // namespace

InputSettings::InputSettings(const QString &hyprctl, const QString &configPath, bool dryRun, QObject *parent)
    : QObject(parent), m_hyprctl(hyprctl), m_configPath(configPath), m_dryRun(dryRun) {
    connect(&m_process, &QProcess::finished, this, [this](int code, QProcess::ExitStatus status) {
        const QByteArray output = m_process.readAllStandardOutput();
        if (code != 0 || status != QProcess::NormalExit)
            return;
        const QVariantMap parsed = parseOptions(output);
        if (parsed.isEmpty())
            return;
        m_values = parsed;
        m_ready = true;
        emit valuesChanged();
    });
}

InputSettings::~InputSettings() {
    if (m_process.state() != QProcess::NotRunning) {
        m_process.kill();
        m_process.waitForFinished(1000);
    }
}

const QStringList &InputSettings::keys() {
    static const QStringList list = [] {
        QStringList out;
        for (const Spec &s : Specs)
            out << QString::fromLatin1(s.key);
        return out;
    }();
    return list;
}

QString InputSettings::kind(const QString &key) {
    const Spec *s = spec(key);
    return s ? QString::fromLatin1(s->kind) : QString();
}

QVariant InputSettings::normalized(const QString &key, const QVariant &value) {
    const Spec *s = spec(key);
    if (!s || !value.isValid())
        return {};
    const QString k = QString::fromLatin1(s->kind);
    if (k == "bool") {
        if (value.typeId() == QMetaType::Bool)
            return value.toBool();
        if (value.canConvert<double>() && value.typeId() != QMetaType::QString)
            return value.toDouble() != 0;
        return {};
    }
    if (k == "string") {
        const QString text = value.toString();
        // Hyprland's profiles that need nothing more than a name.
        if (key == "accel_profile" && text != "" && text != "adaptive" && text != "flat")
            return {};
        return text;
    }
    bool ok = false;
    const double number = value.toDouble(&ok);
    if (!ok || !std::isfinite(number) || number < s->min || number > s->max)
        return {};
    if (k == "int")
        return int(std::lround(number));
    return std::round(number * 1000) / 1000;
}

QString InputSettings::optionName(const QString &key) {
    QString name = key;
    name.replace('.', ':');
    return "input:" + name;
}

QVariantMap InputSettings::parseBlock(const QString &text) {
    QVariantMap out;
    const QStringList lines = text.split('\n');
    const int begin = lines.indexOf(BlockBegin);
    if (begin < 0)
        return out;
    static const QRegularExpression assignment(QStringLiteral("^\\s*([A-Za-z_]+)\\s*=\\s*(.*)$"));
    QString table;
    for (int i = begin + 1; i < lines.size() && lines.at(i).trimmed() != BlockEnd; ++i) {
        const QString line = lines.at(i).trimmed();
        if (line.startsWith("--") || line.isEmpty())
            continue;
        if (line.startsWith('}')) {
            table.clear();
            continue;
        }
        const auto m = assignment.match(line);
        if (!m.hasMatch())
            continue;
        const QString name = m.captured(1);
        const QString value = m.captured(2).trimmed();
        if (value.startsWith('{')) {
            // input = { opens the settings; touchpad = { a table inside it.
            table = name == "input" ? QString() : name;
            continue;
        }
        const QString key = table.isEmpty() ? name : table + "." + name;
        if (!spec(key))
            continue;
        const QVariant parsed = parseLuaValue(key, value);
        if (parsed.isValid())
            out.insert(key, parsed);
    }
    return out;
}

QString InputSettings::luaTable(const QVariantMap &values, bool multiline) {
    QStringList top, touchpad;
    // In the order Settings knows them, so the block reads the same each time.
    for (const QString &key : keys()) {
        if (!values.contains(key))
            continue;
        const QString value = luaValue(key, values.value(key));
        if (key.startsWith("touchpad."))
            touchpad << key.mid(9) + " = " + value;
        else
            top << key + " = " + value;
    }
    if (!multiline) {
        QStringList inner = top;
        if (!touchpad.isEmpty())
            inner << "touchpad = { " + touchpad.join(", ") + " }";
        return "{ input = { " + inner.join(", ") + " } }";
    }
    QStringList out{"{", "  input = {"};
    for (const QString &line : top)
        out << "    " + line + ",";
    if (!touchpad.isEmpty()) {
        out << "    touchpad = {";
        for (const QString &line : touchpad)
            out << "      " + line + ",";
        out << "    },";
    }
    out << "  }," << "}";
    return out.join('\n');
}

QString InputSettings::withBlock(const QString &text, const QVariantMap &values) {
    QStringList block;
    if (!values.isEmpty()) {
        block << BlockBegin
              << "-- Mouse, touchpad and keyboard, as set in Settings > Bluetooth & devices. Settings rewrites"
              << "-- this block; delete it to go back to the settings above."
              << "hl.config(" + luaTable(values, true) + ")"
              << BlockEnd;
    }

    QStringList lines = text.split('\n');
    const int begin = lines.indexOf(BlockBegin);
    int end = begin < 0 ? -1 : lines.indexOf(BlockEnd, begin);
    if (begin >= 0 && end < 0)
        end = lines.size() - 1; // A block left open: it runs to the end.
    if (begin >= 0) {
        QStringList result = lines.mid(0, begin);
        // Taking the block out takes the blank line put before it too.
        if (block.isEmpty() && !result.isEmpty() && result.last().trimmed().isEmpty())
            result.removeLast();
        result << block << lines.mid(end + 1);
        return result.join('\n');
    }
    if (block.isEmpty())
        return text;
    QString out = text;
    if (!out.isEmpty() && !out.endsWith('\n'))
        out += '\n';
    if (!out.isEmpty())
        out += '\n';
    return out + block.join('\n') + '\n';
}

QVariantMap InputSettings::parseOptions(const QByteArray &output) {
    QVariantMap out;
    // One JSON object per option, with blank lines between them.
    int depth = 0, start = -1;
    bool inString = false, escaped = false;
    for (int i = 0; i < output.size(); ++i) {
        const char c = output.at(i);
        if (inString) {
            if (escaped)
                escaped = false;
            else if (c == '\\')
                escaped = true;
            else if (c == '"')
                inString = false;
            continue;
        }
        if (c == '"') {
            inString = true;
        } else if (c == '{') {
            if (depth++ == 0)
                start = i;
        } else if (c == '}' && depth > 0 && --depth == 0 && start >= 0) {
            const QJsonObject o = QJsonDocument::fromJson(output.mid(start, i - start + 1)).object();
            const QString option = o.value("option").toString();
            for (const QString &key : keys()) {
                if (optionName(key) != option)
                    continue;
                const QString k = kind(key);
                QVariant value;
                if (k == "bool")
                    value = o.contains("bool") ? o.value("bool").toBool() : o.value("int").toInt() != 0;
                else if (k == "int")
                    value = o.value("int").toInt();
                else if (k == "float")
                    value = std::round(o.value("float").toDouble() * 1000) / 1000;
                else {
                    const QString text = o.value("str").toString();
                    value = text == "[[EMPTY]]" ? QString() : text;
                }
                out.insert(key, value);
            }
            start = -1;
        }
    }
    return out;
}

QVariantMap InputSettings::saved() const {
    return parseBlock(readConfig());
}

void InputSettings::refresh() {
    if (m_hyprctl.isEmpty() || m_dryRun || m_process.state() != QProcess::NotRunning)
        return;
    QStringList batch;
    for (const QString &key : keys())
        batch << "getoption " + optionName(key);
    m_process.start(m_hyprctl, {"-j", "--batch", batch.join("; ")});
}

bool InputSettings::set(const QString &key, const QVariant &value) {
    const QVariant v = normalized(key, value);
    if (!v.isValid()) {
        setError(tr("%1 can't be set to %2.").arg(key, value.toString()));
        return false;
    }
    if (m_dryRun)
        return true;
    QVariantMap one;
    one.insert(key, v);
    if (!m_hyprctl.isEmpty() && !eval("hl.config(" + luaTable(one) + ")"))
        return false;

    const QString before = readConfig();
    QVariantMap values = parseBlock(before);
    values.insert(key, v);
    if (!writeConfig(withBlock(before, values)))
        return false;
    setError({});
    m_values.insert(key, v);
    emit valuesChanged();
    return true;
}

QString InputSettings::readConfig() const {
    QFile file(m_configPath);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    return QString::fromUtf8(file.readAll());
}

bool InputSettings::writeConfig(const QString &text) {
    if (text == readConfig())
        return true;
    QDir().mkpath(QFileInfo(m_configPath).absolutePath());
    // A copy as it was, the way Omarchy keeps them, before the first change.
    if (!m_backedUp && QFileInfo::exists(m_configPath)) {
        const QString backup = m_configPath + ".bak." + QString::number(QDateTime::currentSecsSinceEpoch());
        if (QFileInfo::exists(backup) || QFile::copy(m_configPath, backup))
            m_backedUp = true;
    }
    QSaveFile file(m_configPath);
    // Follow a symlinked config (dotfiles) rather than replacing the link.
    file.setDirectWriteFallback(true);
    if (!file.open(QIODevice::WriteOnly) || file.write(text.toUtf8()) < 0 || !file.commit()) {
        setError(tr("Couldn't save %1: %2").arg(m_configPath, file.errorString()));
        return false;
    }
    return true;
}

bool InputSettings::eval(const QString &lua) {
    QProcess process;
    process.start(m_hyprctl, {"eval", lua});
    if (!process.waitForFinished(3000)) {
        process.kill();
        process.waitForFinished(500);
        setError(tr("Hyprland didn't answer."));
        return false;
    }
    const QString output = QString::fromUtf8(process.readAllStandardOutput() + process.readAllStandardError()).trimmed();
    if (process.exitCode() != 0 || output.contains("error", Qt::CaseInsensitive)) {
        setError(tr("Hyprland didn't take the setting: %1").arg(output.isEmpty() ? tr("no reason given") : output));
        return false;
    }
    return true;
}

void InputSettings::setError(const QString &error) {
    if (m_error == error)
        return;
    m_error = error;
    emit errorChanged();
}
