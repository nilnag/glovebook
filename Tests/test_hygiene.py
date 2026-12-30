from pathlib import Path
import plistlib
import re
import unittest

ROOT = Path(__file__).resolve().parent.parent
SOURCES_DIR = ROOT / "Sources"
GLOVEBOOK_CORE_DIR = SOURCES_DIR / "GlovebookCore"
GLOVEBOOK_APP_DIR = SOURCES_DIR / "GlovebookApp"
PACKAGE_SWIFT = ROOT / "Package.swift"
PRIVACY_MANIFEST = ROOT / "PrivacyInfo.xcprivacy"

# Any run of argument text, including one level of nested parentheses.
_ARGS = r"(?:[^()]|\([^()]*\))*?"

FORBIDDEN_SWIFT_PATTERNS = (
    (r"\bvalue\s*\(\s*forKey", "value(forKey"),
    (r"@\s*unchecked\s+Sendable\b", "@unchecked Sendable"),
    (r"\bnonisolated\s*\(\s*unsafe\s*\)", "nonisolated(unsafe)"),
    (r"\bSubscriptionStoreView\b", "SubscriptionStoreView"),
    (r"\bStoreView\b", "StoreView"),
    (r"\bPurchaseResult\b", "PurchaseResult"),
    (r"\bProduct\s*\.\s*products\b", "Product.products"),
    (r"\bTransaction\s*\.\s*currentEntitlements\b", "Transaction.currentEntitlements"),
    (r"\bSKStoreReviewController\b", "SKStoreReviewController"),
    # CloudKit cannot sync unique constraints.
    (rf"@\s*Attribute\s*\({_ARGS}\.\s*unique\b", "@Attribute(.unique)"),
    # Sync is opt-in, so the database must be .none or .private(...), including inside a ternary.
    (
        r"\bcloudKitDatabase\s*:\s*(?:[^(),{};=]|\([^()]*\))*?\.\s*automatic\b",
        "cloudKitDatabase: .automatic",
    ),
)

# Checked only in files that import StoreKit, because SwiftUI has its own Transaction type.
ADDITIONAL_IAP_PATTERNS = (
    (r"\bTransaction\s*\.\s*updates\b", "Transaction.updates"),
    (r"\bTransaction\s*\.\s*(?:all|latest|unfinished)\b", "Transaction history"),
    (r"\bProduct\s*\.\s*SubscriptionInfo\b", "Product.SubscriptionInfo"),
    (r"\bProductView\b", "ProductView"),
    (r"\bAppStore\s*\.\s*showManageSubscriptions\b", "AppStore.showManageSubscriptions"),
    (r"\bAppStore\s*\.\s*sync\b", "AppStore.sync"),
    (r"\bAppTransaction\s*\.\s*refresh\b", "AppTransaction.refresh"),
    (r"\.\s*purchase\s*\(", ".purchase("),
    (r"\bSKPayment\w*", "SKPayment"),
    (r"\bSKProductsRequest\b", "SKProductsRequest"),
)

STOREKIT_IMPORT_PATTERN = re.compile(
    r"(?<![.`\w])import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?`?StoreKit\b"
)
ALLOWED_STOREKIT_PATTERN = re.compile(
    r"\bAppStore\s*\.\s*requestReview\s*\(\s*in\s*:|\bAppTransaction\s*\.\s*shared\b"
)
SWIFT_IMPORT_PATTERN = re.compile(
    r"(?<![.`\w])import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?"
    r"(`?[A-Za-z_][A-Za-z0-9_]*`?(?:\s*\.\s*`?[A-Za-z_][A-Za-z0-9_]*`?)*)"
)
ALLOWED_CORE_IMPORTS = frozenset({"Foundation", "CryptoKit"})
# CoreLocation is left out on purpose: Glovebook never tracks location.
ALLOWED_APP_IMPORTS = frozenset({
    "AVFoundation",
    "AppKit",
    "Charts",
    "CoreGraphics",
    "CoreImage",
    "CoreText",
    "CryptoKit",
    "Foundation",
    "GlovebookCore",
    "GlovebookServices",
    "ImageIO",
    "Observation",
    "PhotosUI",
    "StoreKit",
    "SwiftData",
    "SwiftUI",
    "UIKit",
    "UniformTypeIdentifiers",
    "UserNotifications",
    "os",
})

