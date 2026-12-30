"""Dependency-free declarative Xcode project generator for Glovebook. Run with Python 3.
Source of truth: this script plus Sources/. Never hand-edit Glovebook.xcodeproj/project.pbxproj.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

MARKETING_VERSION = "0.1.0"


def generate_project(
    root: Path,
    *,
    team_id: str | None = None,
    bundle_id: str = "local.nilnag.glovebook.app",
    build_number: str = "1",
    enable_icloud: bool = False,
) -> Path:
    objects: dict[str, str] = {}

    def uid(name: str) -> str:
        return hashlib.sha1(name.encode()).hexdigest()[:24].upper()

    def q(value: str) -> str:
        return json.dumps(str(value))

    def obj(name: str, content: str) -> str:
        key = uid(name)
        objects[key] = content
        return key

    def arr(items: list[str]) -> str:
        return "(" + ",".join(items) + ("," if items else "") + ")"

    core_files: list[str] = []
    core_builds: list[str] = []
    services_files: list[str] = []
    services_builds: list[str] = []
    app_files: list[str] = []
    app_builds: list[str] = []

    def add_sources(subdir: Path, target_files: list[str], target_builds: list[str]) -> None:
        if not subdir.is_dir():
            return
        for path in sorted(subdir.rglob("*.swift")):
            if not path.is_file():
                continue
            rel = str(path.relative_to(root))
            file_ref = obj(
                rel,
                "isa = PBXFileReference; lastKnownFileType = sourcecode.swift; "
                f"path = {q(rel)}; sourceTree = SOURCE_ROOT;",
            )
            target_files.append(file_ref)
            target_builds.append(obj("build:" + rel, f"isa = PBXBuildFile; fileRef = {file_ref};"))

    sources_dir = root / "Sources"
    add_sources(sources_dir / "GlovebookCore", core_files, core_builds)
    add_sources(sources_dir / "GlovebookServices", services_files, services_builds)
    add_sources(sources_dir / "GlovebookApp", app_files, app_builds)

    files: list[str] = core_files + services_files + app_files
    resource_builds: list[str] = []

    for res_name, file_type in (
        ("PrivacyInfo.xcprivacy", "text.xml"),
        ("Localizable.xcstrings", "text.json.xcstrings"),
    ):
        res_path = root / res_name
        if res_path.is_file():
            res_ref = obj(
                res_name,
                f"isa = PBXFileReference; lastKnownFileType = {file_type}; "
                f"path = {q(res_name)}; sourceTree = SOURCE_ROOT;",
            )
            files.append(res_ref)
            resource_builds.append(
                obj("build:" + res_name, f"isa = PBXBuildFile; fileRef = {res_ref};")
            )

    assets_path = root / "Assets.xcassets"
    if assets_path.is_dir():
        assets_ref = obj(
            "Assets.xcassets",
            "isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; "
            "path = Assets.xcassets; sourceTree = SOURCE_ROOT;",
        )
        files.append(assets_ref)
        resource_builds.append(
            obj("build:Assets.xcassets", f"isa = PBXBuildFile; fileRef = {assets_ref};")
        )

    project_id = uid("project")

    def static_library(name: str, builds: list[str], dependencies: list[str]) -> tuple[str, str, str, str]:
        """Add a Swift 6 static library and return its product, target, link, and dependency IDs."""
        lib_product = obj(
            f"product:{name}",
            "isa = PBXFileReference; explicitFileType = archive.ar; "
            f"includeInIndex = 0; path = lib{name}.a; sourceTree = BUILT_PRODUCTS_DIR;",
        )
        link_build = obj(f"framework:{name}", f"isa = PBXBuildFile; fileRef = {lib_product};")
        lib_sources = obj(
            f"sources:{name}",
            f"isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; "
            f"files = {arr(builds)}; runOnlyForDeploymentPostprocessing = 0;",
        )
        lib_frameworks = obj(
            f"frameworks:{name}",
            "isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; "
            "files = (); runOnlyForDeploymentPostprocessing = 0;",
        )
        configs: list[str] = []
        for conf in ("Debug", "Release"):
            lib_settings = {
                "PRODUCT_NAME": name,
                "PRODUCT_MODULE_NAME": name,
                "SKIP_INSTALL": "YES",
                "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
                "SDKROOT": "iphoneos",
                "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
                "TARGETED_DEVICE_FAMILY": "1,2",
                "SWIFT_VERSION": "6.0",
                "SWIFT_STRICT_CONCURRENCY": "complete",
                "SWIFT_OPTIMIZATION_LEVEL": "-O" if conf == "Release" else "-Onone",
                "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym" if conf == "Release" else "dwarf",
            }
            if conf == "Debug":
                lib_settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG"
            lib_rendered = " ".join(f"{k} = {q(v)};" for k, v in lib_settings.items())
            configs.append(
                obj(
                    f"config:{name}:{conf}",
                    f"isa = XCBuildConfiguration; buildSettings = {{ {lib_rendered} }}; name = {conf};",
                )
            )
        config_list = obj(
            f"configlist:{name}",
            f"isa = XCConfigurationList; buildConfigurations = {arr(configs)}; "
            "defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;",
        )
        lib_target = obj(
            f"target:{name}",
            f"isa = PBXNativeTarget; buildConfigurationList = {config_list}; "
            f"buildPhases = {arr([lib_sources, lib_frameworks])}; "
            f"buildRules = (); dependencies = {arr(dependencies)}; name = {name}; productName = {name}; "
            f'productReference = {lib_product}; productType = "com.apple.product-type.library.static";',
        )
        proxy = obj(
            f"proxy:{name}",
            f"isa = PBXContainerItemProxy; containerPortal = {project_id}; proxyType = 1; "
            f"remoteGlobalIDString = {lib_target}; remoteInfo = {name};",
        )
        dependency = obj(
            f"dep:{name}",
            f"isa = PBXTargetDependency; target = {lib_target}; targetProxy = {proxy};",
        )
        return lib_product, lib_target, link_build, dependency

    core_product, core_target, core_link, core_dependency = static_library("GlovebookCore", core_builds, [])
    services_product, services_target, services_link, services_dependency = static_library(
        "GlovebookServices", services_builds, [core_dependency]
    )
    product = obj(
        "product:Glovebook",
        "isa = PBXFileReference; explicitFileType = wrapper.application; "
        "path = Glovebook.app; sourceTree = BUILT_PRODUCTS_DIR;",
    )
    products = obj(
        "products",
        f'isa = PBXGroup; children = {arr([core_product, services_product, product])}; name = Products; sourceTree = "<group>";',
    )
    root_group = obj(
        "group",
        f'isa = PBXGroup; children = {arr(files + [products])}; sourceTree = "<group>";',
    )

    sources_phase = obj(
        "sources:Glovebook",
        f"isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; "
        f"files = {arr(app_builds)}; runOnlyForDeploymentPostprocessing = 0;",
    )
    frameworks_phase = obj(
        "frameworks:Glovebook",
        f"isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; "
        f"files = {arr([core_link, services_link])}; runOnlyForDeploymentPostprocessing = 0;",
    )
    resources_phase = obj(
        "resources:Glovebook",
        f"isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; "
        f"files = {arr(resource_builds)}; runOnlyForDeploymentPostprocessing = 0;",
    )

    target_configs: list[str] = []
    project_configs: list[str] = []
    for conf in ("Debug", "Release"):
        conditions: list[str] = []
        if conf == "Debug":
            conditions.append("DEBUG")
        if enable_icloud:
            conditions.append("ENABLE_ICLOUD")

        settings = {
            "PRODUCT_NAME": "Glovebook",
            "PRODUCT_BUNDLE_IDENTIFIER": "$(GLOVEBOOK_APP_BUNDLE_IDENTIFIER)",
            "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
            "SDKROOT": "iphoneos",
            "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
            "TARGETED_DEVICE_FAMILY": "1,2",
            "SWIFT_VERSION": "6.0",
            "SWIFT_STRICT_CONCURRENCY": "complete",
            "INFOPLIST_FILE": "iOS-Info.plist",
            "CODE_SIGN_STYLE": "Automatic",
            "SWIFT_OPTIMIZATION_LEVEL": "-O" if conf == "Release" else "-Onone",
            "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
            "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym" if conf == "Release" else "dwarf",
            "MARKETING_VERSION": MARKETING_VERSION,
            "CURRENT_PROJECT_VERSION": str(build_number),
        }
        if conditions:
            settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = " ".join(conditions)
        if team_id:
            settings["DEVELOPMENT_TEAM"] = team_id
        if assets_path.is_dir():
            settings["ASSETCATALOG_COMPILER_APPICON_NAME"] = "AppIcon"
        rendered = " ".join(f"{k} = {q(v)};" for k, v in settings.items())
        target_configs.append(
            obj(
                "target:" + conf,
                f"isa = XCBuildConfiguration; buildSettings = {{ {rendered} }}; name = {conf};",
            )
        )
        project_configs.append(
            obj(
                "project:" + conf,
                "isa = XCBuildConfiguration; buildSettings = { "
                f"CLANG_ENABLE_MODULES = YES; GLOVEBOOK_APP_BUNDLE_IDENTIFIER = {q(bundle_id)}; "
                f"}}; name = {conf};",
            )
        )

    target_config_list = obj(
        "targetconfig",
        f"isa = XCConfigurationList; buildConfigurations = {arr(target_configs)}; "
        "defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;",
    )
    project_config_list = obj(
        "projectconfig",
        f"isa = XCConfigurationList; buildConfigurations = {arr(project_configs)}; "
        "defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;",
    )

    target = obj(
        "target:Glovebook",
        f"isa = PBXNativeTarget; buildConfigurationList = {target_config_list}; "
        f"buildPhases = {arr([sources_phase, frameworks_phase, resources_phase])}; "
        f"buildRules = (); dependencies = {arr([core_dependency, services_dependency])}; name = Glovebook; productName = Glovebook; "
        f'productReference = {product}; productType = "com.apple.product-type.application";',
    )

    objects[project_id] = (
        "isa = PBXProject; attributes = { LastUpgradeCheck = 1600; }; "
        f"buildConfigurationList = {project_config_list}; "
        'compatibilityVersion = "Xcode 14.0"; developmentRegion = en; '
        "hasScannedForEncodings = 0; knownRegions = (en,Base); "
        f'mainGroup = {root_group}; productRefGroup = {products}; '
        f'projectDirPath = ""; projectRoot = ""; targets = {arr([core_target, services_target, target])};'
    )

    project_dir = root / "Glovebook.xcodeproj"
    project_dir.mkdir(exist_ok=True)
    pbxproj = project_dir / "project.pbxproj"
    body = "\n".join(f"{key} = {{ {val} }};" for key, val in objects.items())
    pbxproj.write_text(
        "// !$*UTF8*$!\n"
        "{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n"
        f"{body}\n"
        f"}}; rootObject = {project_id}; }}\n",
        encoding="utf-8",
    )
    return pbxproj


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument("--team-id", default=None, help="Optional Apple Development Team ID")
    parser.add_argument(
        "--bundle-id",
        default="local.nilnag.glovebook.app",
        help="Default GLOVEBOOK_APP_BUNDLE_IDENTIFIER in the generated project",
    )
    parser.add_argument(
        "--build-number",
        default="1",
        help="CFBundleVersion / CURRENT_PROJECT_VERSION",
    )
    icloud_group = parser.add_mutually_exclusive_group()
    icloud_group.add_argument(
        "--no-icloud",
        action="store_true",
        help="Build without iCloud/CloudKit entitlement flags (default for personal open-source builds)",
    )
    icloud_group.add_argument(
        "--enable-icloud",
        action="store_true",
        help="Set ENABLE_ICLOUD compilation condition for optional Private iCloud sync builds",
    )
    args = parser.parse_args()
    pbxproj = generate_project(
        args.root.resolve(),
        team_id=args.team_id,
        bundle_id=args.bundle_id,
        build_number=args.build_number,
        enable_icloud=bool(args.enable_icloud),
    )
    print(f"Generated {pbxproj.parent.name}")


if __name__ == "__main__":
    main()
