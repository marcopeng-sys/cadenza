# Cadenza (internal name: Tempo) - a local-music player for the iPod touch 2G - 7G and iPhones (iOS 4.2.1 - 15)
#
# Built with Theos. This machine has no iOS linker, so the toolchain/bin shims
# route compiling to the host clang and armv6/armv7 linking/signing to tools/ios4ld.py.
# The arm64 slice uses a modern SDK (theos/sdks iPhoneOS15.6.sdk), ld64.lld and Procursus ldid (see DEVELOPMENT.md).
# On a machine with a real Theos iOS toolchain, delete the SDKBINPATH line.

export THEOS ?= $(HOME)/theos
SDKBINPATH = $(CURDIR)/toolchain/bin
export IOS4_SDK = $(THEOS)/sdks/iPhoneOS4.3.sdk

ARCHS = armv6 armv7 arm64
TARGET = iphone:clang:4.3:4.0
THEOS_PACKAGE_SCHEME =
FINALPACKAGE = 1

include $(THEOS)/makefiles/common.mk

# TEST_BUILD=1 builds the standalone remote-only test app. It installs as
# TempoTest.app with its own bundle id / data dir, and NEVER ships tempod.
STANDALONE_PREVIEW ?= 0
TEST_BUILD ?= 0
ifeq ($(STANDALONE_PREVIEW),1)
APPLICATION_NAME = TempoMarco
INSTALL_TARGET_PROCESSES = TempoMarco
else ifeq ($(TEST_BUILD),1)
APPLICATION_NAME = TempoTest
INSTALL_TARGET_PROCESSES = TempoTest
else
APPLICATION_NAME = Tempo
INSTALL_TARGET_PROCESSES = Tempo
endif
OPUS = third_party/opus
OPUS_FILES = $(wildcard $(OPUS)/celt/*.c $(OPUS)/silk/*.c $(OPUS)/src/*.c)
# playback engine code shared by the app and the background service
SHARED_FILES = src/TPEngines.m src/TPPlayerCore.m src/TPIPC.m src/TPTags.m src/TPID3.m src/tp_opusfile.c src/tp_flac.c src/tp_mp4.c src/tp_mp4opus.c src/tp_eq.c $(OPUS_FILES)
APP_FILES = $(filter-out $(SHARED_FILES),$(wildcard src/*.m))
# P3-R1: audio-info parsers are App-only (Now Playing display); never linked
# into tempod. Kept out of SHARED_FILES so the daemon stays unchanged.
AUDIO_INFO_FILES = src/tp_mp3header.c src/tp_flacinfo.c src/tp_opusinfo.c
Tempo_FILES = $(APP_FILES) $(SHARED_FILES) $(AUDIO_INFO_FILES)
Tempo_FRAMEWORKS = UIKit Foundation CoreFoundation CoreGraphics QuartzCore AudioToolbox ImageIO MediaPlayer
Tempo_CFLAGS = -fno-objc-arc -O2 -Wall -Wno-unused-variable \
	-DHAVE_CONFIG_H -I$(OPUS) -I$(OPUS)/include -I$(OPUS)/celt -I$(OPUS)/silk -I$(OPUS)/silk/fixed -I$(OPUS)/src -Isrc -Ithird_party/dr_flac -w
ifeq ($(TEST_BUILD),1)
Tempo_CFLAGS += -DTP_TEST_BUILD=1
endif
ifeq ($(STANDALONE_PREVIEW),1)
Tempo_CFLAGS += -DTP_MARCO_PREVIEW=1
endif
Tempo_CODESIGN_FLAGS = -Sentitlements.plist

# Theos derives instance variables from APPLICATION_NAME. When TEST_BUILD=1
# the instance is TempoTest, so mirror the Tempo_* settings to TempoTest_*.
ifeq ($(STANDALONE_PREVIEW),1)
TempoMarco_FILES = $(Tempo_FILES)
TempoMarco_FRAMEWORKS = $(Tempo_FRAMEWORKS)
TempoMarco_CFLAGS = $(Tempo_CFLAGS)
TempoMarco_CODESIGN_FLAGS = $(Tempo_CODESIGN_FLAGS)
else ifeq ($(TEST_BUILD),1)
TempoTest_FILES = $(Tempo_FILES)
TempoTest_FRAMEWORKS = $(Tempo_FRAMEWORKS)
TempoTest_CFLAGS = $(Tempo_CFLAGS)
TempoTest_CODESIGN_FLAGS = $(Tempo_CODESIGN_FLAGS)
endif

include $(THEOS_MAKE_PATH)/application.mk

# tempod: the background player service (launchd keeps it alive, see layout/Library/LaunchDaemons)
TOOL_NAME = tempod
tempod_FILES = daemon/main.m $(SHARED_FILES)
tempod_FRAMEWORKS = Foundation CoreFoundation AudioToolbox
tempod_INSTALL_PATH = /usr/libexec
tempod_CFLAGS = $(Tempo_CFLAGS) -Idaemon
tempod_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/tool.mk

ifneq ($(STANDALONE_PREVIEW),1)
after-install::
	install.exec "uicache >/dev/null 2>&1; killall -9 SpringBoard >/dev/null 2>&1 || true"
endif
