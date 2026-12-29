from pathlib import Path
import tempfile
import unittest

import generate_project


class ProjectGeneratorTests(unittest.TestCase):
    def _fixture(self, out_root: Path, root: Path) -> None:
        (out_root / "Sources/GlovebookCore").mkdir(parents=True)
        (out_root / "Sources/GlovebookApp").mkdir(parents=True)
        (out_root / "Sources/GlovebookCore/Core.swift").write_text("public struct Core {}\n")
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
