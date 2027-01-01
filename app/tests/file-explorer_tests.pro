QT += core gui qml quick quickcontrols2 testlib dbus
CONFIG += c++17 testcase
TARGET = file-explorer_tests
TEMPLATE = app

INCLUDEPATH += ../src

HEADERS += ../src/filedrag.h ../src/filetransfer.h ../src/remote.h ../src/sftp.h ../src/networkdrives.h ../src/foldertree.h ../src/titletabs.h ../src/foldergroups.h ../src/desktopentry.h ../src/shortcuts.h ../src/runbox.h ../src/backend.h ../src/compat.h ../src/desktopshell.h ../src/drives.h ../src/explorer.h ../src/fileactions.h ../src/popupplacer.h ../src/iconprovider.h ../src/iconitem.h ../src/filechooser.h ../src/filemanager.h ../src/foldermodel.h ../src/recyclebin.h ../src/undohistory.h ../src/launcherprogress.h ../src/theme.h ../src/translator.h
SOURCES += file-explorer_tests.cpp ../src/filedrag.cpp ../src/filetransfer.cpp ../src/remote.cpp ../src/sftp.cpp ../src/networkdrives.cpp ../src/foldertree.cpp ../src/titletabs.cpp ../src/foldergroups.cpp ../src/desktopentry.cpp ../src/shortcuts.cpp ../src/runbox.cpp ../src/backend.cpp ../src/compat.cpp ../src/desktopshell.cpp ../src/drives.cpp ../src/explorer.cpp ../src/fileactions.cpp ../src/popupplacer.cpp ../src/iconprovider.cpp ../src/iconitem.cpp ../src/filechooser.cpp ../src/filemanager.cpp ../src/foldermodel.cpp ../src/recyclebin.cpp ../src/undohistory.cpp ../src/launcherprogress.cpp ../src/theme.cpp ../src/translator.cpp
RESOURCES += ../src/resources.qrc
DEFINES += SRCDIR=\\\"$$PWD\\\"
LIBS += -lLayerShellQtInterface
CONFIG += link_pkgconfig
PKGCONFIG += gio-2.0