REQUIRED_API_REASONS = {
    "NSPrivacyAccessedAPICategoryUserDefaults": "CA92.1",
    "NSPrivacyAccessedAPICategoryFileTimestamp": "C617.1",
}


def _strip_swift_comments_and_strings(source: str) -> str:
    """Strip Swift // line comments, nested /* */ block comments, and string literals.

    Comments and literal text are replaced with whitespace (preserving newlines).
    Code inside string interpolations (\\(...) and \\#(...)) is preserved for scanning.
    """
    out: list[str] = []
    stack: list[tuple[str, int, bool]] = [("code", 0, False)]
    i = 0
    n = len(source)

    while i < n:
        mode, count, flag = stack[-1]

        if mode == "code":
            if source.startswith("//", i):
                out.append(" ")
                i += 2
                while i < n and source[i] not in ("\n", "\r"):
                    i += 1
                continue

            if source.startswith("/*", i):
                out.append(" ")
                i += 2
                depth = 1
                while i < n and depth > 0:
                    if source.startswith("/*", i):
                        depth += 1
                        i += 2
                    elif source.startswith("*/", i):
                        depth -= 1
                        i += 2
                    else:
                        if source[i] == "\n":
                            out.append("\n")
                        i += 1
                continue

            ch = source[i]
            if ch == "#" or ch == '"':
                hashes = 0
                j = i
                while j < n and source[j] == "#":
                    hashes += 1
                    j += 1
                if j < n and source[j] == '"':
                    if source.startswith('"""', j):
                        stack.append(("string", hashes, True))
                        i = j + 3
                    else:
                        stack.append(("string", hashes, False))
                        i = j + 1
                    out.append(" ")
                    continue
                if ch == "#":
                    out.append(source[i:j])
                    i = j
                    continue

            if ch == "(" and flag:
                stack[-1] = ("code", count + 1, True)
                out.append("(")
                i += 1
                continue

            if ch == ")" and flag:
                if count == 0:
                    stack.pop()
                    out.append(" ")
                else:
                    stack[-1] = ("code", count - 1, True)
                    out.append(")")
                i += 1
                continue

            out.append(ch)
            i += 1
        else:
            hashes = count
            is_multiline = flag
            close_delim = ('"""' if is_multiline else '"') + ("#" * hashes)
            escape_prefix = "\\" + ("#" * hashes)

            if source.startswith(close_delim, i):
                stack.pop()
                out.append(" ")
                i += len(close_delim)
                continue

            if source.startswith(escape_prefix, i):
                after_escape = i + len(escape_prefix)
                if after_escape < n and source[after_escape] == "(":
                    stack.append(("code", 0, True))
                    out.append(" ")
                    i = after_escape + 1
                    continue
                if after_escape < n:
                    if source[after_escape] == "\n":
                        out.append("\n")
                    i = after_escape + 1
                    continue
                i = after_escape
                continue

            ch = source[i]
            if ch == "\n":
                out.append("\n")
                if not is_multiline:
                    stack.pop()
            i += 1

    return "".join(out)


def _scan_imports_against_allowlist(
    path_label: str, source: str, allowed: frozenset[str], scope_label: str
) -> list[str]:
    code = _strip_swift_comments_and_strings(source)
    violations: list[str] = []
    for match in SWIFT_IMPORT_PATTERN.finditer(code):
        module = re.sub(r"\s+", "", match.group(1)).replace("`", "")
        if module not in allowed:
            violations.append(f"{path_label}: {scope_label} import not allowed: 'import {module}'")
    return violations


