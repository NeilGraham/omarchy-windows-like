QT += core gui qml quick testlib
CONFIG += c++17 testcase
TARGET = personal_tests
TEMPLATE = app

INCLUDEPATH += ../src

HEADERS += ../src/areas/personal/personal.h
SOURCES += personal_tests.cpp ../src/areas/personal/personal.cpp
