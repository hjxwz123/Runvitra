#!/usr/bin/env python3
"""界面文字的多语言工具。

源代码里的界面文字写成简体中文并用 L("…") 包起来；英文译文在
Sources/RunvitraCore/Translations.swift。

  scripts/l10n.py keys            列出源代码里所有 L("…") 的查找键（插值记作 %@）
  scripts/l10n.py check           检查每个键都有英文译文、占位符数量一致（CI 运行）
  scripts/l10n.py wrap <文件…>    把含中文的字符串字面量包进 L(…)（一次性迁移用）
  scripts/l10n.py generate <json> 由 {键: 译文} 的 JSON 生成 Translations.swift
  scripts/l10n.py add <键> <译文>  添加或修改一条译文
  scripts/l10n.py prune            删除源代码里已不再使用的译文
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCES = os.path.join(ROOT, "Sources")
TRANSLATIONS = os.path.join(SOURCES, "RunvitraCore", "Translations.swift")
# 不参与：自检驱动（检查结果是给开发者看的日志）、译文表本身。
SKIP_FILES = {"SnapshotDriver.swift", "Translations.swift"}

CJK = re.compile(r"[\u3000-\u303f\u4e00-\u9fff\uff00-\uffef]")


class Literal:
    """一个普通字符串字面量 "…"：start/end 是包括引号的位置；parts 是 (kind, text) 列表。"""

    def __init__(self, start, end, parts):
        self.start, self.end, self.parts = start, end, parts

    @property
    def key(self):
        return "".join(text if kind == "lit" else "%@" for kind, text in self.parts)

    @property
    def has_cjk(self):
        return any(kind == "lit" and CJK.search(text) for kind, text in self.parts)


def scan(src, i=0, end=None, out=None, stop_at_paren=False):
    """扫描 Swift 代码，收集字符串字面量（含插值里嵌套的）。返回 (位置, 字面量列表)。"""
    if out is None:
        out = []
    if end is None:
        end = len(src)
    depth = 0
    while i < end:
        c = src[i]
        if src.startswith("//", i):
            j = src.find("\n", i)
            i = end if j < 0 else j
            continue
        if src.startswith("/*", i):
            level, i = 1, i + 2
            while i < end and level:
                if src.startswith("/*", i):
                    level, i = level + 1, i + 2
                elif src.startswith("*/", i):
                    level, i = level - 1, i + 2
                else:
                    i += 1
            continue
        if src.startswith('"""', i):
            j = src.find('"""', i + 3)
            i = end if j < 0 else j + 3
            continue
        if c == "#" and i + 1 < end and src[i + 1] in '#"':
            # 原始字符串 #"…"#：不处理。
            hashes = 0
            while src[i + hashes] == "#":
                hashes += 1
            if src[i + hashes] == '"':
                close = '"' + "#" * hashes
                j = src.find(close, i + hashes + 1)
                i = end if j < 0 else j + len(close)
                continue
        if c == '"':
            i = read_literal(src, i, out)
            continue
        if stop_at_paren:
            if c == "(":
                depth += 1
            elif c == ")":
                if depth == 0:
                    return i, out
                depth -= 1
        i += 1
    return i, out


def read_literal(src, i, out):
    start = i
    i += 1
    parts, buf = [], ""
    nested = []
    while True:
        c = src[i]
        if c == "\\":
            if src[i + 1] == "(":
                if buf:
                    parts.append(("lit", buf))
                    buf = ""
                code_start = i + 2
                j, inner = scan(src, code_start, stop_at_paren=True)
                nested.extend(inner)
                parts.append(("code", src[code_start:j]))
                i = j + 1
                continue
            buf += src[i:i + 2]
            i += 2
            continue
        if c == '"':
            break
        if c == "\n":
            raise ValueError(f"unterminated string at {start}")
        buf += c
        i += 1
    if buf:
        parts.append(("lit", buf))
    out.append(Literal(start, i + 1, parts))
    out.extend(nested)
    return i + 1


def preceded_by_L(src, pos):
    j = pos - 1
    while j >= 0 and src[j] in " \t":
        j -= 1
    if j < 1 or src[j] != "(" or src[j - 1] != "L":
        return False
    return j < 2 or not (src[j - 2].isalnum() or src[j - 2] in "_.")


def swift_files():
    for base, _, files in os.walk(SOURCES):
        for f in sorted(files):
            if f.endswith(".swift") and f not in SKIP_FILES:
                yield os.path.join(base, f)


