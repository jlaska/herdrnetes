"""A small stdlib-only YAML reader for the block-style subset that `kubectl kustomize` and this repository's manifests use.

Supported: block mappings and sequences (including sequences at the same indent as their parent key), plain and quoted scalars,
flow `[]`/`{}` of simple values, `|`/`>` block scalars, comments, `---` documents. Not supported (raises ValueError): anchors,
tags, multi-line plain/quoted scalars, complex keys. It exists so the policy tests need no PyYAML dependency.
"""
from __future__ import annotations

import json
import re
from typing import Any

_INT = re.compile(r"-?(0|[1-9][0-9]*)")


def _strip_comment(line: str) -> str:
    quote = ""
    for i, ch in enumerate(line):
        if quote:
            if ch == quote:
                quote = ""
        elif ch in "\"'" and (i == 0 or line[i - 1] in " \t[{,:-"):
            quote = ch
        elif ch == "#" and (i == 0 or line[i - 1] in " \t"):
            return line[:i].rstrip()
    return line.rstrip()


def _scalar(s: str) -> Any:
    s = s.strip()
    if s == "" or s in ("null", "~"):
        return None
    if s in ("true", "false"):
        return s == "true"
    if s[0] == '"':
        if s[-1] != '"' or len(s) < 2:
            raise ValueError(f"unsupported scalar: {s!r}")
        return json.loads(s)
    if s[0] == "'":
        if s[-1] != "'" or len(s) < 2:
            raise ValueError(f"unsupported scalar: {s!r}")
        return s[1:-1].replace("''", "'")
    if s[0] in "[{":
        return _flow(s)
    if _INT.fullmatch(s):
        return int(s)
    if s[0] in "&*!|>%@`":
        raise ValueError(f"unsupported scalar: {s!r}")
    return s


def _flow(s: str) -> Any:
    try:
        return json.loads(s)
    except json.JSONDecodeError:
        pass
    if s in ("[]", "{}"):
        return [] if s == "[]" else {}
    if s[0] == "[" and s[-1] == "]":
        return [_scalar(p) for p in _split_flow(s[1:-1])]
    raise ValueError(f"unsupported flow value: {s!r}")


def _split_flow(body: str) -> list[str]:
    parts, cur, quote = [], "", ""
    for ch in body:
        if quote:
            cur += ch
            quote = "" if ch == quote else quote
        elif ch in "\"'":
            quote = ch
            cur += ch
        elif ch == ",":
            parts.append(cur)
            cur = ""
        else:
            cur += ch
    if cur.strip():
        parts.append(cur)
    return parts


def _split_key(text: str) -> tuple[str, str] | None:
    """Split `key: value`; None when `text` is not a mapping entry."""
    if text[0] in "\"'":
        q = text[0]
        end = text.find(q, 1)
        if end > 0 and text[end + 1 : end + 2] == ":" and text[end + 2 : end + 3] in ("", " "):
            return text[1:end], text[end + 2 :].strip()
        return None
    m = re.match(r"([^\s:\[\]{},&*!|>#'\"%@`][^:]*?):(?: +(.*))?$", text)
    if not m:
        return None
    return m.group(1).strip(), (m.group(2) or "").strip()


class _Parser:
    def __init__(self, text: str) -> None:
        self.raw = text.splitlines()
        self.lines: list[tuple[int, str, int]] = []  # (indent, content, raw index)
        for i, r in enumerate(self.raw):
            c = _strip_comment(r)
            if c.strip():
                self.lines.append((len(c) - len(c.lstrip(" ")), c.strip(), i))
        self.pos = 0

    def parse(self) -> Any:
        if not self.lines:
            return None
        return self.node(self.lines[0][0])

    def node(self, indent: int) -> Any:
        _, content, _ = self.lines[self.pos]
        if content == "-" or content.startswith("- "):
            return self.seq(indent)
        return self.mapping(indent)

    def seq(self, indent: int) -> list[Any]:
        out: list[Any] = []
        while self.pos < len(self.lines):
            ind, content, _ = self.lines[self.pos]
            if ind != indent or not (content == "-" or content.startswith("- ")):
                break
            rest = content[1:].strip()
            if not rest:
                self.pos += 1
                out.append(self.child(indent) if self.pos < len(self.lines) and self.lines[self.pos][0] > indent else None)
            elif _split_key(rest) is not None and rest[0] not in "[{":
                # inline mapping start: re-indent the first entry to the column of `rest`
                col = indent + (len(content) - len(rest))
                self.lines[self.pos] = (col, rest, self.lines[self.pos][2])
                out.append(self.mapping(col))
            else:
                self.pos += 1
                out.append(_scalar(self.continued(rest, indent)))
        return out

    def continued(self, val: str, indent: int) -> str:
        """Join the deeper-indented continuation lines of a multi-line plain or quoted scalar."""
        if val[0] in "[{|>":
            return val
        while self.pos < len(self.lines) and self.lines[self.pos][0] > indent:
            val += " " + self.lines[self.pos][1]
            self.pos += 1
        return val

    def child(self, indent: int) -> Any:
        return self.node(self.lines[self.pos][0])

    def mapping(self, indent: int) -> dict[str, Any]:
        out: dict[str, Any] = {}
        while self.pos < len(self.lines):
            ind, content, rawi = self.lines[self.pos]
            if ind != indent:
                if ind > indent:
                    raise ValueError(f"unexpected indent at line {rawi + 1}: {content!r}")
                break
            if content == "-" or content.startswith("- "):
                break
            kv = _split_key(content)
            if kv is None:
                raise ValueError(f"line {rawi + 1}: not a mapping entry: {content!r}")
            key, val = kv
            if key in out:
                raise ValueError(f"line {rawi + 1}: duplicate key {key!r}")
            self.pos += 1
            if val and val[0] in "|>":
                out[key] = self.block_scalar(val, rawi, indent)
            elif val:
                out[key] = _scalar(self.continued(val, indent))
            elif self.pos < len(self.lines):
                nind, ncont, _ = self.lines[self.pos]
                if nind > indent or (nind == indent and (ncont == "-" or ncont.startswith("- "))):
                    out[key] = self.node(nind)
                else:
                    out[key] = None
            else:
                out[key] = None
        return out

    def block_scalar(self, header: str, rawi: int, indent: int) -> str:
        chomp = "-" if "-" in header else "+" if "+" in header else ""
        folded = header[0] == ">"
        body: list[str] = []
        j = rawi + 1
        base = None
        while j < len(self.raw):
            r = self.raw[j]
            if r.strip() == "":
                body.append("")
                j += 1
                continue
            ind = len(r) - len(r.lstrip(" "))
            if ind <= indent:
                break
            base = ind if base is None else min(base, ind)
            body.append(r)
            j += 1
        base = base or 0
        text_lines = [b[base:] if b else "" for b in body]
        while text_lines and text_lines[-1] == "" and chomp != "+":
            text_lines.pop()
        text = (" ".join(text_lines) if folded else "\n".join(text_lines))
        if chomp != "-":
            text += "\n"
        while self.pos < len(self.lines) and self.lines[self.pos][2] < j:
            self.pos += 1
        return text


def load(text: str) -> Any:
    return _Parser(text).parse()


def load_all(text: str) -> list[Any]:
    docs: list[str] = [""]
    for line in text.splitlines():
        if line.rstrip() == "---":
            docs.append("")
        else:
            docs[-1] += line + "\n"
    return [d for d in (load(x) for x in docs) if d is not None]
