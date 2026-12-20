QT += core gui qml quick quickcontrols2 testlib dbus
CONFIG += c++17 testcase
TARGET = system_tests
TEMPLATE = app

INCLUDEPATH += ../src

# Storage reads drives as This PC does (drives.cpp), which brings what it uses.
HEADERS += ../src/filemanager.h ../src/backend.h ../src/compat.h ../src/drives.h ../src/theme.h ../src/translator.h \
    ../src/areas/system/audio.h ../src/areas/system/systemconfig.h
SOURCES += system_tests.cpp ../src/filemanager.cpp ../src/backend.cpp ../src/compat.cpp ../src/drives.cpp ../src/theme.cpp ../src/translator.cpp \
    ../src/areas/system/audio.cpp ../src/areas/system/systemconfig.cpp
