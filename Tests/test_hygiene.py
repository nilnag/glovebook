from collections.abc import Iterator
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parent.parent
SOURCES_DIR = ROOT / "Sources"
GLOVEBOOK_CORE_DIR = SOURCES_DIR / "GlovebookCore"
GLOVEBOOK_APP_DIR = SOURCES_DIR / "GlovebookApp"
PACKAGE_SWIFT = ROOT / "Package.swift"
PRIVACY_MANIFEST = ROOT / "PrivacyInfo.xcprivacy"

INFO_PLISTS = (ROOT / "iOS-Info.plist", ROOT / "macOS-Info.plist")

_IMPORT_KIND = r"(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?"

FORBIDDEN_SWIFT_PATTERNS = (
    (r"\bvalue\s*\(\s*forKey", "value(forKey"),
    (r"@\s*unchecked\s+(?:Swift\s*\.\s*)?Sendable\b", "@unchecked Sendable"),
    (r"\bnonisolated\s*\(\s*unsafe\s*\)", "nonisolated(unsafe)"),
    (r"\bSubscriptionStoreView\b", "SubscriptionStoreView"),
    (r"\bStoreView\b", "StoreView"),
    (r"\bPurchaseResult\b", "PurchaseResult"),
    (r"\bProduct\s*\.\s*products\b", "Product.products"),
    (r"\bTransaction\s*\.\s*currentEntitlements\b", "Transaction.currentEntitlements"),
    (r"\bSKStoreReviewController\b", "SKStoreReviewController"),
    (r"\bProductView\b", "ProductView"),
    (r"\bProduct\s*\.\s*SubscriptionInfo\b", "Product.SubscriptionInfo"),
    (r"\bAppStore\s*\.\s*showManageSubscriptions\b", "AppStore.showManageSubscriptions"),
    (r"\bAppStore\s*\.\s*sync\b", "AppStore.sync"),
    (r"\bAppTransaction\s*\.\s*refresh\b", "AppTransaction.refresh"),
    (r"\bSKPayment\w*", "SKPayment"),
    (r"\bSKProductsRequest\b", "SKProductsRequest"),
    (r"\.\s*manageSubscriptionsSheet\s*\(", ".manageSubscriptionsSheet("),
    (r"\.\s*offerCodeRedemption\s*\(", ".offerCodeRedemption("),
    (r"\.\s*subscriptionStatusTask\s*\(", ".subscriptionStatusTask("),
    (r"\.\s*currentEntitlementTask\s*\(", ".currentEntitlementTask("),
    (r"\.\s*storeButton\s*\(", ".storeButton("),
    (r"\.\s*subscriptionStoreControlStyle\s*\(", ".subscriptionStoreControlStyle("),
    # A re-export would let other files use StoreKit without importing it, which skips the checks below.
    (
        r"@\s*_exported\s+(?:(?:@\s*\w+|public|package|internal|fileprivate|private)\s+)*"
        rf"import\s+{_IMPORT_KIND}`?StoreKit\b",
        "@_exported import StoreKit",
    ),
    # Glovebook has no networking.
    (r"\bURLSession\b", "URLSession"),
    (r"\bURLRequest\b", "URLRequest"),
)
UNIQUE_LABEL = "@Attribute(.unique)"
AUTOMATIC_SYNC_LABEL = "cloudKitDatabase: .automatic"
IMPLICIT_SYNC_LABEL = "ModelConfiguration without cloudKitDatabase"

ATTRIBUTE_CALL = r"@\s*(?:SwiftData\s*\.\s*)?Attribute\s*\("
MODEL_CONFIGURATION_CALL = r"\b(?:SwiftData\s*\.\s*)?ModelConfiguration\s*(?:\.\s*init\s*)?\("

# Checked only in files that import StoreKit, because SwiftUI has its own Transaction type.
ADDITIONAL_IAP_PATTERNS = (
    (r"\bTransaction\s*\.\s*updates\b", "Transaction.updates"),
    (r"\bTransaction\s*\.\s*(?:all|latest|unfinished)\b", "Transaction history"),
    (r"\.\s*purchase\s*\(", ".purchase("),
)

