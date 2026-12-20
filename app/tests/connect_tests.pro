QT += core gui qml quick quickcontrols2 testlib network
CONFIG += c++17 testcase
TARGET = connect_tests
TEMPLATE = app

INCLUDEPATH += ../src ../src/areas/connect

HEADERS += ../src/areas/connect/connecttools.h ../src/areas/connect/inputsettings.h
SOURCES += connect_tests.cpp ../src/areas/connect/connecttools.cpp ../src/areas/connect/inputsettings.cpp
