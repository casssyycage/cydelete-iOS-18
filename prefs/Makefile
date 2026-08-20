include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = CyDelete
CyDelete_FILES = CyDeleteRootListController.m
CyDelete_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-objc-method-access -Wno-incompatible-pointer-types
CyDelete_FRAMEWORKS = UIKit Foundation CoreGraphics MessageUI
CyDelete_PRIVATE_FRAMEWORKS = Preferences
CyDelete_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
