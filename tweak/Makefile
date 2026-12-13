export TARGET = iphone:clang:9.3:6.0
export ARCHS = armv7
INSTALL_TARGET_PROCESSES = SpringBoard
 
include $(THEOS)/makefiles/common.mk
 
TWEAK_NAME = Sirix
Sirix_FILES = Tweak.x SXController.m SXOverlay.m
Sirix_FRAMEWORKS = UIKit Foundation AVFoundation AudioToolbox QuartzCore CoreGraphics
Sirix_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-arc-performSelector-leaks
# The 9.3 SDK stubs are incomplete (memset is not found in them), so let dyld resolve it at runtime.
Sirix_LDFLAGS = -Wl,-undefined,dynamic_lookup
 
include $(THEOS_MAKE_PATH)/tweak.mk
 
