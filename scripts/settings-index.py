#!/usr/bin/env python3
"""Settings search's index (Discussion #1089): every row, section, switch and button the Settings panes name,
with the tab it is on, read from the panes' Swift and written to CraCore's SettingsIndex+Entries.swift.

    scripts/settings-index.py           write the index
    scripts/settings-index.py --check   fail if the index is out of date (scripts/test.sh runs this)

A row's title and detail are the string literals a SettingsKit row is made with; `\\(…)` in them becomes "…".
Buttons, switches and pickers outside the kit rows count by their label, under the section they are in.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Packages/CraCore/Sources/CraCore/SettingsIndex+Entries.swift")

# The files each tab's rows are written in, in SettingsTab's order, and for a tab with pages each page's
# (SettingsPage's order, as "tab/page").
FILES = [
    ("sync", ["Sources/Cra/UI/Settings/MemberCardView.swift", "Sources/Cra/UI/Settings/SyncSection.swift"]),
    ("general", ["Sources/Cra/UI/Settings/GeneralPage.swift"]),
    ("profiles", ["Sources/Cra/UI/Settings/ProfilesPane.swift", "Sources/Cra/UI/Settings/CustomSearchEngineRows.swift"]),
    ("design/addressBar", [("Sources/Cra/UI/Settings/DesignPages.swift", "", "struct DesignAddressBarPage")]),
    ("design/sidebar", [("Sources/Cra/UI/Settings/DesignPages.swift", "", "struct DesignSidebarPage")]),
    ("design/pages", [("Sources/Cra/UI/Settings/DesignPages.swift", "", "struct DesignPagesPage")]),
    ("design/appIcon", ["Sources/Cra/UI/Settings/AppIconPicker.swift"]),
    ("design/commandBar", [("Sources/Cra/UI/Settings/DesignPages.swift", "", "struct DesignCommandBarPage")]),
    ("tabs/previews", [("Sources/Cra/UI/Settings/TabsLinksPages.swift", "", "struct PreviewsPage")]),
    ("tabs/behavior", [("Sources/Cra/UI/Settings/TabsLinksPages.swift", "", "struct BehaviorPage"),
                       "Sources/Cra/UI/Settings/AirTrafficControlView.swift"]),
    ("tabs/newTabs", [("Sources/Cra/UI/Settings/TabsLinksPages.swift", "", "struct NewTabsPage")]),
    ("tabs/views", ["Sources/Cra/UI/Settings/LinksPane.swift"]),
    ("tabs/containers", ["Sources/Cra/UI/Settings/ContainersPage.swift"]),
    ("ai/max", ["Sources/Cra/UI/Settings/MaxPane.swift"]),
    ("ai/agents", ["Sources/Cra/UI/Settings/AgentsPane.swift", ("Sources/Cra/UI/Settings/AnsweredAgentRow.swift", "Agents that asked"), ("Sources/Cra/UI/Settings/MCPAgentTiles.swift", "Connect an agent"), ("Sources/Cra/UI/Settings/CommandLineRow.swift", "Command line")]),
    ("shortcuts", ["Sources/Cra/UI/Settings/ShortcutsPane.swift"]),
    ("system/about", [("Sources/Cra/UI/Settings/SystemPages.swift", "", "struct SystemAboutPage")]),
    ("system/environment", [("Sources/Cra/UI/Settings/SystemPages.swift", "", "struct SystemEnvironmentPage"), "Sources/Cra/UI/Settings/KeepActiveSitesView.swift"]),
    ("system/reports", ["Sources/Cra/Perf/PerformancePane.swift"]),
    ("privacy", [("Sources/Cra/UI/Settings/PrivacyPane.swift", "", "struct PrivacyPane"),
                 ("Sources/Cra/UI/Settings/PrivacyPane.swift", "Connection security", "private struct SecureDNSRows"),
                 ("Sources/Cra/UI/Settings/DNSProviderMenu.swift", "Connection security"),
                 "Sources/Cra/UI/Settings/BlockListsSheet.swift", "Sources/Cra/UI/Settings/FilterListGroupCard.swift"]),
    ("extensions", ["Sources/Cra/UI/Settings/ExtensionsPane.swift", "Sources/Cra/UI/Settings/PluginsPane.swift"]),
]

# The files that are a sheet over their page, by the SettingsSheet that a picked row opens.
SHEETS = {"Sources/Cra/UI/Settings/BlockListsSheet.swift": "blockLists"}

LIT = r'"((?:[^"\\\n]|\\.)*)"'
# A literal may be wrapped for translation (L10n.tr("…") or L10n.key("…"), Discussion #240): the index keeps the English.
TR = r"(?:L10n\.(?:tr|key)\(\s*)?"
# Rows that carry a title (and often a detail) and mark themselves for a search (SettingsSearchTarget).
ROW = re.compile(r"\bSettings(?:SwitchRow|ToggleRow|PlainRow|FeatureRow|SwitchLine|TileRow)\(\s*" + TR + LIT)
HEADER = re.compile(r"\bSettingsHeader\(\s*" + TR + LIT)
# A row with no title of its own to read (a line in a card) names itself for search: .settingsSearchTarget("…").
TARGET = re.compile(r"\.settingsSearchTarget\(\s*" + TR + LIT)
LABEL = re.compile(r"\b(?:Button|Toggle|Picker|SettingsMenu)\(\s*" + TR + LIT)
DETAIL = re.compile(r"\bdetail:\s*(?:Text\(\s*)?" + TR + r"(" + LIT + r"(?:\s*\+\s*" + LIT + r")*)")
DETAIL_START = re.compile(r"\bdetail:\s*(?:Text\(\s*)?" + TR + r'(?=")')
# Labels too plain to find anything by.
PLAIN = {"done", "remove", "remove…", "forget", "cancel", "ok", "add", "edit", "clear", "close", "delete", "reset", "save"}
# Words a row is also found by, though Settings doesn't show them (SettingsEntry.keywords), by the row's title.
# "Dia" is on each row that brings Dia's look or behavior, itself or in one of its choices, and on each that works only
# for such a row, so a search for "Dia" lists them all, wherever they sit, and nobody who doesn't search sees anything
# new. A row that only took the name of a setting Dia has, for what every browser does (haptics, ad blocking, usage
# stats), doesn't get it.
KEYWORDS = {
    "New tab opens": "Dia",
    "Tab card on hover": "Dia",
    "Colorful favorite outline": "Dia",
    "Open folders on cards": "Dia",
    "Site icons on folders": "Dia",
    "More folder icons": "Dia",
    "Group links you ⌘-click": "Dia",
    "⌥⇧-click opens tab in group": "Dia",
    "Tidy Group Names": "Dia",
    "Add emoji to new tab groups": "Dia",
    "Add color to new tab groups": "Dia",
    "Glow on the page an agent controls": "Dia",
    "Mark in the sidebar": "Dia",
    "Show the side panel’s name above its page": "Dia",
}


def scan_literal(s: str, i: int) -> int:
    """s[i] is the opening quote of a one-line Swift string literal; return the index after its closing quote, or -1."""
    if i < 0 or i >= len(s) or s[i] != '"' or s.startswith('"""', i):
        return -1
    j, n = i + 1, len(s)
    while j < n:
        c = s[j]
        if c == "\\":
            if j + 1 < n and s[j + 1] == "(":
                depth, k = 1, j + 2
                while k < n and depth:
                    ch = s[k]
                    if ch == '"':
                        e = scan_literal(s, k)
                        if e < 0:
                            return -1
                        k = e
                        continue
                    depth += ch == "("
                    depth -= ch == ")"
                    k += 1
                if depth:
                    return -1
                j = k
                continue
            j += 2
            continue
        if c == '"':
            return j + 1
        if c == "\n":
            return -1
        j += 1
    return -1


