#!/usr/bin/env python3
"""Deterministic generator for Delta.xcodeproj (Xcode 16+, objectVersion 77).

Reads tools/xcodeproj_spec.json and emits:
  - Delta.xcodeproj/project.pbxproj
  - Delta.xcodeproj/xcshareddata/xcschemes/Delta.xcscheme
"""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import re
import sys

BARE_SAFE_RE = re.compile(r"^[A-Za-z0-9_./$+-]+$")


def make_id(seed: str) -> str:
  return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


def quote(val: str) -> str:
  if val and BARE_SAFE_RE.match(val):
    return val
  escaped = (
      val.replace("\\", "\\\\")
      .replace('"', '\\"')
      .replace("\n", "\\n")
      .replace("\t", "\\t")
  )
  return f'"{escaped}"'


def fmt_value(val, indent: int = 0) -> str:
  pad = "\t" * indent
  if isinstance(val, dict):
    lines = ["{"]
    for k, v in val.items():
      lines.append(f"{pad}\t{quote(str(k))} = {fmt_value(v, indent + 1)};")
    lines.append(f"{pad}}}")
    return "\n".join(lines)
  if isinstance(val, list):
    lines = ["("]
    for item in val:
      lines.append(f"{pad}\t{fmt_value(item, indent + 1)},")
    lines.append(f"{pad})")
    return "\n".join(lines)
  if isinstance(val, bool):
    return "YES" if val else "NO"
  if isinstance(val, int):
    return str(val)
  return quote(str(val))


def last_known_file_type(rel_path: str) -> str:
  ext = os.path.splitext(rel_path)[1].lower()
  return {
      ".c": "sourcecode.c.c",
      ".cc": "sourcecode.cpp.cpp",
      ".cpp": "sourcecode.cpp.cpp",
      ".cxx": "sourcecode.cpp.cpp",
      ".m": "sourcecode.c.objc",
      ".mm": "sourcecode.cpp.objcpp",
      ".h": "sourcecode.c.h",
      ".hpp": "sourcecode.cpp.h",
      ".xcconfig": "text.xcconfig",
      ".plist": "text.plist.xml",
      ".json": "text.json",
  }.get(ext, "file")


def resolve_srcs(ios_dir: Path, spec: dict, lib: dict) -> list[str]:
  files: set[str] = set(lib.get("srcs", []))
  for pattern in lib.get("src_globs", []):
    for p in ios_dir.glob(pattern):
      if p.is_file():
        files.add(p.relative_to(ios_dir).as_posix())
  excludes: set[str] = set(lib.get("src_excludes", []))
  if "src_excludes_ref" in lib:
    excludes.update(spec[lib["src_excludes_ref"]])
  for pattern in lib.get("src_exclude_globs", []):
    for p in ios_dir.glob(pattern):
      excludes.add(p.relative_to(ios_dir).as_posix())
  return sorted(files - excludes)


