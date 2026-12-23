#!/usr/bin/env python3
"""Generate the dependency-free Xcode project; source folders stay synchronized."""
from pathlib import Path

root = Path(__file__).resolve().parent
project = root / 'Fill.xcodeproj'
project.mkdir(exist_ok=True)
project.joinpath('project.pbxproj').write_text('''// !$*UTF8*$!
{
 archiveVersion = 1;
 classes = {};
 objectVersion = 77;
 objects = {
  A00000000000000000000001 = {isa = PBXProject; attributes = {BuildIndependentTargetsInParallel = YES; LastUpgradeCheck = 2700; TargetAttributes = {A00000000000000000000010 = {CreatedOnToolsVersion = 27.2;}; A00000000000000000000020 = {CreatedOnToolsVersion = 27.2; TestTargetID = A00000000000000000000010;};};}; buildConfigurationList = A00000000000000000000002; compatibilityVersion = "Xcode 16.0"; developmentRegion = "zh-Hans"; hasScannedForEncodings = 0; knownRegions = (en, "zh-Hans", Base); mainGroup = A00000000000000000000003; packageReferences = (A00000000000000000000040); preferredProjectObjectVersion = 77; productRefGroup = A00000000000000000000004; projectDirPath = ""; projectRoot = ""; targets = (A00000000000000000000010, A00000000000000000000020, A00000000000000000000030);};
  A00000000000000000000002 = {isa = XCConfigurationList; buildConfigurations = (A00000000000000000000005,A00000000000000000000006); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;};
  A00000000000000000000003 = {isa = PBXGroup; children = (A00000000000000000000007,A00000000000000000000008,A00000000000000000000009,A00000000000000000000004); sourceTree = "<group>";};
  A00000000000000000000004 = {isa = PBXGroup; children = (A00000000000000000000011,A00000000000000000000021,A00000000000000000000031); name = Products; sourceTree = "<group>";};
  A00000000000000000000005 = {isa = XCBuildConfiguration; buildSettings = {CLANG_ENABLE_MODULES = YES; CLANG_ENABLE_OBJC_ARC = YES; DEBUG_INFORMATION_FORMAT = dwarf; ENABLE_TESTABILITY = YES; GCC_OPTIMIZATION_LEVEL = 0; ONLY_ACTIVE_ARCH = YES; GCC_PREPROCESSOR_DEFINITIONS = ("DEBUG=1","$(inherited)"); IPHONEOS_DEPLOYMENT_TARGET = 17.0; SDKROOT = iphoneos; SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)"; SWIFT_OPTIMIZATION_LEVEL = "-Onone"; SWIFT_VERSION = 5.0;}; name = Debug;};
  A00000000000000000000006 = {isa = XCBuildConfiguration; buildSettings = {CLANG_ENABLE_MODULES = YES; CLANG_ENABLE_OBJC_ARC = YES; DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym"; IPHONEOS_DEPLOYMENT_TARGET = 17.0; SDKROOT = iphoneos; SWIFT_COMPILATION_MODE = wholemodule; SWIFT_VERSION = 5.0;}; name = Release;};
  A00000000000000000000007 = {isa = PBXFileSystemSynchronizedRootGroup; path = Fill; sourceTree = "<group>";};
  A00000000000000000000008 = {isa = PBXFileSystemSynchronizedRootGroup; path = FillUITests; sourceTree = "<group>";};
  A00000000000000000000009 = {isa = PBXFileSystemSynchronizedRootGroup; path = FillTests; sourceTree = "<group>";};
  A00000000000000000000010 = {isa = PBXNativeTarget; buildConfigurationList = A00000000000000000000012; buildPhases = (A00000000000000000000013,A00000000000000000000014,A00000000000000000000015); buildRules = (); dependencies = (); fileSystemSynchronizedGroups = (A00000000000000000000007,A00000000000000000000069); name = Fill; packageProductDependencies = (A00000000000000000000041); productName = Fill; productReference = A00000000000000000000011; productType = "com.apple.product-type.application";};
  A00000000000000000000011 = {isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Fill.app; sourceTree = BUILT_PRODUCTS_DIR;};
  A00000000000000000000012 = {isa = XCConfigurationList; buildConfigurations = (A00000000000000000000016,A00000000000000000000017); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;};
  A00000000000000000000013 = {isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000014 = {isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (A00000000000000000000042); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000015 = {isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000016 = {isa = XCBuildConfiguration; buildSettings = {ASSETCATALOG_COMPILER_APPICON_NAME = QuotaLedgerIcon; ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor; CODE_SIGN_STYLE = Automatic; CURRENT_PROJECT_VERSION = 50; GENERATE_INFOPLIST_FILE = YES; INFOPLIST_KEY_CFBundleDisplayName = "盏 · Fill"; INFOPLIST_KEY_LSApplicationCategoryType = "public.app-category.productivity"; INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES; INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents = YES; INFOPLIST_KEY_UILaunchScreen_Generation = YES; INFOPLIST_KEY_UISupportedInterfaceOrientations = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"; INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"; IPHONEOS_DEPLOYMENT_TARGET = 17.0; MARKETING_VERSION = 1.0.3; PRODUCT_BUNDLE_IDENTIFIER = app.fill.quota; PRODUCT_NAME = "$(TARGET_NAME)"; SUPPORTED_PLATFORMS = "iphoneos iphonesimulator"; SUPPORTS_MACCATALYST = NO; SWIFT_EMIT_LOC_STRINGS = YES; STRINGS_FILE_OUTPUT_ENCODING = binary; TARGETED_DEVICE_FAMILY = "1,2";}; name = Debug;};
  A00000000000000000000017 = {isa = XCBuildConfiguration; buildSettings = {ASSETCATALOG_COMPILER_APPICON_NAME = QuotaLedgerIcon; ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor; CODE_SIGN_STYLE = Automatic; CURRENT_PROJECT_VERSION = 50; GENERATE_INFOPLIST_FILE = YES; INFOPLIST_KEY_CFBundleDisplayName = "盏 · Fill"; INFOPLIST_KEY_LSApplicationCategoryType = "public.app-category.productivity"; INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES; INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents = YES; INFOPLIST_KEY_UILaunchScreen_Generation = YES; INFOPLIST_KEY_UISupportedInterfaceOrientations = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"; INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"; IPHONEOS_DEPLOYMENT_TARGET = 17.0; MARKETING_VERSION = 1.0.3; PRODUCT_BUNDLE_IDENTIFIER = app.fill.quota; PRODUCT_NAME = "$(TARGET_NAME)"; SUPPORTED_PLATFORMS = "iphoneos iphonesimulator"; SUPPORTS_MACCATALYST = NO; SWIFT_EMIT_LOC_STRINGS = YES; STRINGS_FILE_OUTPUT_ENCODING = binary; TARGETED_DEVICE_FAMILY = "1,2";}; name = Release;};
  A00000000000000000000020 = {isa = PBXNativeTarget; buildConfigurationList = A00000000000000000000022; buildPhases = (A00000000000000000000023,A00000000000000000000024,A00000000000000000000025); buildRules = (); dependencies = (A00000000000000000000028); fileSystemSynchronizedGroups = (A00000000000000000000008); name = FillUITests; packageProductDependencies = (); productName = FillUITests; productReference = A00000000000000000000021; productType = "com.apple.product-type.bundle.ui-testing";};
  A00000000000000000000021 = {isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = FillUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR;};
  A00000000000000000000022 = {isa = XCConfigurationList; buildConfigurations = (A00000000000000000000026,A00000000000000000000027); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;};
  A00000000000000000000023 = {isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000024 = {isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000025 = {isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000026 = {isa = XCBuildConfiguration; buildSettings = {CODE_SIGN_STYLE = Automatic; GENERATE_INFOPLIST_FILE = YES; IPHONEOS_DEPLOYMENT_TARGET = 17.0; PRODUCT_BUNDLE_IDENTIFIER = app.fill.quota.uitests; PRODUCT_NAME = "$(TARGET_NAME)"; TARGETED_DEVICE_FAMILY = "1,2"; TEST_TARGET_NAME = Fill;}; name = Debug;};
  A00000000000000000000027 = {isa = XCBuildConfiguration; buildSettings = {CODE_SIGN_STYLE = Automatic; GENERATE_INFOPLIST_FILE = YES; IPHONEOS_DEPLOYMENT_TARGET = 17.0; PRODUCT_BUNDLE_IDENTIFIER = app.fill.quota.uitests; PRODUCT_NAME = "$(TARGET_NAME)"; TARGETED_DEVICE_FAMILY = "1,2"; TEST_TARGET_NAME = Fill;}; name = Release;};
  A00000000000000000000028 = {isa = PBXTargetDependency; target = A00000000000000000000010; targetProxy = A00000000000000000000029;};
  A00000000000000000000029 = {isa = PBXContainerItemProxy; containerPortal = A00000000000000000000001; proxyType = 1; remoteGlobalIDString = A00000000000000000000010; remoteInfo = Fill;};
  A00000000000000000000030 = {isa = PBXNativeTarget; buildConfigurationList = A00000000000000000000032; buildPhases = (A00000000000000000000033,A00000000000000000000034,A00000000000000000000035); buildRules = (); dependencies = (A00000000000000000000028); fileSystemSynchronizedGroups = (A00000000000000000000009); name = FillTests; packageProductDependencies = (A00000000000000000000041); productName = FillTests; productReference = A00000000000000000000031; productType = "com.apple.product-type.bundle.unit-test";};
  A00000000000000000000031 = {isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = FillTests.xctest; sourceTree = BUILT_PRODUCTS_DIR;};
  A00000000000000000000032 = {isa = XCConfigurationList; buildConfigurations = (A00000000000000000000036,A00000000000000000000037); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;};
  A00000000000000000000033 = {isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000034 = {isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (A00000000000000000000043); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000035 = {isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000036 = {isa = XCBuildConfiguration; buildSettings = {BUNDLE_LOADER = "$(TEST_HOST)"; CODE_SIGN_STYLE = Automatic; GENERATE_INFOPLIST_FILE = YES; IPHONEOS_DEPLOYMENT_TARGET = 17.0; PRODUCT_BUNDLE_IDENTIFIER = app.fill.quota.tests; PRODUCT_NAME = "$(TARGET_NAME)"; TARGETED_DEVICE_FAMILY = "1,2"; TEST_HOST = "$(BUILT_PRODUCTS_DIR)/Fill.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/Fill";}; name = Debug;};
  A00000000000000000000037 = {isa = XCBuildConfiguration; buildSettings = {BUNDLE_LOADER = "$(TEST_HOST)"; CODE_SIGN_STYLE = Automatic; GENERATE_INFOPLIST_FILE = YES; IPHONEOS_DEPLOYMENT_TARGET = 17.0; PRODUCT_BUNDLE_IDENTIFIER = app.fill.quota.tests; PRODUCT_NAME = "$(TARGET_NAME)"; TARGETED_DEVICE_FAMILY = "1,2"; TEST_HOST = "$(BUILT_PRODUCTS_DIR)/Fill.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/Fill";}; name = Release;};
  A00000000000000000000040 = {isa = XCLocalSwiftPackageReference; relativePath = Packages/FillCore;};
  A00000000000000000000041 = {isa = XCSwiftPackageProductDependency; package = A00000000000000000000040; productName = FillCore;};
  A00000000000000000000042 = {isa = PBXBuildFile; productRef = A00000000000000000000041;};
  A00000000000000000000043 = {isa = PBXBuildFile; productRef = A00000000000000000000041;};
 };
 rootObject = A00000000000000000000001;
}
''')
# The two platform targets share synchronized Swift sources and one private cloud container.
project_file = project / 'project.pbxproj'
content = project_file.read_text()
content = content.replace('targets = (A00000000000000000000010, A00000000000000000000020, A00000000000000000000030);', 'targets = (A00000000000000000000010, A00000000000000000000020, A00000000000000000000030, A00000000000000000000050, A00000000000000000000060);')
content = content.replace('children = (A00000000000000000000011,A00000000000000000000021,A00000000000000000000031);', 'children = (A00000000000000000000011,A00000000000000000000021,A00000000000000000000031,A00000000000000000000051,A00000000000000000000061);')
content = content.replace('A00000000000000000000009,A00000000000000000000004);', 'A00000000000000000000009,A00000000000000000000069,A0000000000000000000006A,A0000000000000000000006B,A00000000000000000000004);')
content = content.replace('ASSETCATALOG_COMPILER_APPICON_NAME = QuotaLedgerIcon; ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME', 'CODE_SIGN_ENTITLEMENTS = Config/Fill.entitlements; ASSETCATALOG_COMPILER_APPICON_NAME = QuotaLedgerIcon; ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME')
content = content.replace('A00000000000000000000010 = {CreatedOnToolsVersion = 27.2;};', 'A00000000000000000000010 = {CreatedOnToolsVersion = 27.2; SystemCapabilities = {com.apple.iCloud = {enabled = 1;};};}; A00000000000000000000050 = {CreatedOnToolsVersion = 27.2; SystemCapabilities = {com.apple.iCloud = {enabled = 1;}; com.apple.Sandbox = {enabled = 1;};};};')
mac_common = 'CODE_SIGN_STYLE = Automatic; CURRENT_PROJECT_VERSION = 50; ARCHS = arm64; ENABLE_APP_SANDBOX = YES; ENABLE_HARDENED_RUNTIME = YES; GENERATE_INFOPLIST_FILE = YES; MACOSX_DEPLOYMENT_TARGET = 14.0; MARKETING_VERSION = 1.0.3; PRODUCT_NAME = "$(TARGET_NAME)"; SDKROOT = macosx; SUPPORTED_PLATFORMS = macosx; SUPPORTS_MACCATALYST = NO; SWIFT_VERSION = 5.0;'
mac_settings = mac_common + ' ASSETCATALOG_COMPILER_APPICON_NAME = QuotaLedgerIcon; ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor; CODE_SIGN_ENTITLEMENTS = Config/FillMac.entitlements; COMBINE_HIDPI_IMAGES = YES; ENABLE_USER_SELECTED_FILES = readwrite; INFOPLIST_FILE = Config/FillMac-Info.plist; INFOPLIST_KEY_CFBundleDisplayName = "$(FILL_MAC_DISPLAY_NAME)"; INFOPLIST_KEY_LSApplicationCategoryType = "public.app-category.productivity"; PRODUCT_BUNDLE_IDENTIFIER = "$(FILL_MAC_BUNDLE_ID)"; STRINGS_FILE_OUTPUT_ENCODING = binary; SWIFT_EMIT_LOC_STRINGS = YES;'
activity_settings = mac_common + ' APPLICATION_EXTENSION_API_ONLY = YES; CODE_SIGN_ENTITLEMENTS = Config/FillMacActivity.entitlements; INFOPLIST_FILE = Config/FillMacActivity-Info.plist; INFOPLIST_KEY_CFBundleDisplayName = "Codex 任务"; PRODUCT_BUNDLE_IDENTIFIER = "$(FILL_MAC_BUNDLE_ID).codex-activity"; SKIP_INSTALL = YES; STRINGS_FILE_OUTPUT_ENCODING = binary;'
mac_objects = r'''  A00000000000000000000050 = {isa = PBXNativeTarget; buildConfigurationList = A00000000000000000000052; buildPhases = (A00000000000000000000053,A00000000000000000000054,A00000000000000000000055,A00000000000000000000059); buildRules = (); dependencies = (A0000000000000000000006C); fileSystemSynchronizedGroups = (A00000000000000000000007,A00000000000000000000069); name = FillMac; packageProductDependencies = (A00000000000000000000041); productName = FillMac; productReference = A00000000000000000000051; productType = "com.apple.product-type.application";};
  A00000000000000000000051 = {isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = FillMac.app; sourceTree = BUILT_PRODUCTS_DIR;};
  A00000000000000000000052 = {isa = XCConfigurationList; buildConfigurations = (A00000000000000000000056,A00000000000000000000057); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;};
  A00000000000000000000053 = {isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000054 = {isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (A00000000000000000000058); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000055 = {isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000056 = {isa = XCBuildConfiguration; baseConfigurationReference = A0000000000000000000006B; buildSettings = {MAC_SETTINGS}; name = Debug;};
  A00000000000000000000057 = {isa = XCBuildConfiguration; baseConfigurationReference = A0000000000000000000006B; buildSettings = {MAC_SETTINGS}; name = Release;};
  A00000000000000000000058 = {isa = PBXBuildFile; productRef = A00000000000000000000041;};
  A00000000000000000000059 = {isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = (A0000000000000000000006E); name = "Embed App Extensions"; runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000060 = {isa = PBXNativeTarget; buildConfigurationList = A00000000000000000000062; buildPhases = (A00000000000000000000063,A00000000000000000000064,A00000000000000000000065); buildRules = (); dependencies = (); fileSystemSynchronizedGroups = (A00000000000000000000069,A0000000000000000000006A); name = FillMacActivity; packageProductDependencies = (A00000000000000000000041); productName = FillMacActivity; productReference = A00000000000000000000061; productType = "com.apple.product-type.app-extension";};
  A00000000000000000000061 = {isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = FillMacActivity.appex; sourceTree = BUILT_PRODUCTS_DIR;};
  A00000000000000000000062 = {isa = XCConfigurationList; buildConfigurations = (A00000000000000000000066,A00000000000000000000067); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;};
  A00000000000000000000063 = {isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000064 = {isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (A00000000000000000000068); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000065 = {isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;};
  A00000000000000000000066 = {isa = XCBuildConfiguration; baseConfigurationReference = A0000000000000000000006B; buildSettings = {ACTIVITY_SETTINGS}; name = Debug;};
  A00000000000000000000067 = {isa = XCBuildConfiguration; baseConfigurationReference = A0000000000000000000006B; buildSettings = {ACTIVITY_SETTINGS}; name = Release;};
  A00000000000000000000068 = {isa = PBXBuildFile; productRef = A00000000000000000000041;};
  A00000000000000000000069 = {isa = PBXFileSystemSynchronizedRootGroup; path = FillShared; sourceTree = "<group>";};
  A0000000000000000000006A = {isa = PBXFileSystemSynchronizedRootGroup; path = FillMacActivity; sourceTree = "<group>";};
  A0000000000000000000006B = {isa = PBXFileReference; lastKnownFileType = text.xcconfig; path = Config/FillMac.xcconfig; sourceTree = "<group>";};
  A0000000000000000000006C = {isa = PBXTargetDependency; target = A00000000000000000000060; targetProxy = A0000000000000000000006D;};
  A0000000000000000000006D = {isa = PBXContainerItemProxy; containerPortal = A00000000000000000000001; proxyType = 1; remoteGlobalIDString = A00000000000000000000060; remoteInfo = FillMacActivity;};
  A0000000000000000000006E = {isa = PBXBuildFile; fileRef = A00000000000000000000061; settings = {ATTRIBUTES = (CodeSignOnCopy,RemoveHeadersOnCopy);};};
'''.replace('MAC_SETTINGS', mac_settings).replace('ACTIVITY_SETTINGS', activity_settings)
content = content.replace(' };\n rootObject =', mac_objects + ' };\n rootObject =')
project_file.write_text(content)

