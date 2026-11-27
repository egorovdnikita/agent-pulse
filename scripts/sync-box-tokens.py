#!/usr/bin/env python3
"""Read-only импорт точных примитивов Box UI. --check ничего не записывает."""
import argparse
import hashlib
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--source', type=Path, default=ROOT.parent / 'box-ui')
p.add_argument('--check', action='store_true')
a = p.parse_args()
files = sorted((a.source / 'tokens/figma').glob('*.txt'))
if not files:
    p.error('Не найдены исходники Box UI; укажите --source')
model = {}
for file in files:
    collection, modes = None, []
    for line in file.read_text().splitlines():
        if line.startswith('# collection: '):
            collection = line.split(': ', 1)[1]
        elif line.startswith('# modes: '):
            modes = line.split(': ', 1)[1].split(', ')
        elif line and not line.startswith('#'):
            if ' :: ' in line:
                key, values = line.split(' :: ')
                values = dict(v.split('=', 1) for v in values.split(' | '))
            else:
                key, value = line.split('=', 1)
                values = {modes[0]: value}
            model[collection + ':' + key] = values

def resolve(key, seen=(), mode=None):
    if key in seen:
        raise ValueError('Цикл алиасов: ' + key)
    values = model[key]
    value = values.get(mode, values.get('Value', next(iter(values.values()))))
    if value.startswith('@'):
        return resolve(value[1:], (*seen, key), mode)
    return value

def swift_color(value, mode='Dark'):
    if value.startswith('@'):
        return swift_color(resolve(value[1:], mode=mode), mode)
    alpha = re.fullmatch(r'alpha\((\d+(?:\.\d+)?),\s*(.+)\)', value)
    if alpha:
        return f'{swift_color(alpha[2], mode)}.opacity({float(alpha[1]) / 100})'
    if re.fullmatch('#[0-9a-fA-F]{6}', value):
        return f'Color(hex: 0x{value[1:].upper()})'
    raise ValueError('Неподдерживаемый цвет: ' + value)

# Все ссылки, во всех модах: отсутствие цели не должно скрываться за выбранной модой.
for key, values in model.items():
    for value in values.values():
        for target in re.findall(r'@([\w-]+:[\w/-]+)', value):
            if target not in model:
                raise ValueError(f'{key}: отсутствует {target}')

lines = ['// Сгенерировано scripts/sync-box-tokens.py; не редактировать.', 'import SwiftUI', '', 'enum BoxTokens {']
for group, collection, prefix in [('Size', 'prim-size', 'size/'), ('Spacing', 'prim-spacing', 'spacing/'), ('Radius', 'prim-rounding', 'rounding/'), ('FontSize', 'prim-type', 'typography/font-size/')]:
    lines.append(f'    enum {group} {{')
    for key in model:
        if key.startswith(collection + ':' + prefix):
            name = key.split('/')[-1]
            value = resolve(key)
            lines.append(f'        static let v{name} = {float(value)}')
    lines.append('    }')
lines.append('    enum Palette {')
for name, shade in [('neutral', x) for x in [50, 400, 500, 800, 900, 950]] + [('green', 500), ('amber', 500), ('red', 500), ('sky', 500)]:
    key = f'prim-color:color/{name}/solid/{shade}'
    value = resolve(key)
    if not re.fullmatch('#[0-9a-fA-F]{6}', value):
        raise ValueError(f'Ожидался непрозрачный RGB: {key}')
    lines.append(f'        static let {name}{shade} = Color(hex: 0x{value[1:].upper()})')
lines.append('    }')
lines.append('    enum Dark {')
for name, role in [('page', 'fill/page'), ('raised', 'fill/raised'), ('layerSubtle', 'fill/layer-subtle'), ('strong', 'content/strong'), ('muted', 'content/muted'), ('subtle', 'content/subtle')]:
    value = resolve('sys-theme:surface/base/' + role, mode='Dark')
    if not re.fullmatch('#[0-9a-fA-F]{6}', value):
        raise ValueError('Ожидался RGB: ' + role)
    lines.append(f'        static let {name} = Color(hex: 0x{value[1:].upper()})')
lines.append('        static let neutralControl = ' + swift_color(resolve('sys-theme:interaction/neutral/grayscale/solid/fill/default', mode='Dark')))
lines += ['    }', '}', '']
outputs = {
    ROOT / 'Sources/AgentPulse/BoxTokens.generated.swift': '\n'.join(lines),
    ROOT / 'tokens/box-source.json': json.dumps({'sources': {f.name: hashlib.sha256(f.read_bytes()).hexdigest() for f in files}, 'swiftSha256': hashlib.sha256('\n'.join(lines).encode()).hexdigest()}, indent=2) + '\n',
}
failed = []
for path, content in outputs.items():
    if a.check:
        if not path.exists() or path.read_text() != content:
            failed.append(str(path.relative_to(ROOT)))
    else:
        path.write_text(content)
if failed:
    p.exit(1, 'Дрейф Box UI: ' + ', '.join(failed) + '\n')
print('Box UI: проверено' if a.check else 'Box UI: сгенерировано')