def build_pbxproj(ios_dir: Path, spec: dict) -> tuple[str, str]:
  objects: dict[str, tuple[str, str, dict]] = {}  # id -> (isa, comment, body)
  seen_ids: set[str] = set()

  def add_obj(seed: str, isa: str, body: dict, comment: str = "") -> str:
    oid = make_id(seed)
    if oid in seen_ids:
      raise ValueError(f"Hash collision for {seed!r} ({oid})")
    seen_ids.add(oid)
    full_body = {"isa": isa, **body}
    objects[oid] = (isa, comment, full_body)
    return oid

  proj_name = spec["project_name"]
  app_target = spec["app_target"]
  sync_root = spec["synchronized_root"]
  deployment_target = spec["deployment_target"]
  swift_version = spec["swift_version"]
  xcconfig_rel = spec["xcconfig"]
  info_plist_rel = spec["info_plist"]
  bridging_header_rel = spec["bridging_header"]
  bundle_resources = spec["bundle_resources"]
  retro_syms = spec["retro_prefix_syms"]
  common_cflags = spec["common_core_cflags"]
  common_defines = spec["common_core_defines"]

  # Core top-level IDs
  project_id = make_id("PBXProject:root")
  main_group_id = make_id("PBXGroup:main")
  products_group_id = make_id("PBXGroup:Products")
  config_group_id = make_id("PBXGroup:Config")
  bundle_group_id = make_id("PBXGroup:BundleResources")
  native_group_id = make_id("PBXGroup:Native")
  sync_group_id = add_obj(
      f"PBXFileSystemSynchronizedRootGroup:{sync_root}",
      "PBXFileSystemSynchronizedRootGroup",
      {"path": sync_root, "sourceTree": "<group>"},
      sync_root,
  )

  # Config file refs
  xcconfig_ref = add_obj(
      f"PBXFileReference:{xcconfig_rel}",
      "PBXFileReference",
      {
          "lastKnownFileType": "text.xcconfig",
          "path": os.path.basename(xcconfig_rel),
          "sourceTree": "<group>",
      },
      os.path.basename(xcconfig_rel),
  )
  info_plist_ref = add_obj(
      f"PBXFileReference:{info_plist_rel}",
      "PBXFileReference",
      {
          "lastKnownFileType": "text.plist.xml",
          "path": os.path.basename(info_plist_rel),
          "sourceTree": "<group>",
      },
      os.path.basename(info_plist_rel),
  )
  bridging_ref = add_obj(
      f"PBXFileReference:{bridging_header_rel}",
      "PBXFileReference",
      {
          "lastKnownFileType": "sourcecode.c.h",
          "path": os.path.basename(bridging_header_rel),
          "sourceTree": "<group>",
      },
      os.path.basename(bridging_header_rel),
  )
  add_obj(
      "PBXGroup:Config",
      "PBXGroup",
      {
          "children": [xcconfig_ref, info_plist_ref, bridging_ref],
          "path": "Config",
          "sourceTree": "<group>",
      },
      "Config",
  )

  # BundleResources folder references
  bundle_res_refs = []
  bundle_res_build_files = []
  for res_rel in bundle_resources:
    name = os.path.basename(res_rel)
    ref = add_obj(
        f"PBXFileReference:{res_rel}",
        "PBXFileReference",
        {
            "lastKnownFileType": "folder",
            "path": name,
            "sourceTree": "<group>",
        },
        name,
    )
    bf = add_obj(
        f"PBXBuildFile:res:{res_rel}",
        "PBXBuildFile",
        {"fileRef": ref},
        f"{name} in Resources",
    )
    bundle_res_refs.append(ref)
    bundle_res_build_files.append(bf)
  add_obj(
      "PBXGroup:BundleResources",
      "PBXGroup",
      {
          "children": bundle_res_refs,
          "path": "BundleResources",
          "sourceTree": "<group>",
      },
      "BundleResources",
  )

  # Shared file reference map under Native/ so multiple targets can't duplicate refs
  # (and create clean nested PBXGroups mirroring the filesystem).
  native_children_map: dict[str, dict] = {}
  file_ref_map: dict[str, str] = {}

  def ensure_native_file_ref(rel_path: str) -> str:
    if rel_path in file_ref_map:
      return file_ref_map[rel_path]
    parts = rel_path.split("/")
    assert parts[0] == "Native", rel_path
    cur = native_children_map
    for part in parts[1:-1]:
      cur = cur.setdefault(part, {})
    fname = parts[-1]
    ref = add_obj(
        f"PBXFileReference:{rel_path}",
        "PBXFileReference",
        {
            "lastKnownFileType": last_known_file_type(rel_path),
            "path": fname,
            "sourceTree": "<group>",
        },
        fname,
    )
    cur[fname] = ref
    file_ref_map[rel_path] = ref
    return ref

  # Static library targets
  product_refs: list[str] = []
  lib_target_ids: list[str] = []
  app_framework_build_files: list[str] = []
  app_dependencies: list[str] = []

  for lib in spec["libraries"]:
    name = lib["name"]
    srcs = resolve_srcs(ios_dir, spec, lib)
    if not srcs:
      raise ValueError(f"Library {name} resolved to 0 source files")

    lib_build_files = []
    for src_rel in srcs:
      if not (ios_dir / src_rel).is_file():
        raise FileNotFoundError(f"Missing source for {name}: {src_rel}")
      fref = ensure_native_file_ref(src_rel)
      bf = add_obj(
          f"PBXBuildFile:{name}:{src_rel}",
          "PBXBuildFile",
          {"fileRef": fref},
          f"{os.path.basename(src_rel)} in Sources",
      )
      lib_build_files.append(bf)

    prod_name = f"lib{name}.a"
    prod_ref = add_obj(
        f"PBXFileReference:product:{name}",
        "PBXFileReference",
        {
            "explicitFileType": "archive.ar",
            "includeInIndex": 0,
            "path": prod_name,
            "sourceTree": "BUILT_PRODUCTS_DIR",
        },
        prod_name,
    )
    product_refs.append(prod_ref)

    sources_phase = add_obj(
        f"PBXSourcesBuildPhase:{name}",
        "PBXSourcesBuildPhase",
        {
            "buildActionMask": 2147483647,
            "files": lib_build_files,
            "runOnlyForDeploymentPostprocessing": 0,
        },
        "Sources",
    )
    frameworks_phase = add_obj(
        f"PBXFrameworksBuildPhase:{name}",
        "PBXFrameworksBuildPhase",
        {
            "buildActionMask": 2147483647,
            "files": [],
            "runOnlyForDeploymentPostprocessing": 0,
        },
        "Frameworks",
    )

    defines = ["$(inherited)"]
    cflags = ["$(inherited)"]
    if lib.get("use_common_core"):
      defines.extend(common_defines)
      cflags.extend(common_cflags)
    defines.extend(lib.get("defines", []))
    prefix = lib.get("retro_prefix")
    if prefix:
      for sym in retro_syms:
        defines.append(f"{sym}={prefix}_{sym}")
    for dk, dv in lib.get("quoted_defines", {}).items():
      # Pass quoted string literal define cleanly via OTHER_CFLAGS/OTHER_CPLUSPLUSFLAGS.
      cflags.append(f'-D{dk}=\\"{dv}\\"')
    cflags.extend(lib.get("other_cflags", []))
    cflags.extend(lib.get("extra_cflags", []))

    base_settings: dict[str, object] = {
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES" if lib.get("enable_objc_arc") else "NO",
        "GCC_PREPROCESSOR_DEFINITIONS": defines,
        "HEADER_SEARCH_PATHS": ["$(inherited)", *lib.get("header_search_paths", [])],
        "IPHONEOS_DEPLOYMENT_TARGET": deployment_target,
        "MACH_O_TYPE": "staticlib",
        "OTHER_CFLAGS": cflags,
        "OTHER_CPLUSPLUSFLAGS": ["$(inherited)", *cflags[1:]],
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SDKROOT": "iphoneos",
        "SKIP_INSTALL": "YES",
        "TARGETED_DEVICE_FAMILY": "1,2",
    }
    if "c_std" in lib:
      base_settings["GCC_C_LANGUAGE_STANDARD"] = lib["c_std"]
    if "cxx_std" in lib:
      base_settings["CLANG_CXX_LANGUAGE_STANDARD"] = lib["cxx_std"]

    dbg_settings = dict(base_settings)
    dbg_settings["GCC_OPTIMIZATION_LEVEL"] = lib.get("debug_opt", "2")
    rel_settings = dict(base_settings)
    rel_settings["GCC_OPTIMIZATION_LEVEL"] = lib.get("release_opt", "s")

    dbg_cfg = add_obj(
        f"XCBuildConfiguration:{name}:Debug",
        "XCBuildConfiguration",
        {"buildSettings": dbg_settings, "name": "Debug"},
        "Debug",
    )
    rel_cfg = add_obj(
        f"XCBuildConfiguration:{name}:Release",
        "XCBuildConfiguration",
        {"buildSettings": rel_settings, "name": "Release"},
        "Release",
    )
    cfg_list = add_obj(
        f"XCConfigurationList:{name}",
        "XCConfigurationList",
        {
            "buildConfigurations": [dbg_cfg, rel_cfg],
            "defaultConfigurationIsVisible": 0,
            "defaultConfigurationName": "Release",
        },
        f'Build configuration list for PBXNativeTarget "{name}"',
    )

    tid = add_obj(
        f"PBXNativeTarget:{name}",
        "PBXNativeTarget",
        {
            "buildConfigurationList": cfg_list,
            "buildPhases": [sources_phase, frameworks_phase],
            "buildRules": [],
            "dependencies": [],
            "name": name,
            "productName": name,
            "productReference": prod_ref,
            "productType": "com.apple.product-type.library.static",
        },
        name,
    )
    lib_target_ids.append(tid)

    # Wire dependency + link into app target
    proxy = add_obj(
        f"PBXContainerItemProxy:{app_target}:{name}",
        "PBXContainerItemProxy",
        {
            "containerPortal": project_id,
            "proxyType": 1,
            "remoteGlobalIDString": tid,
            "remoteInfo": name,
        },
        "PBXContainerItemProxy",
    )
    dep = add_obj(
        f"PBXTargetDependency:{app_target}:{name}",
        "PBXTargetDependency",
        {"target": tid, "targetProxy": proxy},
        "PBXTargetDependency",
    )
    app_dependencies.append(dep)
    link_bf = add_obj(
        f"PBXBuildFile:link:{name}",
        "PBXBuildFile",
        {"fileRef": prod_ref},
        f"{prod_name} in Frameworks",
    )
    app_framework_build_files.append(link_bf)

  # Build nested PBXGroups for Native/
  def build_group_tree(prefix: str, node: dict, name: str) -> str:
    children = []
    for key in sorted(node.keys()):
      val = node[key]
      if isinstance(val, dict):
        children.append(build_group_tree(f"{prefix}/{key}", val, key))
      else:
        children.append(val)
    return add_obj(
        f"PBXGroup:{prefix}",
        "PBXGroup",
        {"children": children, "path": name, "sourceTree": "<group>"},
        name,
    )

  build_group_tree("Native", native_children_map, "Native")

  # App target
  app_prod_ref = add_obj(
      f"PBXFileReference:product:{app_target}",
      "PBXFileReference",
      {
          "explicitFileType": "wrapper.application",
          "includeInIndex": 0,
          "path": f"{app_target}.app",
          "sourceTree": "BUILT_PRODUCTS_DIR",
      },
      f"{app_target}.app",
  )
  product_refs.insert(0, app_prod_ref)

  add_obj(
      "PBXGroup:Products",
      "PBXGroup",
      {
          "children": product_refs,
          "name": "Products",
          "sourceTree": "<group>",
      },
      "Products",
  )
  add_obj(
      "PBXGroup:main",
      "PBXGroup",
      {
          "children": [
              sync_group_id,
              config_group_id,
              bundle_group_id,
              native_group_id,
              products_group_id,
          ],
          "sourceTree": "<group>",
      },
      "",
  )

  check_script = (
      'if [ ! -d "$SRCROOT/Native/cores" ] || [ ! -d "$SRCROOT/BundleResources/ControllerSkins" ]; then\n'
      '  echo "error: Missing Native/cores or BundleResources/ControllerSkins. Ensure you cloned the full repository." >&2\n'
      "  exit 1\n"
      "fi\n"
  )
  app_check_phase = add_obj(
      f"PBXShellScriptBuildPhase:{app_target}:Check",
      "PBXShellScriptBuildPhase",
      {
          "alwaysOutOfDate": 1,
          "buildActionMask": 2147483647,
          "files": [],
          "inputFileListPaths": [],
          "inputPaths": [],
          "name": "Check Native Sources & Assets",
          "outputFileListPaths": [],
          "outputPaths": [],
          "runOnlyForDeploymentPostprocessing": 0,
          "shellPath": "/bin/sh",
          "shellScript": check_script,
      },
      "Check Native Sources & Assets",
  )
  app_sources_phase = add_obj(
      f"PBXSourcesBuildPhase:{app_target}",
      "PBXSourcesBuildPhase",
      {
          "buildActionMask": 2147483647,
          "files": [],
          "runOnlyForDeploymentPostprocessing": 0,
      },
      "Sources",
  )
  app_frameworks_phase = add_obj(
      f"PBXFrameworksBuildPhase:{app_target}",
      "PBXFrameworksBuildPhase",
      {
          "buildActionMask": 2147483647,
          "files": app_framework_build_files,
          "runOnlyForDeploymentPostprocessing": 0,
      },
      "Frameworks",
  )
  app_resources_phase = add_obj(
      f"PBXResourcesBuildPhase:{app_target}",
      "PBXResourcesBuildPhase",
      {
          "buildActionMask": 2147483647,
          "files": bundle_res_build_files,
          "runOnlyForDeploymentPostprocessing": 0,
      },
      "Resources",
  )

  app_common = {
      "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
      "CLANG_ENABLE_MODULES": "YES",
      "CLANG_ENABLE_OBJC_ARC": "YES",
      "CODE_SIGN_STYLE": "Automatic",
      "ENABLE_PREVIEWS": "YES",
      "GENERATE_INFOPLIST_FILE": "NO",
      "HEADER_SEARCH_PATHS": ["$(inherited)", *spec["app_header_search_paths"]],
      "INFOPLIST_FILE": info_plist_rel,
      "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
      "OTHER_LDFLAGS": ["$(inherited)", *spec["app_other_ldflags"]],
      "PRODUCT_NAME": "$(TARGET_NAME)",
      "SWIFT_EMIT_LOC_STRINGS": "YES",
      "SWIFT_OBJC_BRIDGING_HEADER": bridging_header_rel,
      "SWIFT_VERSION": swift_version,
      "TARGETED_DEVICE_FAMILY": "1,2",
  }
  app_dbg_cfg = add_obj(
      f"XCBuildConfiguration:{app_target}:Debug",
      "XCBuildConfiguration",
      {
          "baseConfigurationReference": xcconfig_ref,
          "buildSettings": {**app_common, "SWIFT_OPTIMIZATION_LEVEL": "-Onone"},
          "name": "Debug",
      },
      "Debug",
  )
  app_rel_cfg = add_obj(
      f"XCBuildConfiguration:{app_target}:Release",
      "XCBuildConfiguration",
      {
          "baseConfigurationReference": xcconfig_ref,
          "buildSettings": {**app_common, "SWIFT_OPTIMIZATION_LEVEL": "-O"},
          "name": "Release",
      },
      "Release",
  )
  app_cfg_list = add_obj(
      f"XCConfigurationList:{app_target}",
      "XCConfigurationList",
      {
          "buildConfigurations": [app_dbg_cfg, app_rel_cfg],
          "defaultConfigurationIsVisible": 0,
          "defaultConfigurationName": "Release",
      },
      f'Build configuration list for PBXNativeTarget "{app_target}"',
  )
  app_target_id = add_obj(
      f"PBXNativeTarget:{app_target}",
      "PBXNativeTarget",
      {
          "buildConfigurationList": app_cfg_list,
          "buildPhases": [
              app_check_phase,
              app_sources_phase,
              app_frameworks_phase,
              app_resources_phase,
          ],
          "buildRules": [],
          "dependencies": app_dependencies,
          "fileSystemSynchronizedGroups": [sync_group_id],
          "name": app_target,
          "packageProductDependencies": [],
          "productName": app_target,
          "productReference": app_prod_ref,
          "productType": "com.apple.product-type.application",
      },
      app_target,
  )

  # Project build configs
  proj_common = {
      "ALWAYS_SEARCH_USER_PATHS": "NO",
      "CLANG_ENABLE_MODULES": "YES",
      "CLANG_ENABLE_OBJC_ARC": "YES",
      "COPY_PHASE_STRIP": "NO",
      "ENABLE_STRICT_OBJC_MSGSEND": "YES",
      "IPHONEOS_DEPLOYMENT_TARGET": deployment_target,
      "SDKROOT": "iphoneos",
      "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
      "SUPPORTS_MACCATALYST": "NO",
  }
  proj_dbg_cfg = add_obj(
      "XCBuildConfiguration:project:Debug",
      "XCBuildConfiguration",
      {
          "buildSettings": {
              **proj_common,
              "DEBUG_INFORMATION_FORMAT": "dwarf",
              "ENABLE_TESTABILITY": "YES",
              "GCC_DYNAMIC_NO_PIC": "NO",
              "GCC_OPTIMIZATION_LEVEL": "0",
              "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
              "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
              "ONLY_ACTIVE_ARCH": "YES",
              "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
          },
          "name": "Debug",
      },
      "Debug",
  )
  proj_rel_cfg = add_obj(
      "XCBuildConfiguration:project:Release",
      "XCBuildConfiguration",
      {
          "buildSettings": {
              **proj_common,
              "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
              "ENABLE_NS_ASSERTIONS": "NO",
              "GCC_OPTIMIZATION_LEVEL": "s",
              "MTL_ENABLE_DEBUG_INFO": "NO",
              "SWIFT_COMPILATION_MODE": "wholemodule",
              "VALIDATE_PRODUCT": "YES",
          },
          "name": "Release",
      },
      "Release",
  )
  proj_cfg_list = add_obj(
      "XCConfigurationList:project",
      "XCConfigurationList",
      {
          "buildConfigurations": [proj_dbg_cfg, proj_rel_cfg],
          "defaultConfigurationIsVisible": 0,
          "defaultConfigurationName": "Release",
      },
      f'Build configuration list for PBXProject "{proj_name}"',
  )

  target_attrs = {tid: {"CreatedOnToolsVersion": "16.0"} for tid in [app_target_id, *lib_target_ids]}
  add_obj(
      "PBXProject:root",
      "PBXProject",
      {
          "attributes": {
              "BuildIndependentTargetsInParallel": 1,
              "LastSwiftUpdateCheck": 1600,
              "LastUpgradeCheck": 1600,
              "TargetAttributes": target_attrs,
          },
          "buildConfigurationList": proj_cfg_list,
          "developmentRegion": "en",
          "hasScannedForEncodings": 0,
          "knownRegions": ["en", "Base"],
          "mainGroup": main_group_id,
          "minimizedProjectReferenceProxies": 1,
          "preferredProjectObjectVersion": 77,
          "productRefGroup": products_group_id,
          "projectDirPath": "",
          "projectRoot": "",
          "targets": [app_target_id, *lib_target_ids],
      },
      "Project object",
  )

  # Emit pbxproj grouped by isa
  by_isa: dict[str, list[tuple[str, str, dict]]] = {}
  for oid, (isa, comment, body) in objects.items():
    by_isa.setdefault(isa, []).append((oid, comment, body))

  lines = [
      "// !$*UTF8*$!",
      "{",
      "\tarchiveVersion = 1;",
      "\tclasses = {",
      "\t};",
      "\tobjectVersion = 77;",
      "\tobjects = {",
      "",
  ]
  for isa in sorted(by_isa.keys()):
    lines.append(f"/* Begin {isa} section */")
    for oid, comment, body in sorted(by_isa[isa], key=lambda item: item[0]):
      c_str = f" /* {comment} */" if comment else ""
      lines.append(f"\t\t{oid}{c_str} = {fmt_value(body, 2)};")
    lines.append(f"/* End {isa} section */")
    lines.append("")
  lines.extend([
      "\t};",
      f"\trootObject = {project_id} /* Project object */;",
      "}",
      "",
  ])
  return "\n".join(lines), app_target_id


