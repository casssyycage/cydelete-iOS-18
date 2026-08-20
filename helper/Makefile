include $(THEOS)/makefiles/common.mk

TOOL_NAME = cydeletehelper
cydeletehelper_FILES = main.m
cydeletehelper_CFLAGS = -fobjc-arc -Wno-unused-parameter
cydeletehelper_FRAMEWORKS = Foundation
cydeletehelper_INSTALL_PATH = /usr/libexec/cydelete
cydeletehelper_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/tool.mk
