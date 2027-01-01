QT += core gui qml quick quickcontrols2 testlib network dbus
CONFIG += c++17 testcase
TARGET = windows-like-settings_tests
TEMPLATE = app

INCLUDEPATH += ../src

HEADERS += ../src/backend.h ../src/compat.h ../src/drives.h ../src/filemanager.h ../src/iconprovider.h ../src/iconitem.h ../src/monitors.h ../src/setup.h ../src/systools.h ../src/areas.h ../src/theme.h ../src/translator.h
SOURCES += windows-like-settings_tests.cpp ../src/backend.cpp ../src/compat.cpp ../src/drives.cpp ../src/filemanager.cpp ../src/iconprovider.cpp ../src/iconitem.cpp ../src/monitors.cpp ../src/setup.cpp ../src/systools.cpp ../src/theme.cpp ../src/translator.cpp
RESOURCES += ../src/resources.qrc
include(../src/areas/system/system.pri)
include(../src/areas/connect/connect.pri)
include(../src/areas/personal/personal.pri)
include(../src/areas/apps/apps.pri)
DEFINES += SRCDIR=\\\"$$PWD\\\"
