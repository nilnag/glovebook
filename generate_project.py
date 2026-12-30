"""Dependency-free declarative Xcode project generator for Glovebook. Run with Python 3.
Source of truth: this script plus Sources/. Never hand-edit Glovebook.xcodeproj/project.pbxproj.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import plistlib

MARKETING_VERSION = "0.1.0"
ICLOUD_ENTITLEMENTS = "Glovebook.entitlements"
ICLOUD_INFO_PLIST = "iOS-Info-iCloud.plist"


def write_icloud_files(root: Path, project_dir: Path, *, bundle_id: str, enable_icloud: bool) -> None:
    """Write the iCloud entitlements and Info.plist, or remove old ones from a build without iCloud."""
    entitlements_path = project_dir / ICLOUD_ENTITLEMENTS
    info_path = project_dir / ICLOUD_INFO_PLIST
    if not enable_icloud:
        entitlements_path.unlink(missing_ok=True)
        info_path.unlink(missing_ok=True)
        return
    # The container name must match GlovebookModelContainerFactory.makeContainer.
    # CloudKit announces changes from other devices with silent notifications.
    entitlements = {
        "com.apple.developer.icloud-services": ["CloudKit"],
        "com.apple.developer.icloud-container-identifiers": [f"iCloud.{bundle_id}"],
        # Lets those notifications arrive. Signing for the App Store changes this to "production".
        "aps-environment": "development",
    }
    entitlements_path.write_bytes(plistlib.dumps(entitlements))
    info = plistlib.loads((root / "iOS-Info.plist").read_bytes())
    info["UIBackgroundModes"] = ["remote-notification"]
    info_path.write_bytes(plistlib.dumps(info))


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
    mac_builds: list[str] = []

    def add_sources(
        subdir: Path, target_files: list[str], target_builds: list[str], mac_target_builds: list[str] | None = None
    ) -> None:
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
            # Xcode needs a separate build file entry for each target that uses a file.
            if mac_target_builds is not None:
                mac_target_builds.append(obj("build-mac:" + rel, f"isa = PBXBuildFile; fileRef = {file_ref};"))

    sources_dir = root / "Sources"
    add_sources(sources_dir / "GlovebookCore", core_files, core_builds)
    add_sources(sources_dir / "GlovebookServices", services_files, services_builds)
    add_sources(sources_dir / "GlovebookApp", app_files, app_builds, mac_builds)

    files: list[str] = core_files + services_files + app_files
    resource_builds: list[str] = []
    mac_resource_builds: list[str] = []

    def add_resource(name: str, file_type: str) -> None:
        res_ref = obj(
            name,
            f"isa = PBXFileReference; lastKnownFileType = {file_type}; path = {q(name)}; sourceTree = SOURCE_ROOT;",
        )
        files.append(res_ref)
        resource_builds.append(obj("build:" + name, f"isa = PBXBuildFile; fileRef = {res_ref};"))
        mac_resource_builds.append(obj("build-mac:" + name, f"isa = PBXBuildFile; fileRef = {res_ref};"))

    for res_name, file_type in (
        ("PrivacyInfo.xcprivacy", "text.xml"),
        ("Localizable.xcstrings", "text.json.xcstrings"),
    ):
        if (root / res_name).is_file():
            add_resource(res_name, file_type)

    assets_path = root / "Assets.xcassets"
    if assets_path.is_dir():
        add_resource("Assets.xcassets", "folder.assetcatalog")

    project_id = uid("project")

    def static_library(name: str, builds: list[str], dependencies: list[str]) -> tuple[str, str, str, str]:
        """Add a Swift 6 static library for iOS and macOS, and return its product, target, link, and dependency IDs."""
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
                "MACOSX_DEPLOYMENT_TARGET": "14.0",
                "SDKROOT": "auto",
                "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator macosx",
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
    project_configs = [
        obj(
            "project:" + conf,
            "isa = XCBuildConfiguration; buildSettings = { "
            f"CLANG_ENABLE_MODULES = YES; GLOVEBOOK_APP_BUNDLE_IDENTIFIER = {q(bundle_id)}; "
            f"}}; name = {conf};",
        )
        for conf in ("Debug", "Release")
    ]

    def application(
        name: str,
        builds: list[str],
        resources: list[str],
        links: list[str],
        platform_settings: dict[str, str],
        *,
        conditions: tuple[str, ...] = (),
    ) -> tuple[str, str]:
        """Add an app target that builds Glovebook.app, and return its product and target IDs."""
        app_product = obj(
            f"product:{name}",
            "isa = PBXFileReference; explicitFileType = wrapper.application; "
            "path = Glovebook.app; sourceTree = BUILT_PRODUCTS_DIR;",
        )
        phases = [
            obj(
                f"{kind}:{name}",
                f"isa = {isa}; buildActionMask = 2147483647; "
                f"files = {arr(phase_builds)}; runOnlyForDeploymentPostprocessing = 0;",
            )
            for kind, isa, phase_builds in (
                ("sources", "PBXSourcesBuildPhase", builds),
                ("frameworks", "PBXFrameworksBuildPhase", links),
                ("resources", "PBXResourcesBuildPhase", resources),
            )
        ]
        configs: list[str] = []
        for conf in ("Debug", "Release"):
            settings = {
                "PRODUCT_NAME": "Glovebook",
                "PRODUCT_BUNDLE_IDENTIFIER": "$(GLOVEBOOK_APP_BUNDLE_IDENTIFIER)",
                **platform_settings,
                "SWIFT_VERSION": "6.0",
                "SWIFT_STRICT_CONCURRENCY": "complete",
                "CODE_SIGN_STYLE": "Automatic",
                "SWIFT_OPTIMIZATION_LEVEL": "-O" if conf == "Release" else "-Onone",
                "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
                "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym" if conf == "Release" else "dwarf",
                "MARKETING_VERSION": MARKETING_VERSION,
                "CURRENT_PROJECT_VERSION": str(build_number),
            }
            active_conditions = (["DEBUG"] if conf == "Debug" else []) + list(conditions)
            if active_conditions:
                settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = " ".join(active_conditions)
            if team_id:
                settings["DEVELOPMENT_TEAM"] = team_id
            if assets_path.is_dir():
                settings["ASSETCATALOG_COMPILER_APPICON_NAME"] = "AppIcon"
            rendered = " ".join(f"{k} = {q(v)};" for k, v in settings.items())
            configs.append(
                obj(
                    f"config:{name}:{conf}",
                    f"isa = XCBuildConfiguration; buildSettings = {{ {rendered} }}; name = {conf};",
                )
            )
        config_list = obj(
            f"configlist:{name}",
            f"isa = XCConfigurationList; buildConfigurations = {arr(configs)}; "
            "defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;",
        )
        app_target = obj(
            f"target:{name}",
            f"isa = PBXNativeTarget; buildConfigurationList = {config_list}; buildPhases = {arr(phases)}; "
            f"buildRules = (); dependencies = {arr([core_dependency, services_dependency])}; "
            f"name = {name}; productName = {name}; "
            f'productReference = {app_product}; productType = "com.apple.product-type.application";',
        )
        return app_product, app_target

    ios_settings = {
        "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
        "SDKROOT": "iphoneos",
        "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
        "TARGETED_DEVICE_FAMILY": "1,2",
        "INFOPLIST_FILE": "iOS-Info.plist",
    }
    if enable_icloud:
        ios_settings["INFOPLIST_FILE"] = f"Glovebook.xcodeproj/{ICLOUD_INFO_PLIST}"
        ios_settings["CODE_SIGN_ENTITLEMENTS"] = f"Glovebook.xcodeproj/{ICLOUD_ENTITLEMENTS}"
    product, target = application(
        "Glovebook", app_builds, resource_builds, [core_link, services_link], ios_settings,
        conditions=("ENABLE_ICLOUD",) if enable_icloud else (),
    )
    # The Mac app has no iCloud entitlement, so its sync code always stays out.
    mac_links = [
        obj(f"framework-mac:{name}", f"isa = PBXBuildFile; fileRef = {lib_product};")
        for name, lib_product in (("GlovebookCore", core_product), ("GlovebookServices", services_product))
    ]
    mac_product, mac_target = application(
        "GlovebookMac", mac_builds, mac_resource_builds, mac_links,
        {
            "MACOSX_DEPLOYMENT_TARGET": "14.0",
            "SDKROOT": "macosx",
            "SUPPORTED_PLATFORMS": "macosx",
            "INFOPLIST_FILE": "macOS-Info.plist",
            "ENABLE_HARDENED_RUNTIME": "YES",
        },
    )

    products = obj(
        "products",
        "isa = PBXGroup; "
        f"children = {arr([core_product, services_product, product, mac_product])}; "
        'name = Products; sourceTree = "<group>";',
    )
    root_group = obj(
        "group",
        f'isa = PBXGroup; children = {arr(files + [products])}; sourceTree = "<group>";',
    )
    project_config_list = obj(
        "projectconfig",
        f"isa = XCConfigurationList; buildConfigurations = {arr(project_configs)}; "
        "defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;",
    )

    objects[project_id] = (
        "isa = PBXProject; attributes = { LastUpgradeCheck = 1600; }; "
        f"buildConfigurationList = {project_config_list}; "
        'compatibilityVersion = "Xcode 14.0"; developmentRegion = en; '
        "hasScannedForEncodings = 0; knownRegions = (en,Base); "
        f'mainGroup = {root_group}; productRefGroup = {products}; '
        f'projectDirPath = ""; projectRoot = ""; targets = {arr([core_target, services_target, target, mac_target])};'
    )

    project_dir = root / "Glovebook.xcodeproj"
    project_dir.mkdir(exist_ok=True)
    write_icloud_files(root, project_dir, bundle_id=bundle_id, enable_icloud=enable_icloud)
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
        help="Add iCloud sync to the iOS app: ENABLE_ICLOUD, CloudKit entitlements, and remote-notification",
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
