#!/usr/bin/env python3
"""Регрессии проверки дрейфа и некорректных ссылок; исходники Box UI не меняются."""
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

class SyncTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.source = Path(self.temp.name)
        shutil.copytree(ROOT.parent / 'box-ui/tokens/figma', self.source / 'tokens/figma')

    def tearDown(self):
        self.temp.cleanup()

    def run_check(self):
        return subprocess.run(['python3', str(ROOT / 'scripts/sync-box-tokens.py'), '--source', str(self.source), '--check'], capture_output=True, text=True)

    def change(self, filename, before, after):
        file = self.source / 'tokens/figma' / filename
        text = file.read_text()
        self.assertIn(before, text)
        file.write_text(text.replace(before, after))

    def test_current_source(self):
        self.assertEqual(self.run_check().returncode, 0)

    def test_changed_spacing_rejected(self):
        self.change('prim-spacing.txt', 'spacing/8=8', 'spacing/8=9')
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('BoxTokens.generated.swift', result.stderr)

    def test_unused_mode_drift_rejected(self):
        self.change('brand-type.txt', 'Inter Tight="Inter Tight"', 'Inter Tight="Changed"')
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('box-source.json', result.stderr)

    def test_missing_alias_rejected(self):
        self.change('sys-theme.txt', '@sys-color:color/neutral/100', '@sys-color:missing')
        self.assertIn('отсутствует', self.run_check().stderr)

    def test_selected_cycle_rejected(self):
        self.change('prim-spacing.txt', 'spacing/8=8', 'spacing/8=@prim-spacing:spacing/8')
        self.assertIn('Цикл алиасов', self.run_check().stderr)

if __name__ == '__main__':
    unittest.main()
