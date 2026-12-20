QT += core gui qml quick quickcontrols2 testlib
CONFIG += c++17 testcase
TARGET = task-manager_tests
TEMPLATE = app

INCLUDEPATH += ../src

HEADERS += ../src/filemanager.h ../src/iconprovider.h ../src/performance.h ../src/processes.h ../src/procfs.h ../src/rowmodel.h ../src/services.h ../src/theme.h
SOURCES += task-manager_tests.cpp ../src/filemanager.cpp ../src/iconprovider.cpp ../src/performance.cpp ../src/processes.cpp ../src/procfs.cpp ../src/rowmodel.cpp ../src/services.cpp ../src/theme.cpp
RESOURCES += ../src/resources.qrc