schemes = project / 'xcshareddata/xcschemes'
schemes.mkdir(parents=True, exist_ok=True)
schemes.joinpath('Fill.xcscheme').write_text('''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.3">
 <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="A00000000000000000000010" BuildableName="Fill.app" BlueprintName="Fill" ReferencedContainer="container:Fill.xcodeproj"/></BuildActionEntry></BuildActionEntries></BuildAction>
 <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO" parallelizable="NO"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="A00000000000000000000020" BuildableName="FillUITests.xctest" BlueprintName="FillUITests" ReferencedContainer="container:Fill.xcodeproj"/></TestableReference><TestableReference skipped="NO" parallelizable="NO"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="A00000000000000000000030" BuildableName="FillTests.xctest" BlueprintName="FillTests" ReferencedContainer="container:Fill.xcodeproj"/></TestableReference></Testables></TestAction>
 <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="A00000000000000000000010" BuildableName="Fill.app" BlueprintName="Fill" ReferencedContainer="container:Fill.xcodeproj"/></BuildableProductRunnable></LaunchAction>
 <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="A00000000000000000000010" BuildableName="Fill.app" BlueprintName="Fill" ReferencedContainer="container:Fill.xcodeproj"/></BuildableProductRunnable></ProfileAction>
 <AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
ios_scheme = schemes.joinpath('Fill.xcscheme').read_text()
mac_scheme = ios_scheme.replace('A00000000000000000000010', 'A00000000000000000000050').replace('BuildableName="Fill.app"', 'BuildableName="FillMac.app"').replace('BlueprintName="Fill"', 'BlueprintName="FillMac"')
start = mac_scheme.index(' <TestAction')
end = mac_scheme.index(' <LaunchAction')
mac_scheme = mac_scheme[:start] + mac_scheme[end:]
schemes.joinpath('FillMac.xcscheme').write_text(mac_scheme)
print(project)
