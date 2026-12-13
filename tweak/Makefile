export TARGET = iphone:clang:9.3:6.0
export ARCHS = armv7 arm64
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Sirix
Sirix_FILES = Tweak.xm SXController.m SXOverlay.m
Sirix_FRAMEWORKS = UIKit Foundation AVFoundation AudioToolbox QuartzCore CoreGraphics
Sirix_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-arc-performSelector-leaks

include $(THEOS_MAKE_PATH)/tweak.mk
