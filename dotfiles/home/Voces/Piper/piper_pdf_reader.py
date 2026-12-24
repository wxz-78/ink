#!/usr/bin/env python3
"""Piper PDF Reader — lector de PDFs con Piper TTS y mpv, pensado para escuchar libros y estudiar.

Novedades respecto a la versión anterior:
  · el audio empieza tras la primera frase (se genera por delante mientras suena);
  · una sola sesión de mpv controlada por IPC: pausa real, velocidad en vivo (0.7×–2.5×)
    y reproducción continua sin cortes entre fragmentos ni entre páginas;
  · la frase que suena se resalta en el texto y la vista la sigue;
  · doble clic en una frase para leer desde ahí; ↑/↓ para saltar de frase;
  · se recuerda página *y frase* por documento y se reabre el último libro;
  · omite encabezados y pies de página repetidos y números de página;
  · mejor limpieza para TTS: URLs, citas [12], puntos guía de índices, abreviaturas
    (Dr., pág., J. R. R.…), párrafos partidos por columnas o saltos de página;
  · temporizador para dormir, selector de voces y salto directo a una página;
  · caché de audio: repetir o retroceder una frase es instantáneo;
  · la caché se conserva entre lanzamientos y el análisis de encabezados va en segundo plano,
    así que abrir un libro grande no congela la ventana;
  · se abre con Super+P (o `piper-pdf`) sin necesidad de usar una terminal.

Pensado también para libros técnicos (desarrollo de software, manuales…):
  · panel lateral con la tabla de contenido: usa los marcadores del PDF (PyMuPDF, pdftohtml o
    pypdf, lo que haya) y, si no existen, la reconstruye leyendo las páginas del índice;
  · salto de capítulo (Ctrl+←/→), capítulo actual en pantalla y «parar al acabar el capítulo»;
  · búsqueda en todo el libro (Ctrl+F) con las coincidencias resaltadas;
  · los bloques de código se detectan, se muestran aparte y se avisan, omiten o leen (a elegir);
  · los títulos de sección se resaltan y se leen como frases propias;
  · pronunciación técnica: camelCase, snake_case, C++, C#, node.js, API, ==, =>, os.path.join…;
  · se omiten las páginas de índice (contenido e índice alfabético) en la lectura continua;
  · el texto de todo el libro se extrae una sola vez en segundo plano: saltar de página es instantáneo.

Uso:  piper_pdf_reader.py [libro.pdf]
Requisitos: piper-tts, poppler (pdftotext/pdfinfo/pdftohtml), mpv y Tkinter.
Opcional:   PyMuPDF o pypdf (marcadores más fiables en PDFs muy grandes).
"""

from __future__ import annotations

import bisect
import hashlib
import json
import os
import queue
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unicodedata
import tkinter as tk
import xml.etree.ElementTree as ET
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path
from tkinter import filedialog, messagebox, ttk
from tkinter import font as tkfont

HOME = Path.home()
XDG_STATE = Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local" / "state")
XDG_CACHE = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache")
VOICE_DIRS = [HOME / "Voces" / "Piper", HOME / ".local" / "share" / "piper"]
DEFAULT_MODEL = HOME / "Voces" / "Piper" / "es_AR-daniela-high.onnx"
PROGRESS_FILE = XDG_STATE / "piper-pdf-reader" / "progress.json"
CACHE_DIR = XDG_CACHE / "piper-pdf-reader"
AUDIO_DIR = CACHE_DIR / "wav"           # caché compartida entre lanzamientos
INK_ACCENT_FILE = XDG_STATE / "ink" / "accent-hex"
DEFAULT_ACCENT = "fdfdfd"

# Paleta «Ink»: cromo nocturno del escritorio, con el acento («sello») leído en tiempo de ejecución.
INK = {
    "ink": "#111726",
    "view": "#0b1020",
    "surface": "#161c2c",
    "surface_2": "#1a2234",
    "fg": "#e8edf7",
    "fg_strong": "#f5f8ff",
    "muted": "#c6d0e3",
    "dim": "#5d6882",
}

MAX_CHARS = 500          # caracteres por fragmento enviado a Piper (≈ 1–3 frases)
LOOKAHEAD = 4            # fragmentos generados por delante de lo que suena
CACHE_MAX_FILES = 150    # WAV conservados entre sesiones (≈ 150 MB como mucho)
CACHE_MAX_AGE = 7 * 24 * 3600  # los WAV sin usar en una semana se descartan
SPEED_MIN, SPEED_MAX = 0.7, 2.5
CODE_MODES = ("announce", "skip", "read")           # qué hacer con los bloques de código
CODE_LABELS = {"announce": "avisar", "skip": "omitir", "read": "leer"}
CODE_ANNOUNCE = "Fragmento de código."
SLEEP_OPTIONS = {"Sin temporizador": 0, "15 min": 15, "30 min": 30,
                 "45 min": 45, "60 min": 60, "90 min": 90}


# ─────────────────────────────────── tema y utilidades ───────────────────────────────────

def valid_hex(value: str) -> str | None:
    value = value.strip().lstrip("#").lower()
    return value if re.fullmatch(r"[0-9a-f]{6}", value) else None


def blend(fg: str, bg: str, t: float) -> str:
    """Mezcla dos colores #rrggbb: t=1 → fg, t=0 → bg."""
    a = [int(fg.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4)]
    b = [int(bg.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4)]
    return "#%02x%02x%02x" % tuple(round(x * t + y * (1 - t)) for x, y in zip(a, b))


def ink_accent() -> tuple[str, str]:
    """Lee el acento actual de ink-theme: archivo de estado, comando y, por último, tinta."""
    accent = None
    name = "tinta"
    try:
        if INK_ACCENT_FILE.is_file():
            accent = valid_hex(INK_ACCENT_FILE.read_text(encoding="utf-8"))
            name_file = INK_ACCENT_FILE.with_name("accent")
            if name_file.is_file():
                name = name_file.read_text(encoding="utf-8").strip() or name
        if not accent and shutil.which("ink-theme"):
            out = subprocess.run(
                ["ink-theme", "status"], capture_output=True, text=True, timeout=3
            ).stdout
            match = re.search(r"(\S+)\s*#?([0-9a-fA-F]{6})", out)
            if match:
                name, accent = match.group(1), valid_hex(match.group(2))
    except (OSError, subprocess.SubprocessError):
        pass
    return accent or DEFAULT_ACCENT, name


def ink_fonts(root: tk.Tk) -> dict[str, tuple]:
    families = set(tkfont.families(root=root))
    mono = next(
        (f for f in ("JetBrainsMono Nerd Font", "JetBrains Mono", "DejaVu Sans Mono")
         if f in families),
        "TkFixedFont",
    )
    return {
        "body": (mono, 10),
        "reader": (mono, 11),
        "small": (mono, 9),
        "title": (mono, 17, "bold"),
        "subtitle": (mono, 11, "bold"),
    }