def _scan_core_imports(path_label: str, source: str) -> list[str]:
    return _scan_imports_against_allowlist(path_label, source, ALLOWED_CORE_IMPORTS, "GlovebookCore")


def _scan_app_imports(path_label: str, source: str) -> list[str]:
    return _scan_imports_against_allowlist(path_label, source, ALLOWED_APP_IMPORTS, "GlovebookApp")


def _scan_package_dependencies(source: str) -> list[str]:
    code = _strip_swift_comments_and_strings(source)
    if re.search(r"\.\s*package\s*\(", code):
        return ["Package.swift: external .package(...) dependency is forbidden"]
    return []


def _scan_swift_source(path_label: str, source: str) -> list[str]:
    code = _strip_swift_comments_and_strings(source)
    violations = [
        f"{path_label}: forbidden token '{label}'"
        for pattern, label in FORBIDDEN_SWIFT_PATTERNS
        if re.search(pattern, code)
    ]
    if STOREKIT_IMPORT_PATTERN.search(code):
        if not ALLOWED_STOREKIT_PATTERN.search(code):
            violations.append(
                f"{path_label}: 'import StoreKit' is only permitted for "
                "AppStore.requestReview(in:) and AppTransaction.shared"
            )
        violations.extend(
            f"{path_label}: forbidden StoreKit purchase/IAP call '{label}'"
            for pattern, label in ADDITIONAL_IAP_PATTERNS
            if re.search(pattern, code)
        )
    return violations


