QT += core gui qml quick quickcontrols2 dbus

CONFIG += c++17 release
TARGET = windows-like-settings
TEMPLATE = app

HEADERS += \
    src/backend.h \
    src/compat.h \
    src/drives.h \
    src/explorer.h \
    src/filemanager.h \
    src/foldermodel.h \
    src/iconprovider.h \
    src/monitors.h \
    src/performance.h \
    src/processes.h \
    src/procfs.h \
    src/rowmodel.h \
    src/services.h \
    src/setup.h \
    src/theme.h \
    src/translator.h

SOURCES += \
    src/main.cpp \
    src/backend.cpp \
    src/compat.cpp \
    src/drives.cpp \
    src/explorer.cpp \
    src/filemanager.cpp \
    src/foldermodel.cpp \
    src/iconprovider.cpp \
    src/monitors.cpp \
    src/performance.cpp \
    src/processes.cpp \
    src/procfs.cpp \
    src/rowmodel.cpp \
    src/services.cpp \
    src/setup.cpp \
    src/theme.cpp \
    src/translator.cpp

RESOURCES += src/resources.qrc
