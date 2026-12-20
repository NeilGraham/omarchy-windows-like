#pragma once

#include <QByteArray>
#include <QHash>
#include <QList>
#include <QString>

// What Task Manager learns about processes from other programs than /proc,
// as plain functions over their output so the rules can be tested:
//
//   ss       the TCP connections of your own processes, with the bytes each
//            has sent and received (the Network column; Linux counts no other
//            traffic by process)
//   nvidia-smi pmon   how busy each process keeps an NVIDIA card
//   /proc/<pid>/fdinfo  the same for other cards (amdgpu, i915, xe: drm-engine-*)
//   pacman   which package a program is from, its repository and description
//            (the Publisher and Description columns)
namespace ProcExtras {

struct Socket {
    int pid = 0;
    QByteArray key;  // local and remote address
    quint64 sent = 0, received = 0;
};
// `ss -tinpOH state established`: each connection on one line. Connections
// to this computer itself (loopback) are left out, as Windows leaves them out.
QList<Socket> parseSs(const QByteArray &output);

struct GpuUse {
    int gpu = 0;          // nvidia-smi's index
    int pid = 0;
    double percent = 0;   // the busiest engine
    QString engine;       // "3D", "Compute", "Video Encode", "Video Decode"
    double memoryMb = 0;  // framebuffer memory
};
// Lines of `nvidia-smi pmon -s um`, headers and all ("-" is nothing).
QList<GpuUse> parsePmon(const QByteArray &text);

struct DrmClient {
    QString id;      // drm-pdev and drm-client-id: the same client on two descriptors
    QString pdev;    // the card's PCI address
    QHash<QString, quint64> engines;  // name -> nanoseconds busy so far
    quint64 memory = 0;               // bytes of the card's own memory
};
DrmClient parseFdinfo(const QByteArray &text);

// `pacman -Qo <paths>`: path -> package.
QHash<QString, QString> parseOwners(const QByteArray &output);
// `pacman -Sl`: package -> repository, for what is installed.
QHash<QString, QString> parseRepositories(const QByteArray &output);
// `pacman -Qi <packages>`: package -> description.
QHash<QString, QString> parseDescriptions(const QByteArray &output);
// Who a package comes from, by its repository: Arch Linux for Arch's own,
// Omarchy for Omarchy's, "AUR or local" for what no repository has.
QString publisher(const QString &repository);

}
