#!/usr/bin/env python3
"""Регрессия P0: настоящий --console-sheet не меняет хранилища и Unix socket.

Запуск: python3 scripts/test-console-export.py /путь/к/AgentPulse
Все данные синтетические; Foundation использует отдельный CFFIXED_USER_HOME.
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def check(executable):
    with tempfile.TemporaryDirectory(prefix="pulse-export-regression-") as directory:
        home = Path(directory)
        support = home / "Library/Application Support/AgentPulse"
        support.mkdir(parents=True)
        example = home / "example.txt"
        example.write_text("Синтетический файл", encoding="utf-8")
        fixtures = {
            "shelf.json": [example.as_uri()],
            "prompter-draft.json": {"text": "Исходный черновик аудита"},
            "prompter.json": {"texts": ["Предыдущий доклад"]},
            "prompter-position.json": {"text": "Исходный черновик аудита", "position": 1, "savedAt": 1},
            "limits.json": [],
            "config.json": {"console": {"codexPath": "/nonexistent/pulse-audit-codex"}, "character": {"designNews": False}},
        }
        for name, content in fixtures.items():
            (support / name).write_text(json.dumps(content, ensure_ascii=False), encoding="utf-8")
        socket = support / "pulse.sock"
        socket.write_bytes(b"existing socket must not be unlinked")
        snapshots = {path: path.read_bytes() for path in support.iterdir()}
        output = home / "export"
        environment = dict(os.environ, CFFIXED_USER_HOME=str(home), AGENT_PULSE_SOCKET=str(socket))
        result = subprocess.run([str(Path(executable).resolve()), "--console-sheet", str(output)],
                                env=environment, capture_output=True, timeout=45)
        assert result.returncode == 0, f"Экспорт завершился с кодом {result.returncode}: {result.stderr[-2000:]!r}"
        for path, original in snapshots.items():
            assert path.exists() and path.read_bytes() == original, f"Изменено хранилище {path.name}: {path.read_bytes()[:120]!r}"
        assert set(support.iterdir()) == set(snapshots), "Экспорт создал рабочее хранилище"
        assert not (home / ".claude").exists(), "Экспорт изменил интеграцию Claude Code"
        images = list(output.glob("*.png"))
        expected = {"capsule", "capsule-empty", "shelf", "shelf-1", "shelf-2", "shelf-6", "shelf-selected", "shelf-empty", "stack", "stress-shelf"}
        assert {path.stem for path in images} == expected, f"Неверный набор PNG: {images}"
        assert all(path.read_bytes().startswith(b"\x89PNG\r\n\x1a\n") for path in images), "Повреждён PNG"
        print("Получены 10 PNG. Шесть хранилищ и сокет сохранены побайтно. Интеграции не созданы")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Укажи путь к исполняемому файлу AgentPulse")
    check(sys.argv[1])