STOREKIT_IMPORT_PATTERN = re.compile(
    rf"(?<![.`\w])import\s+{_IMPORT_KIND}`?StoreKit\b"
)
ALLOWED_STOREKIT_PATTERN = re.compile(
    r"\bAppStore\s*\.\s*requestReview\s*\(\s*in\s*:|\bAppTransaction\s*\.\s*shared\b"
)
SWIFT_IMPORT_PATTERN = re.compile(
    rf"(?<![.`\w])import\s+{_IMPORT_KIND}"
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
    "NSPrivacyAccessedAPICategoryUserDefaults": ("CA92.1",),
    # C617.1 covers receipts in the app's container. 3B52.1 covers backups the user picks outside it.
    "NSPrivacyAccessedAPICategoryFileTimestamp": ("C617.1", "3B52.1"),
}


def _api_reasons_match(entries: list[dict]) -> bool:
    """Exact match: a missing, extra, or repeated category or reason fails."""
    declared = [(e.get("NSPrivacyAccessedAPIType"), sorted(e.get("NSPrivacyAccessedAPITypeReasons", []))) for e in entries]
    expected = [(category, sorted(reasons)) for category, reasons in REQUIRED_API_REASONS.items()]
    return sorted(declared, key=str) == sorted(expected, key=str)


# Keywords that can come right before an expression, and so before a regex literal.
_EXPRESSION_KEYWORDS = frozenset(
    "as await case catch consume copy defer do else for guard if in is repeat return switch throw try unsafe "
    "where while yield".split()
)


def _bare_regex_may_start(out: list[str], boundary: tuple[int, bool]) -> bool:
    """Say whether a `/` after the stripped code in `out` can start a regex instead of dividing.

    `boundary` is the length of `out` after the last literal or interpolation start, and whether that
    was a literal. A regex may follow anything on a new line, as in the Swift lexer.
    """
    start, after_literal = boundary
    k = len(out) - 1
    while k >= start and out[k].isspace():
        if out[k] in "\r\n":
            return True
        k -= 1
    end = k
    while k >= start and out[k] in "?!":
        k -= 1
    if k < start:
        return not after_literal
    if end != k and out[k].isspace():
        return True  # A ternary `?` or a prefix `!`.
    if out[k] in ")]}`":
        return False
    word = ""
    while k >= start and (out[k].isalnum() or out[k] in "_$"):
        word = out[k] + word
        k -= 1
    return not word or (word in _EXPRESSION_KEYWORDS and not (k >= start and out[k] == "."))


def _regex_end(source: str, start: int, hashes: int) -> int | None:
    """Return the index after a regex literal whose body begins at `start`, or None if it is not one."""
    n = len(source)
    close = "/" + "#" * hashes
    line_end = next((k for k in range(start, n) if source[k] in "\r\n"), n)
    # Only `#/` with nothing else on its line may span lines.
    limit = n if hashes and not source[start:line_end].strip() else line_end
    if not hashes and (start >= limit or source[start] in " \t"):
        return None
    class_depth = 0
    depth = 0
    in_comment = False
    i = start
    while i < limit:
        ch = source[i]
        if ch == "\\":
            i += 2
            continue
        if source.startswith(close, i):
            # Swift allows a space before a bare `/` only right after a backslash, even in `\\ /`.
            escaped_space = source[i - 1] == " " and i - 2 >= start and source[i - 2] == "\\"
            if not hashes and source[i - 1] in " \t" and not escaped_space:
                return None
            return i + len(close)
        # Swift gives `\Q...\E` no special treatment here. Skipping it would hide code between two uses of
        # `f(/, \Q.a)`, where `/` is an operator and `\Q.a` is a key path.
        if not hashes:
            if in_comment:
                in_comment = ch != ")"
            elif ch == "[":
                class_depth += 1
            elif class_depth:
                class_depth -= ch == "]"
            elif source.startswith("(?#", i):
                in_comment = True
            elif ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                # Swift reads `f(/) + g(/)` as operators, but a `/` before one of these can only start a regex.
                if depth < 0 and source[start] not in "];:}":
                    return None
        i += 1
    return None


