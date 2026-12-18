"""生成 PassatCluster.xcodeproj（手写 pbxproj 太容易错，用脚本确定性生成）。
用法（在 PassatCluster 目录下）：python tools/gen_xcodeproj.py
新增/删除 Swift 文件后重新跑一遍即可。
"""
import hashlib
import os
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
PROJ_NAME = "PassatCluster"
SRC_ROOT = os.path.join(ROOT, PROJ_NAME)
XCODEPROJ = os.path.join(ROOT, PROJ_NAME + ".xcodeproj")
BUNDLE_ID = "com.dingpan.passatcluster"
DEPLOY_TARGET = "17.0"

GROUP_ORDER = ["App", "Models", "OBD", "Probe", "UI", "Theme", "Resources"]


def uid(key: str) -> str:
    return hashlib.md5(key.encode("utf-8")).hexdigest()[:24].upper()


def q(s: str) -> str:
    """pbxproj 字符串引号规则：只含安全字符时不加引号。"""
    safe = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./$()")
    if s and all(c in safe for c in s):
        return s
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


def collect_groups():
    groups = {}
    for g in GROUP_ORDER:
        d = os.path.join(SRC_ROOT, g)
        entries = []
        for name in sorted(os.listdir(d)):
            full = os.path.join(d, name)
            if name.startswith("."):
                continue
            if name.endswith(".swift"):
                entries.append(("swift", name))
            elif name == "Assets.xcassets":
                entries.append(("assets", name))
            elif name == "Info.plist":
                entries.append(("plist", name))
            elif os.path.isdir(full):
                entries.append(("folder", name))
        groups[g] = entries
    return groups


