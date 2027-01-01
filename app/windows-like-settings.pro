QT += core gui qml quick quickcontrols2 dbus network

CONFIG += c++20 release
TARGET = windows-like-settings
TEMPLATE = app

HEADERS += \
    src/backend.h \
    src/compat.h \
    src/desktopshell.h src/hyprfocus.h \
    src/desktopentry.h \
    src/drives.h \
    src/explorer.h \
    src/fileactions.h \
    src/filedrag.h \
    src/filetransfer.h \
    src/remote.h src/networkdrives.h src/foldertree.h src/titletabs.h src/sftp.h \
    src/popupplacer.h \
    src/filechooser.h \
    src/filemanager.h \
    src/foldergroups.h src/foldermodel.h \
    src/recyclebin.h \
    src/undohistory.h \
    src/launcherprogress.h \
    src/explorerwindow.h src/iconitem.h src/iconprovider.h \
    src/monitors.h \
    src/performance.h \
    src/processes.h \
    src/procextras.h \
    src/tmstartup.h \
    src/procfs.h \
    src/rowmodel.h \
    src/services.h \
    src/runbox.h \
    src/setup.h \
    src/shortcuts.h \
    src/systools.h \
    src/areas.h \
    src/theme.h \
    src/translator.h

SOURCES += \
    src/main.cpp \
    src/backend.cpp \
    src/compat.cpp \
    src/desktopshell.cpp \
    src/desktopentry.cpp \
    src/drives.cpp \
    src/explorer.cpp \
    src/fileactions.cpp \
    src/filedrag.cpp \
    src/filetransfer.cpp \
    src/remote.cpp src/networkdrives.cpp src/foldertree.cpp src/titletabs.cpp src/sftp.cpp \
    src/popupplacer.cpp \
    src/filechooser.cpp \
    src/filemanager.cpp \
    src/foldergroups.cpp src/foldermodel.cpp \
    src/recyclebin.cpp \
    src/undohistory.cpp \
    src/launcherprogress.cpp \
    src/explorerwindow.cpp src/iconitem.cpp src/iconprovider.cpp \
    src/monitors.cpp \
    src/performance.cpp \
    src/processes.cpp \
    src/procextras.cpp \
    src/tmstartup.cpp \
    src/procfs.cpp \
    src/rowmodel.cpp \
    src/services.cpp \
    src/runbox.cpp \
    src/setup.cpp \
    src/shortcuts.cpp \
    src/systools.cpp \
    src/theme.cpp \
    src/translator.cpp

# The desktop's windows on the layer-shell's bottom layer (layer-shell-qt).
LIBS += -lLayerShellQtInterface
# Network drives (gvfs), through GIO.
CONFIG += link_pkgconfig
PKGCONFIG += gio-2.0

RESOURCES += src/resources.qrc

# The areas of Settings, each its own pages and C++.
include(src/areas/system/system.pri)
include(src/areas/connect/connect.pri)
include(src/areas/personal/personal.pri)
include(src/areas/apps/apps.pri)
