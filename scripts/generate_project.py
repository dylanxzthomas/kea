"""Recreate the package-free native iOS project; run from the repository root.

Design: docs/design/operations.md
"""
from pathlib import Path
from hashlib import sha256
import json
import plistlib

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "Kea.xcodeproj"
PROJECT.mkdir(exist_ok=True)


def identifier(name):
    return sha256(name.encode()).hexdigest()[:24].upper()


def quoted(value):
    return json.dumps(value)


objects = []


def obj(name, fields):
    key = identifier(name)
    objects.append(f"\t\t{key} = {{ {fields} }};")
    return key


def array(values):
    return "(" + ", ".join(values) + ",)" if values else "()"


files = sorted((ROOT / "App").glob("*.swift"))
references = []
build_files = []
for path in files:
    ref = obj("file:" + path.name, f"isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {quoted(path.name)}; sourceTree = \"<group>\";")
    references.append(ref)
    build_files.append(obj("build:" + path.name, f"isa = PBXBuildFile; fileRef = {ref};"))

assets_ref = obj("assets", "isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = \"<group>\";")
assets_build = obj("assets-build", f"isa = PBXBuildFile; fileRef = {assets_ref};")
info_ref = obj("info", "isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = \"<group>\";")
privacy_ref = obj("privacy-manifest", "isa = PBXFileReference; lastKnownFileType = text.xml; path = PrivacyInfo.xcprivacy; sourceTree = \"<group>\";")
privacy_build = obj("privacy-manifest-build", f"isa = PBXBuildFile; fileRef = {privacy_ref};")
launch_ref = obj("launch-screen", 'isa = PBXFileReference; lastKnownFileType = file.storyboard; path = LaunchScreen.storyboard; sourceTree = "<group>";')
launch_build = obj("launch-screen-build", f"isa = PBXBuildFile; fileRef = {launch_ref};")
fonts_ref = obj("fonts", 'isa = PBXFileReference; lastKnownFileType = folder; path = Fonts; sourceTree = "<group>";')
fonts_build = obj("fonts-build", f"isa = PBXBuildFile; fileRef = {fonts_ref};")
financials_ref = obj("included-financials", 'isa = PBXFileReference; lastKnownFileType = folder; path = IncludedFinancials; sourceTree = "<group>";')
financials_build = obj("included-financials-build", f"isa = PBXBuildFile; fileRef = {financials_ref};")
config_ref = obj("kea-config", 'isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = KeaConfig.plist; sourceTree = "<group>";')
config_build = obj("kea-config-build", f"isa = PBXBuildFile; fileRef = {config_ref};")
app_group = obj("app-group", f"isa = PBXGroup; children = {array(references + [assets_ref, info_ref, privacy_ref, launch_ref, fonts_ref, financials_ref, config_ref])}; path = App; sourceTree = \"<group>\";")
product = obj("product", "isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Kea.app; sourceTree = BUILT_PRODUCTS_DIR;")
products = obj("products", f"isa = PBXGroup; children = ({product},); name = Products; sourceTree = \"<group>\";")
main = obj("main", f"isa = PBXGroup; children = ({app_group}, {products},); sourceTree = \"<group>\";")
sources = obj("sources", f"isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = {array(build_files)}; runOnlyForDeploymentPostprocessing = 0;")
resources = obj("resources", f"isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = {array([assets_build, privacy_build, launch_build, fonts_build, financials_build, config_build])}; runOnlyForDeploymentPostprocessing = 0;")
frameworks = obj("frameworks", "isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;")

project_configs = []
target_configs = []
for config in ("Debug", "Release"):
    project_settings = {
        "ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "CLANG_ENABLE_OBJC_ARC": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "SDKROOT": "iphoneos", "SWIFT_VERSION": "5.0",
        "DEBUG_INFORMATION_FORMAT": "dwarf" if config == "Debug" else "dwarf-with-dsym",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone" if config == "Debug" else "-O",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG" if config == "Debug" else "",
    }
    target_settings = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "22", "GENERATE_INFOPLIST_FILE": "NO", "INFOPLIST_FILE": "App/Info.plist",
        "MARKETING_VERSION": "0.1.0", "PRODUCT_BUNDLE_IDENTIFIER": "com.dylanszeto.research",
        "PRODUCT_NAME": "Kea", "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
        "SUPPORTS_MACCATALYST": "NO", "TARGETED_DEVICE_FAMILY": "1,2",
        "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks",
    }
    def settings(mapping):
        return " ".join(f"{key} = {quoted(value)};" for key, value in mapping.items())
    project_configs.append(obj("project-config:" + config, f"isa = XCBuildConfiguration; buildSettings = {{ {settings(project_settings)} }}; name = {config};"))
    target_configs.append(obj("target-config:" + config, f"isa = XCBuildConfiguration; buildSettings = {{ {settings(target_settings)} }}; name = {config};"))

