QT += quick quickcontrols2 qml dbus gui
CONFIG += c++17 release
TEMPLATE = app
TARGET = asustuf-control

DESTDIR = $$PWD/../build
OBJECTS_DIR = $$PWD/../build/ui-obj
MOC_DIR = $$PWD/../build/ui-moc

SOURCES += main.cpp backend.cpp
HEADERS += backend.h