def load_progress() -> dict:
    try:
        data = json.loads(PROGRESS_FILE.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def save_progress(data: dict) -> None:
    try:
        PROGRESS_FILE.parent.mkdir(parents=True, exist_ok=True)
        tmp = PROGRESS_FILE.with_suffix(".tmp")
        tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
        tmp.replace(PROGRESS_FILE)  # escritura atómica: no corrompe el JSON si se corta
    except OSError:
        pass  # no poder recordar la página no debe impedir la lectura


def progress_key(path: str | Path) -> str:
    return hashlib.sha1(str(Path(path).resolve()).encode("utf-8")).hexdigest()[:16]


def find_voices() -> dict[str, Path]:
    """Busca modelos .onnx en las carpetas habituales y devuelve {nombre: ruta}."""
    voices: dict[str, Path] = {}
    for folder in VOICE_DIRS:
        if not folder.is_dir():
            continue
        for path in sorted(folder.rglob("*.onnx"))[:200]:
            name = path.stem
            if name in voices and voices[name] != path:
                name = f"{path.parent.name}/{path.stem}"
            voices[name] = path
    return voices


# ───────────────────────────── limpieza de texto y fragmentos ─────────────────────────────

_LIGATURES = str.maketrans({"\ufb00": "ff", "\ufb01": "fi", "\ufb02": "fl",
                            "\ufb03": "ffi", "\ufb04": "ffl"})
_ROMAN = re.compile(
    r"(?=[MDCLXVI])M{0,3}(?:CM|CD|D?C{0,3})(?:XC|XL|L?X{0,3})(?:IX|IV|V?I{0,3})", re.I)
_URL = re.compile(r"(?:https?://|www\.)\S+", re.I)
_SENTENCE = re.compile(
    r"(?:(?<=[.!?…])|(?<=[.!?…][\"”’»)\]]))\s+(?=[A-ZÁÉÍÓÚÜÑ¡¿\"“‘«(\[])")
_ABBREV = re.compile(
    r"(?:^|\s)(?:Dr|Dra|Sr|Sra|Srta|Prof|Ing|Lic|Av|pág|págs|cap|caps|fig|figs|vol|vols|"
    r"ed|eds|cf|ej|núm|pp|p|vs|art|Mr|Mrs|Ms|St|a\.C|d\.C|EE\.UU|[A-ZÁÉÍÓÚÑ])\.$")


def line_key(line: str) -> str:
    return re.sub(r"\d+", "#", line.strip().lower())


def is_noise_line(line: str) -> bool:
    """Números de página, numeración romana suelta y separadores."""
    bare = line.strip(" .-–—·•*_|()[]")
    if not bare:
        return True
    if re.fullmatch(r"\d{1,4}", bare):
        return True
    return len(bare) <= 8 and bool(_ROMAN.fullmatch(bare))


def strip_running(raw: str, skip: frozenset[str]) -> str:
    """Quita encabezados/pies repetidos, solo en las 3 primeras y 3 últimas líneas."""
    if not skip:
        return raw
    lines = raw.splitlines()
    filled = [i for i, line in enumerate(lines) if line.strip()]
    edge = set(filled[:3] + filled[-3:])
    return "\n".join(
        line for i, line in enumerate(lines) if not (i in edge and line_key(line) in skip)
    )


def edge_keys(raw: str) -> set[str]:
    lines = [line.strip() for line in raw.splitlines() if line.strip()]
    return {line_key(line) for line in lines[:3] + lines[-3:] if 4 <= len(line) <= 90}


def detect_running_lines(sample_texts: list[str]) -> frozenset[str]:
    """Líneas que se repiten en los bordes de muchas páginas (encabezados y pies)."""
    if len(sample_texts) < 5:
        return frozenset()
    counts: dict[str, int] = {}
    for raw in sample_texts:
        for key in edge_keys(raw):
            counts[key] = counts.get(key, 0) + 1
    need = max(3, int(0.3 * len(sample_texts)))
    return frozenset(k for k, n in counts.items()
                     if n >= need and re.search(r"[^\W\d_]", k) and code_score(k) < 3)


def clean_text(raw: str) -> str:
    """Limpia artefactos de pdftotext para que Piper lea con naturalidad."""
    text = raw.replace("\x00", "").replace("\u00ad", "").translate(_LIGATURES)
    text = text.replace("\u2010", "-").replace("\u2011", "-").replace("\u00a0", " ")
    text = text.replace("\f", "\n\n")
    text = re.sub(r"(\w)-\n([a-záéíóúüñ])", r"\1\2", text)  # guion de fin de línea
    kept = []
    for line in text.splitlines():
        line = line.strip()
        if not line:
            kept.append("")
        elif not is_noise_line(line):
            kept.append(line)
    text = re.sub(r"[ \t]+", " ", "\n".join(kept))
    return re.sub(r"\n{3,}", "\n\n", text).strip()


def merge_paragraphs(text: str) -> list[str]:
    """Párrafos de una línea; une los que quedaron partidos por columnas o saltos de página."""
    out: list[str] = []
    for block in re.split(r"\n\s*\n", text):
        block = re.sub(r"\s+", " ", block).strip()
        if not block:
            continue
        if out and block[0].islower() and not re.search(r"[.!?…:;\"”»)\]]$", out[-1]):
            out[-1] += " " + block
        else:
            out.append(block)
    return out


# Marcas y siglas que no deben partirse al separar camelCase (editable a gusto).
_BRANDS = frozenset({
    "JavaScript", "TypeScript", "CoffeeScript", "GitHub", "GitLab", "BitBucket", "PostgreSQL",
    "MySQL", "MariaDB", "MongoDB", "SQLite", "NoSQL", "GraphQL", "iOS", "macOS", "iPhone", "iPad",
    "YouTube", "LinkedIn", "WordPress", "PowerPoint", "OpenAI", "DevOps", "FastAPI", "NumPy",
    "PyTorch", "TensorFlow", "IntelliJ", "WebSocket", "WebSockets", "RabbitMQ", "OAuth", "NodeJS",
    "VueJS", "ReactJS", "FreeBSD", "OpenGL", "WebGL", "PowerShell", "LaTeX", "OpenSSL", "DockerHub",
})
_IDENT = re.compile(r"\b[A-Za-z][A-Za-z0-9]*[a-z0-9][A-Z][A-Za-z0-9]*\b")
_CAMEL_CUT = re.compile(r"(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])")
_SPELLED = re.compile(
    r"\b(API|HTTPS?|URL|URI|SQL|CSS|HTML|XML|CPU|GPU|IDE|CLI|GUI|TDD|BDD|DDD|OOP|UI|UX|SDK|JWT|"
    r"TCP|UDP|DNS|SSH|FTP|JVM|ORM|MVC|MVP|MVVM|AWS|SSL|TLS|CI|CD|IP|VCS|USB)s?\b")
_OPERATORS = (
    ("!==", " distinto de "), ("===", " igual a "), ("==", " igual a "), ("!=", " distinto de "),
    ("<=", " menor o igual que "), (">=", " mayor o igual que "),
    ("=>", " flecha "), ("->", " flecha "), ("→", " flecha "),
    ("&&", " y "), ("||", " o "), ("::", " "), ("++", " más más "),
)


def tech_speech(t: str) -> str:
    """Pronunciación de términos de programación: C++, node.js, getUserById, API, ==, …"""
    t = re.sub(r"\bC\+\+", "C más más", t)
    t = re.sub(r"\b([CF])#", r"\1 sharp", t)
    t = re.sub(r"\be\.g\.", "por ejemplo", t)
    t = re.sub(r"\bi\.e\.", "es decir", t)
    for symbol, spoken in _OPERATORS:
        t = t.replace(symbol, spoken)
    t = re.sub(r"(?<=\w)\(\)", "", t)                       # main() → main
    t = re.sub(r"(?<=[A-Za-z_]{2})\.(?=[a-z_]{2})", " punto ", t)   # os.path.join, main.py
    t = re.sub(r"(?<![\w.])\.(?=[A-Za-z]{2,})", "punto ", t)        # .NET, .env
    t = _IDENT.sub(lambda m: m.group(0) if m.group(0) in _BRANDS
                   else _CAMEL_CUT.sub(" ", m.group(0)), t)         # getUserById → get User By Id
    return _SPELLED.sub(lambda m: " ".join(m.group(1)), t)          # API → A P I


def tts_text(text: str) -> str:
    """Versión «hablable»: sin URLs, citas numéricas, puntos guía ni símbolos sueltos."""
    t = _URL.sub("enlace", text)
    t = re.sub(r"\[\d{1,3}(?:\s*[,–-]\s*\d{1,3})*\]", "", t)
    t = re.sub(r"(?:\s?\.){4,}", " ", t)
    t = tech_speech(t)
    t = re.sub(r"[*_|~^`]+", " ", t)
    # Al quitar una cita queda un conectante colgando: «… y [12].» → «… y .».
    t = re.sub(r"\b(?:y|o|ni|pero|con|de|en|por|para|a)\s+(?=[,.;:!?])", "", t, flags=re.I)
    t = re.sub(r"\s+([,.;:!?])", r"\1", t)
    t = re.sub(r"\s+", " ", t).strip()
    return t if re.search(r"\w", t) else ""


def code_speech(code: str) -> str:
    """Código leído en voz alta (modo «leer»): líneas como frases, símbolos como pausas."""
    flat = ", ".join(line.strip() for line in code.split("\n") if line.strip())
    return tts_text(re.sub(r"[{}\[\]()<>=+*/%&|!^~\\@#$;]+", " ", flat))


# ───────────────────────────────── código y títulos ─────────────────────────────────

_CODE_STRONG = re.compile(
    r"(?:(?:def|fn|func|function|fun)\s+\w+\s*\(|class\s+\w+.*[:{(]$|interface\s+\w+.*\{$|"
    r"(?:import|from)\s+[\w.]+(?:\s+import\s+[\w.*, ()]+|\s+as\s+\w+)?;?$|"
    r"import\s*\{.*\}\s*from\b.*|#include\b|#define\b|#!|<\?php|>>> |\$ \S|//|/\*|\*/|"
    r"@\w+(?:\(.*\))?$|(?:if|for|while|switch|catch)\s*\(.*\)\s*\{?$|else\s*\{|else:$|"
    r"elif\b.*:$|try\s*[:{]$|(?:const|let|var|final|val)\s+\w+\s*(?::[^=]+)?=|"
    r"(?:public|private|protected|static|async)\s+.*[({;]$|return\b.*;$|"
    r"(?:return|break|continue|pass|raise|yield)\b[^.!?]*$|"
    r"[\w.]+\(.*\)[;:]?$|"
    r"(?:SELECT|INSERT INTO|UPDATE|DELETE FROM|CREATE TABLE)\b.*(?:;|FROM|SET|VALUES).*$|"
    r"(?:git|npm|pip|sudo|docker|cd|ls|mkdir|curl|python3?|node|cargo|make) \S+.*)")
_CODE_OPS = re.compile(
    r"(?:\s=\s|\s==\s|\s!=\s|=>|->|::|\(\)|\w\(.*\)\s*[;{:]|\)\s*\{|\+\+|\|\||&&|\b\w+\.\w+\(.*\))")
_SYMBOLS = frozenset("{}[]()<>=+*/%&|!^~\\;@#$_")
_HEADING_WORDS = re.compile(
    r"^(?:cap[íi]tulo|chapter|parte|part|ap[ée]ndice|appendix|secci[óo]n|section|pr[óo]logo|"
    r"prefacio|preface|introducci[óo]n|introduction|conclusi[óo]n|conclusions?|resumen|summary|"
    r"ejercicios|exercises)\b", re.I)
_HEADING_NUM = re.compile(r"^\d{1,2}(?:\.\d{1,2}){0,3}\.?\s+[A-ZÁÉÍÓÚÑ¿¡]")


def code_score(line: str) -> int:
    """Cuánto «parece código» una línea (≥2: probable; el contexto decide los casos dudosos)."""
    s = line.strip()
    if not s:
        return 0
    score = 3 if _CODE_STRONG.match(s) else 0
    ratio = sum(c in _SYMBOLS for c in s) / len(s)
    if s[-1] in "{}" or (s[-1] == ";" and ratio >= 0.06):
        score += 2
    if _CODE_OPS.search(s):
        score += 2
    score += 2 if ratio >= 0.2 else 1 if ratio >= 0.1 else 0
    if len(re.findall(r"[^\W\d_]{3,}", s)) >= 5 and ratio < 0.08:
        score -= 3  # mucha palabra y pocos símbolos: es prosa
    return score


def find_code_runs(lines: list[str]) -> list[tuple[int, int]]:
    """Rangos (inicio, fin) de líneas que forman un bloque de código; las líneas vacías no cortan."""
    idx = [i for i, line in enumerate(lines) if line.strip()]
    scores = {i: code_score(lines[i]) for i in idx}
    flags = {i: scores[i] >= 2 for i in idx}
    extra = set()
    for k, i in enumerate(idx):
        if flags[i]:
            continue
        before = k > 0 and flags[idx[k - 1]]
        after = k + 1 < len(idx) and flags[idx[k + 1]]
        text = lines[i].strip()
        if scores[i] >= 1 and (before or after):
            extra.add(i)  # un comentario o un print(x) pegado a código también lo es
        elif (before and after and scores[i] >= 0 and len(text) <= 70
              and len(text.split()) <= 7 and text[-1] not in ".!?"):
            extra.add(i)  # línea corta entre dos de código (un nombre, `# comentario`, `end`)
    for i in extra:
        flags[i] = True
    runs: list[tuple[int, int]] = []
    k = 0
    while k < len(idx):
        if not flags[idx[k]]:
            k += 1
            continue
        j = k
        while j + 1 < len(idx) and flags[idx[j + 1]]:
            j += 1
        if j > k or scores[idx[k]] >= 4:  # una línea suelta solo cuenta si es inequívoca
            runs.append((idx[k], idx[j]))
        k = j + 1
    return runs


def is_heading(s: str, standalone: bool) -> bool:
    """«Capítulo 3», «2.1 Variables», «INTRODUCCIÓN»… como párrafo propio y sin punto final."""
    words = s.split()
    if not 3 <= len(s) <= 90 or len(words) > 12 or s[-1] in ".,;:":
        return False
    if re.search(r"[{};=<>]", s):
        return False
    if _HEADING_WORDS.match(s):
        return standalone
    if _HEADING_NUM.match(s):
        return standalone or (len(s) <= 70 and len(words) <= 9)
    return standalone and s.isupper() and len(s) <= 60 and len(words) <= 8


def split_headings(seg: list[str]) -> list[tuple[str, str]]:
    out: list[tuple[str, str]] = []
    buf: list[str] = []
    for i, line in enumerate(seg):
        prev_blank = i == 0 or not seg[i - 1].strip()
        next_blank = i == len(seg) - 1 or not seg[i + 1].strip()
        if line.strip() and prev_blank and is_heading(line.strip(), next_blank):
            if buf:
                out.append(("prose", "\n".join(buf)))
                buf = []
            out.append(("heading", line.strip()))
        else:
            buf.append(line)
    if buf:
        out.append(("prose", "\n".join(buf)))
    return out


def split_blocks(text: str) -> list[tuple[str, str]]:
    """Divide el texto limpio de una página en bloques ('prose' | 'heading' | 'code')."""
    lines = text.split("\n")
    blocks: list[tuple[str, str]] = []
    pos = 0
    for a, b in find_code_runs(lines):
        if a > pos:
            blocks.extend(split_headings(lines[pos:a]))
        blocks.append(("code", "\n".join(lines[a:b + 1])))
        pos = b + 1
    if pos < len(lines):
        blocks.extend(split_headings(lines[pos:]))
    return blocks


@dataclass(frozen=True)
class Chunk:
    start: int   # desplazamientos en el texto mostrado (para resaltar)
    end: int
    text: str
    speak: str   # texto enviado a Piper; vacío si no hay nada que leer
    kind: str = "prose"   # prose | heading | code


@dataclass(frozen=True)
class PageData:
    text: str
    chunks: tuple[Chunk, ...]
    marks: tuple[tuple[str, int, int], ...] = ()   # (etiqueta, inicio, fin) para «code» y «heading»


def sentence_spans(par: str) -> list[tuple[int, int]]:
    spans: list[tuple[int, int]] = []
    pos = 0
    for m in _SENTENCE.finditer(par):
        spans.append((pos, m.start()))
        pos = m.end()
    spans.append((pos, len(par)))
    merged: list[tuple[int, int]] = []
    for s, e in spans:
        if merged and _ABBREV.search(par[merged[-1][0]:merged[-1][1]]):
            merged[-1] = (merged[-1][0], e)  # «Dr. García» no es dos frases
        else:
            merged.append((s, e))
    return merged


def pack_paragraph(par: str, base: int, limit: int = MAX_CHARS) -> list[Chunk]:
    """Agrupa frases en fragmentos de hasta `limit` caracteres sin cortar palabras."""
    out: list[Chunk] = []
    cs: int | None = None
    ce = 0

    def emit(s: int, e: int) -> None:
        out.append(Chunk(base + s, base + e, par[s:e], tts_text(par[s:e])))

    for s, e in sentence_spans(par):
        while e - s > limit:
            if cs is not None:
                emit(cs, ce)
                cs = None
            cut = par.rfind(" ", s + limit // 2, s + limit)
            cut = cut if cut != -1 else s + limit
            emit(s, cut)
            s = cut
            while s < e and par[s] == " ":
                s += 1
        if s >= e:
            continue
        if cs is None:
            cs, ce = s, e
        elif e - cs <= limit:
            ce = e
        else:
            emit(cs, ce)
            cs, ce = s, e
    if cs is not None:
        emit(cs, ce)
    return out


def code_chunks(body: str, base: int, mode: str) -> list[Chunk]:
    """Un bloque de código: un solo fragmento (avisar/omitir) o varios si se lee en voz alta."""
    if mode != "read":
        speak = CODE_ANNOUNCE if mode == "announce" else ""
        return [Chunk(base, base + len(body), body, speak, "code")]
    out: list[Chunk] = []
    cs: int | None = None
    ce = pos = 0
    for line in body.split("\n"):
        s0, e0 = pos, pos + len(line)
        pos = e0 + 1
        if not line.strip():
            continue
        if cs is None:
            cs, ce = s0, e0
        elif e0 - cs <= MAX_CHARS:
            ce = e0
        else:
            out.append(Chunk(base + cs, base + ce, body[cs:ce], code_speech(body[cs:ce]), "code"))
            cs, ce = s0, e0
    if cs is not None:
        out.append(Chunk(base + cs, base + ce, body[cs:ce], code_speech(body[cs:ce]), "code"))
    return out


def prepare_page(raw: str, skip: frozenset[str] = frozenset(),
                 code_mode: str = "announce") -> PageData:
    blocks = split_blocks(clean_text(strip_running(raw, skip)))
    texts: list[str] = []
    chunks: list[Chunk] = []
    marks: list[tuple[str, int, int]] = []
    base = 0
    for kind, body in blocks:
        if kind == "prose":
            for par in merge_paragraphs(body):
                chunks.extend(pack_paragraph(par, base))
                texts.append(par)
                base += len(par) + 2  # «\n\n» entre bloques
            continue
        if kind == "heading":
            speak = tts_text(body)
            if speak and speak[-1] not in ".!?:":
                speak += "."  # el punto da la pausa tras el título
            chunks.append(Chunk(base, base + len(body), body, speak, "heading"))
        else:
            chunks.extend(code_chunks(body, base, code_mode))
        marks.append((kind, base, base + len(body)))
        texts.append(body)
        base += len(body) + 2
    return PageData("\n\n".join(texts), tuple(chunks), tuple(marks))


# ─────────────────────────── estructura del libro: índice, capítulos, búsqueda ───────────────────────────

@dataclass(frozen=True)
class TocEntry:
    level: int   # 0 = nivel superior
    title: str
    page: int    # página física, empezando en 1


@dataclass
class BookInfo:
    """Todo lo que se calcula en segundo plano al abrir un libro."""
    texts: list[str] | None = None            # texto bruto de cada página (None si falló)
    folded: list[str] | None = None           # lo mismo sin acentos ni mayúsculas, para buscar
    skip_lines: frozenset[str] = frozenset()  # encabezados y pies repetidos
    toc: list[TocEntry] = field(default_factory=list)
    toc_source: str = ""                      # «marcadores» | «texto» | ""
    skip_pages: dict[int, str] = field(default_factory=dict)   # página → «toc» | «index»


_FOLD = {ord(c): unicodedata.normalize("NFD", c)[0] for c in map(chr, range(0xC0, 0x250))}


def fold(text: str) -> str:
    """Minúsculas sin acentos y con la misma longitud, para que los índices valgan en el original."""
    return text.translate(_FOLD).lower()


def sample_numbers(pages: int) -> list[int]:
    """Hasta 16 páginas repartidas por el cuerpo del libro (sin portada ni contraportada)."""
    lo, hi = max(1, int(pages * 0.05)), max(2, int(pages * 0.95))
    count = min(16, hi - lo + 1)
    return sorted({lo + round(i * (hi - lo) / max(1, count - 1)) for i in range(count)})


def clean_title(title: str) -> str:
    title = re.sub(r"[.·…]{2,}\s*$", "", title)
    return re.sub(r"\s+", " ", title.replace("\x00", "")).strip()


# ── marcadores del PDF: PyMuPDF → pdftohtml (poppler) → pypdf ──

def _outline_fitz(pdf: str) -> list[TocEntry]:
    try:
        import pymupdf as fitz
    except ImportError:
        import fitz
    with fitz.open(pdf) as doc:
        return [TocEntry(max(0, lvl - 1), clean_title(title), page)
                for lvl, title, page in doc.get_toc(simple=True)]


def _outline_pdftohtml(pdf: str) -> list[TocEntry]:
    """poppler ya viene instalado: `pdftohtml -xml` incluye el esquema de marcadores."""
    out = subprocess.run(
        ["pdftohtml", "-xml", "-i", "-q", "-stdout", "-f", "1", "-l", "1", pdf],
        capture_output=True, timeout=120).stdout
    xml = re.sub(r"<!DOCTYPE[^>]*>", "", out.decode("utf-8", "replace"))
    top = ET.fromstring(xml).find("outline")
    entries: list[TocEntry] = []

    def walk(outline, level: int) -> None:
        for child in outline:
            if child.tag == "item":
                try:
                    page = int(child.get("page", "0"))
                except ValueError:
                    page = 0
                entries.append(TocEntry(level, clean_title("".join(child.itertext())), page))
            elif child.tag == "outline":
                walk(child, level + 1)

    if top is not None:
        walk(top, 0)
    return entries


def _outline_pypdf(pdf: str) -> list[TocEntry]:
    from pypdf import PdfReader
    reader = PdfReader(pdf)
    entries: list[TocEntry] = []

    def walk(items, level: int) -> None:
        for item in items:
            if isinstance(item, list):
                walk(item, level + 1)
                continue
            try:
                page = reader.get_destination_page_number(item) + 1
            except Exception:
                continue
            entries.append(TocEntry(level, clean_title(str(item.title)), page))

    walk(reader.outline, 0)
    return entries


def load_outline(pdf: str, total: int) -> list[TocEntry]:
    """Marcadores («bookmarks») del PDF con el primer método disponible que dé resultado."""
    for loader in (_outline_fitz, _outline_pdftohtml, _outline_pypdf):
        try:
            entries = [e for e in loader(pdf) if e.title and 1 <= e.page <= total]
        except Exception:
            entries = []
        if entries:
            return entries
    return []


# ── páginas de índice (contenido, índice alfabético) y tabla de contenido «a mano» ──

_TOC_HEAD = re.compile(
    r"^(?:contenidos?|[íi]ndice(?: general| de contenidos?)?|tabla de contenidos?|"
    r"table of contents|contents|brief contents|detailed contents)$", re.I)
_INDEX_HEAD = re.compile(r"^(?:index|[íi]ndice(?: alfab[ée]tico| anal[íi]tico| de t[ée]rminos)?)$", re.I)
_TOC_LINE = re.compile(
    r"^(?P<title>.*[^\W\d_].*?)(?:\s*[.·…]{2,}\s*|\s+)(?P<num>\d{1,4})$")
_INDEX_LINE = re.compile(
    r"^[^\d\n]{2,70}?[,\s]\s*\d{1,4}(?:\s*[-–]\s*\d{1,4})?(?:\s*,\s*\d{1,4}(?:\s*[-–]\s*\d{1,4})?)*$")


def _toc_pairs(text: str) -> list[tuple[str, int]]:
    """Líneas «título ........ 15» de una página: [(título, número)]."""
    pairs = []
    for line in text.splitlines():
        line = line.strip()
        m = _TOC_LINE.match(line)
        if not m:
            continue
        leader = bool(re.search(r"[.·…]{2,}\s*\d{1,4}$", line))
        title = clean_title(m.group("title"))
        if leader or (len(title.split()) >= 3 and len(title) >= 15
                      and not re.search(r"[=(){};<>]", title)):
            pairs.append((title, int(m.group("num"))))   # sin puntos guía: título de «prosa»
    return pairs


def _lines(text: str) -> list[str]:
    return [line.strip() for line in text.splitlines() if line.strip()]


def classify_pages(texts: list[str]) -> dict[int, str]:
    """Páginas que son tabla de contenido (delante) o índice alfabético (detrás)."""
    n = len(texts)
    result: dict[int, str] = {}
    front = min(n, max(30, int(n * 0.15)))
    prev_toc = False
    for i in range(front):
        lines = _lines(texts[i])
        if len(lines) < 6:
            prev_toc = False
            continue
        ratio = len(_toc_pairs(texts[i])) / len(lines)
        numbers = sum(1 for line in lines if re.fullmatch(r"\d{1,4}", line)) / len(lines)
        titled = any(_TOC_HEAD.match(line) for line in lines[:6])
        is_toc = (ratio >= 0.5 and len(_toc_pairs(texts[i])) >= 8) \
            or (titled and (ratio >= 0.2 or numbers >= 0.3)) \
            or (prev_toc and ratio >= 0.4)
        if is_toc:
            result[i + 1] = "toc"
        prev_toc = is_toc
    back = int(n * 0.80)
    for i in range(back, n):
        lines = _lines(texts[i])
        if len(lines) < 10:
            continue
        ratio = sum(1 for line in lines if _INDEX_LINE.match(line)) / len(lines)
        titled = any(_INDEX_HEAD.match(line) for line in lines[:5])
        if ratio >= 0.6 or (titled and ratio >= 0.3):
            result[i + 1] = "index"
    return result


def toc_from_text(texts: list[str], toc_pages: list[int]) -> list[TocEntry]:
    """Reconstruye el índice leyendo las páginas de contenido (cuando el PDF no trae marcadores)."""
    n = len(texts)
    raw: list[tuple[int, str, int]] = []
    for page in toc_pages:
        for title, printed in _toc_pairs(texts[page - 1]):
            m = re.match(r"^(\d+(?:\.\d+)*)\.?\s", title)
            raw.append((m.group(1).count(".") if m else 0, title, printed))
    if len(raw) < 5:
        return []
    # Los números impresos rara vez coinciden con la página física: se calcula el desfase
    # buscando dónde aparecen de verdad los primeros títulos.
    skip = set(toc_pages)
    folded: dict[int, str] = {}
    votes: Counter = Counter()
    tested = 0
    for _, title, printed in raw:
        key = re.sub(r"^\d+(?:\.\d+)*\.?\s+", "", fold(title))
        key = re.sub(r"\s+", " ", key)[:45].strip()
        if len(key) < 6:
            continue
        tested += 1
        for offset in range(-5, 81):
            page = printed + offset
            if not 1 <= page <= n or page in skip:
                continue
            if page not in folded:
                folded[page] = re.sub(r"\s+", " ", fold(texts[page - 1][:1200]))
            if key in folded[page][:900]:
                votes[offset] += 1
                break
        if tested >= 14:
            break
    offset = votes.most_common(1)[0][0] if votes else 0
    return [TocEntry(level, title, printed + offset) for level, title, printed in raw
            if 1 <= printed + offset <= n]


_CHAPTER_TITLE = re.compile(r"^(?:cap[íi]tulo|chapter|cap\.?)\s*\w+|^\d{1,2}(?:\s|\.\s|\.$)", re.I)


def chapter_entries(toc: list[TocEntry]) -> list[TocEntry]:
    """Las entradas que son capítulos (no secciones): por su título o, si no, el nivel superior."""
    if not toc:
        return []
    chapters = [e for e in toc if _CHAPTER_TITLE.match(e.title)]
    if len(chapters) >= 3:
        return chapters
    top = min(e.level for e in toc)
    return [e for e in toc if e.level == top]


# ───────────────────────────────── mpv controlado por IPC ─────────────────────────────────

class MpvPlayer:
    """mpv en modo idle con lista de reproducción: audio continuo, pausa y velocidad en vivo."""

    def __init__(self, sock_path: str, on_event):
        self.sock_path = sock_path
        self.on_event = on_event
        self.proc: subprocess.Popen | None = None
        self.sock: socket.socket | None = None
        self.send_lock = threading.Lock()
        self.closing = False

    def start(self, speed: float) -> None:
        try:
            os.unlink(self.sock_path)
        except FileNotFoundError:
            pass
        # keep-open=no / pause=no: el mpv.conf del usuario podría cambiarlos.
        self.proc = subprocess.Popen(
            ["mpv", "--idle=yes", "--no-video", "--no-terminal", "--really-quiet",
             "--force-window=no", "--audio-display=no", "--keep-open=no", "--pause=no",
             f"--speed={speed:.2f}", f"--input-ipc-server={self.sock_path}"],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            if self.proc.poll() is not None:
                raise RuntimeError("mpv se cerró al iniciar. Revisa tu mpv.conf.")
            sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            try:
                sock.connect(self.sock_path)
            except OSError:
                sock.close()
                time.sleep(0.05)
                continue
            self.sock = sock
            threading.Thread(target=self._read_loop, args=(sock,), daemon=True).start()
            return
        self.shutdown()
        raise RuntimeError("mpv no abrió su socket de control.")

    def _read_loop(self, sock: socket.socket) -> None:
        buf = b""
        try:
            while True:
                data = sock.recv(65536)
                if not data:
                    break
                buf += data
                while b"\n" in buf:
                    line, buf = buf.split(b"\n", 1)
                    try:
                        msg = json.loads(line)
                    except ValueError:
                        continue
                    if isinstance(msg, dict) and "event" in msg:
                        self.on_event(msg)
        except OSError:
            pass
        if not self.closing:
            self.on_event({"event": "closed"})

    def command(self, *args) -> bool:
        if self.sock is None:
            return False
        data = (json.dumps({"command": list(args)}) + "\n").encode()
        try:
            with self.send_lock:
                self.sock.sendall(data)
            return True
        except OSError:
            return False

    def append(self, path: Path) -> None:
        self.command("loadfile", str(path), "append-play")

    def set_pause(self, paused: bool) -> None:
        self.command("set_property", "pause", paused)

    def set_speed(self, speed: float) -> None:
        self.command("set_property", "speed", float(speed))

    def shutdown(self) -> None:
        self.closing = True
        self.command("quit")
        if self.sock is not None:
            try:
                self.sock.close()
            except OSError:
                pass
        proc = self.proc
        if proc and proc.poll() is None:
            try:
                proc.terminate()
            except OSError:
                pass

            def reap() -> None:
                try:
                    proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
            threading.Thread(target=reap, daemon=True).start()


@dataclass
class Item:
    page: int
    idx: int
    wav: Path


class Session:
    """Una lectura en curso: un mpv, un hilo generador y los contadores de reproducción."""

    def __init__(self, token: int, pdf: str, total: int, model: str, page: int,
                 chunk: int, continuous: bool, skip: frozenset[str], code_mode: str = "announce"):
        self.token, self.pdf, self.total, self.model = token, pdf, total, model
        self.page, self.chunk, self.continuous, self.skip = page, chunk, continuous, skip
        self.code_mode = code_mode
        self.resume_page: int | None = None   # dónde seguir tras parar al final de un capítulo
        self.stop = threading.Event()
        self.lock = threading.Lock()
        self.items: list[Item] = []
        self.started = 0      # ficheros que mpv ha empezado a reproducir
        self.finished = 0     # ficheros que mpv ha terminado
        self.gen_done = False
        self.done = False
        self.reason = "end"
        self.player: MpvPlayer | None = None
        self.gen_proc: subprocess.Popen | None = None

    def shutdown(self) -> None:
        self.stop.set()
        with self.lock:
            proc, player = self.gen_proc, self.player
        if proc and proc.poll() is None:
            try:
                proc.kill()
            except OSError:
                pass
        if player:
            player.shutdown()


# ─────────────────────────────────────── aplicación ───────────────────────────────────────

class PiperPDFReader:
    def __init__(self, root: tk.Tk, initial_pdf: str | None = None):
        self.root = root
        self.root.title("Piper PDF Reader")
        self.root.geometry("1100x780")
        self.root.minsize(720, 560)

        self.pdf_path: str | None = None
        self.total_pages = 0
        self.page = 1
        self.chunk = 0
        self.current_data: PageData | None = None
        self.skip_lines: frozenset[str] = frozenset()

        self.progress_data = load_progress()
        self.settings: dict = self.progress_data.setdefault("_settings", {})
        self.accent_hex, self.accent_name = ink_accent()
        self.fonts = ink_fonts(root)

        self.status = tk.StringVar(value="Abre un PDF para comenzar.")
        self.page_label = tk.StringVar(value="Página: —")
        self.speed = tk.DoubleVar(value=self._saved_speed())
        self.speed_text = tk.StringVar()
        self.theme_text = tk.StringVar(value="tinta")
        self.goto_var = tk.StringVar()
        self.voice_name = tk.StringVar()
        self.sleep_var = tk.StringVar(value="Sin temporizador")
        self.sleep_left = tk.StringVar()
        self.continuous = bool(self.settings.get("continuous", True))
        self.skip_enabled = bool(self.settings.get("skip_headers", True))
        self.skip_index = bool(self.settings.get("skip_index", True))
        self.stop_chapter = bool(self.settings.get("stop_chapter", False))
        saved_mode = self.settings.get("code_mode")
        self.code_mode = saved_mode if saved_mode in CODE_MODES else "announce"
        self.side_visible = bool(self.settings.get("side", True))

        # Estructura del libro (se rellena en segundo plano al abrirlo)
        self.book: BookInfo | None = None
        self.toc: list[TocEntry] = []
        self.chapter_pages: list[int] = []
        self._toc_order: list[int] = []
        self._toc_pages: list[int] = []
        self._toc_idx: int | None = None
        self.search_term = ""
        self.search_hits: list[int] = []
        self.chapter_label = tk.StringVar()
        self.toc_status = tk.StringVar(value="Abre un libro para ver su índice.")
        self.search_var = tk.StringVar()
        self.search_status = tk.StringVar(value="Busca en todo el libro (Ctrl+F).")

        self.voices = find_voices()
        self.session: Session | None = None
        self.paused = False
        self.token = 0
        self._play_job: str | None = None
        self._sleep_job: str | None = None
        self.sleep_deadline: float | None = None
        self._last_save = 0.0
        self.closed = False

        self.ui_queue: queue.Queue = queue.Queue()
        self.data_lock = threading.Lock()
        self.page_cache: dict[tuple, PageData] = {}

        CACHE_DIR.mkdir(parents=True, exist_ok=True)
        AUDIO_DIR.mkdir(parents=True, exist_ok=True)
        self._purge_stale_cache()
        self.audio_dir = AUDIO_DIR  # la misma caché para todas las sesiones y lanzamientos
        self.sock_dir = Path(tempfile.mkdtemp(prefix="piper-mpv-"))
        self._doc_token = 0

        self._build_ui()
        self._apply_theme()
        self._bind_keys()
        self._init_voice()
        self._on_speed()
        self.root.protocol("WM_DELETE_WINDOW", self.close)
        self._pump()
        self.root.after(150, self._startup_open, initial_pdf)

    # ── utilidades internas ──────────────────────────────────────────────────────────────

    def post(self, fn, *args) -> None:
        """Ejecuta `fn` en el hilo de Tk (seguro desde cualquier hilo)."""
        self.ui_queue.put((fn, args))

    def _pump(self) -> None:
        try:
            while True:
                fn, args = self.ui_queue.get_nowait()
                try:
                    fn(*args)
                except Exception as exc:  # un fallo de UI no debe parar la cola
                    print(f"[piper-pdf-reader] {exc!r}", file=sys.stderr)
        except queue.Empty:
            pass
        if not self.closed:
            self.root.after(40, self._pump)

    @staticmethod
    def _purge_stale_cache() -> None:
        """Limpia los directorios de versiones anteriores y los WAV con más de una semana."""
        old_sessions = time.time() - 24 * 3600
        for folder in CACHE_DIR.glob("session-*"):
            try:
                if folder.stat().st_mtime < old_sessions:
                    shutil.rmtree(folder, ignore_errors=True)
            except OSError:
                pass

        cutoff = time.time() - CACHE_MAX_AGE
        for path in AUDIO_DIR.glob("*"):
            try:
                if path.is_file() and path.stat().st_mtime < cutoff:
                    path.unlink(missing_ok=True)
            except OSError:
                pass

    def _saved_speed(self) -> float:
        try:
            return min(SPEED_MAX, max(SPEED_MIN, float(self.settings.get("speed", 1.0))))
        except (TypeError, ValueError):
            return 1.0

    def _skip_now(self) -> frozenset[str]:
        return self.skip_lines if self.skip_enabled else frozenset()

    # ── interfaz ─────────────────────────────────────────────────────────────────────────

    def _build_ui(self) -> None:
        self.paned = ttk.PanedWindow(self.root, orient="horizontal")
        self.paned.pack(fill="both", expand=True)
        self.side = self._build_side()
        outer = ttk.Frame(self.paned, padding=(18, 14))
        self.paned.add(outer, weight=1)
        if self.side_visible:
            self.paned.insert(0, self.side, weight=0)
            self.root.after(120, self._place_sash)

        header = ttk.Frame(outer)
        header.pack(fill="x")
        ttk.Label(header, text="Piper PDF Reader", style="Title.TLabel").pack(anchor="w")
        ttk.Label(header, text="Escucha libros y apuntes con Piper TTS, en local").pack(
            anchor="w", pady=(1, 6))
        theme_row = ttk.Frame(header)
        theme_row.pack(anchor="w")
        self.accent_dot = ttk.Label(theme_row, text="●", style="Accent.TLabel")
        self.accent_dot.pack(side="left")
        ttk.Label(theme_row, textvariable=self.theme_text, style="Dim.TLabel").pack(
            side="left", padx=(4, 6))
        ttk.Button(theme_row, text="↻ tema", command=self.refresh_theme, width=8,
                   style="Ghost.TButton").pack(side="left")

        file_row = ttk.Frame(outer)
        file_row.pack(fill="x", pady=(14, 4))
        ttk.Button(file_row, text="Abrir PDF…", command=self.open_pdf,
                   style="Accent.TButton").pack(side="left")
        self.file_label = ttk.Label(file_row, text="Ningún documento seleccionado")
        self.file_label.pack(side="left", padx=10, fill="x", expand=True)

        voice_row = ttk.Frame(outer)
        voice_row.pack(fill="x", pady=4)
        ttk.Label(voice_row, text="Voz", width=6).pack(side="left")
        self.voice_box = ttk.Combobox(voice_row, textvariable=self.voice_name,
                                      state="readonly", values=sorted(self.voices))
        self.voice_box.pack(side="left", fill="x", expand=True)
        self.voice_box.bind("<<ComboboxSelected>>", self._on_voice)
        ttk.Button(voice_row, text="Elegir…", command=self.choose_model,
                   style="Ghost.TButton").pack(side="left", padx=(6, 0))

        ttk.Separator(outer).pack(fill="x", pady=12)

        page_row = ttk.Frame(outer)
        page_row.pack(fill="x")
        ttk.Label(page_row, textvariable=self.page_label, style="Subtitle.TLabel").pack(side="left")
        ttk.Button(page_row, text="Ir", width=4, command=self._on_goto,
                   style="Ghost.TButton").pack(side="right")
        self.goto_entry = ttk.Entry(page_row, width=6, textvariable=self.goto_var,
                                    justify="center")
        self.goto_entry.pack(side="right", padx=4)
        self.goto_entry.bind("<Return>", self._on_goto)
        ttk.Label(page_row, text="Ir a la página", style="Dim.TLabel").pack(side="right", padx=(0, 2))
        ttk.Label(outer, textvariable=self.chapter_label, style="Chapter.TLabel").pack(
            fill="x", anchor="w", pady=(2, 0))

        self.book_progress = ttk.Progressbar(outer, mode="determinate", maximum=100)
        self.book_progress.pack(fill="x", pady=(8, 12))

        controls = ttk.Frame(outer)
        controls.pack(fill="x")
        self.prev_btn = ttk.Button(controls, text="⏮ Pág.", command=self.previous_page,
                                   state="disabled", style="Ghost.TButton")
        self.sprev_btn = ttk.Button(controls, text="‹ Frase", command=lambda: self.step_sentence(-1),
                                    state="disabled", style="Ghost.TButton")
        self.play_btn = ttk.Button(controls, text="▶ Leer", command=self.toggle_play,
                                   state="disabled", style="Accent.TButton")
        self.snext_btn = ttk.Button(controls, text="Frase ›", command=lambda: self.step_sentence(1),
                                    state="disabled", style="Ghost.TButton")
        self.next_btn = ttk.Button(controls, text="Pág. ⏭", command=self.next_page,
                                   state="disabled", style="Ghost.TButton")
        self.stop_btn = ttk.Button(controls, text="■ Parar", command=self.stop_reading,
                                   state="disabled", style="Ghost.TButton")
        buttons = (self.prev_btn, self.sprev_btn, self.play_btn, self.snext_btn,
                   self.next_btn, self.stop_btn)
        for col, button in enumerate(buttons):
            button.grid(row=0, column=col, padx=(0 if col == 0 else 3, 0), sticky="ew")
            controls.columnconfigure(col, weight=2 if button is self.play_btn else 1)

        nav = ttk.Frame(outer)
        nav.pack(fill="x", pady=(4, 0))
        self.pchap_btn = ttk.Button(nav, text="⏪ Capítulo", command=self.previous_chapter,
                                    state="disabled", style="Ghost.TButton")
        self.nchap_btn = ttk.Button(nav, text="Capítulo ⏩", command=self.next_chapter,
                                    state="disabled", style="Ghost.TButton")
        self.side_btn = ttk.Button(nav, text="☰ Índice y búsqueda", command=self.toggle_side,
                                   style="Ghost.TButton")
        for col, button in enumerate((self.pchap_btn, self.nchap_btn, self.side_btn)):
            button.grid(row=0, column=col, padx=(0 if col == 0 else 3, 0), sticky="ew")
            nav.columnconfigure(col, weight=1)

        speed_row = ttk.Frame(outer)
        speed_row.pack(fill="x", pady=(10, 4))
        ttk.Label(speed_row, textvariable=self.speed_text, width=16).pack(side="left")
        self.speed_scale = ttk.Scale(speed_row, from_=SPEED_MIN, to=SPEED_MAX,
                                     orient="horizontal", variable=self.speed,
                                     command=self._on_speed, takefocus=False)
        self.speed_scale.pack(side="left", fill="x", expand=True, padx=10)
        self.speed_scale.bind("<ButtonRelease-1>", lambda e: self.root.focus_set())

        options = ttk.Frame(outer)
        options.pack(fill="x", pady=(0, 4))
        self.continuous_btn = ttk.Button(options, command=self.toggle_continuous,
                                         style="Ghost.TButton")
        self.continuous_btn.pack(side="left")
        self.skip_btn = ttk.Button(options, command=self.toggle_skip, style="Ghost.TButton")
        self.skip_btn.pack(side="left", padx=6)
        ttk.Label(options, textvariable=self.sleep_left, style="Dim.TLabel").pack(side="right")
        self.sleep_box = ttk.Combobox(options, textvariable=self.sleep_var, state="readonly",
                                      values=list(SLEEP_OPTIONS), width=16)
        self.sleep_box.pack(side="right", padx=6)
        self.sleep_box.bind("<<ComboboxSelected>>", self._on_sleep_choice)
        ttk.Label(options, text="Dormir", style="Dim.TLabel").pack(side="right")

        options2 = ttk.Frame(outer)
        options2.pack(fill="x", pady=(0, 10))
        self.skip_index_btn = ttk.Button(options2, command=self.toggle_skip_index,
                                         style="Ghost.TButton")
        self.skip_index_btn.pack(side="left")
        self.stop_chapter_btn = ttk.Button(options2, command=self.toggle_stop_chapter,
                                           style="Ghost.TButton")
        self.stop_chapter_btn.pack(side="left", padx=6)
        self.code_btn = ttk.Button(options2, command=self.cycle_code_mode, style="Ghost.TButton")
        self.code_btn.pack(side="left")
        self._refresh_toggles()

        ttk.Label(outer, text="Texto de la página", style="Dim.TLabel").pack(anchor="w")
        text_frame = ttk.Frame(outer)
        text_frame.pack(fill="both", expand=True, pady=(4, 8))
        self.text = tk.Text(text_frame, wrap="word", height=9, spacing1=2, spacing3=4,
                            padx=14, pady=10, borderwidth=0, highlightthickness=1,
                            state="disabled", cursor="arrow")
        self.scrollbar = ttk.Scrollbar(text_frame, orient="vertical",
                                       command=self.text.yview, style="Ink.Vertical.TScrollbar")
        self.text.configure(yscrollcommand=self.scrollbar.set)
        self.scrollbar.pack(side="right", fill="y")
        self.text.pack(side="left", fill="both", expand=True)
        self.text.bind("<Double-Button-1>", self._on_text_double_click)

        self.status_label = ttk.Label(outer, textvariable=self.status, wraplength=760)
        self.status_label.pack(fill="x")
        self.status_label.bind(
            "<Configure>", lambda e: self.status_label.configure(wraplength=max(200, e.width)))
        ttk.Label(
            outer, style="Dim.TLabel", wraplength=760,
            text="Espacio: leer/pausar · ←/→: página · Ctrl+←/→: capítulo · ↑/↓: frase · "
                 "+/−: velocidad · doble clic: leer desde esa frase · Ctrl+O: abrir · "
                 "Ctrl+G: ir a página · Ctrl+T: índice · Ctrl+F: buscar · Esc: parar · F5: tema",
        ).pack(anchor="w", pady=(6, 0))

    def _build_side(self) -> ttk.Frame:
        """Panel lateral: tabla de contenido y búsqueda en el libro."""
        side = ttk.Frame(self.paned, padding=(14, 14, 0, 14))
        self.notebook = ttk.Notebook(side)
        self.notebook.pack(fill="both", expand=True)
        toc_tab = ttk.Frame(self.notebook, padding=(0, 8, 0, 0))
        find_tab = ttk.Frame(self.notebook, padding=(0, 8, 0, 0))
        self.notebook.add(toc_tab, text="Índice")
        self.notebook.add(find_tab, text="Buscar")

        ttk.Label(toc_tab, textvariable=self.toc_status, style="Dim.TLabel",
                  wraplength=270, justify="left").pack(anchor="w", pady=(0, 6))
        frame = ttk.Frame(toc_tab)
        frame.pack(fill="both", expand=True)
        self.tree = ttk.Treeview(frame, columns=("page",), show="tree headings",
                                 selectmode="browse")
        self.tree.heading("#0", text="Contenido", anchor="w")
        self.tree.heading("page", text="Pág.", anchor="e")
        self.tree.column("#0", width=240, stretch=True)
        self.tree.column("page", width=48, stretch=False, anchor="e")
        bar = ttk.Scrollbar(frame, orient="vertical", command=self.tree.yview,
                            style="Ink.Vertical.TScrollbar")
        self.tree.configure(yscrollcommand=bar.set)
        bar.pack(side="right", fill="y")
        self.tree.pack(side="left", fill="both", expand=True)
        self.tree.bind("<Double-1>", self._on_tree_open)
        self.tree.bind("<Return>", self._on_tree_open)

        row = ttk.Frame(find_tab)
        row.pack(fill="x")
        self.search_entry = ttk.Entry(row, textvariable=self.search_var)
        self.search_entry.pack(side="left", fill="x", expand=True)
        self.search_entry.bind("<Return>", self._on_search)
        ttk.Button(row, text="Buscar", width=7, command=self._on_search,
                   style="Ghost.TButton").pack(side="left", padx=(6, 0))
        ttk.Label(find_tab, textvariable=self.search_status, style="Dim.TLabel",
                  wraplength=270, justify="left").pack(anchor="w", pady=6)
        lframe = ttk.Frame(find_tab)
        lframe.pack(fill="both", expand=True)
        self.results = tk.Listbox(lframe, activestyle="none", exportselection=False,
                                  borderwidth=0, highlightthickness=1, width=28)
        rbar = ttk.Scrollbar(lframe, orient="vertical", command=self.results.yview,
                             style="Ink.Vertical.TScrollbar")
        self.results.configure(yscrollcommand=rbar.set)
        rbar.pack(side="right", fill="y")
        self.results.pack(side="left", fill="both", expand=True)
        self.results.bind("<Double-1>", self._on_result_open)
        self.results.bind("<Return>", self._on_result_open)
        return side

    def _apply_theme(self) -> None:
        """Aplica los colores del tema Ink; se puede volver a ejecutar con F5."""
        accent = "#" + self.accent_hex
        root = self.root
        root.configure(bg=INK["ink"])
        self.theme_text.set(f"{self.accent_name}  {accent}")

        style = ttk.Style()
        if "clam" in style.theme_names():
            style.theme_use("clam")  # permite colorear todos los widgets
        style.configure(".", font=self.fonts["body"], background=INK["ink"],
                        foreground=INK["fg"], bordercolor=INK["surface_2"])
        style.configure("TFrame", background=INK["ink"])
        style.configure("TLabel", background=INK["ink"], foreground=INK["fg"])
        style.configure("Title.TLabel", font=self.fonts["title"], foreground=INK["fg_strong"])
        style.configure("Subtitle.TLabel", font=self.fonts["subtitle"], foreground=accent)
        style.configure("Accent.TLabel", background=INK["ink"], foreground=accent,
                        font=self.fonts["subtitle"])
        style.configure("Dim.TLabel", background=INK["ink"], foreground=INK["dim"],
                        font=self.fonts["small"])
        style.configure("TSeparator", background=INK["surface_2"])

        style.configure("TButton", background=INK["surface"], foreground=INK["fg"],
                        bordercolor=INK["surface_2"], borderwidth=1, relief="flat", padding=(8, 6))
        style.map("TButton",
                  background=[("active", INK["surface_2"]), ("disabled", INK["surface"])],
                  foreground=[("active", INK["fg_strong"]), ("disabled", INK["dim"])])
        style.configure("Ghost.TButton", background=INK["ink"], foreground=INK["muted"],
                        bordercolor=INK["surface_2"], borderwidth=1, relief="flat", padding=(8, 6))
        style.map("Ghost.TButton",
                  background=[("active", INK["surface"]), ("disabled", INK["ink"])],
                  foreground=[("active", INK["fg_strong"]), ("disabled", INK["dim"])])
        style.configure("Accent.TButton", background=accent, foreground=INK["ink"],
                        bordercolor=accent, borderwidth=1, relief="flat", padding=(8, 6))
        style.map("Accent.TButton",
                  background=[("active", accent), ("disabled", INK["surface_2"])],
                  foreground=[("active", INK["ink"]), ("disabled", INK["dim"])])

        style.configure("TEntry", fieldbackground=INK["view"], foreground=INK["fg"],
                        bordercolor=INK["surface_2"], padding=6)
        style.configure("TCombobox", fieldbackground=INK["view"], background=INK["surface"],
                        foreground=INK["fg"], arrowcolor=INK["muted"], padding=5,
                        bordercolor=INK["surface_2"], lightcolor=INK["surface_2"],
                        darkcolor=INK["surface_2"])
        style.map("TCombobox",
                  fieldbackground=[("readonly", INK["view"])],
                  foreground=[("readonly", INK["fg"])],
                  selectbackground=[("readonly", INK["view"])],
                  selectforeground=[("readonly", INK["fg"])])
        root.option_add("*TCombobox*Listbox.background", INK["surface"])
        root.option_add("*TCombobox*Listbox.foreground", INK["fg"])
        root.option_add("*TCombobox*Listbox.selectBackground", accent)
        root.option_add("*TCombobox*Listbox.selectForeground", INK["ink"])
        root.option_add("*TCombobox*Listbox.font", self.fonts["body"])

        style.configure("TScale", background=INK["ink"], troughcolor=INK["surface_2"],
                        bordercolor=INK["surface_2"], lightcolor=accent, darkcolor=accent)
        style.configure("Horizontal.TProgressbar", background=accent, troughcolor=INK["surface"],
                        bordercolor=INK["surface"], lightcolor=accent, darkcolor=accent,
                        thickness=7)
        style.configure("Chapter.TLabel", background=INK["ink"], foreground=INK["muted"],
                        font=self.fonts["small"])
        style.configure("Treeview", background=INK["view"], fieldbackground=INK["view"],
                        foreground=INK["fg"], bordercolor=INK["surface_2"], borderwidth=0,
                        rowheight=24, font=self.fonts["small"])
        style.map("Treeview", background=[("selected", accent)],
                  foreground=[("selected", INK["ink"])])
        style.configure("Treeview.Heading", background=INK["surface"], foreground=INK["muted"],
                        bordercolor=INK["surface_2"], relief="flat", font=self.fonts["small"])
        style.map("Treeview.Heading", background=[("active", INK["surface_2"])])
        style.configure("TNotebook", background=INK["ink"], borderwidth=0)
        style.configure("TNotebook.Tab", background=INK["surface"], foreground=INK["muted"],
                        padding=(12, 5), borderwidth=0)
        style.map("TNotebook.Tab", background=[("selected", INK["surface_2"])],
                  foreground=[("selected", accent)])
        style.configure("TPanedwindow", background=INK["surface_2"])
        style.configure("Ink.Vertical.TScrollbar", background=INK["surface"],
                        troughcolor=INK["view"], bordercolor=INK["surface_2"],
                        arrowcolor=INK["muted"], relief="flat")

        self.text.configure(bg=INK["view"], fg=INK["fg"], font=self.fonts["reader"],
                            insertbackground=accent, selectbackground=accent,
                            selectforeground=INK["ink"], highlightbackground=INK["surface_2"],
                            highlightcolor=accent)
        mono = self.fonts["reader"][0]
        self.text.tag_configure("heading", foreground=accent, font=(mono, 12, "bold"),
                                spacing1=10, spacing3=6)
        self.text.tag_configure("code", background=INK["surface"], foreground=INK["muted"],
                                lmargin1=10, lmargin2=10, rmargin=10)
        self.text.tag_configure("found", background=blend(accent, INK["view"], 0.55),
                                foreground=INK["ink"])
        self.text.tag_configure("reading", background=blend(accent, INK["view"], 0.28),
                                foreground=INK["fg_strong"])
        self.text.tag_raise("sel")
        self.results.configure(bg=INK["view"], fg=INK["fg"], font=self.fonts["small"],
                               selectbackground=accent, selectforeground=INK["ink"],
                               highlightbackground=INK["surface_2"], highlightcolor=accent)
        self._refresh_toggles()

    def _refresh_toggles(self) -> None:
        for button, label, state in (
            (self.continuous_btn, "Leer hasta el final", self.continuous),
            (self.skip_btn, "Omitir encabezados", self.skip_enabled),
            (self.skip_index_btn, "Omitir índices", self.skip_index),
            (self.stop_chapter_btn, "Parar al acabar capítulo", self.stop_chapter),
        ):
            button.config(text=("● " if state else "○ ") + label,
                          style="Accent.TButton" if state else "Ghost.TButton")
        self.code_btn.config(text=f"Código: {CODE_LABELS[self.code_mode]}")

    def _bind_keys(self) -> None:
        bind = self.root.bind
        bind("<space>", lambda e: self._shortcut(self.toggle_play))
        bind("<Left>", lambda e: self._shortcut(self.previous_page))
        bind("<Right>", lambda e: self._shortcut(self.next_page))
        bind("<Up>", lambda e: self._shortcut(lambda: self.step_sentence(-1)))
        bind("<Down>", lambda e: self._shortcut(lambda: self.step_sentence(1)))
        bind("<plus>", lambda e: self._shortcut(lambda: self._nudge_speed(0.1)))
        bind("<equal>", lambda e: self._shortcut(lambda: self._nudge_speed(0.1)))
        bind("<minus>", lambda e: self._shortcut(lambda: self._nudge_speed(-0.1)))
        bind("<Escape>", lambda e: self._shortcut(self.stop_reading))
        bind("<Control-o>", lambda e: self.open_pdf())
        bind("<Control-g>", lambda e: (self.goto_entry.focus_set(), self.goto_entry.select_range(0, "end")))
        bind("<Control-c>", lambda e: self._copy_selection())
        bind("<Control-Left>", lambda e: self._shortcut(self.previous_chapter))
        bind("<Control-Right>", lambda e: self._shortcut(self.next_chapter))
        bind("<Control-t>", lambda e: self.toggle_side())
        bind("<Control-f>", lambda e: self.show_search())
        bind("<F5>", lambda e: self.refresh_theme())

    def _shortcut(self, action) -> None:
        # No secuestrar teclas mientras se escribe o se usa un desplegable / botón enfocado.
        focused = self.root.focus_get()
        if focused is not None and focused.winfo_class() in (
                "Entry", "TEntry", "TCombobox", "Combobox", "Spinbox", "TSpinbox",
                "Button", "TButton", "Treeview", "Listbox", "TNotebook"):
            return
        action()

    def _copy_selection(self) -> None:
        try:
            selected = self.text.get("sel.first", "sel.last")
        except tk.TclError:
            return
        self.root.clipboard_clear()
        self.root.clipboard_append(selected)

    def refresh_theme(self) -> None:
        self.accent_hex, self.accent_name = ink_accent()
        self._apply_theme()
        self.status.set(f"Tema Ink: {self.accent_name}  #{self.accent_hex}")

    # ── voz, velocidad y opciones ────────────────────────────────────────────────────────

    def _init_voice(self) -> None:
        saved = Path(self.settings.get("voice", "")) if self.settings.get("voice") else None
        for candidate in (saved, DEFAULT_MODEL):
            if candidate and candidate.is_file():
                self._add_voice(candidate, select=True)
                return
        if self.voices:
            self.voice_name.set(sorted(self.voices)[0])
        else:
            self.status.set("Sin voz de Piper. Ejecuta: ./ink piper-voice (o ink-piper-voice).")

    def _add_voice(self, path: Path, select: bool = False) -> None:
        name = next((n for n, p in self.voices.items() if p == path), None)
        if name is None:
            name = path.stem
            if name in self.voices:
                name = f"{path.parent.name}/{path.stem}"
            self.voices[name] = path
            self.voice_box.config(values=sorted(self.voices))
        if select:
            self.voice_name.set(name)

    def _model_path(self) -> Path | None:
        path = self.voices.get(self.voice_name.get())
        return path if path and path.is_file() else None

    def choose_model(self) -> None:
        path = filedialog.askopenfilename(
            title="Seleccionar modelo Piper",
            filetypes=[("Modelo Piper", "*.onnx"), ("Todos los archivos", "*.*")],
        )
        if path:
            self._add_voice(Path(path), select=True)
            self._on_voice()

    def _on_voice(self, _event=None) -> None:
        self.root.focus_set()
        self.voice_box.selection_clear()
        self._restart_if_active()
        self._sync_settings()

    def _on_speed(self, _value=None) -> None:
        speed = round(self.speed.get() / 0.05) * 0.05  # ttk.Scale no tiene «resolution»
        speed = min(SPEED_MAX, max(SPEED_MIN, speed))
        if abs(self.speed.get() - speed) > 1e-9:
            self.speed.set(speed)
        self.speed_text.set(f"Velocidad {speed:.2f}×")
        session = self.session
        if session and session.player:
            session.player.set_speed(speed)  # cambia al instante, sin regenerar audio

    def _nudge_speed(self, delta: float) -> None:
        self.speed.set(min(SPEED_MAX, max(SPEED_MIN, self.speed.get() + delta)))
        self._on_speed()

    def toggle_continuous(self) -> None:
        self.continuous = not self.continuous
        self._refresh_toggles()
        self._restart_if_active()

    def toggle_skip(self) -> None:
        self.skip_enabled = not self.skip_enabled
        self._refresh_toggles()
        if self.pdf_path:
            self._restart_if_active(rerender=True)

    def toggle_skip_index(self) -> None:
        self.skip_index = not self.skip_index
        self._refresh_toggles()
        self._sync_settings()

    def toggle_stop_chapter(self) -> None:
        self.stop_chapter = not self.stop_chapter
        self._refresh_toggles()
        self._sync_settings()

    def cycle_code_mode(self) -> None:
        """Código en el texto: avisar («Fragmento de código») → omitir → leer en voz alta."""
        self.code_mode = CODE_MODES[(CODE_MODES.index(self.code_mode) + 1) % len(CODE_MODES)]
        self._refresh_toggles()
        self._sync_settings()
        if self.pdf_path:
            self._restart_if_active(rerender=True)
        self.status.set(f"Bloques de código: {CODE_LABELS[self.code_mode]}.")

    def _on_sleep_choice(self, _event=None) -> None:
        self.root.focus_set()
        self.sleep_box.selection_clear()
        if self._sleep_job:
            self.root.after_cancel(self._sleep_job)
            self._sleep_job = None
        minutes = SLEEP_OPTIONS.get(self.sleep_var.get(), 0)
        self.sleep_deadline = time.monotonic() + minutes * 60 if minutes else None
        self._tick_sleep()

    def _tick_sleep(self) -> None:
        self._sleep_job = None
        if self.sleep_deadline is None:
            self.sleep_left.set("")
            return
        left = self.sleep_deadline - time.monotonic()
        if left <= 0:
            self.sleep_deadline = None
            self.sleep_var.set("Sin temporizador")
            self.sleep_left.set("")
            self._cancel_play_job()
            if self.session:
                self._end_session()
                self._save_progress(force=True)
            self.status.set("Temporizador cumplido: lectura detenida. ¡Buenas noches!")
            return
        minutes, seconds = divmod(int(left), 60)
        self.sleep_left.set(f"quedan {minutes}:{seconds:02d}")
        self._sleep_job = self.root.after(1000, self._tick_sleep)

    # ── documento ────────────────────────────────────────────────────────────────────────

    def _check_tools(self) -> bool:
        missing = [tool for tool in ("piper-tts", "pdftotext", "pdfinfo", "mpv")
                   if shutil.which(tool) is None]
        if missing:
            messagebox.showerror(
                "Faltan programas",
                "No encuentro: " + ", ".join(missing) +
                "\nInstálalos con:\nsudo pacman -S poppler mpv piper-tts",
            )
            return False
        return True

    def _startup_open(self, initial: str | None) -> None:
        path = initial or self.settings.get("last_file")
        if path and Path(path).is_file():
            self.load_pdf(path)

    def open_pdf(self) -> None:
        path = filedialog.askopenfilename(
            title="Seleccionar PDF",
            filetypes=[("Documentos PDF", "*.pdf"), ("Todos los archivos", "*.*")],
        )
        if path:
            self.load_pdf(path)

    @staticmethod
    def _pdftotext(pdf: str, page: int) -> str:
        # Sin -layout: el orden de lectura por defecto respeta mejor las columnas.
        result = subprocess.run(
            ["pdftotext", "-f", str(page), "-l", str(page), "-nopgbrk", "-enc", "UTF-8", pdf, "-"],
            capture_output=True, timeout=60,
        )
        if result.returncode != 0:
            raise RuntimeError(result.stderr.decode("utf-8", "replace").strip() or "Falló pdftotext.")
        return result.stdout.decode("utf-8", errors="replace")

    def _raw_page(self, pdf: str, page: int) -> str:
        """Texto bruto de una página: del índice en memoria si ya está, o con pdftotext."""
        book = self.book
        if book and book.texts and pdf == self.pdf_path and 1 <= page <= len(book.texts):
            return book.texts[page - 1]
        return self._pdftotext(pdf, page)

    def _page_data(self, pdf: str, page: int, skip: frozenset[str],
                   code_mode: str | None = None) -> PageData:
        mode = code_mode or self.code_mode
        key = (pdf, page, bool(skip), mode)
        with self.data_lock:
            hit = self.page_cache.get(key)
        if hit is not None:
            return hit
        data = prepare_page(self._raw_page(pdf, page), skip, mode)
        with self.data_lock:
            self.page_cache[key] = data
            while len(self.page_cache) > 24:
                self.page_cache.pop(next(iter(self.page_cache)))
        return data

    def _safe_page_data(self, page: int) -> PageData:
        try:
            return self._page_data(self.pdf_path or "", page, self._skip_now())
        except Exception:
            return PageData("", ())

    def _detect_headers(self, pdf: str, pages: int) -> frozenset[str]:
        if pages < 8:
            return frozenset()
        texts = []
        for number in sample_numbers(pages):
            try:
                texts.append(self._pdftotext(pdf, number))
            except (OSError, RuntimeError, subprocess.SubprocessError):
                continue
        return detect_running_lines(texts)

    @staticmethod
    def _pdftotext_all(pdf: str, pages: int) -> list[str] | None:
        """Todo el libro de una vez (una sola llamada a pdftotext); None si algo no cuadra."""
        try:
            result = subprocess.run(["pdftotext", "-enc", "UTF-8", pdf, "-"],
                                    capture_output=True, timeout=900)
        except (OSError, subprocess.SubprocessError):
            return None
        if result.returncode != 0:
            return None
        texts = result.stdout.decode("utf-8", errors="replace").split("\f")
        if len(texts) == pages + 1 and not texts[-1].strip():
            texts.pop()
        return texts if len(texts) == pages else None

    def _analyze_book(self, pdf: str, pages: int) -> BookInfo:
        """Texto, encabezados, páginas de índice y tabla de contenido (hilo secundario)."""
        info = BookInfo()
        info.texts = self._pdftotext_all(pdf, pages)
        if info.texts:
            info.folded = [fold(text) for text in info.texts]
            if pages >= 8:
                info.skip_lines = detect_running_lines(
                    [info.texts[n - 1] for n in sample_numbers(pages)])
            info.skip_pages = classify_pages(info.texts)
        else:
            info.skip_lines = self._detect_headers(pdf, pages)
        info.toc = load_outline(pdf, pages)
        info.toc_source = "marcadores" if info.toc else ""
        if not info.toc and info.texts:
            toc_pages = sorted(n for n, kind in info.skip_pages.items() if kind == "toc")
            info.toc = toc_from_text(info.texts, toc_pages)
            info.toc_source = "texto" if info.toc else ""
        return info

    def _analyze_async(self, token: int, path: str, pages: int) -> None:
        """Puede tardar unos segundos en libros grandes: se ejecuta fuera del hilo de Tk."""
        try:
            info = self._analyze_book(path, pages)
        except Exception:
            info = BookInfo()  # un fallo al analizar no debe impedir la lectura
        self.post(self._book_ready, token, info)

    def _book_ready(self, token: int, info: BookInfo) -> None:
        """Aplica el análisis y vuelve a renderizar la página actual."""
        if token != self._doc_token or self.pdf_path is None:
            return  # mientras analizaban se abrió otro libro: descartar este resultado
        self.book = info
        self.skip_lines = info.skip_lines
        self._set_toc(info.toc)
        with self.data_lock:
            self.page_cache.clear()
        if self.session is None:
            self.go_to_page(self.page, chunk=self.chunk, save=False, force=True)
        elif info.skip_lines:
            self._restart_if_active(rerender=True)  # los fragmentos cambian al quitar líneas
        parts = [f"Documento listo: {self.total_pages} páginas."]
        if info.toc:
            origin = ("marcadores del PDF" if info.toc_source == "marcadores"
                      else "reconstruido desde la página de contenido")
            parts.append(f"Índice: {len(info.toc)} entradas ({origin}).")
        else:
            parts.append("Sin índice detectado.")
        if info.skip_lines:
            parts.append(f"Se omiten {len(info.skip_lines)} encabezados/pies repetidos.")
        if info.skip_pages:
            parts.append(f"{len(info.skip_pages)} páginas de índice se saltan al leer seguido.")
        if not info.texts:
            parts.append("Búsqueda no disponible.")
        if self.session is None:
            self.status.set(" ".join(parts))

    def load_pdf(self, path: str) -> None:
        if not self._check_tools():
            return
        try:
            result = subprocess.run(["pdfinfo", path], capture_output=True, text=True, check=True)
            pages = next(
                int(line.split(":", 1)[1].strip())
                for line in result.stdout.splitlines()
                if line.startswith("Pages:")
            )
        except (OSError, subprocess.CalledProcessError, StopIteration, ValueError) as exc:
            messagebox.showerror("No se pudo abrir el PDF",
                                 f"No pude obtener el número de páginas.\n{exc}")
            return

        self._cancel_play_job()
        self._end_session()
        self._doc_token += 1
        token = self._doc_token
        self.status.set("Abriendo documento…")
        self.root.update_idletasks()
        self.pdf_path = path
        self.total_pages = pages
        with self.data_lock:
            self.page_cache.clear()
        self.skip_lines = frozenset()  # no arrastrar los encabezados del libro anterior
        self.book = None
        self.search_term = ""
        self.results.delete(0, "end")
        self.search_hits = []
        self.search_status.set("Busca en todo el libro (Ctrl+F).")
        self._set_toc([])
        self.toc_status.set("Analizando el libro…")

        saved = self.progress_data.get(progress_key(path), {})
        page = int(saved.get("page") or 1)
        chunk = int(saved.get("chunk") or 0)
        if not 1 <= page <= pages:
            page, chunk = 1, 0
        self.file_label.config(text=Path(path).name)
        self.go_to_page(page, chunk=chunk, save=False, force=True)

        notes = [f"Documento cargado: {pages} páginas."]
        if page > 1 or chunk > 0:
            notes.append(f"Reanudado en la página {page}.")
        self.settings["last_file"] = path
        self._save_progress(force=True)

        notes.append("Analizando índice, encabezados y texto…")
        self.status.set(" ".join(notes))
        threading.Thread(target=self._analyze_async, args=(token, path, pages),
                         daemon=True).start()

    # ── navegación ───────────────────────────────────────────────────────────────────────

    def _update_controls(self) -> None:
        ready = bool(self.pdf_path)
        active = self.session is not None
        self.play_btn.config(
            state="normal" if ready else "disabled",
            text="▶ Continuar" if active and self.paused else "Ⅱ Pausar" if active else "▶ Leer",
        )
        self.stop_btn.config(state="normal" if active else "disabled")
        self.prev_btn.config(state="normal" if ready and self.page > 1 else "disabled")
        self.next_btn.config(state="normal" if ready and self.page < self.total_pages else "disabled")
        self.sprev_btn.config(state="normal" if ready else "disabled")
        self.snext_btn.config(state="normal" if ready else "disabled")
        chapters = ready and bool(self.chapter_pages)
        self.pchap_btn.config(state="normal" if chapters else "disabled")
        self.nchap_btn.config(state="normal" if chapters else "disabled")
        self._update_chapter()
        if ready:
            n = len(self.current_data.chunks) if self.current_data else 0
            extra = f" · frase {min(self.chunk + 1, n)}/{n}" if n else ""
            self.page_label.set(f"Página {self.page} de {self.total_pages}{extra}")
        else:
            self.page_label.set("Página: —")
        self.book_progress["value"] = (100 * self.page / self.total_pages) if self.total_pages else 0

    def go_to_page(self, number: int, chunk: int = 0, save: bool = True,
                   force: bool = False) -> None:
        number = max(1, min(number, self.total_pages or 1))
        if force or number != self.page or self.current_data is None:
            self.page = number
            self._render_page()
        self.page, self.chunk = number, max(0, chunk)
        self._highlight(self.chunk if chunk else None)
        self._update_controls()
        if save:
            self._save_progress(force=True)

    def _render_page(self) -> None:
        if not self.pdf_path:
            return
        try:
            data = self._page_data(self.pdf_path, self.page, self._skip_now())
        except Exception as exc:
            data = PageData(f"(No se pudo extraer el texto: {exc})", ())
        self.current_data = data
        self.text.configure(state="normal")
        self.text.delete("1.0", "end")
        self.text.insert(
            "1.0",
            data.text or "(Esta página no contiene texto extraíble. Si es un escaneo, "
                         "prueba antes con ocrmypdf.)")
        for kind, start, end in data.marks:   # código y títulos
            self.text.tag_add(kind, f"1.0+{start}c", f"1.0+{end}c")
        self.text.configure(state="disabled")
        self.text.yview_moveto(0)
        self._apply_found()

    def _highlight(self, idx: int | None) -> None:
        self.text.tag_remove("reading", "1.0", "end")
        data = self.current_data
        if idx is None or not data or not 0 <= idx < len(data.chunks):
            return
        chunk = data.chunks[idx]
        start, end = f"1.0+{chunk.start}c", f"1.0+{chunk.end}c"
        self.text.tag_add("reading", start, end)
        self.text.see(end)
        self.text.see(start)

    def _navigate(self, page: int, chunk: int = 0) -> None:
        """Mueve el cursor de lectura; si se estaba leyendo, retoma desde ahí."""
        resume = self.session is not None or self._play_job is not None
        self._cancel_play_job()
        self._end_session()
        self.go_to_page(page, chunk=chunk)
        if resume:  # pequeño retardo: varias pulsaciones seguidas generan una sola lectura
            self._play_job = self.root.after(250, self._play_after_nav)

    def _play_after_nav(self) -> None:
        self._play_job = None
        self.start_reading()

    def _cancel_play_job(self) -> None:
        if self._play_job:
            self.root.after_cancel(self._play_job)
            self._play_job = None

    def next_page(self) -> None:
        if self.pdf_path and self.page < self.total_pages:
            self._navigate(self.page + 1)

    def previous_page(self) -> None:
        if self.pdf_path and self.page > 1:
            self._navigate(self.page - 1)

    def _on_goto(self, _event=None) -> None:
        self.root.focus_set()
        if not self.pdf_path:
            return
        try:
            number = int(self.goto_var.get().strip())
        except ValueError:
            self.status.set("Escribe un número de página.")
            return
        self.goto_var.set("")
        self._navigate(max(1, min(number, self.total_pages)))

    def step_sentence(self, delta: int) -> None:
        """Salta a la frase anterior/siguiente que se lea (sin pararse en código omitido)."""
        if not self.pdf_path:
            return
        page, chunk = self.page, self.chunk + delta
        for _ in range(60):
            data = self._safe_page_data(page)
            if chunk >= len(data.chunks):          # pasar a la página siguiente
                if page >= self.total_pages:
                    return
                page, chunk = page + 1, 0
                continue
            if chunk < 0:                          # volver a la página anterior
                if page <= 1:
                    chunk = 0
                    break
                page -= 1
                chunk = len(self._safe_page_data(page).chunks) - 1
                continue
            if data.chunks[chunk].speak:
                break
            chunk += delta                         # fragmento mudo (código omitido): seguir
        self._navigate(page, max(0, chunk))

    def next_chapter(self) -> None:
        if not (self.pdf_path and self.chapter_pages):
            return
        k = bisect.bisect_right(self.chapter_pages, self.page)
        if k < len(self.chapter_pages):
            self._navigate(self.chapter_pages[k])
        else:
            self.status.set("Estás en el último capítulo.")

    def previous_chapter(self) -> None:
        """Al principio del capítulo actual; si ya estás ahí, al del anterior."""
        if not (self.pdf_path and self.chapter_pages):
            return
        k = bisect.bisect_right(self.chapter_pages, self.page) - 1
        if k >= 0 and self.chapter_pages[k] < self.page:
            self._navigate(self.chapter_pages[k])
        elif k >= 1:
            self._navigate(self.chapter_pages[k - 1])
        elif self.page > 1:
            self._navigate(1)

    # ── índice, capítulos y búsqueda ─────────────────────────────────────────────────────

    def _set_toc(self, toc: list[TocEntry]) -> None:
        self.toc = toc
        self._toc_order = sorted(range(len(toc)), key=lambda i: (toc[i].page, i))
        self._toc_pages = [toc[i].page for i in self._toc_order]
        self.chapter_pages = sorted({e.page for e in chapter_entries(toc)})
        self._toc_idx = None
        self.tree.delete(*self.tree.get_children())
        stack: list[tuple[int, str]] = []
        small = len(toc) <= 60
        for i, entry in enumerate(toc):
            while stack and stack[-1][0] >= entry.level:
                stack.pop()
            parent = stack[-1][1] if stack else ""
            iid = str(i)
            self.tree.insert(parent, "end", iid=iid, text=entry.title, values=(entry.page,),
                             open=small)
            stack.append((entry.level, iid))
        if toc:
            self.toc_status.set(f"{len(toc)} entradas · doble clic para ir · "
                                f"{len(self.chapter_pages)} capítulos")
        elif self.book is not None:
            self.toc_status.set("Este PDF no trae marcadores y no encontré una página de "
                                "contenido reconocible.")
        self._update_controls()

    def _toc_index_for(self, page: int) -> int | None:
        k = bisect.bisect_right(self._toc_pages, page) - 1
        return self._toc_order[k] if k >= 0 else None

    def _update_chapter(self) -> None:
        """Muestra dónde estás (capítulo/sección) y lo marca en el panel de índice."""
        idx = self._toc_index_for(self.page) if self.pdf_path and self.toc else None
        if idx is None:
            self.chapter_label.set("")
            return
        title = self.toc[idx].title
        self.chapter_label.set(title if len(title) <= 110 else title[:107] + "…")
        if idx != self._toc_idx:
            self._toc_idx = idx
            if self.tree.exists(str(idx)):
                self.tree.selection_set(str(idx))
                self.tree.see(str(idx))

    def _on_tree_open(self, _event=None) -> None:
        selected = self.tree.selection()
        if selected:
            self.root.focus_set()
            self._navigate(self.toc[int(selected[0])].page)

    def toggle_side(self) -> None:
        if self.side_visible:
            self.paned.forget(self.side)
        else:
            self.paned.insert(0, self.side, weight=0)
            self.root.after(60, self._place_sash)
        self.side_visible = not self.side_visible
        self._sync_settings()

    def _place_sash(self) -> None:
        try:
            self.paned.sashpos(0, 330)
        except tk.TclError:
            pass

    def show_search(self) -> None:
        if not self.side_visible:
            self.toggle_side()
        self.notebook.select(1)
        self.search_entry.focus_set()
        self.search_entry.select_range(0, "end")

    @staticmethod
    def _query_pattern(query: str) -> re.Pattern:
        words = fold(query).split()
        return re.compile(r"\s+".join(re.escape(w) for w in words))

    def _on_search(self, _event=None) -> None:
        query = self.search_var.get().strip()
        self.results.delete(0, "end")
        self.search_hits = []
        self.search_term = query if len(query) >= 2 else ""
        book = self.book
        if not self.pdf_path:
            self.search_status.set("Abre un libro primero.")
        elif book is None:
            self.search_status.set("Todavía se está indexando el libro…")
        elif not (book.texts and book.folded):
            self.search_status.set("Búsqueda no disponible: no se pudo extraer el texto.")
        elif not self.search_term:
            self.search_status.set("Escribe al menos 2 letras.")
        else:
            pattern = self._query_pattern(query)
            limit, pages_hit = 400, set()
            for number, folded in enumerate(book.folded, 1):
                for count, m in enumerate(pattern.finditer(folded)):
                    if count >= 3 or len(self.search_hits) >= limit:
                        break
                    raw = book.texts[number - 1]
                    snippet = re.sub(r"\s+", " ", raw[max(0, m.start() - 35):m.end() + 55]).strip()
                    self.results.insert("end", f"p.{number:<4} …{snippet}…")
                    self.search_hits.append(number)
                    pages_hit.add(number)
                if len(self.search_hits) >= limit:
                    break
            if not self.search_hits:
                self.search_status.set(f"«{query}»: sin coincidencias.")
            else:
                more = " (se muestran las primeras)" if len(self.search_hits) >= limit else ""
                self.search_status.set(
                    f"«{query}»: {len(pages_hit)} páginas{more}. Doble clic para ir.")
        self._apply_found()

    def _on_result_open(self, _event=None) -> None:
        selected = self.results.curselection()
        if selected and selected[0] < len(self.search_hits):
            self.root.focus_set()
            self._navigate(self.search_hits[selected[0]])

    def _apply_found(self) -> None:
        """Resalta en el texto de la página las coincidencias de la última búsqueda."""
        self.text.tag_remove("found", "1.0", "end")
        data = self.current_data
        if not (self.search_term and data and data.text):
            return
        for m in self._query_pattern(self.search_term).finditer(fold(data.text)):
            self.text.tag_add("found", f"1.0+{m.start()}c", f"1.0+{m.end()}c")

    def _auto_skip_pages(self) -> frozenset[int]:
        """Páginas de índice que se saltan al avanzar solo (la de partida se lee siempre)."""
        book = self.book
        return frozenset(book.skip_pages) if (self.skip_index and book) else frozenset()

    def _chapter_stops(self) -> frozenset[int]:
        return frozenset(self.chapter_pages) if self.stop_chapter else frozenset()

    def _on_text_double_click(self, event) -> None:
        data = self.current_data
        if not data or not data.chunks:
            return
        offset = len(self.text.get("1.0", self.text.index(f"@{event.x},{event.y}")))
        idx = next((i for i, c in enumerate(data.chunks) if offset <= c.end), len(data.chunks) - 1)
        self._cancel_play_job()
        self._end_session()
        self.chunk = idx
        self._highlight(idx)
        self.start_reading()

    # ── progreso ─────────────────────────────────────────────────────────────────────────

    def _sync_settings(self) -> None:
        model = self._model_path()
        self.settings.update({
            "speed": round(self.speed.get(), 2),
            "voice": str(model) if model else self.settings.get("voice", ""),
            "continuous": self.continuous,
            "skip_headers": self.skip_enabled,
            "skip_index": self.skip_index,
            "stop_chapter": self.stop_chapter,
            "code_mode": self.code_mode,
            "side": self.side_visible,
        })

    def _save_progress(self, force: bool = False) -> None:
        now = time.monotonic()
        if not force and now - self._last_save < 2.0:
            return
        self._last_save = now
        self._sync_settings()
        if self.pdf_path:
            self.progress_data[progress_key(self.pdf_path)] = {
                "file": self.pdf_path,
                "name": Path(self.pdf_path).name,
                "page": self.page,
                "chunk": self.chunk,
                "pages": self.total_pages,
            }
        save_progress(self.progress_data)

    # ── audio: sesiones de lectura ───────────────────────────────────────────────────────

    def toggle_play(self) -> None:
        if not self.pdf_path:
            return
        session = self.session
        if session is None:
            self._cancel_play_job()
            self.start_reading()
        elif session.player is not None:
            self.paused = not self.paused
            session.player.set_pause(self.paused)
            self.status.set("Lectura pausada." if self.paused else f"Leyendo · página {self.page}…")
            self._update_controls()
            if self.paused:
                self._save_progress(force=True)

    def stop_reading(self) -> None:
        if self.session is None and self._play_job is None:
            return
        self._cancel_play_job()
        self._end_session()
        self._save_progress(force=True)
        self.status.set("Lectura detenida. Se retomará desde la frase actual.")

    def _restart_if_active(self, rerender: bool = False) -> None:
        active = self.session is not None
        self._cancel_play_job()
        self._end_session()
        if rerender:
            self.go_to_page(self.page, chunk=self.chunk, save=False, force=True)
        if active:
            self.start_reading()

    def _end_session(self) -> None:
        session, self.session = self.session, None
        self.paused = False
        if session:
            session.shutdown()
        self._update_controls()

    def start_reading(self) -> None:
        if not self.pdf_path:
            return
        model = self._model_path()
        if model is None:
            messagebox.showerror("Voz no encontrada",
                                 "Elige una voz de Piper (.onnx) con «Elegir…».")
            return
        if not self._check_tools():
            return
        self._end_session()
        self.token += 1
        session = Session(self.token, self.pdf_path, self.total_pages, str(model),
                          self.page, self.chunk, self.continuous, self._skip_now(),
                          self.code_mode)
        self.session = session
        self._update_controls()
        self.status.set("Preparando audio…")
        threading.Thread(target=self._run_session, args=(session,), daemon=True).start()

    def _run_session(self, s: Session) -> None:
        """Hilo generador: sintetiza por delante y va encolando los WAV en mpv."""
        try:
            player = MpvPlayer(str(self.sock_dir / f"mpv-{s.token}.sock"),
                               lambda msg: self._mpv_event(s, msg))
            player.start(self.speed.get())
            with s.lock:
                s.player = player
                stopped = s.stop.is_set()
            if stopped:
                player.shutdown()
                return

            page, first = s.page, s.chunk
            reason: str | None = None
            while not s.stop.is_set():
                data = self._page_data(s.pdf, page, s.skip, s.code_mode)
                for index in range(first, len(data.chunks)):
                    speak = data.chunks[index].speak
                    if not speak:
                        continue
                    while len(s.items) - s.finished >= LOOKAHEAD and not s.stop.wait(0.1):
                        pass
                    if s.stop.is_set():
                        return
                    if len(s.items) - s.finished <= 0:
                        self.post(self._status_if_current, s, "Generando audio…")
                    wav = self._synth(s, speak)
                    if wav is None:
                        return
                    s.items.append(Item(page, index, wav))  # antes de encolar: el evento lo busca
                    player.append(wav)
                if not s.continuous or page >= s.total:
                    break
                nxt, skipped = page + 1, self._auto_skip_pages()
                while nxt <= s.total and nxt in skipped:
                    nxt += 1   # contenido e índice alfabético no se leen en voz alta
                if nxt > s.total:
                    break
                if nxt in self._chapter_stops():
                    s.resume_page, reason = nxt, "chapter"
                    break
                page, first = nxt, 0
            s.reason = (reason or ("end" if s.continuous else "page")) if s.items else "empty"
            s.gen_done = True
            self._maybe_finish(s)
        except Exception as exc:
            if not s.stop.is_set():
                self.post(self._session_failed, s, str(exc))

    def _synth(self, s: Session, speak: str) -> Path | None:
        key = hashlib.sha1(f"{s.model}\0{speak}".encode("utf-8")).hexdigest()[:20]
        wav = self.audio_dir / f"{key}.wav"
        if wav.is_file():
            os.utime(wav)
            return wav
        # El PID evita que dos lanzamientos se pisemos el fichero temporal al sintetizar.
        part = self.audio_dir / f"{key}.{os.getpid()}.part.wav"
        cmd = ["piper-tts", "-m", s.model, "-f", str(part)]
        config = Path(s.model).with_suffix(".onnx.json")
        if config.is_file():
            cmd += ["-c", str(config)]
        proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL,
                                stderr=subprocess.PIPE, text=True, encoding="utf-8")
        with s.lock:
            s.gen_proc = proc
        try:
            _, err = proc.communicate(speak + "\n", timeout=180)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.communicate()
            raise RuntimeError("Piper tardó demasiado en generar el audio.")
        finally:
            with s.lock:
                if s.gen_proc is proc:
                    s.gen_proc = None
        if s.stop.is_set():
            part.unlink(missing_ok=True)
            return None
        if proc.returncode != 0:
            part.unlink(missing_ok=True)
            raise RuntimeError((err or "").strip()[-400:] or "Piper no pudo generar el audio.")
        if not part.is_file() or part.stat().st_size == 0:
            raise RuntimeError("Piper no produjo audio.")
        part.replace(wav)
        self._trim_cache()
        return wav

    def _trim_cache(self) -> None:
        files = sorted((p for p in self.audio_dir.glob("*.wav") if ".part.wav" not in p.name),
                       key=lambda p: p.stat().st_mtime)
        recent = time.time() - 120  # no borrar lo que se acaba de generar o se está oyendo
        for old in files[:-CACHE_MAX_FILES]:
            try:
                if old.stat().st_mtime < recent:
                    old.unlink(missing_ok=True)
            except OSError:
                pass

    def _mpv_event(self, s: Session, msg: dict) -> None:
        """Eventos de mpv (hilo lector): qué fragmento suena y cuándo terminó cada uno."""
        if s.stop.is_set():
            return
        event = msg.get("event")
        if event == "start-file":
            index = s.started
            s.started += 1
            if index < len(s.items):
                self.post(self._on_chunk_start, s, s.items[index])
        elif event == "end-file":
            s.finished += 1
            self._maybe_finish(s)
        elif event == "closed":
            self.post(self._session_failed, s, "mpv se detuvo inesperadamente.")

    def _maybe_finish(self, s: Session) -> None:
        if s.stop.is_set() or not s.gen_done or s.finished < len(s.items):
            return
        with s.lock:
            if s.done:
                return
            s.done = True
        self.post(self._session_done, s)

    # ── callbacks en el hilo de Tk ───────────────────────────────────────────────────────

    def _status_if_current(self, s: Session, text: str) -> None:
        if s is self.session and not self.paused:
            self.status.set(text)

    def _on_chunk_start(self, s: Session, item: Item) -> None:
        if s is not self.session:
            return
        if item.page != self.page or self.current_data is None:
            self.page = item.page
            self._render_page()
        self.chunk = item.idx
        self._highlight(item.idx)
        self._update_controls()
        if not self.paused:
            self.status.set(f"Leyendo · página {item.page} de {self.total_pages}")
        self._save_progress()

    def _session_done(self, s: Session) -> None:
        if s is not self.session:
            return
        self.session = None
        self.paused = False
        s.shutdown()
        if s.reason in ("end", "page", "chapter"):
            self.chunk = 0
            self._highlight(None)
        if s.reason == "chapter" and s.resume_page:
            self.go_to_page(s.resume_page, save=False)   # listo para seguir con el siguiente
        self._update_controls()
        self._save_progress(force=True)
        self.status.set({
            "end": "Fin del documento. ¡Buen trabajo!",
            "page": "Página terminada. Pulsa «Leer» para repetirla o → para avanzar.",
            "chapter": "Capítulo terminado. Pulsa «Leer» para empezar el siguiente.",
            "empty": "No hay texto extraíble aquí (¿es un escaneo? prueba con ocrmypdf).",
        }.get(s.reason, "Listo."))

    def _session_failed(self, s: Session, message: str) -> None:
        if s is not self.session:
            return
        self._end_session()
        self.status.set("Error de lectura.")
        messagebox.showerror("Error", message)

    def close(self) -> None:
        self.closed = True
        self._cancel_play_job()
        self._end_session()
        self._save_progress(force=True)
        # Los WAV se quedan en la caché para el próximo lanzamiento; solo limpiamos los nuestros.
        for part in self.audio_dir.glob(f"*.{os.getpid()}.part.wav"):
            part.unlink(missing_ok=True)
        shutil.rmtree(self.sock_dir, ignore_errors=True)
        self.root.destroy()


def main() -> None:
    root = tk.Tk()
    PiperPDFReader(root, sys.argv[1] if len(sys.argv) > 1 else None)
    root.mainloop()


if __name__ == "__main__":
    main()