class HygieneTests(unittest.TestCase):
    def _assert_clean(self, files, scan) -> None:
        self.assertGreater(len(files), 0, "Expected Swift source files to scan")
        violations: list[str] = []
        for path in files:
            violations.extend(scan(path.relative_to(ROOT).as_posix(), path.read_text(encoding="utf-8")))
        self.assertEqual(violations, [], "\n".join(violations))

    def test_swift_sources_have_no_forbidden_tokens_or_iap_calls(self) -> None:
        self._assert_clean(sorted(SOURCES_DIR.rglob("*.swift")), _scan_swift_source)

    def test_glovebook_core_imports_only_foundation_and_cryptokit(self) -> None:
        self._assert_clean(sorted(GLOVEBOOK_CORE_DIR.rglob("*.swift")), _scan_core_imports)

    def test_glovebook_app_imports_only_allowed_apple_frameworks(self) -> None:
        self._assert_clean(sorted(GLOVEBOOK_APP_DIR.rglob("*.swift")), _scan_app_imports)

    def test_every_other_source_folder_follows_the_app_import_allowlist(self) -> None:
        # Covers folders such as Sources/GlovebookServices, so a new target cannot skip the import check.
        others = [
            path for path in sorted(SOURCES_DIR.rglob("*.swift")) if GLOVEBOOK_CORE_DIR not in path.parents
        ]
        self._assert_clean(others, _scan_app_imports)

    def test_app_import_scanner_rejects_location_tracking_and_third_party_sdks(self) -> None:
        self.assertEqual(ALLOWED_APP_IMPORTS & {
            "CoreLocation", "AdSupport", "AdServices", "AppTrackingTransparency", "MapKit",
        }, set())
        for module in (
            "CoreLocation", "GoogleMobileAds", "FirebaseAnalytics", "AdSupport", "AdServices",
            "AppTrackingTransparency", "Sentry", "RevenueCat", "MapKit",
        ):
            for sample in (
                f"import {module}",
                f"import SwiftUI\nimport {module}\n",
                f"import SwiftUI; import {module}",
                f"import `{module}`",
                f"@preconcurrency import {module}",
                f"import /* why */ {module}",
                f"#if os(iOS)\nimport {module}\n#endif",
            ):
                hits = _scan_app_imports("Probe.swift", sample)
                self.assertTrue(any(f"import {module}" in hit for hit in hits), f"Failed to flag: {sample!r}")
        self.assertTrue(_scan_app_imports("Probe.swift", "import class CoreLocation.CLLocationManager"))
        for module in sorted(ALLOWED_APP_IMPORTS):
            self.assertEqual(_scan_app_imports("Safe.swift", f"import {module}\n"), [])
        self.assertEqual(_scan_app_imports("Safe.swift", "// import CoreLocation\nimport SwiftUI\n"), [])

    def test_package_swift_has_zero_external_dependencies(self) -> None:
        self.assertTrue(PACKAGE_SWIFT.is_file(), "Missing Package.swift")
        self.assertEqual(_scan_package_dependencies(PACKAGE_SWIFT.read_text(encoding="utf-8")), [])
        for sample in (
            'dependencies: [.package(url: "https://example.com/sdk.git", from: "1.0.0")]',
            'dependencies: [\n  .package(\n    path: "../Local"\n  )\n]',
            'dependencies: [Package.Dependency.package(url: "https://example.com/sdk.git", from: "1.0.0")]',
        ):
            self.assertTrue(_scan_package_dependencies(sample), f"Failed to flag: {sample!r}")
        for sample in (
            '// .package(url: "https://example.com/commented.git")',
            '.testTarget(name: "GlovebookCoreTests", dependencies: ["GlovebookCore"])',
        ):
            self.assertEqual(_scan_package_dependencies(sample), [])

    def test_core_import_scanner_edge_cases(self) -> None:
        bad_samples = [
            "import UIKit",
            "import Foundation\nimport SwiftUI",
            "import Foundation; import Photos",
            "import\n  AVFoundation",
            "import /* sneaky */ CoreGraphics",
            "@_exported import Combine",
            "import class UIKit.UIView",
            "import Foundation.NSData",
            "import `UIKit`",
            "import CoreLocation",
            "import SwiftData",
            "@testable import GlovebookCore",
            "/* outer /* inner */ */ import Darwin",
        ]
        for sample in bad_samples:
            self.assertTrue(_scan_core_imports("CoreProbe.swift", sample), f"Failed to flag: {sample!r}")

        safe_samples = [
            "import Foundation\nlet ok = true\n",
            "import CryptoKit\nimport Foundation\n",
            "public import Foundation\n",
            "// import UIKit\nimport Foundation\n",
            "/* outer /* import Photos */ import SwiftUI */\nimport Foundation\n",
            'import Foundation\nlet msg = "import UIKit"\n',
            'import Foundation\nlet raw = #"import AVFoundation"#\n',
            'import Foundation\nlet block = """\nimport CoreMedia\n"""\n',
            "import Foundation\nlet x = loader.import\n",
            "/// Doc café 📸: never import UIKit\nimport Foundation\n",
        ]
        for sample in safe_samples:
            self.assertEqual(
                _scan_core_imports("CoreSafe.swift", sample),
                [],
                f"Unexpected violation for: {sample!r}",
            )

    def test_swift_scanner_catches_forbidden_tokens_and_allows_review_only_storekit(self) -> None:
        bad_samples = [
            'asset.value(forKey: "fileSize")',
            'asset.value(\n    forKey: "fileSize"\n)',
            'asset.value/* c */(/* c */forKey: "fileSize")',
            'let s = "\\(asset.value(forKey: "fileSize"))"',
            'let s = #"\\#(asset.value(forKey: "fileSize"))"#',
            "final class Foo: @unchecked Sendable {}",
            "final class Foo: @unchecked\n  Sendable {}",
            "final class Foo: @ unchecked Sendable {}",
            "nonisolated(unsafe) var cache = 0",
            "nonisolated ( unsafe ) var cache = 0",
            "nonisolated(\n    unsafe\n) var cache = 0",
            "nonisolated/* comment */(unsafe) var cache = 0",
            'SubscriptionStoreView(groupID: "x")',
            "StoreView(ids: [])",
            "let r: PurchaseResult = .pending",
            'let products = try await Product.products(for: ["id"])',
            'let products = try await Product\n  .\n  products(for: ["id"])',
            "for await tx in Transaction.currentEntitlements { _ = tx }",
            "for await tx in Transaction\n  .currentEntitlements { _ = tx }",
            "SKStoreReviewController.requestReview()",
            "import StoreKit\nfunc buy() { _ = AppStore.sync }",
            "import StoreKit\nfunc buy() { _ = AppStore\n  .\n  sync }",
            "import StoreKit\nfunc manage(s: UIWindowScene) { AppStore\n  .showManageSubscriptions(in: s) }",
            "import StoreKit\nfunc updates() { _ = Transaction\n  .updates }",
            "import StoreKit\nfunc buy() { try? p\n  .purchase() }",
            "import\nStoreKit\nlet x = 1",
            "import `StoreKit`\nlet x = 1",
            "import struct StoreKit.Product\nlet x = 1",
            "@Attribute(.unique) var id: UUID",
            "@Attribute(\n    .unique\n) var id: UUID",
            "@Attribute(.externalStorage, .unique) var id: UUID",
            '@Attribute(.transformable(by: "T"), .unique) var id: UUID',
            "@Attribute(Schema.Attribute.Option.unique) var id: UUID",
            "ModelConfiguration(cloudKitDatabase: .automatic)",
            "ModelConfiguration(cloudKitDatabase:\n    .automatic)",
            "ModelConfiguration(cloudKitDatabase: ModelConfiguration.CloudKitDatabase.automatic)",
            'ModelConfiguration(cloudKitDatabase: on ? .private("iCloud.\\(id)") : .automatic)',
            'import StoreKit\nlet fake = "AppStore.requestReview(in:"',
            "import StoreKit\n// AppStore.requestReview(in: scene)\nlet x = 1",
            '/* // */ asset.value(forKey: "fileSize")',
            "/* outer /* inner */ end */ nonisolated(unsafe) var x = 1",
            '/// café 📸\nasset.value(\n    forKey: "café"\n)',
        ]
        for sample in bad_samples:
            self.assertTrue(_scan_swift_source("probe.swift", sample), f"Failed to flag: {sample!r}")

        allowed_review = (
            "import StoreKit\n"
            "func prompt(scene: UIWindowScene) { AppStore.requestReview(in: scene) }\n"
        )
        self.assertEqual(_scan_swift_source("Review.swift", allowed_review), [])

        allowed_multiline_review = (
            "import StoreKit\n"
            "func prompt(scene: UIWindowScene) {\n"
            "  AppStore\n"
            "    .requestReview(\n"
            "      in: scene\n"
            "    )\n"
            "}\n"
        )
        self.assertEqual(_scan_swift_source("Review.swift", allowed_multiline_review), [])

        safe_samples = [
            "// Never call value(forKey:) or use @unchecked Sendable or nonisolated(unsafe).\nlet ok = true\n",
            '/// Doc with Unicode café 📸 — never use SKStoreReviewController.\nlet ok = true\n',
            '/* outer /* nested */ still comment value(forKey: "x") nonisolated(unsafe) */\nlet ok = true\n',
            '/* unicode 日本語 /* nested café 📸 */ @unchecked Sendable */\nlet ok = true\n',
            '// comment with "unclosed quote\nlet ok = true\n',
            'let msg = "Never call value(forKey:) or nonisolated(unsafe) or SKStoreReviewController"\n',
            'let url = "https://example.com" // trailing\nlet ok = true\n',
            'let raw = #"/* not a comment */ value(forKey: "x") nonisolated(unsafe)"#\nlet ok = true\n',
            'let raw2 = ##"nested "# quote value(forKey: "x")"##\nlet ok = true\n',
            'let doc = """\n  Prose mentioning value(forKey:), @unchecked Sendable,\n  and SKStoreReviewController — café 📸\n  """\nlet ok = true\n',
            'let escaped = "quote \\" value(forKey: \\"k\\") \\\\"\nlet ok = true\n',
            'let escInterp = "literal \\\\(value(forKey: \\"k\\"))"\nlet ok = true\n',
            "let benign = #available(iOS 17, *)\nlet ok = true\n",
            "// Never use @Attribute(.unique) or cloudKitDatabase: .automatic\nlet ok = true\n",
            "@Attribute(.externalStorage) var blob: Data?\nlet unique = names.unique\n",
            'ModelConfiguration(cloudKitDatabase: on ? .private("iCloud.\\(id)") : .none)\n',
            "ModelConfiguration(cloudKitDatabase: .none, other: .automatic)\n",
            "import SwiftUI\nfunc f(t: Transaction) { _ = t.animation }\n",
        ]
        for sample in safe_samples:
            self.assertEqual(
                _scan_swift_source("Safe.swift", sample),
                [],
                f"Unexpected violation for: {sample!r}",
            )

    def test_storekit_review_with_app_transaction_and_every_forbidden_token_individually(self) -> None:
        allowed_prod_review = (
            "import StoreKit\n"
            "func prompt(scene: UIWindowScene) async {\n"
            "  if let tx = try? await AppTransaction.shared, case let .verified(v) = tx, v.environment == .production {\n"
            "    AppStore.requestReview(in: scene)\n"
            "  }\n"
            "}\n"
        )
        self.assertEqual(_scan_swift_source("ReviewProd.swift", allowed_prod_review), [])

        allowed_read_only = "import StoreKit\nfunc f() async { _ = try? await AppTransaction.shared }\n"
        self.assertEqual(_scan_swift_source("Environment.swift", allowed_read_only), [])

        forbidden_swift_probes = {
            "value(forKey": 'let x = obj.value(forKey: "fileSize")',
            "@unchecked Sendable": "final class Box: @unchecked Sendable {}",
            "nonisolated(unsafe)": "nonisolated(unsafe) var globalFlag = false",
            "SubscriptionStoreView": 'let v = SubscriptionStoreView(groupID: "g")',
            "StoreView": "let v = StoreView(ids: [])",
            "PurchaseResult": "func f(_ r: PurchaseResult) {}",
            "Product.products": 'let p = try await Product.products(for: ["a"])',
            "Transaction.currentEntitlements": "for await t in Transaction.currentEntitlements { _ = t }",
            "SKStoreReviewController": "SKStoreReviewController.requestReview()",
            "@Attribute(.unique)": "@Attribute(.unique) var recordID: UUID = UUID()",
            "cloudKitDatabase: .automatic": "let c = ModelConfiguration(cloudKitDatabase: .automatic)",
        }
        self.assertEqual(set(forbidden_swift_probes), {lbl for _, lbl in FORBIDDEN_SWIFT_PATTERNS})
        for label, snippet in forbidden_swift_probes.items():
            hits = _scan_swift_source("SingleForbidden.swift", snippet)
            self.assertTrue(
                any(label in h for h in hits),
                f"Expected violation naming '{label}' for {snippet!r}, got {hits}",
            )

        iap_probes = {
            "Transaction.updates": "for await u in Transaction.updates { _ = u }",
            "Transaction history": "for await t in Transaction.all { _ = t }",
            "ProductView": 'let v = ProductView(id: "x")',
            "AppTransaction.refresh": "_ = try await AppTransaction.refresh()",
            "Product.SubscriptionInfo": "var info: Product.SubscriptionInfo? = nil",
            "AppStore.showManageSubscriptions": "try await AppStore.showManageSubscriptions(in: scene)",
            "AppStore.sync": "try await AppStore.sync()",
            ".purchase(": "let _ = try await item.purchase()",
            "SKPayment": "SKPaymentQueue.default().restoreCompletedTransactions()",
            "SKProductsRequest": "let req = SKProductsRequest(productIdentifiers: [])",
        }
        self.assertEqual(set(iap_probes), {lbl for _, lbl in ADDITIONAL_IAP_PATTERNS})
        for label, snippet in iap_probes.items():
            src = (
                "import StoreKit\n"
                "func f(scene: UIWindowScene) async throws {\n"
                "  AppStore.requestReview(in: scene)\n"
                f"  {snippet}\n"
                "}\n"
            )
            hits = _scan_swift_source("SingleIAP.swift", src)
            self.assertTrue(
                any(label in h for h in hits),
                f"Expected IAP violation naming '{label}' for {snippet!r}, got {hits}",
            )

    def test_strip_swift_comments_and_strings_edge_cases(self) -> None:
        self.assertEqual(_strip_swift_comments_and_strings("a/* b /* c */ d */e").strip(), "a e")
        self.assertNotIn("secret", _strip_swift_comments_and_strings('let s = "secret café 📸"'))
        self.assertIn("kept", _strip_swift_comments_and_strings('let s = "hidden \\(kept) hidden"'))
        self.assertNotIn("ignored", _strip_swift_comments_and_strings('let s = "ignored \\\\(also_ignored)"'))
        self.assertNotIn("raw", _strip_swift_comments_and_strings('let s = ##"raw "# /* not comment */"##'))
        self.assertNotIn("comment", _strip_swift_comments_and_strings('let s = ##"raw "# /* not comment */"##'))
        self.assertIn("rawExpr", _strip_swift_comments_and_strings('let s = #"raw \\#(rawExpr) end"#'))
        self.assertIn("deepExpr", _strip_swift_comments_and_strings('let s = "outer \\("inner \\(deepExpr)")"'))
        self.assertNotIn(
            "embedded",
            _strip_swift_comments_and_strings(
                'let s = """\n"a"\n""b""\n\\"\\"\\"\nembedded value(forKey: "k")\n"""'
            ),
        )
        self.assertNotIn(
            "secret",
            _strip_swift_comments_and_strings('let s = #"""\nsecret """ still inside\n"""#'),
        )
        self.assertNotIn("unclosed", _strip_swift_comments_and_strings("let a = 1 /* unclosed comment"))
        self.assertEqual(_strip_swift_comments_and_strings("let a = 1 /*/").strip(), "let a = 1")
        self.assertEqual(
            _strip_swift_comments_and_strings("let a = 1 // café 日本語\nlet b = 2"),
            "let a = 1  \nlet b = 2",
        )

    def test_privacy_manifest_matches_data_not_collected_and_required_reasons(self) -> None:
        self.assertTrue(PRIVACY_MANIFEST.is_file(), "Missing PrivacyInfo.xcprivacy")
        with PRIVACY_MANIFEST.open("rb") as fh:
            manifest = plistlib.load(fh)

        self.assertIs(manifest.get("NSPrivacyTracking"), False)
        self.assertEqual(manifest.get("NSPrivacyTrackingDomains"), [])
        self.assertEqual(manifest.get("NSPrivacyCollectedDataTypes"), [])

        api_entries = manifest.get("NSPrivacyAccessedAPITypes")
        self.assertIsInstance(api_entries, list)

        reasons_by_category: dict[str, set[str]] = {}
        for entry in api_entries:
            category = entry.get("NSPrivacyAccessedAPIType")
            reasons = entry.get("NSPrivacyAccessedAPITypeReasons", [])
            if isinstance(category, str) and isinstance(reasons, list):
                reasons_by_category.setdefault(category, set()).update(reasons)

        for category, expected_reason in REQUIRED_API_REASONS.items():
            self.assertIn(category, reasons_by_category, f"Missing API category {category}")
            self.assertIn(
                expected_reason,
                reasons_by_category[category],
                f"Missing reason {expected_reason} for {category}",
            )


if __name__ == "__main__":
    unittest.main()
