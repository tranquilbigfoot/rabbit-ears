export ARCHS = armv7
export TARGET = iphone:clang:8.4:5.0

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = JellyOld

JellyOld_FILES = main.m AppDelegate.m JFClient.m LoginViewController.m ItemListViewController.m JFPlayer.m NowPlayingViewController.m JFPosterCell.m JFDownloads.m JFDownloadStream.m JFLocalServer.m JFOptionsViewController.m JFSubtitles.m JFPrefs.m JFSettingsViewController.m JFUpNext.m JFDetailView.m JFBrowseBar.m JFPlaylistPicker.m JFGuideView.m JFLiveProxy.m IntroViewController.m
JellyOld_FRAMEWORKS = UIKit Foundation CoreGraphics MediaPlayer AVFoundation CoreMedia QuartzCore
JellyOld_CFLAGS = -fobjc-arc
# The 8.4 SDK predates current clang module support.
JellyOld_USE_MODULES = 0
# Xcode 27 has no classic linker, and its new one makes armv7 binaries that crash on iOS 5.
# ld-classic comes from the Command Line Tools for Xcode 26.4.1.
JellyOld_LDFLAGS = --ld-path=$(THEOS)/ld-classic/bin/ld-classic

include $(THEOS_MAKE_PATH)/application.mk