def build_scheme(spec: dict, app_target_id: str) -> str:
  app = spec["app_target"]
  proj = spec["xcode_dir"]
  return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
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
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target_id}"
               BuildableName = "{app}.app"
               BlueprintName = "{app}"
               ReferencedContainer = "container:{proj}">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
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
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "{app}.app"
            BlueprintName = "{app}"
            ReferencedContainer = "container:{proj}">
         </BuildableReference>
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
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "{app}.app"
            BlueprintName = "{app}"
            ReferencedContainer = "container:{proj}">
         </BuildableReference>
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


def main() -> None:
  ios_dir = Path(__file__).resolve().parent.parent
  spec_path = ios_dir / "tools" / "xcodeproj_spec.json"
  spec = json.loads(spec_path.read_text(encoding="utf-8"))
  xcode_dir = ios_dir / spec["xcode_dir"]
  pbx_text, app_target_id = build_pbxproj(ios_dir, spec)
  (xcode_dir / "project.pbxproj").write_text(pbx_text, encoding="utf-8")
  scheme_dir = xcode_dir / "xcshareddata" / "xcschemes"
  scheme_dir.mkdir(parents=True, exist_ok=True)
  (scheme_dir / f"{spec['app_target']}.xcscheme").write_text(
      build_scheme(spec, app_target_id), encoding="utf-8"
  )
  print(f"Generated {xcode_dir}/project.pbxproj and {spec['app_target']}.xcscheme")
  for lib in spec["libraries"]:
    print(f"  {lib['name']}: {len(resolve_srcs(ios_dir, spec, lib))} sources")


if __name__ == "__main__":
  main()
