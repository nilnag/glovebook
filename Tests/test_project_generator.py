from pathlib import Path
import plistlib
import re
import tempfile
import unittest

import generate_project

ROOT = Path(__file__).resolve().parent.parent


def _parse_objects(text: str) -> dict[str, str]:
    return dict(re.findall(r"^([0-9A-F]{24}) = \{ (.*) \};$", text, re.MULTILINE))


def _ids(body: str, field: str) -> list[str]:
    match = re.search(rf"\b{field} = \(?([0-9A-F,]*)\)?;", body)
    if match is None:
        raise AssertionError(f"Missing {field}")
    return [item for item in match.group(1).split(",") if item]


def _target(objects: dict[str, str], name: str) -> tuple[str, str]:
    found = [
        (key, body) for key, body in objects.items()
        if body.startswith("isa = PBXNativeTarget;") and f"; name = {name};" in body
    ]
    if len(found) != 1:
        raise AssertionError(f"Expected one target named {name}, found {len(found)}")
    return found[0]


def _configs(objects: dict[str, str], target: str) -> list[str]:
    config_list = objects[_ids(target, "buildConfigurationList")[0]]
    return [objects[key] for key in _ids(config_list, "buildConfigurations")]


class ProjectGeneratorTests(unittest.TestCase):
    def _fixture(self, out_root: Path, root: Path) -> None:
        (out_root / "Sources/GlovebookCore").mkdir(parents=True)
        (out_root / "Sources/GlovebookServices").mkdir(parents=True)
        (out_root / "Sources/GlovebookApp").mkdir(parents=True)
        (out_root / "Sources/GlovebookCore/Core.swift").write_text("public struct Core {}\n")
        (out_root / "Sources/GlovebookServices/Service.swift").write_text("public struct Service {}\n")
        (out_root / "Sources/GlovebookApp/App.swift").write_text("struct App {}\n")
        (out_root / "PrivacyInfo.xcprivacy").write_text((root / "PrivacyInfo.xcprivacy").read_text())
        for name in ("Localizable.xcstrings", "iOS-Info.plist", "macOS-Info.plist"):
            (out_root / name).write_text((root / name).read_text())

    def test_defaults_to_swift6_no_icloud_and_team_agnostic(self) -> None:
        root = Path(__file__).resolve().parent.parent
        with tempfile.TemporaryDirectory() as td:
            out_root = Path(td)
            self._fixture(out_root, root)
            pbxproj = generate_project.generate_project(out_root)
            text = pbxproj.read_text()

        self.assertIn('SWIFT_VERSION = "6.0"', text)
        self.assertIn('SWIFT_STRICT_CONCURRENCY = "complete"', text)
        self.assertIn('SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG"', text)
        self.assertIn("PrivacyInfo.xcprivacy", text)
        self.assertNotIn("ENABLE_ICLOUD", text)
        self.assertNotIn("DEVELOPMENT_TEAM", text)

    def test_services_library_is_strict_swift6_and_linked_into_the_app(self) -> None:
        root = Path(__file__).resolve().parent.parent
        with tempfile.TemporaryDirectory() as td:
            out_root = Path(td)
            self._fixture(out_root, root)
            text = generate_project.generate_project(out_root).read_text()

        objects = _parse_objects(text)

        def dependency_targets(body: str) -> set[str]:
            return {target for key in _ids(body, "dependencies") for target in _ids(objects[key], "target")}

        core_id, core = _target(objects, "GlovebookCore")
        services_id, services = _target(objects, "GlovebookServices")
        _, app = _target(objects, "Glovebook")
        self.assertIn("com.apple.product-type.library.static", services)
        self.assertEqual(dependency_targets(core), set())
        self.assertEqual(dependency_targets(services), {core_id})
        self.assertEqual(dependency_targets(app), {core_id, services_id})

        configs = _configs(objects, services)
        self.assertEqual(len(configs), 2)
        for config in configs:
            self.assertIn('SWIFT_VERSION = "6.0"', config)
            self.assertIn('SWIFT_STRICT_CONCURRENCY = "complete"', config)

        phases = [objects[key] for key in _ids(app, "buildPhases")]
        link_phase = next(body for body in phases if body.startswith("isa = PBXFrameworksBuildPhase;"))
        linked = {_ids(objects[key], "fileRef")[0] for key in _ids(link_phase, "files")}
        self.assertEqual(linked, {_ids(body, "productReference")[0] for body in (core, services)})
        self.assertIn('path = "Sources/GlovebookServices/Service.swift"', text)
        self.assertNotIn("ENABLE_ICLOUD", text)

    def test_enable_icloud_flag_sets_compilation_condition(self) -> None:
        root = Path(__file__).resolve().parent.parent
        with tempfile.TemporaryDirectory() as td:
            out_root = Path(td)
            self._fixture(out_root, root)
            pbxproj = generate_project.generate_project(out_root, enable_icloud=True)
            text = pbxproj.read_text()

        self.assertIn('SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG ENABLE_ICLOUD"', text)
        self.assertIn('SWIFT_ACTIVE_COMPILATION_CONDITIONS = "ENABLE_ICLOUD"', text)

    def test_icloud_files_exist_only_in_icloud_projects(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_root = Path(td)
            self._fixture(out_root, ROOT)
            pbxproj = generate_project.generate_project(out_root, bundle_id="org.example.car", enable_icloud=True)
            entitlements_path = pbxproj.parent / "Glovebook.entitlements"
            info_path = pbxproj.parent / "iOS-Info-iCloud.plist"
            self.assertEqual(plistlib.loads(entitlements_path.read_bytes()), {
                "com.apple.developer.icloud-services": ["CloudKit"],
                "com.apple.developer.icloud-container-identifiers": ["iCloud.org.example.car"],
                "aps-environment": "development",
            })
            base = plistlib.loads((out_root / "iOS-Info.plist").read_bytes())
            self.assertNotIn("UIBackgroundModes", base)
            self.assertEqual(
                plistlib.loads(info_path.read_bytes()), {**base, "UIBackgroundModes": ["remote-notification"]}
            )

            objects = _parse_objects(pbxproj.read_text())
            for config in _configs(objects, _target(objects, "Glovebook")[1]):
                self.assertIn('CODE_SIGN_ENTITLEMENTS = "Glovebook.xcodeproj/Glovebook.entitlements"', config)
                self.assertIn('INFOPLIST_FILE = "Glovebook.xcodeproj/iOS-Info-iCloud.plist"', config)
                self.assertIn("ENABLE_ICLOUD", config)
            for name in ("GlovebookMac", "GlovebookCore", "GlovebookServices"):
                for config in _configs(objects, _target(objects, name)[1]):
                    self.assertNotIn("CODE_SIGN_ENTITLEMENTS", config)
                    self.assertNotIn("ENABLE_ICLOUD", config)

            # Going back to the default project must leave nothing behind.
            text = generate_project.generate_project(out_root, bundle_id="org.example.car").read_text()
            self.assertEqual([path.name for path in pbxproj.parent.iterdir()], ["project.pbxproj"])
            for token in ("CODE_SIGN_ENTITLEMENTS", "ENABLE_ICLOUD", "iCloud", "remote-notification", "aps-environment"):
                self.assertNotIn(token, text)
            self.assertIn('INFOPLIST_FILE = "iOS-Info.plist"', text)

    def test_mac_app_is_strict_swift6_for_macos_14_with_its_own_build_files(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_root = Path(td)
            self._fixture(out_root, ROOT)
            nested = out_root / "Sources/GlovebookApp/State/Deep"
            nested.mkdir(parents=True)
            (nested / "Extra.swift").write_text("struct Extra {}\n")
            objects = _parse_objects(generate_project.generate_project(out_root).read_text())

        core_id, core = _target(objects, "GlovebookCore")
        services_id, services = _target(objects, "GlovebookServices")
        (_, ios), (_, mac) = _target(objects, "Glovebook"), _target(objects, "GlovebookMac")
        self.assertIn("com.apple.product-type.application", mac)
        for config in _configs(objects, mac):
            for setting in (
                'SDKROOT = "macosx"', 'MACOSX_DEPLOYMENT_TARGET = "14.0"', 'SUPPORTED_PLATFORMS = "macosx"',
                'SWIFT_VERSION = "6.0"', 'SWIFT_STRICT_CONCURRENCY = "complete"', 'CODE_SIGN_STYLE = "Automatic"',
                'INFOPLIST_FILE = "macOS-Info.plist"', 'PRODUCT_NAME = "Glovebook"',
                'PRODUCT_BUNDLE_IDENTIFIER = "$(GLOVEBOOK_APP_BUNDLE_IDENTIFIER)"',
            ):
                self.assertIn(setting, config)
            self.assertNotIn("IPHONEOS_DEPLOYMENT_TARGET", config)
        for library in (core, services):
            for config in _configs(objects, library):
                self.assertIn('SUPPORTED_PLATFORMS = "iphoneos iphonesimulator macosx"', config)
                self.assertIn('IPHONEOS_DEPLOYMENT_TARGET = "17.0"', config)
                self.assertIn('MACOSX_DEPLOYMENT_TARGET = "14.0"', config)
        dependencies = {_ids(objects[key], "target")[0] for key in _ids(mac, "dependencies")}
        self.assertEqual(dependencies, {core_id, services_id})

        def build_files(target: str) -> set[str]:
            return {key for phase in _ids(target, "buildPhases") for key in _ids(objects[phase], "files")}

        def sources(target: str) -> set[str]:
            return {_ids(objects[key], "fileRef")[0] for key in build_files(target)}

        self.assertEqual(build_files(ios) & build_files(mac), set(), "Xcode needs one build file per target")
        self.assertEqual(sources(ios), sources(mac))
        paths = " ".join(objects[key] for key in sources(mac))
        for name in ("State/Deep/Extra.swift", "PrivacyInfo.xcprivacy", "Localizable.xcstrings"):
            self.assertIn(name, paths)

    def test_both_apps_declare_the_backup_file_type(self) -> None:
        declarations = [
            plistlib.loads((ROOT / name).read_bytes())["UTExportedTypeDeclarations"]
            for name in ("iOS-Info.plist", "macOS-Info.plist")
        ]
        self.assertEqual(declarations[0], declarations[1])
        self.assertEqual(declarations[0][0]["UTTypeIdentifier"], "local.nilnag.glovebook.backup")
        self.assertEqual(declarations[0][0]["UTTypeConformsTo"], ["com.apple.package"])


if __name__ == "__main__":
    unittest.main()