project_list = obj("project-configs", f"isa = XCConfigurationList; buildConfigurations = {array(project_configs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;")
target_list = obj("target-configs", f"isa = XCConfigurationList; buildConfigurations = {array(target_configs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;")
target = obj("target", f"isa = PBXNativeTarget; buildConfigurationList = {target_list}; buildPhases = ({sources}, {frameworks}, {resources},); buildRules = (); dependencies = (); name = Kea; productName = Kea; productReference = {product}; productType = \"com.apple.product-type.application\";")
project = obj("project", f"isa = PBXProject; attributes = {{ BuildIndependentTargetsInParallel = YES; LastUpgradeCheck = 2700; TargetAttributes = {{ {target} = {{ CreatedOnToolsVersion = 27.0; }}; }}; }}; buildConfigurationList = {project_list}; compatibilityVersion = \"Xcode 14.0\"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base,); mainGroup = {main}; productRefGroup = {products}; projectDirPath = \"\"; projectRoot = \"\"; targets = ({target},);")
(PROJECT / "project.pbxproj").write_text("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 56;\n\tobjects = {\n" + "\n".join(objects) + f"\n\t}};\n\trootObject = {project};\n}}\n")

scheme_dir = PROJECT / "xcshareddata" / "xcschemes"
scheme_dir.mkdir(parents=True, exist_ok=True)
reference = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="Kea.app" BlueprintName="Kea" ReferencedContainer="container:Kea.xcodeproj"/>'
(scheme_dir / "Kea.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.3">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{reference}</BuildActionEntry></BuildActionEntries></BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables/></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable></LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')

info = {
    "CFBundleDisplayName": "Kea", "CFBundleExecutable": "$(EXECUTABLE_NAME)", "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
    "CFBundleInfoDictionaryVersion": "6.0", "CFBundleName": "$(PRODUCT_NAME)", "CFBundlePackageType": "APPL",
    "CFBundleShortVersionString": "$(MARKETING_VERSION)", "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
    "LSRequiresIPhoneOS": True,
    "UIAppFonts": [f"Fonts/Geist-{weight}.ttf" for weight in ("Light", "Regular", "SemiBold", "Bold")],
    "UIBackgroundModes": ["audio", "fetch"],
    "BGTaskSchedulerPermittedIdentifiers": ["com.dylanszeto.kea.filing-refresh"], "UILaunchStoryboardName": "LaunchScreen",
    "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": False},
    "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
    "UISupportedInterfaceOrientations~ipad": ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown", "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"],
    "NSAppTransportSecurity": {"NSAllowsLocalNetworking": True},
    "NSLocalNetworkUsageDescription": "Connect to the private research server you choose on your local network.",
    "ITSAppUsesNonExemptEncryption": False,
    # Invite links: kea://invite/CODE opens the referral onboarding.
    "CFBundleURLTypes": [{"CFBundleURLName": "com.dylanszeto.kea.invite", "CFBundleURLSchemes": ["kea"]}],
}
(ROOT / "App" / "Info.plist").write_bytes(plistlib.dumps(info, sort_keys=False))
(ROOT / "App" / "Assets.xcassets" / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
app_icon_images = []
for filename, appearance in [("AppIcon.png", None), ("AppIconDark.png", "dark"), ("AppIconTinted.png", "tinted")]:
    image = {"filename": filename, "idiom": "universal", "platform": "ios", "size": "1024x1024"}
    if appearance:
        image["appearances"] = [{"appearance": "luminosity", "value": appearance}]
    app_icon_images.append(image)
(ROOT / "App" / "Assets.xcassets" / "AppIcon.appiconset" / "Contents.json").write_text(json.dumps({
    "images": app_icon_images,
    "info": {"author": "xcode", "version": 1},
}, indent=2) + "\n")

# The launch screen is the near-black field with the bird centred; the living field swirls in from it.
for asset_name, filename in (("KeaLaunchMark", "LaunchMark.png"), ("KeaLaunchField", "LaunchField.png"), ("KeaWelcomeField", "WelcomeField.svg")):
    image_set = ROOT / "App" / "Assets.xcassets" / f"{asset_name}.imageset"
    image_set.mkdir(exist_ok=True)
    contents = {
        # Scales matter: a launch image with no scale is read as 1x points and rendered at 3x,
        # which overran the launch-screen limits and got Kea's launch screen denylisted (black).
        "images": [{"filename": filename, "idiom": "universal", **({"scale": "3x"} if asset_name == "KeaLaunchMark" else {})}],
        "info": {"author": "xcode", "version": 1},
    }
    if filename.endswith(".svg"):
        contents["properties"] = {"preserves-vector-representation": True}
    (image_set / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")

launch_color = ROOT / "App" / "Assets.xcassets" / "LaunchBackground.colorset"
launch_color.mkdir(exist_ok=True)
(launch_color / "Contents.json").write_text(json.dumps({
    "colors": [{"idiom": "universal", "color": {"color-space": "srgb",
        "components": {"red": "0.008", "green": "0.012", "blue": "0.075", "alpha": "1.000"}}}],
    "info": {"author": "xcode", "version": 1}
}, indent=2) + "\n")

print(f"Generated {PROJECT.name} with {len(files)} Swift source files.")