def _strip_swift_comments_and_strings(source: str, regexes: list[str] | None = None) -> str:
    """Strip Swift // line comments, nested /* */ block comments, string literals, and regex literals.

    Comments and literal text are replaced with whitespace (preserving newlines).
    Code inside string interpolations (\\(...) and \\#(...)) is preserved for scanning.
    Each regex literal is added to `regexes`, so tests can compare them with the Swift compiler's own list.
    """
    regexes = [] if regexes is None else regexes
    out: list[str] = []
    stack: list[tuple[str, int, bool]] = [("code", 0, False)]
    boundary = (0, False)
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
            if ch == "/" and _bare_regex_may_start(out, boundary):
                end = _regex_end(source, i + 1, 0)
                if end is not None:
                    regexes.append(source[i:end])
                    out.append(" ")
                    boundary = (len(out), True)
                    i = end
                    continue

            if ch == "#" or ch == '"':
                hashes = 0
                j = i
                while j < n and source[j] == "#":
                    hashes += 1
                    j += 1
                if j < n and source[j] == "/":
                    end = _regex_end(source, j + 1, hashes)
                    if end is not None:
                        regexes.append(source[i:end])
                        out.extend(c if c == "\n" else " " for c in source[i:end])
                        boundary = (len(out), True)
                        i = end
                        continue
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
                boundary = (len(out), True)
                i += len(close_delim)
                continue

            if source.startswith(escape_prefix, i):
                after_escape = i + len(escape_prefix)
                if after_escape < n and source[after_escape] == "(":
                    stack.append(("code", 0, True))
                    out.append(" ")
                    boundary = (len(out), False)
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


def _iter_balanced_paren_calls(code: str, pattern: str) -> Iterator[str]:
    """Yield the argument text of each call whose opening parenthesis ends a match of `pattern`."""
    for match in re.finditer(pattern, code):
        depth = 1
        end = match.end()
        while end < len(code) and depth > 0:
            depth += {"(": 1, ")": -1}.get(code[end], 0)
            end += 1
        yield code[match.end():end - 1] if depth == 0 else code[match.end():]


def _split_top_level_arguments(text: str) -> list[str]:
    arguments = [""]
    depth = 0
    for ch in text:
        depth += (ch in "([{") - (ch in ")]}")
        if ch == "," and depth == 0:
            arguments.append("")
        else:
            arguments[-1] += ch
    return arguments


def _scan_swiftdata_calls(code: str) -> list[str]:
    labels: list[str] = []
    # CloudKit cannot sync unique constraints.
    if any(re.search(r"\.\s*`?unique\b", args) for args in _iter_balanced_paren_calls(code, ATTRIBUTE_CALL)):
        labels.append(UNIQUE_LABEL)

    # Sync is opt-in, so the database must be .none or .private(...). Leaving it out means .automatic.
    def databases(args: str) -> list[str]:
        return [a for a in _split_top_level_arguments(args) if re.match(r"\s*`?cloudKitDatabase`?\s*:", a)]

    # Every call is checked for .automatic, so `.init(...)` and wrapper functions are covered too.
    if any(
        re.search(r"\.\s*`?automatic\b", database)
        for args in _iter_balanced_paren_calls(code, r"\(")
        for database in databases(args)
    ):
        labels.append(AUTOMATIC_SYNC_LABEL)
    if any(not databases(args) for args in _iter_balanced_paren_calls(code, MODEL_CONFIGURATION_CALL)):
        labels.append(IMPLICIT_SYNC_LABEL)
    return labels


def _forbidden_plist_keys(value: object) -> list[str]:
    """Find location and tracking permission keys at any depth."""
    if isinstance(value, dict):
        found = [k for k in value if k.startswith("NSLocation") or k == "NSUserTrackingUsageDescription"]
        return found + [k for child in value.values() for k in _forbidden_plist_keys(child)]
    if isinstance(value, list):
        return [k for child in value for k in _forbidden_plist_keys(child)]
    return []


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
    return [
        f"Package.swift: external .{name}(...) dependency is forbidden"
        for name in ("package", "binaryTarget")
        if re.search(rf"\.\s*{name}\s*\(", code)
    ]


def _scan_swift_source(path_label: str, source: str) -> list[str]:
    code = _strip_swift_comments_and_strings(source)
    violations = [
        f"{path_label}: forbidden token '{label}'"
        for pattern, label in FORBIDDEN_SWIFT_PATTERNS
        if re.search(pattern, code)
    ]
    violations.extend(f"{path_label}: forbidden token '{label}'" for label in _scan_swiftdata_calls(code))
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


