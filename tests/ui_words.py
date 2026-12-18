"""Keeps Switchboard's controls short: a button, toggle or menu row says what it
does in four words or fewer, and a tooltip adds one short line of eight words or
fewer. A tip in the panel's foot says ONE thing: five words or fewer and no comma,
with + or "Key: value" where a list or a pair is the fact. Reads Sources/, so a wordy control fails here before anyone sees it.
Prints each offender as file:line and exits 1 when there are any.

    python3 tests/ui_words.py [Sources dir]
"""
import pathlib
import re
import sys

MAX_LABEL, MAX_TIP, MAX_FOOT = 4, 8, 5
LABEL = re.compile(r'\b(?:Button|Toggle|Label|Menu|Link)\(\s*"')
TIP = re.compile(r'(?:\.help\(|\bhelp:)\s*"')
FOOT = re.compile(r'\.footerTip\([^"]*"')
FACTS = re.compile(r'static let facts\b')
FACT = re.compile(r'^\s*"[^"]*":\s*"')


def literal(line: str, start: int) -> str:
    """The Swift string literal opening at `start`, with each \\( ... ) interpolation
    replaced by one placeholder word, since it shows as one value on screen."""
    out, i, depth = [], start, 0
    while i < len(line):
        c = line[i]
        if depth:
            if c == '(':
                depth += 1
            elif c == ')':
                depth -= 1
                if not depth:
                    out.append('X')
            elif c == '"':
                # a string inside an interpolation: skip to its end
                j = line.index('"', i + 1) if '"' in line[i + 1:] else len(line)
                i = j
        elif c == '\\' and i + 1 < len(line) and line[i + 1] == '(':
            depth, i = 1, i + 1
        elif c == '\\':
            i += 1
        elif c == '"':
            break
        else:
            out.append(c)
        i += 1
    return ''.join(out)


def words(s: str) -> int:
    return len(s.split())


def scan(root: pathlib.Path) -> list[str]:
    bad = []
    for f in sorted(root.glob('*.swift')):
        facts = False
        for n, line in enumerate(f.read_text().splitlines(), 1):
            # a table named `facts` holds one footer tip per row
            facts = bool(FACTS.search(line)) or (facts and line.strip() != ']')
            for m in [*FOOT.finditer(line), *(FACT.finditer(line) if facts else ())]:
                # every string in the call, since a tip may pick one of two
                for start in [m.end(), *(m.end() + k.end() for k in re.finditer(r'[?:]\s*"', line[m.end():]) if not facts)]:
                    text = literal(line, start)
                    if words(text) > MAX_FOOT or ',' in text:
                        bad.append(f'{f.name}:{n} footer tip says more than one thing: {text}')
            for rx, cap, kind in ((LABEL, MAX_LABEL, 'label'), (TIP, MAX_TIP, 'tooltip')):
                for m in rx.finditer(line):
                    text = literal(line, m.end())
                    if words(text) > cap:
                        bad.append(f'{f.name}:{n} {kind} of {words(text)} words: {text}')
    return bad


def device_controls(root: pathlib.Path) -> list[str]:
    """Keep both Undo buttons and the actions behind the three pictures."""
    bad = []
    access = (root / "AccessTab.swift").read_text()
    remote = (root / "App.swift").read_text().split("private func hostMenu(", 1)[-1].split("func panelTailscaleGroups(", 1)[0]
    lights = (root / "Lights.swift").read_text()
    for source, names in [
        (access, ["Read again", "Everything", "Nothing", "Take out", "Let in", "Undo"]),
        (remote, ["Fix", "Screenshot", "Shell", "More", "Teardown", "Forget", "Invite"]),
    ]:
        for name in names:
            count = 2 if name in ("Take out", "Undo") else 1
            if source.count(f'RowButton(label: "{name}"') < count:
                bad.append(f'Missing device action ({count} expected) {name}')
    if 'RowButton(label: on ? "Close" : "Open"' not in access:
        bad.append('Missing per-app Open or Close')
    for title in ["chat with csync-assist", "info", "logs", "recipes", "run a command",
                  "send a file", "fetch a file", "show a message on it", "open an app on it"]:
        if f'("Copy: {title}",' not in remote:
            bad.append(f'Missing Remote copy action {title}')
    for title in ["Keep connected across reboots", "Stop keeping connected"]:
        if f'("{title}",' not in remote:
            bad.append(f'Missing Remote action {title}')
    for control in ['"All off"', '"All on"', 'lights.setAll(on: on)', '{ lights.discover() }',
                    'Button { showColour.toggle()', 'Button("Rename")', 'Button("White")',
                    'Button(s.1)', 'Button(s.0 +', 'Button { lights.set(bulb, ["rgb=',
                    'Toggle("", isOn:', 'BulbLevel(bulb:', 'ReorderStack(items: lights.bulbs',
                    'Slider(value: $hue', 'Slider(value: Binding(get: { editing ? warm',
                    'retry: { lights.retry(bulb)', 'dismiss: { lights.failures', 'retry: lights.error']:
        if control not in lights:
            bad.append(f'Missing Lights control {control}')
    return bad


if __name__ == '__main__':
    if sys.argv[1:] == ['--device-controls']:
        found = device_controls(pathlib.Path(__file__).resolve().parent.parent / 'Sources')
        print('\n'.join(found) if found else 'Tailscale, Remote and Lights controls present')
        sys.exit(1 if found else 0)
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parent.parent / 'Sources')
    found = scan(root)
    print('\n'.join(found) if found else 'every control is short')
    sys.exit(1 if found else 0)
