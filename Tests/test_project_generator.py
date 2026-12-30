from pathlib import Path
import re
import tempfile
import unittest

import generate_project


class ProjectGeneratorTests(unittest.TestCase):
    def _fixture(self, out_root: Path, root: Path) -> None:
        (out_root / "Sources/GlovebookCore").mkdir(parents=True)
        (out_root / "Sources/GlovebookServices").mkdir(parents=True)
        (out_root / "Sources/GlovebookApp").mkdir(parents=True)
        (out_root / "Sources/GlovebookCore/Core.swift").write_text("public struct Core {}\n")
        (out_root / "Sources/GlovebookServices/Service.swift").write_text("public struct Service {}\n")
        (out_root / "Sources/GlovebookApp/App.swift").write_text("struct App {}\n")
        (out_root / "PrivacyInfo.xcprivacy").write_text((root / "PrivacyInfo.xcprivacy").read_text())
        (out_root / "Localizable.xcstrings").write_text((root / "Localizable.xcstrings").read_text())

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

        objects = dict(re.findall(r"^([0-9A-F]{24}) = \{ (.*) \};$", text, re.MULTILINE))

        def named(isa: str, name: str) -> tuple[str, str]:
            found = [
                (key, body) for key, body in objects.items()
                if body.startswith(f"isa = {isa};") and f"; name = {name};" in body
            ]
            self.assertEqual(len(found), 1, f"{isa} {name}")
            return found[0]

        def ids(body: str, field: str) -> list[str]:
            match = re.search(rf"\b{field} = \(?([0-9A-F,]*)\)?;", body)
            self.assertIsNotNone(match, field)
            return [item for item in match.group(1).split(",") if item]

        def dependency_targets(body: str) -> set[str]:
            return {target for key in ids(body, "dependencies") for target in ids(objects[key], "target")}

        core_id, core = named("PBXNativeTarget", "GlovebookCore")
        services_id, services = named("PBXNativeTarget", "GlovebookServices")
        _, app = named("PBXNativeTarget", "Glovebook")
        self.assertIn("com.apple.product-type.library.static", services)
        self.assertEqual(dependency_targets(core), set())
        self.assertEqual(dependency_targets(services), {core_id})
        self.assertEqual(dependency_targets(app), {core_id, services_id})

        config_list = objects[ids(services, "buildConfigurationList")[0]]
        configs = [objects[key] for key in ids(config_list, "buildConfigurations")]
        self.assertEqual(len(configs), 2)
        for config in configs:
            self.assertIn('SWIFT_VERSION = "6.0"', config)
            self.assertIn('SWIFT_STRICT_CONCURRENCY = "complete"', config)

        phases = [objects[key] for key in ids(app, "buildPhases")]
        link_phase = next(body for body in phases if body.startswith("isa = PBXFrameworksBuildPhase;"))
        linked = {ids(objects[key], "fileRef")[0] for key in ids(link_phase, "files")}
        self.assertEqual(linked, {ids(body, "productReference")[0] for body in (core, services)})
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


if __name__ == "__main__":
    unittest.main()