def build():
    groups = collect_groups()

    # ---- UUIDs ----
    project_id = uid("project")
    target_id = uid("target")
    product_ref = uid("product:app")
    main_group = uid("group:main")
    products_group = uid("group:products")
    app_group = uid("group:PassatCluster")
    group_ids = {g: uid("group:" + g) for g in GROUP_ORDER}
    proj_cfg_list = uid("cfglist:project")
    tgt_cfg_list = uid("cfglist:target")
    proj_debug, proj_release = uid("cfg:project:Debug"), uid("cfg:project:Release")
    tgt_debug, tgt_release = uid("cfg:target:Debug"), uid("cfg:target:Release")
    sources_phase, frameworks_phase, resources_phase = (
        uid("phase:sources"), uid("phase:frameworks"), uid("phase:resources"))

    file_refs = {}
    build_files = {}
    for g, entries in groups.items():
        for kind, name in entries:
            key = f"{g}/{name}"
            file_refs[key] = uid("fileref:" + key)
            if kind in ("swift", "assets"):
                build_files[key] = uid("buildfile:" + key)

    # ---- PBXBuildFile ----
    out = []
    out.append("// !$*UTF8*$!")
    out.append("{")
    out.append("\tarchiveVersion = 1;")
    out.append("\tclasses = {\n\t};")
    out.append("\tobjectVersion = 56;")
    out.append("\tobjects = {")
    out.append("")

    out.append("/* Begin PBXBuildFile section */")
    for g in GROUP_ORDER:
        for kind, name in groups[g]:
            key = f"{g}/{name}"
            if key not in build_files:
                continue
            if kind == "swift":
                out.append(f"\t\t{build_files[key]} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_refs[key]} /* {name} */; }};")
            else:
                out.append(f"\t\t{build_files[key]} /* {name} in Resources */ = {{isa = PBXBuildFile; fileRef = {file_refs[key]} /* {name} */; }};")
    out.append("/* End PBXBuildFile section */")
    out.append("")

    # ---- PBXFileReference ----
    out.append("/* Begin PBXFileReference section */")
    out.append(f"\t\t{product_ref} /* {PROJ_NAME}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {PROJ_NAME}.app; sourceTree = BUILT_PRODUCTS_DIR; }};")
    for g in GROUP_ORDER:
        for kind, name in groups[g]:
            key = f"{g}/{name}"
            if kind == "swift":
                out.append(f"\t\t{file_refs[key]} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(name)}; sourceTree = \"<group>\"; }};")
            elif kind == "plist":
                out.append(f"\t\t{file_refs[key]} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = {q(name)}; sourceTree = \"<group>\"; }};")
            elif kind == "assets":
                out.append(f"\t\t{file_refs[key]} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = {q(name)}; sourceTree = \"<group>\"; }};")
            else:
                out.append(f"\t\t{file_refs[key]} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = folder; path = {q(name)}; sourceTree = \"<group>\"; }};")
    out.append("/* End PBXFileReference section */")
    out.append("")

    # ---- PBXFrameworksBuildPhase ----
    out.append("/* Begin PBXFrameworksBuildPhase section */")
    out.append(f"\t\t{frameworks_phase} /* Frameworks */ = {{")
    out.append("\t\t\tisa = PBXFrameworksBuildPhase;")
    out.append("\t\t\tbuildActionMask = 2147483647;")
    out.append("\t\t\tfiles = (\n\t\t\t);")
    out.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    out.append("\t\t};")
    out.append("/* End PBXFrameworksBuildPhase section */")
    out.append("")

    # ---- PBXGroup ----
    out.append("/* Begin PBXGroup section */")
    out.append(f"\t\t{main_group} = {{")
    out.append("\t\t\tisa = PBXGroup;")
    out.append("\t\t\tchildren = (")
    out.append(f"\t\t\t\t{app_group} /* {PROJ_NAME} */,")
    out.append(f"\t\t\t\t{products_group} /* Products */,")
    out.append("\t\t\t);")
    out.append("\t\t\tsourceTree = \"<group>\";")
    out.append("\t\t};")
    out.append(f"\t\t{app_group} /* {PROJ_NAME} */ = {{")
    out.append("\t\t\tisa = PBXGroup;")
    out.append("\t\t\tchildren = (")
    for g in GROUP_ORDER:
        out.append(f"\t\t\t\t{group_ids[g]} /* {g} */,")
    out.append("\t\t\t);")
    out.append(f"\t\t\tpath = {PROJ_NAME};")
    out.append("\t\t\tsourceTree = \"<group>\";")
    out.append("\t\t};")
    for g in GROUP_ORDER:
        out.append(f"\t\t{group_ids[g]} /* {g} */ = {{")
        out.append("\t\t\tisa = PBXGroup;")
        out.append("\t\t\tchildren = (")
        for kind, name in groups[g]:
            out.append(f"\t\t\t\t{file_refs[f'{g}/{name}']} /* {name} */,")
        out.append("\t\t\t);")
        out.append(f"\t\t\tpath = {g};")
        out.append("\t\t\tsourceTree = \"<group>\";")
        out.append("\t\t};")
    out.append(f"\t\t{products_group} /* Products */ = {{")
    out.append("\t\t\tisa = PBXGroup;")
    out.append("\t\t\tchildren = (")
    out.append(f"\t\t\t\t{product_ref} /* {PROJ_NAME}.app */,")
    out.append("\t\t\t);")
    out.append("\t\t\tname = Products;")
    out.append("\t\t\tsourceTree = \"<group>\";")
    out.append("\t\t};")
    out.append("/* End PBXGroup section */")
    out.append("")

    # ---- PBXNativeTarget ----
    out.append("/* Begin PBXNativeTarget section */")
    out.append(f"\t\t{target_id} /* {PROJ_NAME} */ = {{")
    out.append("\t\t\tisa = PBXNativeTarget;")
    out.append(f"\t\t\tbuildConfigurationList = {tgt_cfg_list} /* Build configuration list for PBXNativeTarget \"{PROJ_NAME}\" */;")
    out.append("\t\t\tbuildPhases = (")
    out.append(f"\t\t\t\t{sources_phase} /* Sources */,")
    out.append(f"\t\t\t\t{frameworks_phase} /* Frameworks */,")
    out.append(f"\t\t\t\t{resources_phase} /* Resources */,")
    out.append("\t\t\t);")
    out.append("\t\t\tbuildRules = (\n\t\t\t);")
    out.append("\t\t\tdependencies = (\n\t\t\t);")
    out.append(f"\t\t\tname = {PROJ_NAME};")
    out.append(f"\t\t\tproductName = {PROJ_NAME};")
    out.append(f"\t\t\tproductReference = {product_ref} /* {PROJ_NAME}.app */;")
    out.append("\t\t\tproductType = \"com.apple.product-type.application\";")
    out.append("\t\t};")
    out.append("/* End PBXNativeTarget section */")
    out.append("")

    # ---- PBXProject ----
    out.append("/* Begin PBXProject section */")
    out.append(f"\t\t{project_id} /* Project object */ = {{")
    out.append("\t\t\tisa = PBXProject;")
    out.append("\t\t\tattributes = {")
    out.append("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
    out.append("\t\t\t\tLastSwiftUpdateCheck = 1500;")
    out.append("\t\t\t\tLastUpgradeCheck = 1500;")
    out.append("\t\t\t\tTargetAttributes = {")
    out.append(f"\t\t\t\t\t{target_id} = {{")
    out.append("\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;")
    out.append("\t\t\t\t\t};")
    out.append("\t\t\t\t};")
    out.append("\t\t\t};")
    out.append(f"\t\t\tbuildConfigurationList = {proj_cfg_list} /* Build configuration list for PBXProject \"{PROJ_NAME}\" */;")
    out.append("\t\t\tcompatibilityVersion = \"Xcode 14.0\";")
    out.append("\t\t\tdevelopmentRegion = zh_CN;")
    out.append("\t\t\thasScannedForEncodings = 0;")
    out.append("\t\t\tknownRegions = (")
    out.append("\t\t\t\tzh_CN,")
    out.append("\t\t\t\ten,")
    out.append("\t\t\t\tBase,")
    out.append("\t\t\t);")
    out.append(f"\t\t\tmainGroup = {main_group};")
    out.append(f"\t\t\tproductRefGroup = {products_group} /* Products */;")
    out.append("\t\t\tprojectDirPath = \"\";")
    out.append("\t\t\tprojectRoot = \"\";")
    out.append("\t\t\ttargets = (")
    out.append(f"\t\t\t\t{target_id} /* {PROJ_NAME} */,")
    out.append("\t\t\t);")
    out.append("\t\t};")
    out.append("/* End PBXProject section */")
    out.append("")

    # ---- PBXResourcesBuildPhase ----
    out.append("/* Begin PBXResourcesBuildPhase section */")
    out.append(f"\t\t{resources_phase} /* Resources */ = {{")
    out.append("\t\t\tisa = PBXResourcesBuildPhase;")
    out.append("\t\t\tbuildActionMask = 2147483647;")
    out.append("\t\t\tfiles = (")
    for g in GROUP_ORDER:
        for kind, name in groups[g]:
            if kind == "assets":
                key = f"{g}/{name}"
                out.append(f"\t\t\t\t{build_files[key]} /* {name} in Resources */,")
    out.append("\t\t\t);")
    out.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    out.append("\t\t};")
    out.append("/* End PBXResourcesBuildPhase section */")
    out.append("")

    # ---- PBXSourcesBuildPhase ----
    out.append("/* Begin PBXSourcesBuildPhase section */")
    out.append(f"\t\t{sources_phase} /* Sources */ = {{")
    out.append("\t\t\tisa = PBXSourcesBuildPhase;")
    out.append("\t\t\tbuildActionMask = 2147483647;")
    out.append("\t\t\tfiles = (")
    for g in GROUP_ORDER:
        for kind, name in groups[g]:
            if kind == "swift":
                key = f"{g}/{name}"
                out.append(f"\t\t\t\t{build_files[key]} /* {name} in Sources */,")
    out.append("\t\t\t);")
    out.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    out.append("\t\t};")
    out.append("/* End PBXSourcesBuildPhase section */")
    out.append("")

    # ---- XCBuildConfiguration ----
    proj_common = """\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ANALYZER_NONNULL = YES;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCLANG_WARN_DOCUMENTATION_COMMENTS = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tENABLE_USER_SCRIPT_SANDBOXING = YES;
\t\t\t\tGCC_C_LANGUAGE_STANDARD = gnu17;
\t\t\t\tGCC_NO_COMMON_BLOCKS = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = %s;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_VERSION = 5.0;""" % DEPLOY_TARGET
    target_common = f"""\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
\t\t\t\tASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tDEVELOPMENT_TEAM = "";
\t\t\t\tENABLE_PREVIEWS = YES;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = {PROJ_NAME}/Resources/Info.plist;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = {DEPLOY_TARGET};
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 1.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID};
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;
\t\t\t\tSWIFT_VERSION = 5.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";"""

    out.append("/* Begin XCBuildConfiguration section */")
    out.append(f"\t\t{proj_debug} /* Debug */ = {{")
    out.append("\t\t\tisa = XCBuildConfiguration;")
    out.append("\t\t\tbuildSettings = {")
    out.append(proj_common)
    out.append("\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;")
    out.append("\t\t\t\tENABLE_TESTABILITY = YES;")
    out.append("\t\t\t\tGCC_DYNAMIC_NO_PIC = NO;")
    out.append("\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;")
    out.append("\t\t\t\tGCC_PREPROCESSOR_DEFINITIONS = (")
    out.append("\t\t\t\t\t\"DEBUG=1\",")
    out.append("\t\t\t\t\t\"$(inherited)\",")
    out.append("\t\t\t\t);")
    out.append("\t\t\t\tMTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;")
    out.append("\t\t\t\tONLY_ACTIVE_ARCH = YES;")
    out.append("\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = \"DEBUG $(inherited)\";")
    out.append("\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-Onone\";")
    out.append("\t\t\t};")
    out.append("\t\t\tname = Debug;")
    out.append("\t\t};")
    out.append(f"\t\t{proj_release} /* Release */ = {{")
    out.append("\t\t\tisa = XCBuildConfiguration;")
    out.append("\t\t\tbuildSettings = {")
    out.append(proj_common)
    out.append("\t\t\t\tDEBUG_INFORMATION_FORMAT = \"dwarf-with-dsym\";")
    out.append("\t\t\t\tENABLE_NS_ASSERTIONS = NO;")
    out.append("\t\t\t\tMTL_ENABLE_DEBUG_INFO = NO;")
    out.append("\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;")
    out.append("\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-O\";")
    out.append("\t\t\t\tVALIDATE_PRODUCT = YES;")
    out.append("\t\t\t};")
    out.append("\t\t\tname = Release;")
    out.append("\t\t};")
    out.append(f"\t\t{tgt_debug} /* Debug */ = {{")
    out.append("\t\t\tisa = XCBuildConfiguration;")
    out.append("\t\t\tbuildSettings = {")
    out.append(target_common)
    out.append("\t\t\t};")
    out.append("\t\t\tname = Debug;")
    out.append("\t\t};")
    out.append(f"\t\t{tgt_release} /* Release */ = {{")
    out.append("\t\t\tisa = XCBuildConfiguration;")
    out.append("\t\t\tbuildSettings = {")
    out.append(target_common)
    out.append("\t\t\t};")
    out.append("\t\t\tname = Release;")
    out.append("\t\t};")
    out.append("/* End XCBuildConfiguration section */")
    out.append("")

    # ---- XCConfigurationList ----
    out.append("/* Begin XCConfigurationList section */")
    out.append(f"\t\t{proj_cfg_list} /* Build configuration list for PBXProject \"{PROJ_NAME}\" */ = {{")
    out.append("\t\t\tisa = XCConfigurationList;")
    out.append("\t\t\tbuildConfigurations = (")
    out.append(f"\t\t\t\t{proj_debug} /* Debug */,")
    out.append(f"\t\t\t\t{proj_release} /* Release */,")
    out.append("\t\t\t);")
    out.append("\t\t\tdefaultConfigurationIsVisible = 0;")
    out.append("\t\t\tdefaultConfigurationName = Release;")
    out.append("\t\t};")
    out.append(f"\t\t{tgt_cfg_list} /* Build configuration list for PBXNativeTarget \"{PROJ_NAME}\" */ = {{")
    out.append("\t\t\tisa = XCConfigurationList;")
    out.append("\t\t\tbuildConfigurations = (")
    out.append(f"\t\t\t\t{tgt_debug} /* Debug */,")
    out.append(f"\t\t\t\t{tgt_release} /* Release */,")
    out.append("\t\t\t);")
    out.append("\t\t\tdefaultConfigurationIsVisible = 0;")
    out.append("\t\t\tdefaultConfigurationName = Release;")
    out.append("\t\t};")
    out.append("/* End XCConfigurationList section */")
    out.append("\t};")
    out.append(f"\trootObject = {project_id} /* Project object */;")
    out.append("}")
    out.append("")

    os.makedirs(os.path.join(XCODEPROJ, "xcshareddata", "xcschemes"), exist_ok=True)
    with open(os.path.join(XCODEPROJ, "project.pbxproj"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out))

    # workspace 占位（Xcode 需要）
    ws_dir = os.path.join(XCODEPROJ, "project.xcworkspace")
    os.makedirs(ws_dir, exist_ok=True)
    with open(os.path.join(ws_dir, "contents.xcworkspacedata"), "w", encoding="utf-8", newline="\n") as f:
        f.write("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<Workspace version = \"1.0\">\n   <FileRef location = \"self:\"></FileRef>\n</Workspace>\n")

    # scheme
    ref = (f'<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{target_id}" '
           f'BuildableName = "{PROJ_NAME}.app" BlueprintName = "{PROJ_NAME}" '
           f'ReferencedContainer = "container:{PROJ_NAME}.xcodeproj"/>')
    scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1500"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            {ref}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         {ref}
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         {ref}
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    with open(os.path.join(XCODEPROJ, "xcshareddata", "xcschemes", PROJ_NAME + ".xcscheme"), "w", encoding="utf-8", newline="\n") as f:
        f.write(scheme)

    # ---- 自检 ----
    text = "\n".join(out)
    import re
    defined = set(re.findall(r"^\t\t([0-9A-F]{24}) ", text, flags=re.M))
    referenced = set(re.findall(r"\b([0-9A-F]{24})\b", text))
    missing = referenced - defined
    assert not missing, f"pbxproj 引用了未定义的对象: {missing}"
    assert text.count("{") == text.count("}"), "大括号不平衡"
    assert text.count("(") == text.count(")"), "小括号不平衡"

    swift_files = [n for g in GROUP_ORDER for k, n in groups[g] if k == "swift"]
    print("OK 生成:", os.path.join(XCODEPROJ, "project.pbxproj"))
    print("Swift 源文件:", len(swift_files), "| 对象数:", len(defined))
    for g in GROUP_ORDER:
        print("  ", g, "->", ", ".join(n for _, n in groups[g]))


if __name__ == "__main__":
    try:
        build()
    except AssertionError as e:
        print("校验失败:", e)
        sys.exit(1)
