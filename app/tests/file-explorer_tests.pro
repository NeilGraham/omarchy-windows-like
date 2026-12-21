QT += core gui qml quick quickcontrols2 testlib dbus
CONFIG += c++17 testcase
TARGET = file-explorer_tests
TEMPLATE = app

INCLUDEPATH += ../src

HEADERS += ../src/backend.h ../src/compat.h ../src/desktopshell.h ../src/drives.h ../src/explorer.h ../src/fileactions.h ../src/filedrag.h ../src/popupplacer.h ../src/iconprovider.h ../src/filechooser.h ../src/filemanager.h ../src/foldergroups.h ../src/foldermodel.h ../src/theme.h ../src/translator.h
SOURCES += file-explorer_tests.cpp ../src/backend.cpp ../src/compat.cpp ../src/desktopshell.cpp ../src/drives.cpp ../src/explorer.cpp ../src/fileactions.cpp ../src/filedrag.cpp ../src/popupplacer.cpp ../src/iconprovider.cpp ../src/filechooser.cpp ../src/filemanager.cpp ../src/foldergroups.cpp ../src/foldermodel.cpp ../src/theme.cpp ../src/translator.cpp
RESOURCES += ../src/resources.qrc
DEFINES += SRCDIR=\\\"$$PWD\\\"
LIBS += -lLayerShellQtInterface
