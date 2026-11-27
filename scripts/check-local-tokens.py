#!/usr/bin/env python3
"""Учёт локальных стилей: новая строка/значение требует явного пересмотра исключений."""
import argparse
import hashlib
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--update', action='store_true', help='Обновить реестр после ручной проверки')
a = p.parse_args()
pattern = re.compile(r'BoxTokens\.|ConsoleStyle\.|SettingsStyle\.|Color\b|NSColor\b|Font\b|NSFont\b|\.font\(|\.padding\(|spacing:|\.frame\(|cornerRadius:|\.opacity\(|\.shadow\(|shadowOpacity|shadowRadius|lineWidth:|\.kerning\(|\.tracking\(|\.lineSpacing\(|0x[\da-fA-F]{6}|static let (?:inset|cardHeader|gauge\w+) =')
manifest = json.loads((ROOT / 'tokens/box-source.json').read_text())
generated = ROOT / 'Sources/AgentPulse/BoxTokens.generated.swift'
if hashlib.sha256(generated.read_bytes()).hexdigest() != manifest['swiftSha256']:
    p.exit(1, 'Изменён сгенерированный Swift: выполните sync-box-tokens.py\n')
entries = []
for folder in ['Sources/AgentPulse', 'Sources/AgentPulseCore']:
    for path in sorted((ROOT / folder).rglob('*.swift')):
        if path.name in ['BoxTokens.generated.swift', 'SolarIcons.swift']:
            continue
        for line in path.read_text().splitlines():
            code = line.strip()
            if code.startswith('//') or not pattern.search(code):
                continue
            if folder.endswith('Core') and not re.search(r'0x[\da-fA-F]{6}', code):
                continue
            # Реестр содержит и aliases: изменения ссылки также должны быть замечены.
            entries.append({'file': str(path.relative_to(ROOT)), 'code': code})
file = ROOT / 'tokens/local-styles.json'
content = json.dumps(entries, ensure_ascii=False, indent=2) + '\n'
if a.update:
    file.write_text(content)
elif not file.exists() or file.read_text() != content:
    p.exit(1, 'Изменились стили: сверить с docs/DESIGN_TOKENS.md, затем --update\n')
print(f'Реестр стилей: {len(entries)} строк')