def _swift_parse(*args: str, source: str | None = None) -> tuple[list[str], set[str]]:
    """Return the imports and regex literals that Swift 6's own parser finds in one file.

    Raises AssertionError if `swiftc` is missing, rejects the code, or prints no syntax tree.
    """
    if shutil.which("swiftc") is None:
        raise AssertionError("swiftc is required to check the scanner against the Swift 6 parser")
    result = subprocess.run(
        ["swiftc", "-swift-version", "6", "-dump-parse", *args],
        input=source, capture_output=True, encoding="utf-8", timeout=120,
    )
    # The tree goes to stdout or stderr, depending on the toolchain and the number of files.
    tree = f"{result.stdout}\n{result.stderr}"
    if result.returncode != 0 or "(source_file " not in tree:
        raise AssertionError(f"swiftc could not parse {args} {source!r}:\n{result.stderr[-2000:]}")
    imports = re.findall(r'\(import_decl [^\n]*?module="([^"]*)"', tree)
    if len(imports) != tree.count("(import_decl "):
        raise AssertionError("Unknown import_decl format in the swiftc output")
    texts = re.findall(r'regex_literal_expr [^\n]*?text="((?:[^"\\]|\\.)*)"', tree)
    return imports, {re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m[1], m[1]), text) for text in texts}


