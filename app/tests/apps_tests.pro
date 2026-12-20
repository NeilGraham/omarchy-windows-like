QT += core gui qml quick quickcontrols2 testlib
CONFIG += c++17 testcase
TARGET = apps_tests
TEMPLATE = app

INCLUDEPATH += ../src ../src/areas/apps

HEADERS += ../src/areas/apps/appsparse.h ../src/areas/apps/appsmodels.h
SOURCES += apps_tests.cpp ../src/areas/apps/appsparse.cpp ../src/areas/apps/appsmodels.cpp
