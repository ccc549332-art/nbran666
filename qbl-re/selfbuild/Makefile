// Makefile —— Theos 工程（GitHub Actions 可云编）
TARGET = iphone:clang:latest:15.0
ARCHS  = arm64 arm64e

TWEAK_NAME = qblesp

qblesp_FILES = Tweak.xm esp.mm overlay.mm aimbot.mm aimbot_touch.mm \
               settings_view.mm projectile.mm items.mm scanner.cpp visibility.mm \
               imgui/imgui.cpp imgui/imgui_draw.cpp imgui/imgui_tables.cpp \
               imgui/imgui_widgets.cpp imgui/backends/imgui_impl_metal.mm

qblesp_FRAMEWORKS = UIKit Foundation Metal MetalKit QuartzCore CoreGraphics
qblesp_PRIVATE_FRAMEWORKS = IOKit
qblesp_LIBRARIES = substrate
qblesp_CFLAGS = -fobjc-arc -std=c++17 -Wno-deprecated-declarations
qblesp_CCFLAGS = -std=c++17
qblesp_LDFLAGS = -framework IOKit

include $(THEOS)/makefiles/common.mk
include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard"