def unescape(key):
    """Swift 字面量里的转义 → 实际文字（译文表按实际文字查找）。"""
    out, i = "", 0
    while i < len(key):
        if key[i] == "\\" and i + 1 < len(key):
            nxt = key[i + 1]
            out += {"n": "\n", "t": "\t", '"': '"', "\\": "\\", "'": "'", "0": "\0"}.get(nxt, nxt)
            i += 2
        else:
            out += key[i]
            i += 1
    return out


def wrapped_keys():
    keys = {}
    for path in swift_files():
        src = open(path, encoding="utf-8").read()
        _, lits = scan(src)
        for lit in lits:
            if preceded_by_L(src, lit.start):
                keys.setdefault(unescape(lit.key), set()).add(os.path.relpath(path, ROOT))
    return keys


def wrap(paths):
    total = 0
    for path in paths:
        src = open(path, encoding="utf-8").read()
        _, lits = scan(src)
        targets = [l for l in lits if l.has_cjk and not preceded_by_L(src, l.start)]
        # 插入点从后往前处理，嵌套的字面量（插值里的）不会让外层的位置错开。
        inserts = [(l.end, 0, ")") for l in targets] + [(l.start, 1, "L(") for l in targets]
        for pos, _, text in sorted(inserts, reverse=True):
            src = src[:pos] + text + src[pos:]
        if targets:
            open(path, "w", encoding="utf-8").write(src)
            total += len(targets)
            print(f"{len(targets):4d} {os.path.relpath(path, ROOT)}")
    print(f"wrapped {total}")


PLACEHOLDER = re.compile(r"%(?:\d+\$)?@|%[-+ 0#]*\d*(?:\.\d+)?(?:ll|l|h)?[dfsuxXg]")


def placeholders(text):
    return sorted(re.sub(r"\d+\$", "", p) for p in PLACEHOLDER.findall(text))


def load_translations():
    """读取 Translations.swift 里的 {键: 译文}。"""
    src = open(TRANSLATIONS, encoding="utf-8").read()
    _, lits = scan(src)
    lits = [l for l in lits if l.start > src.find("[")]
    table = {}
    for k, v in zip(lits[0::2], lits[1::2]):
        table[unescape(k.key)] = unescape(v.key)
    return table


def swift_escape(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t")


def generate(json_path=None, table=None):
    if table is None:
        table = json.load(open(json_path, encoding="utf-8"))
    lines = [
        "// 由 scripts/l10n.py generate 生成：界面文字的英文译文。",
        "// 键是源代码里 L(\"…\") 的简体中文原文，插值记作 %@。",
        "// 新增界面文字后补上译文；CI 运行 `scripts/l10n.py check` 检查是否有遗漏。",
        "",
        "enum Translations {",
        "    static let en: [String: String] = [",
    ]
    for k in sorted(table):
        lines.append(f'        "{swift_escape(k)}": "{swift_escape(table[k])}",')
    lines += ["    ]", "}", ""]
    open(TRANSLATIONS, "w", encoding="utf-8").write("\n".join(lines))
    print(f"{len(table)} translations → {os.path.relpath(TRANSLATIONS, ROOT)}")


def check():
    keys = wrapped_keys()
    table = load_translations()
    problems = []
    for k, files in sorted(keys.items()):
        if k not in table:
            problems.append(f"缺少译文：{k!r}（{', '.join(sorted(files))}）")
        elif placeholders(k) != placeholders(table[k]):
            problems.append(f"占位符不一致：{k!r} → {table[k]!r}")
    unused = sorted(set(table) - set(keys))
    for p in problems:
        print(p)
    print(f"{len(keys)} keys, {len(table)} translations, {len(problems)} problems, {len(unused)} unused")
    if unused:
        print("unused: " + " | ".join(unused[:20]))
    return 1 if problems else 0


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "check"
    if cmd == "keys":
        for k, files in sorted(wrapped_keys().items(), key=lambda kv: (sorted(kv[1])[0], kv[0])):
            print(json.dumps({"key": k, "files": sorted(files)}, ensure_ascii=False))
    elif cmd == "wrap":
        wrap(sys.argv[2:] or list(swift_files()))
    elif cmd == "generate":
        generate(sys.argv[2])
    elif cmd == "prune":
        keys = wrapped_keys()
        table = load_translations()
        generate(table={k: v for k, v in table.items() if k in keys})
    elif cmd == "add":
        table = load_translations()
        for k, v in zip(sys.argv[2::2], sys.argv[3::2]):
            table[k] = v
        generate(table=table)
    else:
        sys.exit(check())
