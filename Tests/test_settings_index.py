#!/usr/bin/env python3
"""Parser tests for scripts/settings-index.py (Discussion #1089)."""
import importlib.util
import os
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("settings_index", os.path.join(ROOT, "scripts", "settings-index.py"))
si = importlib.util.module_from_spec(spec)
spec.loader.exec_module(si)


class SettingsIndexParserTests(unittest.TestCase):
    def test_scan_literal_handles_nested_quotes_and_parentheses(self):
        cases = [
            (
                r'"Click the address to edit it in place. \(KeyBindingRegistry.shared.action("editURL")?.primary?.display ?? "⌘L") still opens the command bar."',
                "Click the address to edit it in place. … still opens the command bar.",
            ),
            (
                r'"Click the toolbar’s address or press \(KeyBindingRegistry.shared.action("editURL")?.primary?.display ?? "⌘L") to edit it in place, with suggestions below."',
                "Click the toolbar’s address or press … to edit it in place, with suggestions below.",
            ),
            (
                r'"A Reader button on article pages. \(KeyBindingRegistry.shared.action("readerMode")?.primary?.display ?? "⌥⌘R") opens Reader either way."',
                "A Reader button on article pages. … opens Reader either way.",
            ),
            (
                r'"Value \(a(b(c("d)e")))) after."',
                "Value … after.",
            ),
            (
                r'"Literal \\(notInterpolated) stays."',
                r"Literal \(notInterpolated) stays.",
            ),
        ]
        for src, expected in cases:
            end = si.scan_literal(src, 0)
            self.assertEqual(end, len(src), src)
            self.assertEqual(si.text(src[1:end - 1]), expected, src)

    def test_scan_literal_rejects_unclosed_or_multiline(self):
        self.assertEqual(si.scan_literal('"unclosed', 0), -1)
        self.assertEqual(si.scan_literal(r'"unbalanced \(foo("x") end"', 0), -1)
        self.assertEqual(si.scan_literal('"line1\nline2"', 0), -1)
        self.assertEqual(si.scan_literal('"""multiline"""', 0), -1)

    def test_scan_joined_literals_with_interpolations(self):
        for src in (
            r'detail: "First \(foo("a")) " + "second \(bar("b")) end."',
            r'detail: L10n.tr("First \(foo("a")) " + "second \(bar("b")) end.")',
        ):
            m = si.DETAIL_START.search(src)
            self.assertIsNotNone(m, src)
            self.assertEqual(si.scan_joined_literals(src, m.end()), "First … second … end.", src)

    def test_generated_entries_contain_no_interpolation_fragments(self):
        rows = si.entries()
        self.assertGreater(len(rows), 100)
        for tab, section, title, detail, marked, sheet in rows:
            for field_name, value in (("section", section), ("title", title), ("detail", detail)):
                self.assertNotIn(r"\(", value, f"{tab} {title!r} {field_name} leaked interpolation: {value!r}")
                self.assertNotIn("KeyBindingRegistry", value, f"{tab} {title!r} {field_name} leaked source: {value!r}")

        by_title = {title: detail for tab, _, title, detail, *_ in rows if tab == "design/addressBar"}
        self.assertEqual(
            by_title["Edit the address in place"],
            "Click the address to edit it in place. … still opens the command bar.",
        )
        self.assertEqual(
            by_title["Show suggestions under the toolbar’s address"],
            "Click the toolbar’s address or press … to edit it in place, with suggestions below.",
        )
        self.assertEqual(
            by_title["Show the Reader button"],
            "A Reader button on article pages. … opens Reader either way.",
        )


if __name__ == "__main__":
    unittest.main()