def text(literal: str) -> str:
    """Turn a Swift string literal body (without outer quotes) into plain indexed text, replacing balanced `\\(…)`
    interpolations — including nested parentheses and quoted strings — with "…"."""
    out = []
    i, n = 0, len(literal)
    while i < n:
        c = literal[i]
        if c == "\\" and i + 1 < n:
            nxt = literal[i + 1]
            if nxt == "(":
                depth, k = 1, i + 2
                while k < n and depth:
                    ch = literal[k]
                    if ch == '"':
                        e = scan_literal(literal, k)
                        if e < 0:
                            out.append(c)
                            i += 1
                            break
                        k = e
                        continue
                    depth += ch == "("
                    depth -= ch == ")"
                    k += 1
                else:
                    if depth == 0:
                        out.append("…")
                        i = k
                        continue
                    out.append(c)
                    i += 1
                    continue
                continue
            out.append({'\"': '"', 'n': ' ', '\\': '\\'}.get(nxt, c + nxt))
            i += 2
            continue
        out.append(c)
        i += 1
    return re.sub(r"\s+", " ", "".join(out)).strip()


def joined(literals: str) -> str:
    return text("".join(re.findall(LIT, literals)))


def scan_joined_literals(src: str, start: int):
    """Read one or more one-line Swift string literals joined by `+` starting at `src[start] == '"'`, or return None."""
    pieces = []
    pos = start
    while True:
        e = scan_literal(src, pos)
        if e < 0:
            return None
        pieces.append(src[pos + 1:e - 1])
        m = re.match(r'\s*\+\s*(?=")', src[e:])
        if not m:
            break
        pos = e + m.end()
    return text("".join(pieces))