class HygieneTests(unittest.TestCase):
    # Valid Swift 6 regex literals. Each holds a quote or comment marker that could swallow the code after it.
    REGEX_PROBES = (
        '#/"""/#', '/"""/', "#/ /* /#", "#/ // /#", "#/https:///#", '/[\\/]"""/', '##/"/#"""/##', '#/a\\/#"""/#',
        '#/\n  """ /*\n/#', '/\\/"""/', '/("""|a)/', '/"""\\ /', '/[)]"""/', '/"""\\\\ /', '/[[:alpha:])]"""/',
        '/[[a])]"""/', '/(?#[)"""/', '/\\Q[\\E"""/', '/[a\\]]"""/', '/]\\Q)"""/',
    )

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
            'targets: [.binaryTarget(name: "SDK", path: "SDK.xcframework")]',
            'targets: [Target\n  .binaryTarget(\n    name: "SDK", url: "https://example.com/sdk.zip", checksum: "0")]',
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
            "@SwiftData.Attribute(.unique) var id: UUID",
            "@Attribute(.transformable(by: Foo(bar: 1)), .unique) var id: UUID",
            "@Attribute(.transformable(by: A(b: C(d: E()))), .unique) var id: UUID",
            "final class Foo: @unchecked Swift.Sendable {}",
            "final class Foo: @unchecked Swift\n  . Sendable {}",
            "ModelConfiguration(cloudKitDatabase: .automatic)",
            'ModelConfiguration("Glovebook")',
            "ModelConfiguration()",
            "SwiftData.ModelConfiguration.init(isStoredInMemoryOnly: f(cloudKitDatabase: .none))",
            "ModelConfiguration(cloudKitDatabase: mode == .on ? .private(id(a(b))) : .automatic)",
            "ModelConfiguration(schema: Schema([A.self, B.self]), cloudKitDatabase: (((.automatic))))",
            "let c: ModelConfiguration = .init(cloudKitDatabase: .automatic)",
            "@_exported import StoreKit",
            "@_exported\n  import struct `StoreKit`.Product",
            "@_exported @preconcurrency public import StoreKit",
            "let session = URLSession.shared",
            'let request = URLRequest(url: url)',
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
            "ModelConfiguration(schema: Schema([A.self, B.self]), cloudKitDatabase: on ? .private(id(a(b))) : .none)\n",
            "@Attribute(.transformable(by: Foo(bar: 1))) var x: Foo\nlet y = names.unique\n",
            "@_exported import Foundation\nimport SwiftUI\n",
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
            "ModelConfiguration without cloudKitDatabase": 'let c = ModelConfiguration("Glovebook")',
            "ProductView": 'let v = ProductView(id: "x")',
            "Product.SubscriptionInfo": "var info: Product.SubscriptionInfo? = nil",
            "AppStore.showManageSubscriptions": "try await AppStore.showManageSubscriptions(in: scene)",
            "AppStore.sync": "try await AppStore.sync()",
            "AppTransaction.refresh": "_ = try await AppTransaction.refresh()",
            "SKPayment": "SKPaymentQueue.default().restoreCompletedTransactions()",
            "SKProductsRequest": "let req = SKProductsRequest(productIdentifiers: [])",
            ".manageSubscriptionsSheet(": "view.manageSubscriptionsSheet(isPresented: $on)",
            ".offerCodeRedemption(": "view.offerCodeRedemption(isPresented: $on)",
            ".subscriptionStatusTask(": 'view.subscriptionStatusTask(for: "g") { _ in }',
            ".currentEntitlementTask(": 'view.currentEntitlementTask(for: "p") { _ in }',
            ".storeButton(": "view.storeButton(.visible, for: .restorePurchases)",
            ".subscriptionStoreControlStyle(": "view.subscriptionStoreControlStyle(.buttons)",
            "@_exported import StoreKit": "@_exported import StoreKit",
            "URLSession": "let s = URLSession.shared",
            "URLRequest": "let r = URLRequest(url: url)",
        }
        self.assertEqual(
            set(forbidden_swift_probes),
            {lbl for _, lbl in FORBIDDEN_SWIFT_PATTERNS} | {UNIQUE_LABEL, AUTOMATIC_SYNC_LABEL, IMPLICIT_SYNC_LABEL},
        )
        for label, snippet in forbidden_swift_probes.items():
            hits = _scan_swift_source("SingleForbidden.swift", snippet)
            self.assertTrue(
                any(label in h for h in hits),
                f"Expected violation naming '{label}' for {snippet!r}, got {hits}",
            )

        iap_probes = {
            "Transaction.updates": "for await u in Transaction.updates { _ = u }",
            "Transaction history": "for await t in Transaction.all { _ = t }",
            ".purchase(": "let _ = try await item.purchase()",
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

    def test_regex_literals_cannot_hide_code(self) -> None:
        for literal in self.REGEX_PROBES:
            for prefix in (
                "let r = ", "let r = try? ", "let r = on ? x : ", "return ", "f(", "f(a, ", "{ x in ", "a.b()\n",
                "a = !", "let s = \"\"; let r = ", "let r = on ? ",
            ):
                for separator in ("\n", "; "):
                    sample = f"{prefix}{literal}{separator}import CoreLocation\nnonisolated(unsafe) var x = 1\n"
                    self.assertTrue(_scan_swift_source("Regex.swift", sample), f"Hidden by: {sample!r}")
                    self.assertTrue(_scan_app_imports("Regex.swift", sample), f"Hidden by: {sample!r}")
                    self.assertEqual(_strip_swift_comments_and_strings(sample).count("\n"), sample.count("\n"))
        safe = 'let r = /value(forKey: "x")/\nlet s = #/URLSession/#\nlet t = #/\nURLRequest\n/#\n'
        self.assertEqual(_scan_swift_source("Safe.swift", safe), [])

    def test_scanner_agrees_with_the_swift_6_parser_on_probes(self) -> None:
        code = "import CoreLocation\nnonisolated(unsafe) var x = 1\n"
        samples = [(f"let r = {literal}\n{code}", {literal}) for literal in self.REGEX_PROBES]
        samples += [
            ("f(/x\\\\ /)\n" + code, {"/x\\\\ /"}),
            ("f(/, \\Q.a); nonisolated(unsafe) var y = 1; f(/, \\Q.a)\n" + code, set()),
            ("f(/) + g(/)\n" + code, set()),
        ]
        for sample, expected in samples:
            with self.subTest(sample=sample):
                found: list[str] = []
                stripped = _strip_swift_comments_and_strings(sample, found)
                self.assertEqual(_swift_parse("-", source=sample), (["CoreLocation"], expected))
                self.assertEqual(set(found), expected)
                self.assertEqual(stripped.count("nonisolated(unsafe)"), sample.count("nonisolated(unsafe)"))
                self.assertTrue(_scan_app_imports("Probe.swift", sample))

    def test_sources_match_the_swift_6_parser(self) -> None:
        paths = sorted(SOURCES_DIR.rglob("*.swift"))
        self.assertTrue(any(GLOVEBOOK_CORE_DIR in path.parents for path in paths), "Expected GlovebookCore sources")
        self.assertTrue(any(GLOVEBOOK_CORE_DIR not in path.parents for path in paths), "Expected app sources")
        for path in paths:
            with self.subTest(path=path.relative_to(ROOT).as_posix()):
                imports, regexes = _swift_parse(str(path))
                allowed = ALLOWED_CORE_IMPORTS if GLOVEBOOK_CORE_DIR in path.parents else ALLOWED_APP_IMPORTS
                self.assertEqual(set(imports) - allowed, set(), "Import not allowed")
                source = path.read_text(encoding="utf-8")
                found: list[str] = []
                _strip_swift_comments_and_strings(source, found)
                self.assertEqual(regexes - set(found), set(), "The scanner missed a regex literal")
                # Swift leaves inactive `#if` branches out of its tree, so extra matches are normal there.
                if "#if" not in source:
                    self.assertEqual(set(found) - regexes, set(), "The scanner took code for a regex literal")

    def test_division_and_operators_are_not_regex_literals(self) -> None:
        for sample in (
            "a / b / c", "a/b/c", "(a)/b/c", "a[0]/b/c", "4/b/c", "a!/b/c", "self/b/c", "x.in/b/c", "`in`/b/c",
            "a /b/c", "f(/, /)", "f(/) + g(/)", "x /= b; y /= c", "a /* c */ / b / c", "f(/x /)",
            "f(/, \\Q.a); g(/, \\Q.a)", "let q = a /\n  b / c",
        ):
            stripped = _strip_swift_comments_and_strings(sample)
            self.assertEqual(stripped.replace(" ", ""), sample.replace("/* c */", "").replace(" ", ""))
        for sample in (
            '"s"/asset.value(forKey: "k")/c', '"\\(a/asset.value(forKey: "k")/c)"', "#/a/#/URLSession.shared/c",
        ):
            self.assertTrue(_scan_swift_source("Division.swift", sample), f"Hidden by: {sample!r}")
        self.assertNotIn("re", _strip_swift_comments_and_strings('"\\(a) \\(/re/)"'))

    def test_info_plists_request_no_location_or_tracking(self) -> None:
        for path in INFO_PLISTS:
            with path.open("rb") as fh:
                self.assertEqual(_forbidden_plist_keys(plistlib.load(fh)), [], path.name)
        for key in ("NSLocationWhenInUseUsageDescription", "NSLocationTemporaryUsageDescriptionDictionary",
                    "NSUserTrackingUsageDescription"):
            self.assertEqual(_forbidden_plist_keys({"a": [{key: "why"}]}), [key])

    def test_privacy_manifest_matches_data_not_collected_and_required_reasons(self) -> None:
        self.assertTrue(PRIVACY_MANIFEST.is_file(), "Missing PrivacyInfo.xcprivacy")
        with PRIVACY_MANIFEST.open("rb") as fh:
            manifest = plistlib.load(fh)

        self.assertIs(manifest.get("NSPrivacyTracking"), False)
        self.assertEqual(manifest.get("NSPrivacyTrackingDomains"), [])
        self.assertEqual(manifest.get("NSPrivacyCollectedDataTypes"), [])

        api_entries = manifest.get("NSPrivacyAccessedAPITypes")
        self.assertIsInstance(api_entries, list)
        self.assertTrue(_api_reasons_match(api_entries), api_entries)

        defaults, files = ("NSPrivacyAccessedAPICategory" + name for name in ("UserDefaults", "FileTimestamp"))
        for bad in (
            [(defaults, ["CA92.1"]), (files, ["C617.1"])],
            [(defaults, ["CA92.1"]), (files, ["3B52.1"])],
            [(defaults, ["CA92.1"]), (files, ["C617.1", "3B52.1", "DDA9.1"])],
            [(defaults, ["CA92.1"]), (files, ["C617.1", "3B52.1", "3B52.1"])],
            [(defaults, ["CA92.1", "3B52.1"]), (files, ["C617.1"])],
            [(defaults, ["CA92.1"]), (files, ["C617.1", "3B52.1"]), (files, ["C617.1", "3B52.1"])],
            [(files, ["C617.1", "3B52.1"])],
        ):
            probe = [{"NSPrivacyAccessedAPIType": c, "NSPrivacyAccessedAPITypeReasons": r} for c, r in bad]
            self.assertFalse(_api_reasons_match(probe), bad)


if __name__ == "__main__":
    unittest.main()
