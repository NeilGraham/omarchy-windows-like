CXX ?= g++
PKGS = hyprland hyprgraphics libdrm libinput libudev pixman-1 wayland-server xkbcommon xcb
CXXFLAGS ?= -O2
CXXFLAGS += -std=c++2b -shared -fPIC -fno-gnu-unique $(shell pkg-config --cflags $(PKGS))
LDLIBS = $(shell pkg-config --libs $(PKGS))

SRC = main.cpp tabs.cpp popups.cpp titlebar.cpp appbuttons.cpp looks.cpp apptabs.cpp

drag-events.so: $(SRC) tabs.hpp popups.hpp titlebar.hpp appbuttons.hpp looks.hpp apptabs.hpp frames.hpp
	$(CXX) $(CXXFLAGS) $(SRC) -o $@ $(LDLIBS)
	@# A function declared in an anonymous namespace but defined elsewhere
	@# links fine and only fails when Hyprland loads the plugin. One of Lua's
	@# included without extern "C" fails later still, when it is first called,
	@# and takes Hyprland down with it.
	@if nm -C -u $@ | grep -E '\(anonymous namespace\)|lua_[a-z]+\('; then rm -f $@; exit 1; fi

clean:
	rm -f drag-events.so

.PHONY: clean
