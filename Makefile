TARGET := iphone:clang:16.5:15.0
ARCHS := arm64 arm64e
INSTALL_TARGET_PROCESSES := SpringBoard Preferences
GO_EASY_ON_ME := 1
export TARGET ARCHS GO_EASY_ON_ME

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = CyDelete
CyDelete_FILES = Tweak.x
CyDelete_CFLAGS = -fobjc-arc -Wno-unused-variable -Wno-deprecated-declarations -Wno-objc-method-access
CyDelete_FRAMEWORKS = Foundation UIKit CoreGraphics

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs helper
include $(THEOS_MAKE_PATH)/aggregate.mk

after-install::
	install.exec "killall -9 SpringBoard || true"