def entries():
    seen = set()
    out = []
    for tab, files in FILES:
        for item in files:
            if isinstance(item, tuple):
                path, section, *only = item
            else:
                path, section, only = item, "", []
            src = open(os.path.join(ROOT, path), encoding="utf-8").read()
            if only:
                # One view of a file with several: from its declaration to the next top-level declaration.
                start = src.index(only[0])
                nxt = re.search(r"\n(?:private |fileprivate )?(?:struct|enum|extension|final class|class) ", src[start + 1:])
                src = src[start:start + 1 + nxt.start()] if nxt else src[start:]
            marks = []
            for kind, pat in (("header", HEADER), ("row", ROW), ("row", TARGET), ("label", LABEL)):
                for m in pat.finditer(src):
                    q = m.start(1) - 1
                    lit_end = scan_literal(src, q)
                    if lit_end < 0:
                        continue
                    marks.append((m.start(), kind, text(src[q + 1:lit_end - 1]), lit_end))
            marks.sort()
            for i, (start, kind, title, end) in enumerate(marks):
                if not title or "…" == title:
                    continue
                if kind == "header":
                    section = title
                    key = (tab, title, "")
                    if key not in seen:
                        seen.add(key)
                        out.append((tab, "", title, "", True, SHEETS.get(path)))
                    continue
                if kind == "label" and title.lower() in PLAIN:
                    continue
                detail = ""
                if kind == "row":
                    stop = marks[i + 1][0] if i + 1 < len(marks) else len(src)
                    d = DETAIL_START.search(src, end, min(stop, end + 1200))
                    if d:
                        parsed = scan_joined_literals(src, d.end())
                        if parsed is not None:
                            detail = parsed
                key = (tab, title, section)
                if key in seen:
                    continue
                seen.add(key)
                # A kit row marks itself; a plain button or switch is found through its section's header.
                out.append((tab, section, title, detail, kind == "row", SHEETS.get(path)))
    return out


def swift(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def render(rows) -> str:
    lines = [
        "// Generated by scripts/settings-index.py from the Settings panes (Discussion #1089). Don't edit by hand:",
        "// change the panes and run the script; scripts/test.sh fails when this is out of date.",
        "",
        "extension SettingsIndex {",
        "    public static let entries: [SettingsEntry] = [",
    ]
    for place, section, title, detail, marked, sheet in rows:
        tab, _, page = place.partition("/")
        where = f"tab: .{tab}, page: .{page}" if page else f"tab: .{tab}"
        keywords = f", keywords: {swift(KEYWORDS[title])}" if title in KEYWORDS else ""
        on = f", sheet: .{sheet}" if sheet else ""
        lines.append(f"        SettingsEntry({where}, section: {swift(section)}, title: {swift(title)}, "
                     f"detail: {swift(detail)}, marked: {'true' if marked else 'false'}{keywords}{on}),")
    lines += ["    ]", "}", ""]
    return "\n".join(lines)


def check_tabs():
    src = open(os.path.join(ROOT, "Packages/CraCore/Sources/CraCore/SettingsTab.swift"), encoding="utf-8").read()
    cases = re.search(r"\bcase (sync[^\n]*)", src).group(1)
    tabs = [c.strip() for c in cases.split(",")]
    page_enum = src[src.index("public enum SettingsPage"):]
    page_enum = page_enum[:page_enum.index("public var id")]
    pages = [c.strip() for line in re.findall(r"^\s*case ([^\n]*)", page_enum, re.M) for c in line.split(",")]
    tab_of = {}
    body = src[src.index("public var tab: SettingsTab {"):]
    for names, tab in re.findall(r"case ([.\w, ]+): return \.(\w+)", body[:body.index("public var title")]):
        for n in names.split(","):
            tab_of[n.strip().lstrip(".")] = tab
    want = []
    for t in tabs:
        mine = [p for p in pages if tab_of.get(p) == t]
        want += [f"{t}/{p}" for p in mine] if mine else [t]
    known = [t for t, _ in FILES]
    if want != known:
        print(f"settings-index: Settings' tabs and pages are {want}, the index knows {known}; add the new one's files to FILES")
        sys.exit(1)


def main():
    check_tabs()
    rows = entries()
    gone = sorted(set(KEYWORDS) - {title for _, _, title, *_ in rows})
    if gone:
        print(f"settings-index: KEYWORDS names rows no pane has: {', '.join(gone)}; use the row's new title, "
              "or take it out")
        sys.exit(1)
    new = render(rows)
    if "--check" in sys.argv:
        old = open(OUT, encoding="utf-8").read() if os.path.exists(OUT) else ""
        if old != new:
            print("settings-index: Packages/CraCore/Sources/CraCore/SettingsIndex+Entries.swift is out of date; "
                  "run scripts/settings-index.py")
            sys.exit(1)
        print(f"settings-index: up to date ({new.count('SettingsEntry(')} entries)")
        return
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(new)
    print(f"settings-index: wrote {new.count('SettingsEntry(')} entries")


if __name__ == "__main__":
    main()
