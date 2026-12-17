#!/usr/bin/env python3
"""
Strict Lua 5.1 lexer, recursive-descent parser, static global analyzer,
and tree-walk interpreter for headless WoW addon verification.
"""

from __future__ import annotations

import math
import os
import re
import time
from dataclasses import dataclass, field
from typing import Any, Callable, Dict, List, Optional, Set, Tuple


class LuaSyntaxError(Exception):
    def __init__(self, message: str, filename: str = "<chunk>", line: int = 1):
        super().__init__(f"{filename}:{line}: {message}")
        self.filename = filename
        self.line = line
        self.raw_message = message


class LuaRuntimeError(Exception):
    def __init__(self, value: Any, filename: str = "<chunk>", line: int = 0):
        msg = lua_tostring(value)
        loc = f"{filename}:{line}: " if line else ""
        super().__init__(f"{loc}{msg}")
        self.lua_value = value
        self.filename = filename
        self.line = line


# ---------------------------------------------------------------------------
# Lexer (Strict Lua 5.1)
# ---------------------------------------------------------------------------

KEYWORDS = {
    "and", "break", "do", "else", "elseif", "end", "false", "for",
    "function", "if", "in", "local", "nil", "not", "or", "repeat",
    "return", "then", "true", "until", "while",
}

LUA52_DISALLOWED_KEYWORDS = {"goto"}


@dataclass
class Token:
    kind: str
    value: Any
    line: int


class Lexer:
    def __init__(self, src: str, filename: str = "<chunk>"):
        self.src = src
        self.filename = filename
        self.n = len(src)
        self.pos = 0
        self.line = 1

    def error(self, msg: str, line: Optional[int] = None) -> None:
        raise LuaSyntaxError(msg, self.filename, line or self.line)

    def peek(self, offset: int = 0) -> str:
        i = self.pos + offset
        return self.src[i] if i < self.n else ""

    def advance(self, count: int = 1) -> str:
        out = self.src[self.pos : self.pos + count]
        self.line += out.count("\n")
        self.pos += count
        return out

    def match_long_bracket_open(self) -> Optional[int]:
        if self.peek() != "[":
            return None
        i = self.pos + 1
        eq = 0
        while i < self.n and self.src[i] == "=":
            eq += 1
            i += 1
        if i < self.n and self.src[i] == "[":
            return eq
        return None

    def read_long_string(self, eq: int, start_line: int) -> str:
        # Advance past [==[
        self.advance(2 + eq)
        # Lua 5.1 ignores an immediate newline after opening long bracket
        if self.peek() == "\r" and self.peek(1) == "\n":
            self.advance(2)
        elif self.peek() in ("\n", "\r"):
            self.advance(1)
        close_seq = "]" + ("=" * eq) + "]"
        idx = self.src.find(close_seq, self.pos)
        if idx == -1:
            self.error("unfinished long string or comment", start_line)
        content = self.src[self.pos : idx]
        self.line += content.count("\n")
        self.pos = idx + len(close_seq)
        return content

    def read_short_string(self, quote: str) -> str:
        start_line = self.line
        self.advance(1)
        chars: List[str] = []
        while self.pos < self.n:
            ch = self.peek()
            if ch == quote:
                self.advance(1)
                return "".join(chars)
            if ch in ("\n", "\r"):
                self.error("unfinished string", start_line)
            if ch == "\\":
                self.advance(1)
                esc = self.peek()
                if esc == "":
                    self.error("unfinished string", start_line)
                if esc == "a":
                    chars.append("\a"); self.advance(1)
                elif esc == "b":
                    chars.append("\b"); self.advance(1)
                elif esc == "f":
                    chars.append("\f"); self.advance(1)
                elif esc == "n":
                    chars.append("\n"); self.advance(1)
                elif esc == "r":
                    chars.append("\r"); self.advance(1)
                elif esc == "t":
                    chars.append("\t"); self.advance(1)
                elif esc == "v":
                    chars.append("\v"); self.advance(1)
                elif esc in ("\\", '"', "'"):
                    chars.append(esc); self.advance(1)
                elif esc == "\n":
                    chars.append("\n"); self.advance(1)
                elif esc == "\r":
                    chars.append("\n")
                    self.advance(2 if self.peek(1) == "\n" else 1)
                elif esc.isdigit():
                    digits = ""
                    for _ in range(3):
                        if self.peek().isdigit():
                            digits += self.advance(1)
                        else:
                            break
                    val = int(digits)
                    if val > 255:
                        self.error("decimal escape too large", start_line)
                    chars.append(chr(val))
                else:
                    # Lua 5.1 allows \x only in 5.2+; flag invalid escape?
                    # Actually Lua 5.1 treats unknown escapes as literal char
                    # EXCEPT \z or \x are 5.2 features. Keep strict for \x/\z/\u.
                    if esc in ("x", "z", "u"):
                        self.error(f"Lua 5.2+ escape '\\{esc}' not valid in Lua 5.1", start_line)
                    chars.append(esc)
                    self.advance(1)
            else:
                chars.append(self.advance(1))
        self.error("unfinished string", start_line)
        return ""

    def read_number(self) -> float:
        start = self.pos
        start_line = self.line
        if self.peek() == "0" and self.peek(1) in ("x", "X"):
            self.advance(2)
            hex_start = self.pos
            while self.peek() in "0123456789abcdefABCDEF":
                self.advance(1)
            if self.pos == hex_start:
                self.error("malformed hex number", start_line)
            return float(int(self.src[start : self.pos], 16))
        while self.peek().isdigit():
            self.advance(1)
        if self.peek() == "." and self.peek(1) != ".":
            self.advance(1)
            while self.peek().isdigit():
                self.advance(1)
        if self.peek() in ("e", "E"):
            self.advance(1)
            if self.peek() in ("+", "-"):
                self.advance(1)
            exp_start = self.pos
            while self.peek().isdigit():
                self.advance(1)
            if self.pos == exp_start:
                self.error("malformed number exponent", start_line)
        raw = self.src[start : self.pos]
        try:
            val = float(raw)
            if val.is_integer() and "." not in raw and "e" not in raw.lower():
                return int(raw)
            return val
        except ValueError:
            self.error(f"malformed number '{raw}'", start_line)
            return 0

    def tokenize(self) -> List[Token]:
        tokens: List[Token] = []
        # Skip UTF-8 BOM if present
        if self.src.startswith("\ufeff"):
            self.pos = 1
        # Skip shebang
        if self.src[self.pos : self.pos + 2] == "#!":
            nl = self.src.find("\n", self.pos)
            if nl == -1:
                self.pos = self.n
            else:
                self.pos = nl + 1
                self.line += 1

        while self.pos < self.n:
            ch = self.peek()
            # Whitespace
            if ch in " \t\r\n\f\v":
                self.advance(1)
                continue
            # Comments
            if ch == "-" and self.peek(1) == "-":
                start_line = self.line
                self.advance(2)
                eq = self.match_long_bracket_open()
                if eq is not None:
                    self.read_long_string(eq, start_line)
                else:
                    while self.pos < self.n and self.peek() not in ("\n", "\r"):
                        self.advance(1)
                continue

            line = self.line
            # Long string
            if ch == "[":
                eq = self.match_long_bracket_open()
                if eq is not None:
                    s = self.read_long_string(eq, line)
                    tokens.append(Token("STRING", s, line))
                    continue

            # Short strings
            if ch in ("'", '"'):
                s = self.read_short_string(ch)
                tokens.append(Token("STRING", s, line))
                continue

            # Numbers
            if ch.isdigit() or (ch == "." and self.peek(1).isdigit()):
                num = self.read_number()
                tokens.append(Token("NUMBER", num, line))
                continue

            # Identifiers & Keywords
            if ch.isalpha() or ch == "_":
                start = self.pos
                while self.peek().isalnum() or self.peek() == "_":
                    self.advance(1)
                ident = self.src[start : self.pos]
                if ident in KEYWORDS:
                    tokens.append(Token(ident, ident, line))
                else:
                    tokens.append(Token("NAME", ident, line))
                continue

            # Multi-char operators & Lua 5.2+ rejections
            two = self.src[self.pos : self.pos + 2]
            three = self.src[self.pos : self.pos + 3]
            if three == "...":
                self.advance(3)
                tokens.append(Token("...", "...", line))
                continue
            if two in ("..", "==", "~=", "<=", ">="):
                self.advance(2)
                tokens.append(Token(two, two, line))
                continue
            if two in ("//", "::", "<<", ">>"):
                self.error(f"Lua 5.2+/5.3 operator '{two}' is not valid in Lua 5.1", line)
            if ch in ("&", "|", "~"):
                self.error(f"Lua 5.3 bitwise operator '{ch}' is not valid in Lua 5.1", line)
            if ch in "+-*/%^#<>={}()[];:,.":
                self.advance(1)
                tokens.append(Token(ch, ch, line))
                continue

            self.error(f"unexpected symbol '{ch}'", line)

        tokens.append(Token("EOF", None, self.line))
        return tokens


# ---------------------------------------------------------------------------
# AST Nodes & Recursive-Descent Parser (Strict Lua 5.1)
# ---------------------------------------------------------------------------

class Parser:
    def __init__(self, tokens: List[Token], filename: str = "<chunk>"):
        self.tokens = tokens
        self.filename = filename
        self.pos = 0
        self.vararg_depth = [True]  # Top-level chunk is vararg in Lua 5.1

    def cur(self, offset: int = 0) -> Token:
        i = self.pos + offset
        return self.tokens[i] if i < len(self.tokens) else self.tokens[-1]

    def error(self, msg: str, tok: Optional[Token] = None) -> None:
        t = tok or self.cur()
        raise LuaSyntaxError(msg, self.filename, t.line)

    def match(self, kind: str) -> Optional[Token]:
        if self.cur().kind == kind:
            t = self.cur()
            self.pos += 1
            return t
        return None

    def expect(self, kind: str) -> Token:
        t = self.cur()
        if t.kind != kind:
            self.error(f"expected '{kind}' near '{t.value or t.kind}'", t)
        self.pos += 1
        return t

    def parse(self) -> Dict[str, Any]:
        block = self.parse_block(stop_tokens={"EOF"})
        self.expect("EOF")
        return {"type": "Chunk", "body": block, "line": 1, "filename": self.filename}

    def parse_block(self, stop_tokens: Set[str]) -> List[Dict[str, Any]]:
        stmts: List[Dict[str, Any]] = []
        while self.cur().kind not in stop_tokens:
            if self.cur().kind == ";":
                self.pos += 1
                continue
            if self.cur().kind == "return":
                stmts.append(self.parse_return())
                self.match(";")
                break
            if self.cur().kind == "break":
                t = self.expect("break")
                stmts.append({"type": "Break", "line": t.line})
                self.match(";")
                break
            stmts.append(self.parse_stmt())
            self.match(";")
        return stmts

    def parse_return(self) -> Dict[str, Any]:
        t = self.expect("return")
        values: List[Dict[str, Any]] = []
        if self.cur().kind not in ("end", "else", "elseif", "until", "EOF", ";"):
            values = self.parse_explist()
        return {"type": "Return", "values": values, "line": t.line}

    def parse_stmt(self) -> Dict[str, Any]:
        k = self.cur().kind
        if k == "do":
            t = self.expect("do")
            body = self.parse_block({"end"})
            self.expect("end")
            return {"type": "Do", "body": body, "line": t.line}
        if k == "while":
            t = self.expect("while")
            cond = self.parse_exp()
            self.expect("do")
            body = self.parse_block({"end"})
            self.expect("end")
            return {"type": "While", "cond": cond, "body": body, "line": t.line}
        if k == "repeat":
            t = self.expect("repeat")
            body = self.parse_block({"until"})
            self.expect("until")
            cond = self.parse_exp()
            return {"type": "Repeat", "body": body, "cond": cond, "line": t.line}
        if k == "if":
            return self.parse_if()
        if k == "for":
            return self.parse_for()
        if k == "function":
            return self.parse_func_stmt()
        if k == "local":
            return self.parse_local()
        return self.parse_expr_stmt()

    def parse_if(self) -> Dict[str, Any]:
        t = self.expect("if")
        branches: List[Tuple[Dict[str, Any], List[Dict[str, Any]]]] = []
        cond = self.parse_exp()
        self.expect("then")
        body = self.parse_block({"elseif", "else", "end"})
        branches.append((cond, body))
        while self.match("elseif"):
            econd = self.parse_exp()
            self.expect("then")
            ebody = self.parse_block({"elseif", "else", "end"})
            branches.append((econd, ebody))
        else_body = None
        if self.match("else"):
            else_body = self.parse_block({"end"})
        self.expect("end")
        return {"type": "If", "branches": branches, "else_body": else_body, "line": t.line}

    def parse_for(self) -> Dict[str, Any]:
        t = self.expect("for")
        first = self.expect("NAME")
        if self.match("="):
            start = self.parse_exp()
            self.expect(",")
            stop = self.parse_exp()
            step = self.parse_exp() if self.match(",") else None
            self.expect("do")
            body = self.parse_block({"end"})
            self.expect("end")
            return {
                "type": "ForNum",
                "var": first.value,
                "start": start,
                "stop": stop,
                "step": step,
                "body": body,
                "line": t.line,
            }
        names = [first.value]
        while self.match(","):
            names.append(self.expect("NAME").value)
        self.expect("in")
        iters = self.parse_explist()
        self.expect("do")
        body = self.parse_block({"end"})
        self.expect("end")
        return {"type": "ForIn", "vars": names, "iters": iters, "body": body, "line": t.line}

    def parse_func_stmt(self) -> Dict[str, Any]:
        t = self.expect("function")
        base = self.expect("NAME")
        fields: List[str] = []
        method: Optional[str] = None
        while self.match("."):
            fields.append(self.expect("NAME").value)
        if self.match(":"):
            method = self.expect("NAME").value
        func = self.parse_funcbody(is_method=(method is not None), line=t.line)
        return {
            "type": "FuncDecl",
            "base": base.value,
            "fields": fields,
            "method": method,
            "func": func,
            "line": t.line,
        }

    def parse_local(self) -> Dict[str, Any]:
        t = self.expect("local")
        if self.match("function"):
            name = self.expect("NAME").value
            func = self.parse_funcbody(is_method=False, line=t.line)
            return {"type": "LocalFunc", "name": name, "func": func, "line": t.line}
        names = [self.expect("NAME").value]
        while self.match(","):
            names.append(self.expect("NAME").value)
        values = self.parse_explist() if self.match("=") else []
        return {"type": "LocalAssign", "names": names, "values": values, "line": t.line}

    def parse_funcbody(self, is_method: bool, line: int) -> Dict[str, Any]:
        self.expect("(")
        params: List[str] = []
        if is_method:
            params.append("self")
        is_vararg = False
        if self.cur().kind != ")":
            while True:
                if self.match("..."):
                    is_vararg = True
                    break
                params.append(self.expect("NAME").value)
                if not self.match(","):
                    break
        self.expect(")")
        self.vararg_depth.append(is_vararg)
        try:
            body = self.parse_block({"end"})
        finally:
            self.vararg_depth.pop()
        self.expect("end")
        return {
            "type": "FuncExpr",
            "params": params,
            "is_vararg": is_vararg,
            "body": body,
            "line": line,
        }

    def parse_expr_stmt(self) -> Dict[str, Any]:
        first = self.parse_suffixed_exp()
        if self.cur().kind in (",", "="):
            targets = [first]
            while self.match(","):
                targets.append(self.parse_suffixed_exp())
            for tgt in targets:
                if tgt["type"] not in ("Var", "Field", "Index"):
                    self.error("invalid assignment target")
            t = self.expect("=")
            values = self.parse_explist()
            return {"type": "Assign", "targets": targets, "values": values, "line": t.line}
        if first["type"] not in ("Call", "MethodCall"):
            self.error("syntax error: expression cannot be used as statement")
        return {"type": "CallStmt", "call": first, "line": first["line"]}

    def parse_explist(self) -> List[Dict[str, Any]]:
        exps = [self.parse_exp()]
        while self.match(","):
            exps.append(self.parse_exp())
        return exps

    BINOP_PREC: Dict[str, Tuple[int, int]] = {
        "or": (1, 2),
        "and": (3, 4),
        "<": (5, 6), ">": (5, 6), "<=": (5, 6), ">=": (5, 6), "~=": (5, 6), "==": (5, 6),
        "..": (7, 7),  # right-associative
        "+": (9, 10), "-": (9, 10),
        "*": (11, 12), "/": (11, 12), "%": (11, 12),
        "^": (14, 14),  # right-associative, binds tighter than unary
    }
    UNARY_PREC = 13

    def parse_exp(self, min_prec: int = 1) -> Dict[str, Any]:
        if self.cur().kind in ("-", "not", "#"):
            op_tok = self.cur()
            self.pos += 1
            operand = self.parse_exp(self.UNARY_PREC)
            lhs: Dict[str, Any] = {
                "type": "UnOp",
                "op": op_tok.kind,
                "operand": operand,
                "line": op_tok.line,
            }
        else:
            lhs = self.parse_simple_exp()

        while self.cur().kind in self.BINOP_PREC:
            lprec, rprec = self.BINOP_PREC[self.cur().kind]
            if lprec < min_prec:
                break
            op_tok = self.cur()
            self.pos += 1
            rhs = self.parse_exp(rprec)
            lhs = {
                "type": "BinOp",
                "op": op_tok.kind,
                "left": lhs,
                "right": rhs,
                "line": op_tok.line,
            }
        return lhs

    def parse_simple_exp(self) -> Dict[str, Any]:
        t = self.cur()
        if t.kind == "NUMBER":
            self.pos += 1
            return {"type": "Number", "value": t.value, "line": t.line}
        if t.kind == "STRING":
            self.pos += 1
            return {"type": "String", "value": t.value, "line": t.line}
        if t.kind == "nil":
            self.pos += 1
            return {"type": "Nil", "line": t.line}
        if t.kind == "true":
            self.pos += 1
            return {"type": "Bool", "value": True, "line": t.line}
        if t.kind == "false":
            self.pos += 1
            return {"type": "Bool", "value": False, "line": t.line}
        if t.kind == "...":
            if not self.vararg_depth[-1]:
                self.error("cannot use '...' outside a vararg function", t)
            self.pos += 1
            return {"type": "Vararg", "line": t.line}
        if t.kind == "{":
            return self.parse_table()
        if t.kind == "function":
            self.pos += 1
            return self.parse_funcbody(is_method=False, line=t.line)
        return self.parse_suffixed_exp()

    def parse_suffixed_exp(self) -> Dict[str, Any]:
        t = self.cur()
        if t.kind == "(":
            self.pos += 1
            inner = self.parse_exp()
            self.expect(")")
            expr: Dict[str, Any] = {"type": "Paren", "expr": inner, "line": t.line}
        elif t.kind == "NAME":
            self.pos += 1
            expr = {"type": "Var", "name": t.value, "line": t.line}
        else:
            self.error(f"unexpected symbol near '{t.value or t.kind}'", t)
            expr = {"type": "Nil", "line": t.line}

        while True:
            k = self.cur().kind
            if k == ".":
                self.pos += 1
                fname = self.expect("NAME")
                expr = {"type": "Field", "table": expr, "field": fname.value, "line": fname.line}
            elif k == "[":
                lt = self.expect("[")
                idx = self.parse_exp()
                self.expect("]")
                expr = {"type": "Index", "table": expr, "index": idx, "line": lt.line}
            elif k == ":":
                self.pos += 1
                mname = self.expect("NAME")
                args = self.parse_call_args()
                expr = {
                    "type": "MethodCall",
                    "obj": expr,
                    "method": mname.value,
                    "args": args,
                    "line": mname.line,
                }
            elif k in ("(", "{", "STRING"):
                lt = self.cur()
                args = self.parse_call_args()
                expr = {"type": "Call", "func": expr, "args": args, "line": lt.line}
            else:
                break
        return expr

    def parse_call_args(self) -> List[Dict[str, Any]]:
        k = self.cur().kind
        if k == "(":
            self.pos += 1
            args: List[Dict[str, Any]] = []
            if self.cur().kind != ")":
                args = self.parse_explist()
            self.expect(")")
            return args
        if k == "{":
            return [self.parse_table()]
        if k == "STRING":
            t = self.expect("STRING")
            return [{"type": "String", "value": t.value, "line": t.line}]
        self.error("function arguments expected")
        return []

    def parse_table(self) -> Dict[str, Any]:
        t = self.expect("{")
        entries: List[Tuple[Optional[Dict[str, Any]], Dict[str, Any]]] = []
        while self.cur().kind != "}":
            if self.cur().kind == "[":
                self.pos += 1
                key = self.parse_exp()
                self.expect("]")
                self.expect("=")
                val = self.parse_exp()
                entries.append((key, val))
            elif self.cur().kind == "NAME" and self.cur(1).kind == "=":
                name_tok = self.expect("NAME")
                self.expect("=")
                val = self.parse_exp()
                entries.append(({"type": "String", "value": name_tok.value, "line": name_tok.line}, val))
            else:
                val = self.parse_exp()
                entries.append((None, val))
            if self.cur().kind in (",", ";"):
                self.pos += 1
            else:
                break
        self.expect("}")
        return {"type": "Table", "entries": entries, "line": t.line}


def parse_lua51(src: str, filename: str = "<chunk>") -> Dict[str, Any]:
    tokens = Lexer(src, filename).tokenize()
    return Parser(tokens, filename).parse()


# ---------------------------------------------------------------------------
# Static Global Leak Analyzer
# ---------------------------------------------------------------------------

def analyze_globals(ast: Dict[str, Any]) -> Tuple[List[Tuple[int, str]], List[Tuple[int, str]]]:
    """
    Returns (global_writes, global_reads) as lists of (line, name).
    global_writes captures direct writes to undeclared names (`x = ...`, `function x()`)
    AND mutations on global tables (`SlashCmdList["FOO"] = ...` is reported as `SlashCmdList.*`
    separately? We report direct undeclared variable writes and global root writes cleanly).
    """
    direct_writes: List[Tuple[int, str]] = []
    global_reads: List[Tuple[int, str]] = []
    scopes: List[Set[str]] = [set()]

    def is_local(name: str) -> bool:
        for s in reversed(scopes):
            if name in s:
                return True
        return False

    def declare(name: str) -> None:
        scopes[-1].add(name)

    def walk_expr(node: Dict[str, Any]) -> None:
        t = node["type"]
        if t == "Var":
            if not is_local(node["name"]):
                global_reads.append((node["line"], node["name"]))
        elif t == "Paren":
            walk_expr(node["expr"])
        elif t == "UnOp":
            walk_expr(node["operand"])
        elif t == "BinOp":
            walk_expr(node["left"])
            walk_expr(node["right"])
        elif t == "Field":
            walk_expr(node["table"])
        elif t == "Index":
            walk_expr(node["table"])
            walk_expr(node["index"])
        elif t == "Call":
            walk_expr(node["func"])
            for a in node["args"]:
                walk_expr(a)
        elif t == "MethodCall":
            walk_expr(node["obj"])
            for a in node["args"]:
                walk_expr(a)
        elif t == "Table":
            for k, v in node["entries"]:
                if k is not None:
                    walk_expr(k)
                walk_expr(v)
        elif t == "FuncExpr":
            scopes.append(set(node["params"]))
            walk_block(node["body"])
            scopes.pop()

    def walk_block(stmts: List[Dict[str, Any]]) -> None:
        scopes.append(set())
        for st in stmts:
            t = st["type"]
            if t == "LocalAssign":
                # RHS evaluated before locals come into scope
                for v in st["values"]:
                    walk_expr(v)
                for n in st["names"]:
                    declare(n)
            elif t == "LocalFunc":
                declare(st["name"])
                walk_expr(st["func"])
            elif t == "Assign":
                for v in st["values"]:
                    walk_expr(v)
                for tgt in st["targets"]:
                    if tgt["type"] == "Var":
                        if not is_local(tgt["name"]):
                            direct_writes.append((tgt["line"], tgt["name"]))
                    elif tgt["type"] == "Field":
                        walk_expr(tgt["table"])
                    elif tgt["type"] == "Index":
                        walk_expr(tgt["table"])
                        walk_expr(tgt["index"])
            elif t == "FuncDecl":
                if not st["fields"] and not st["method"]:
                    if not is_local(st["base"]):
                        direct_writes.append((st["line"], st["base"]))
                else:
                    if not is_local(st["base"]):
                        global_reads.append((st["line"], st["base"]))
                walk_expr(st["func"])
            elif t == "CallStmt":
                walk_expr(st["call"])
            elif t == "Return":
                for v in st["values"]:
                    walk_expr(v)
            elif t == "Do":
                walk_block(st["body"])
            elif t == "While":
                walk_expr(st["cond"])
                walk_block(st["body"])
            elif t == "Repeat":
                scopes.append(set())
                for inner in st["body"]:
                    # Repeat block locals stay in scope for until condition!
                    walk_block_inline(inner)
                walk_expr(st["cond"])
                scopes.pop()
            elif t == "If":
                for cond, body in st["branches"]:
                    walk_expr(cond)
                    walk_block(body)
                if st["else_body"] is not None:
                    walk_block(st["else_body"])
            elif t == "ForNum":
                walk_expr(st["start"])
                walk_expr(st["stop"])
                if st["step"] is not None:
                    walk_expr(st["step"])
                scopes.append({st["var"]})
                walk_block(st["body"])
                scopes.pop()
            elif t == "ForIn":
                for it in st["iters"]:
                    walk_expr(it)
                scopes.append(set(st["vars"]))
                walk_block(st["body"])
                scopes.pop()
        scopes.pop()

    def walk_block_inline(st: Dict[str, Any]) -> None:
        # Handle single statement inside repeat without creating nested scope
        t = st["type"]
        if t == "LocalAssign":
            for v in st["values"]:
                walk_expr(v)
            for n in st["names"]:
                declare(n)
        elif t == "LocalFunc":
            declare(st["name"])
            walk_expr(st["func"])
        else:
            walk_block([st])

    walk_block(ast["body"])
    return direct_writes, global_reads


# ---------------------------------------------------------------------------
# Lua 5.1 Runtime Values & Helpers
# ---------------------------------------------------------------------------

class MultiRet:
    __slots__ = ("values",)

    def __init__(self, values: List[Any]):
        self.values = values


class _ReturnSignal(Exception):
    __slots__ = ("values",)

    def __init__(self, values: List[Any]):
        self.values = values


class _BreakSignal(Exception):
    pass


def lua_truthy(val: Any) -> bool:
    return val is not None and val is not False


def lua_single(val: Any) -> Any:
    if isinstance(val, MultiRet):
        return val.values[0] if val.values else None
    return val


def lua_expand(vals: List[Any]) -> List[Any]:
    if not vals:
        return []
    out = [lua_single(v) for v in vals[:-1]]
    last = vals[-1]
    if isinstance(last, MultiRet):
        out.extend(last.values)
    else:
        out.append(last)
    return out


def lua_normalize_key(k: Any) -> Any:
    if isinstance(k, float) and k.is_integer():
        return int(k)
    return k


def lua_type(val: Any) -> str:
    if val is None:
        return "nil"
    if isinstance(val, bool):
        return "boolean"
    if isinstance(val, (int, float)):
        return "number"
    if isinstance(val, str):
        return "string"
    if isinstance(val, LuaTable):
        return "table"
    if isinstance(val, LuaClosure) or callable(val):
        return "function"
    return "userdata"


def lua_tonumber(val: Any, base: Optional[int] = None) -> Optional[Any]:
    if base is not None:
        if not isinstance(val, str):
            val = str(val) if isinstance(val, (int, float)) else None
        if val is None:
            return None
        try:
            return int(val.strip(), int(base))
        except ValueError:
            return None
    if isinstance(val, bool):
        return None
    if isinstance(val, (int, float)):
        return val
    if isinstance(val, str):
        s = val.strip()
        if not s:
            return None
        try:
            if s.startswith(("0x", "0X", "-0x", "-0X", "+0x", "+0X")):
                return int(s, 16)
            f = float(s)
            if f.is_integer() and "." not in s and "e" not in s.lower():
                return int(s)
            return f
        except ValueError:
            return None
    return None


def lua_tostring(val: Any) -> str:
    if val is None:
        return "nil"
    if val is True:
        return "true"
    if val is False:
        return "false"
    if isinstance(val, int):
        return str(val)
    if isinstance(val, float):
        if val.is_integer() and abs(val) < 1e14:
            return str(int(val))
        return f"{val:.14g}"
    if isinstance(val, str):
        return val
    if isinstance(val, LuaTable):
        if val.metatable and val.metatable.rawget("__tostring") is not None:
            fn = val.metatable.rawget("__tostring")
            return str(lua_single(call_lua(fn, [val])))
        return f"table: 0x{id(val):x}"
    if isinstance(val, LuaClosure) or callable(val):
        return f"function: 0x{id(val):x}"
    return str(val)


class LuaTable:
    def __init__(self, initial: Optional[Dict[Any, Any]] = None):
        self.data: Dict[Any, Any] = {}
        self.metatable: Optional[LuaTable] = None
        if initial:
            for k, v in initial.items():
                self.rawset(k, v)

    def rawget(self, key: Any) -> Any:
        if key is None:
            return None
        return self.data.get(lua_normalize_key(key), None)

    def rawset(self, key: Any, val: Any) -> None:
        if key is None:
            raise LuaRuntimeError("table index is nil")
        k = lua_normalize_key(key)
        if val is None:
            self.data.pop(k, None)
        else:
            self.data[k] = val

    def get(self, key: Any) -> Any:
        v = self.rawget(key)
        if v is not None:
            return v
        if self.metatable is not None:
            idx = self.metatable.rawget("__index")
            if idx is not None:
                if isinstance(idx, LuaTable):
                    return idx.get(key)
                if callable(idx) or isinstance(idx, LuaClosure):
                    return lua_single(call_lua(idx, [self, key]))
        return None

    def set(self, key: Any, val: Any) -> None:
        if self.rawget(key) is None and self.metatable is not None:
            nidx = self.metatable.rawget("__newindex")
            if nidx is not None:
                if isinstance(nidx, LuaTable):
                    nidx.set(key, val)
                    return
                if callable(nidx) or isinstance(nidx, LuaClosure):
                    call_lua(nidx, [self, key, val])
                    return
        self.rawset(key, val)

    def length(self) -> int:
        i = 0
        while (i + 1) in self.data:
            i += 1
        return i

    def to_py_list(self) -> List[Any]:
        return [self.data[i] for i in range(1, self.length() + 1)]


class UpvalueCell:
    __slots__ = ("value",)

    def __init__(self, value: Any = None):
        self.value = value


class Env:
    __slots__ = ("vars", "parent")

    def __init__(self, parent: Optional[Env] = None):
        self.vars: Dict[str, UpvalueCell] = {}
        self.parent = parent

    def declare(self, name: str, val: Any = None) -> None:
        self.vars[name] = UpvalueCell(val)

    def find_cell(self, name: str) -> Optional[UpvalueCell]:
        cur: Optional[Env] = self
        while cur is not None:
            cell = cur.vars.get(name)
            if cell is not None:
                return cell
            cur = cur.parent
        return None


class LuaClosure:
    def __init__(
        self,
        vm: "LuaVM",
        params: List[str],
        is_vararg: bool,
        body: List[Dict[str, Any]],
        env: Env,
        filename: str,
        line: int,
    ):
        self.vm = vm
        self.params = params
        self.is_vararg = is_vararg
        self.body = body
        self.env = env
        self.filename = filename
        self.line = line

    def __call__(self, *args: Any) -> Any:
        return self.vm.invoke_closure(self, list(args))


def call_lua(fn: Any, args: List[Any]) -> Any:
    if isinstance(fn, LuaClosure):
        return fn.vm.invoke_closure(fn, args)
    if isinstance(fn, LuaTable) and fn.metatable is not None:
        mc = fn.metatable.rawget("__call")
        if mc is not None:
            return call_lua(mc, [fn] + args)
    if callable(fn):
        return fn(*args)
    raise LuaRuntimeError(f"attempt to call a {lua_type(fn)} value")


# ---------------------------------------------------------------------------
# Lua Pattern Matching Engine (for string.find / match / gsub / gmatch)
# ---------------------------------------------------------------------------

def _lua_pattern_to_regex(pat: str) -> Tuple[str, bool, bool]:
    """
    Translates a Lua 5.1 pattern to a Python regex.
    Supports %a %c %d %l %p %s %u %w %x %z (and uppercase negations),
    character classes [...], % escapes, quantifiers * + ? (and - non-greedy!),
    captures (...), anchors ^ $.
    """
    out: List[str] = []
    i = 0
    n = len(pat)
    in_class = False

    CLASS_MAP = {
        "a": "A-Za-z",
        "c": r"\x00-\x1f\x7f",
        "d": "0-9",
        "l": "a-z",
        "p": r"!\"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~",
        "s": r" \t\n\r\f\v",
        "u": "A-Z",
        "w": "A-Za-z0-9",
        "x": "0-9A-Fa-f",
        "z": r"\x00",
    }

    def emit_class_esc(c: str, inside: bool) -> str:
        lo = c.lower()
        if lo in CLASS_MAP:
            rng = CLASS_MAP[lo]
            if c.isupper():
                return f"[^{rng}]" if not inside else ""  # fallback
            return f"[{rng}]" if not inside else rng
        return re.escape(c)

    anchored_start = False
    if i < n and pat[i] == "^":
        anchored_start = True
        out.append(r"\A")
        i += 1

    while i < n:
        ch = pat[i]
        if ch == "%" and i + 1 < n:
            nxt = pat[i + 1]
            i += 2
            if nxt.isdigit() and nxt != "0":
                out.append(f"\\{nxt}")
            elif nxt == "b" and i + 1 < n:
                # Balanced match approximation (not used commonly, handle simple)
                i += 2
                out.append(r".*?")
            else:
                out.append(emit_class_esc(nxt, False))
            continue

        if ch == "[":
            i += 1
            neg = False
            if i < n and pat[i] == "^":
                neg = True
                i += 1
            cls_parts: List[str] = []
            first = True
            while i < n and (pat[i] != "]" or first):
                first = False
                c = pat[i]
                if c == "%" and i + 1 < n:
                    nxt = pat[i + 1]
                    i += 2
                    lo = nxt.lower()
                    if lo in CLASS_MAP and nxt.islower():
                        cls_parts.append(CLASS_MAP[lo])
                    else:
                        cls_parts.append(re.escape(nxt))
                else:
                    if c in ("\\", "[", "]"):
                        cls_parts.append("\\" + c)
                    else:
                        cls_parts.append(c)
                    i += 1
            if i < n and pat[i] == "]":
                i += 1
            out.append(("[^" if neg else "[") + "".join(cls_parts) + "]")
            continue

        if ch == "-" and out and not out[-1].endswith(("(", "|", r"\A")):
            # Lua non-greedy 0-or-more quantifier!
            out.append("*?")
            i += 1
            continue

        if ch in ("*", "+", "?", "(", ")", "."):
            out.append(ch)
            i += 1
            continue

        if ch == "$" and i == n - 1:
            out.append(r"\Z")
            i += 1
            continue

        out.append(re.escape(ch))
        i += 1

    return "".join(out), anchored_start, False


def _lua_index(s_len: int, idx: Optional[int], default: int) -> int:
    if idx is None:
        return default
    i = int(idx)
    if i < 0:
        i = s_len + 1 + i
    return i


def _lua_string_format(fmt: str, *args: Any) -> str:
    out: List[str] = []
    i = 0
    n = len(fmt)
    arg_idx = 0
    while i < n:
        if fmt[i] != "%":
            out.append(fmt[i])
            i += 1
            continue
        if i + 1 < n and fmt[i + 1] == "%":
            out.append("%")
            i += 2
            continue
        j = i + 1
        while j < n and fmt[j] in "-+ #0":
            j += 1
        while j < n and fmt[j].isdigit():
            j += 1
        if j < n and fmt[j] == ".":
            j += 1
            while j < n and fmt[j].isdigit():
                j += 1
        if j >= n:
            raise LuaRuntimeError("invalid option in 'format'")
        spec = fmt[j]
        py_fmt = fmt[i : j + 1]
        val = args[arg_idx] if arg_idx < len(args) else None
        arg_idx += 1
        if spec == "s":
            out.append(py_fmt % lua_tostring(val))
        elif spec == "q":
            s = lua_tostring(val).replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\\n")
            out.append(f'"{s}"')
        elif spec in ("d", "i", "u", "o", "x", "X"):
            num = lua_tonumber(val)
            if num is None:
                raise LuaRuntimeError(f"bad argument #{arg_idx + 1} to 'format' (number expected, got {lua_type(val)})")
            ival = int(num)
            if spec == "u":
                py_fmt = py_fmt[:-1] + "d"
            out.append(py_fmt % ival)
        elif spec in ("f", "e", "E", "g", "G"):
            num = lua_tonumber(val)
            if num is None:
                raise LuaRuntimeError(f"bad argument #{arg_idx + 1} to 'format' (number expected, got {lua_type(val)})")
            out.append(py_fmt % float(num))
        elif spec == "c":
            num = lua_tonumber(val)
            out.append(chr(int(num or 0)))
        else:
            raise LuaRuntimeError(f"invalid option '%{spec}' to 'format'")
        i = j + 1
    return "".join(out)


# ---------------------------------------------------------------------------
# Lua 5.1 Virtual Machine
# ---------------------------------------------------------------------------

class LuaVM:
    def __init__(self, base_dir: Optional[str] = None):
        self.base_dir = base_dir or os.getcwd()
        self.globals = LuaTable()
        self.string_mt = LuaTable()
        self._install_stdlib()

    def _install_stdlib(self) -> None:
        G = self.globals
        G.rawset("_G", G)
        G.rawset("_VERSION", "Lua 5.1")

        # Basic functions
        G.rawset("type", lambda v=None: lua_type(v))
        G.rawset("tostring", lambda v=None: lua_tostring(v))
        G.rawset("tonumber", lambda v=None, b=None: lua_tonumber(v, b))
        G.rawset("rawget", lambda t, k: t.rawget(k))
        G.rawset("rawset", lambda t, k, v=None: (t.rawset(k, v), t)[1])
        G.rawset("rawequal", lambda a=None, b=None: a == b and type(a) is type(b))

        def _setmetatable(t: LuaTable, mt: Optional[LuaTable]) -> LuaTable:
            t.metatable = mt
            return t

        G.rawset("setmetatable", _setmetatable)
        G.rawset("getmetatable", lambda t: t.metatable if isinstance(t, LuaTable) else None)

        def _next(t: LuaTable, k: Any = None) -> MultiRet:
            keys = list(t.data.keys())
            if k is None:
                if not keys:
                    return MultiRet([None])
                fk = keys[0]
                return MultiRet([fk, t.data[fk]])
            nk = lua_normalize_key(k)
            try:
                idx = keys.index(nk)
            except ValueError:
                raise LuaRuntimeError("invalid key to 'next'")
            if idx + 1 >= len(keys):
                return MultiRet([None])
            next_k = keys[idx + 1]
            return MultiRet([next_k, t.data[next_k]])

        G.rawset("next", _next)

        def _pairs(t: LuaTable) -> MultiRet:
            return MultiRet([_next, t, None])

        G.rawset("pairs", _pairs)

        def _ipairs_iter(t: LuaTable, i: int) -> MultiRet:
            ni = i + 1
            v = t.rawget(ni)
            if v is None:
                return MultiRet([None])
            return MultiRet([ni, v])

        def _ipairs(t: LuaTable) -> MultiRet:
            return MultiRet([_ipairs_iter, t, 0])

        G.rawset("ipairs", _ipairs)

        def _select(idx: Any, *args: Any) -> Any:
            if idx == "#":
                return len(args)
            n = int(lua_tonumber(idx))
            if n < 0:
                n = len(args) + 1 + n
            return MultiRet(list(args[max(0, n - 1) :]))

        G.rawset("select", _select)

        def _unpack(t: LuaTable, i: int = 1, j: Optional[int] = None) -> MultiRet:
            start = int(i)
            end = int(j) if j is not None else t.length()
            return MultiRet([t.rawget(k) for k in range(start, end + 1)])

        G.rawset("unpack", _unpack)

        def _error(msg: Any = None, level: int = 1) -> None:
            raise LuaRuntimeError(msg)

        G.rawset("error", _error)

        def _assert(cond: Any = None, msg: Any = "assertion failed!", *rest: Any) -> Any:
            if not lua_truthy(cond):
                raise LuaRuntimeError(msg)
            return MultiRet([cond, msg, *rest])

        G.rawset("assert", _assert)

        def _pcall(fn: Any, *args: Any) -> MultiRet:
            try:
                res = call_lua(fn, list(args))
                if isinstance(res, MultiRet):
                    return MultiRet([True] + res.values)
                return MultiRet([True, res])
            except LuaRuntimeError as e:
                return MultiRet([False, e.lua_value])
            except Exception as e:
                return MultiRet([False, str(e)])

        G.rawset("pcall", _pcall)

        def _xpcall(fn: Any, errh: Any) -> MultiRet:
            try:
                res = call_lua(fn, [])
                if isinstance(res, MultiRet):
                    return MultiRet([True] + res.values)
                return MultiRet([True, res])
            except LuaRuntimeError as e:
                handled = lua_single(call_lua(errh, [e.lua_value]))
                return MultiRet([False, handled])

        G.rawset("xpcall", _xpcall)

        def _print(*args: Any) -> None:
            print("\t".join(lua_tostring(a) for a in args))

        G.rawset("print", _print)

        def _loadfile(path: str) -> Any:
            full = path if os.path.isabs(path) else os.path.join(self.base_dir, path)
            try:
                with open(full, "r", encoding="utf-8") as f:
                    src = f.read()
                return self.compile_chunk(src, full)
            except Exception as e:
                return MultiRet([None, str(e)])

        G.rawset("loadfile", _loadfile)

        def _dofile(path: str) -> Any:
            fn = _loadfile(path)
            if isinstance(fn, MultiRet):
                raise LuaRuntimeError(fn.values[1])
            return call_lua(fn, [])

        G.rawset("dofile", _dofile)

        # string library
        str_lib = LuaTable()
        str_lib.rawset("format", _lua_string_format)
        str_lib.rawset("lower", lambda s: lua_tostring(s).lower())
        str_lib.rawset("upper", lambda s: lua_tostring(s).upper())
        str_lib.rawset("len", lambda s: len(lua_tostring(s)))
        str_lib.rawset("rep", lambda s, n: lua_tostring(s) * max(0, int(n)))
        str_lib.rawset("reverse", lambda s: lua_tostring(s)[::-1])

        def _str_sub(s: Any, i: int, j: Optional[int] = None) -> str:
            st = lua_tostring(s)
            n = len(st)
            si = _lua_index(n, i, 1)
            sj = _lua_index(n, j, n)
            if si < 1:
                si = 1
            if sj > n:
                sj = n
            if si > sj:
                return ""
            return st[si - 1 : sj]

        str_lib.rawset("sub", _str_sub)

        def _str_byte(s: Any, i: int = 1, j: Optional[int] = None) -> MultiRet:
            st = lua_tostring(s)
            n = len(st)
            si = _lua_index(n, i, 1)
            sj = _lua_index(n, j, si)
            return MultiRet([ord(st[k - 1]) for k in range(max(1, si), min(n, sj) + 1)])

        str_lib.rawset("byte", _str_byte)
        str_lib.rawset("char", lambda *nums: "".join(chr(int(x)) for x in nums))

        def _str_find(s: Any, pat: Any, init: int = 1, plain: Any = False) -> MultiRet:
            st = lua_tostring(s)
            pt = lua_tostring(pat)
            n = len(st)
            si = max(1, _lua_index(n, init, 1)) - 1
            if lua_truthy(plain):
                idx = st.find(pt, si)
                if idx == -1:
                    return MultiRet([None])
                return MultiRet([idx + 1, idx + len(pt)])
            rx, anchored, _ = _lua_pattern_to_regex(pt)
            if anchored:
                m = re.match(rx, st[si:])
                if not m:
                    return MultiRet([None])
                start = si + m.start() + 1
                end = si + m.end()
            else:
                m = re.search(rx, st[si:])
                if not m:
                    return MultiRet([None])
                start = si + m.start() + 1
                end = si + m.end()
            caps = list(m.groups())
            return MultiRet([start, end] + caps)

        str_lib.rawset("find", _str_find)

        def _str_match(s: Any, pat: Any, init: int = 1) -> MultiRet:
            st = lua_tostring(s)
            pt = lua_tostring(pat)
            n = len(st)
            si = max(1, _lua_index(n, init, 1)) - 1
            rx, anchored, _ = _lua_pattern_to_regex(pt)
            m = re.match(rx, st[si:]) if anchored else re.search(rx, st[si:])
            if not m:
                return MultiRet([None])
            if m.groups():
                return MultiRet(list(m.groups()))
            return MultiRet([m.group(0)])

        str_lib.rawset("match", _str_match)

        def _str_gmatch(s: Any, pat: Any) -> Callable:
            st = lua_tostring(s)
            pt = lua_tostring(pat)
            rx, _, _ = _lua_pattern_to_regex(pt)
            matches = list(re.finditer(rx, st))
            state = {"idx": 0}

            def _iter(*_args: Any) -> MultiRet:
                if state["idx"] >= len(matches):
                    return MultiRet([None])
                m = matches[state["idx"]]
                state["idx"] += 1
                if m.groups():
                    return MultiRet(list(m.groups()))
                return MultiRet([m.group(0)])

            return _iter

        str_lib.rawset("gmatch", _str_gmatch)

        def _str_gsub(s: Any, pat: Any, repl: Any, max_n: Optional[int] = None) -> MultiRet:
            st = lua_tostring(s)
            pt = lua_tostring(pat)
            rx, _, _ = _lua_pattern_to_regex(pt)
            count = 0 if max_n is None else int(max_n)
            replaced = [0]

            def _do_repl(m: re.Match) -> str:
                replaced[0] += 1
                if isinstance(repl, str):
                    # Handle %0..%9 and %%
                    out_r: List[str] = []
                    ri = 0
                    while ri < len(repl):
                        if repl[ri] == "%" and ri + 1 < len(repl):
                            nxt = repl[ri + 1]
                            ri += 2
                            if nxt == "%":
                                out_r.append("%")
                            elif nxt == "0":
                                out_r.append(m.group(0))
                            elif nxt.isdigit():
                                gi = int(nxt)
                                out_r.append(m.group(gi) if gi <= len(m.groups()) else "")
                            else:
                                out_r.append(nxt)
                        else:
                            out_r.append(repl[ri])
                            ri += 1
                    return "".join(out_r)
                elif isinstance(repl, LuaTable):
                    key = m.group(1) if m.groups() else m.group(0)
                    v = repl.get(key)
                    return m.group(0) if not lua_truthy(v) else lua_tostring(v)
                else:
                    args = list(m.groups()) if m.groups() else [m.group(0)]
                    v = lua_single(call_lua(repl, args))
                    return m.group(0) if not lua_truthy(v) else lua_tostring(v)

            res = re.sub(rx, _do_repl, st, count=count)
            return MultiRet([res, replaced[0]])

        str_lib.rawset("gsub", _str_gsub)

        # WoW extra string helpers
        def _str_trim(s: Any, chars: Optional[str] = None) -> str:
            st = lua_tostring(s)
            return st.strip() if chars is None else st.strip(lua_tostring(chars))

        def _str_split(delim: str, s: Any, pieces: Optional[int] = None) -> MultiRet:
            st = lua_tostring(s)
            dl = lua_tostring(delim)
            if pieces is not None:
                parts = st.split(dl, int(pieces) - 1)
            else:
                parts = st.split(dl)
            return MultiRet(parts)

        str_lib.rawset("trim", _str_trim)
        str_lib.rawset("split", _str_split)

        G.rawset("string", str_lib)
        self.string_mt.rawset("__index", str_lib)

        # WoW global string aliases
        G.rawset("format", _lua_string_format)
        G.rawset("strtrim", _str_trim)
        G.rawset("strsplit", _str_split)
        G.rawset("strmatch", _str_match)
        G.rawset("strfind", _str_find)
        G.rawset("strlower", lambda s: lua_tostring(s).lower())
        G.rawset("strupper", lambda s: lua_tostring(s).upper())
        G.rawset("gsub", _str_gsub)
        G.rawset("strlen", lambda s: len(lua_tostring(s)))
        G.rawset("strsub", _str_sub)

        # table library
        tbl_lib = LuaTable()

        def _tinsert(t: LuaTable, pos_or_val: Any, val: Any = _UNSET) -> None:
            n = t.length()
            if val is _UNSET:
                t.rawset(n + 1, pos_or_val)
            else:
                pos = int(pos_or_val)
                for i in range(n, pos - 1, -1):
                    t.rawset(i + 1, t.rawget(i))
                t.rawset(pos, val)

        def _tremove(t: LuaTable, pos: Optional[int] = None) -> Any:
            n = t.length()
            if n == 0:
                return None
            p = n if pos is None else int(pos)
            removed = t.rawget(p)
            for i in range(p, n):
                t.rawset(i, t.rawget(i + 1))
            t.rawset(n, None)
            return removed

        def _tsort(t: LuaTable, comp: Any = None) -> None:
            n = t.length()
            arr = [t.rawget(i) for i in range(1, n + 1)]
            from functools import cmp_to_key

            def _cmp(a: Any, b: Any) -> int:
                if comp is not None:
                    if lua_truthy(lua_single(call_lua(comp, [a, b]))):
                        return -1
                    if lua_truthy(lua_single(call_lua(comp, [b, a]))):
                        return 1
                    return 0
                if a < b:
                    return -1
                if a > b:
                    return 1
                return 0

            arr.sort(key=cmp_to_key(_cmp))
            for i, v in enumerate(arr, start=1):
                t.rawset(i, v)

        def _tconcat(t: LuaTable, sep: str = "", i: int = 1, j: Optional[int] = None) -> str:
            end = t.length() if j is None else int(j)
            return lua_tostring(sep).join(lua_tostring(t.rawget(k)) for k in range(int(i), end + 1))

        def _wipe(t: LuaTable) -> LuaTable:
            t.data.clear()
            return t

        tbl_lib.rawset("insert", _tinsert)
        tbl_lib.rawset("remove", _tremove)
        tbl_lib.rawset("sort", _tsort)
        tbl_lib.rawset("concat", _tconcat)
        tbl_lib.rawset("wipe", _wipe)
        tbl_lib.rawset("getn", lambda t: t.length())
        G.rawset("table", tbl_lib)
        G.rawset("wipe", _wipe)
        G.rawset("tinsert", _tinsert)
        G.rawset("tremove", _tremove)

        # math library
        math_lib = LuaTable()
        math_lib.rawset("floor", lambda x: math.floor(float(x)))
        math_lib.rawset("ceil", lambda x: math.ceil(float(x)))
        math_lib.rawset("abs", lambda x: abs(x))
        math_lib.rawset("min", lambda *xs: min(xs))
        math_lib.rawset("max", lambda *xs: max(xs))
        math_lib.rawset("sqrt", lambda x: math.sqrt(float(x)))
        math_lib.rawset("huge", float("inf"))
        math_lib.rawset("pi", math.pi)
        math_lib.rawset("fmod", lambda x, y: math.fmod(float(x), float(y)))
        math_lib.rawset("modf", lambda x: MultiRet([math.trunc(float(x)), float(x) - math.trunc(float(x))]))
        G.rawset("math", math_lib)
        G.rawset("floor", lambda x: math.floor(float(x)))
        G.rawset("ceil", lambda x: math.ceil(float(x)))
        G.rawset("abs", lambda x: abs(x))
        G.rawset("min", lambda *xs: min(xs))
        G.rawset("max", lambda *xs: max(xs))

        # os library
        os_lib = LuaTable()
        os_lib.rawset("time", lambda: int(time.time()))
        os_lib.rawset("clock", lambda: time.perf_counter())
        G.rawset("os", os_lib)

        # bit library (WoW has bit.*)
        bit_lib = LuaTable()
        bit_lib.rawset("band", lambda a, b: int(a) & int(b))
        bit_lib.rawset("bor", lambda a, b: int(a) | int(b))
        bit_lib.rawset("bxor", lambda a, b: int(a) ^ int(b))
        bit_lib.rawset("lshift", lambda a, b: int(a) << int(b))
        bit_lib.rawset("rshift", lambda a, b: int(a) >> int(b))
        G.rawset("bit", bit_lib)

        # WoW global hooksecurefunc
        def _hooksecurefunc(a: Any, b: Any, c: Any = None) -> None:
            if c is None:
                tbl, name, hook = G, a, b
            else:
                tbl, name, hook = a, b, c
            orig = tbl.get(name)

            def _wrapped(*args: Any) -> Any:
                res = call_lua(orig, list(args)) if orig is not None else None
                call_lua(hook, list(args))
                return res

            tbl.set(name, _wrapped)

        G.rawset("hooksecurefunc", _hooksecurefunc)

    def compile_chunk(self, src: str, filename: str = "<chunk>") -> LuaClosure:
        ast = parse_lua51(src, filename)
        return LuaClosure(self, [], True, ast["body"], Env(None), filename, 1)

    def run_file(self, path: str, *args: Any) -> Any:
        with open(path, "r", encoding="utf-8") as f:
            src = f.read()
        fn = self.compile_chunk(src, path)
        return self.invoke_closure(fn, list(args))

    def invoke_closure(self, closure: LuaClosure, args: List[Any]) -> Any:
        env = Env(closure.env)
        for i, pname in enumerate(closure.params):
            env.declare(pname, args[i] if i < len(args) else None)
        varargs = args[len(closure.params) :] if closure.is_vararg else []
        try:
            self.exec_block(closure.body, env, varargs, closure.filename)
        except _ReturnSignal as ret:
            if len(ret.values) == 0:
                return None
            if len(ret.values) == 1:
                return ret.values[0]
            return MultiRet(ret.values)
        return None

    def exec_block(self, stmts: List[Dict[str, Any]], parent_env: Env, varargs: List[Any], filename: str) -> None:
        env = Env(parent_env)
        for st in stmts:
            self.exec_stmt(st, env, varargs, filename)

    def exec_stmt(self, st: Dict[str, Any], env: Env, varargs: List[Any], filename: str) -> None:
        t = st["type"]
        if t == "LocalAssign":
            vals = lua_expand([self.eval_expr(e, env, varargs, filename) for e in st["values"]])
            for i, name in enumerate(st["names"]):
                env.declare(name, vals[i] if i < len(vals) else None)
        elif t == "LocalFunc":
            env.declare(st["name"], None)
            fn = self.eval_expr(st["func"], env, varargs, filename)
            env.vars[st["name"]].value = fn
        elif t == "Assign":
            # Evaluate targets (table/index) and RHS before writing
            lhs_refs = []
            for tgt in st["targets"]:
                if tgt["type"] == "Var":
                    lhs_refs.append(("var", tgt["name"]))
                elif tgt["type"] == "Field":
                    tbl = lua_single(self.eval_expr(tgt["table"], env, varargs, filename))
                    lhs_refs.append(("index", tbl, tgt["field"]))
                elif tgt["type"] == "Index":
                    tbl = lua_single(self.eval_expr(tgt["table"], env, varargs, filename))
                    idx = lua_single(self.eval_expr(tgt["index"], env, varargs, filename))
                    lhs_refs.append(("index", tbl, idx))
            vals = lua_expand([self.eval_expr(e, env, varargs, filename) for e in st["values"]])
            for i, ref in enumerate(lhs_refs):
                val = vals[i] if i < len(vals) else None
                if ref[0] == "var":
                    cell = env.find_cell(ref[1])
                    if cell is not None:
                        cell.value = val
                    else:
                        self.globals.set(ref[1], val)
                else:
                    tbl, idx = ref[1], ref[2]
                    if not isinstance(tbl, LuaTable):
                        raise LuaRuntimeError(f"attempt to index a {lua_type(tbl)} value", filename, st["line"])
                    tbl.set(idx, val)
        elif t == "FuncDecl":
            fn = self.eval_expr(st["func"], env, varargs, filename)
            base_name = st["base"]
            if not st["fields"] and st["method"] is None:
                cell = env.find_cell(base_name)
                if cell is not None:
                    cell.value = fn
                else:
                    self.globals.set(base_name, fn)
            else:
                cell = env.find_cell(base_name)
                cur = cell.value if cell is not None else self.globals.get(base_name)
                path = list(st["fields"])
                if st["method"] is not None:
                    path.append(st["method"])
                for p in path[:-1]:
                    cur = cur.get(p)
                if not isinstance(cur, LuaTable):
                    raise LuaRuntimeError(f"attempt to index a {lua_type(cur)} value", filename, st["line"])
                cur.set(path[-1], fn)
        elif t == "CallStmt":
            self.eval_expr(st["call"], env, varargs, filename)
        elif t == "Return":
            vals = lua_expand([self.eval_expr(e, env, varargs, filename) for e in st["values"]])
            raise _ReturnSignal(vals)
        elif t == "Break":
            raise _BreakSignal()
        elif t == "Do":
            self.exec_block(st["body"], env, varargs, filename)
        elif t == "While":
            while lua_truthy(lua_single(self.eval_expr(st["cond"], env, varargs, filename))):
                try:
                    self.exec_block(st["body"], env, varargs, filename)
                except _BreakSignal:
                    break
        elif t == "Repeat":
            while True:
                loop_env = Env(env)
                try:
                    for inner in st["body"]:
                        self.exec_stmt(inner, loop_env, varargs, filename)
                except _BreakSignal:
                    break
                if lua_truthy(lua_single(self.eval_expr(st["cond"], loop_env, varargs, filename))):
                    break
        elif t == "If":
            for cond, body in st["branches"]:
                if lua_truthy(lua_single(self.eval_expr(cond, env, varargs, filename))):
                    self.exec_block(body, env, varargs, filename)
                    return
            if st["else_body"] is not None:
                self.exec_block(st["else_body"], env, varargs, filename)
        elif t == "ForNum":
            start = lua_tonumber(lua_single(self.eval_expr(st["start"], env, varargs, filename)))
            stop = lua_tonumber(lua_single(self.eval_expr(st["stop"], env, varargs, filename)))
            step = (
                lua_tonumber(lua_single(self.eval_expr(st["step"], env, varargs, filename)))
                if st["step"] is not None
                else 1
            )
            if start is None or stop is None or step is None:
                raise LuaRuntimeError("'for' limit/step must be a number", filename, st["line"])
            cur = start
            while (step > 0 and cur <= stop) or (step < 0 and cur >= stop):
                loop_env = Env(env)
                loop_env.declare(st["var"], cur)
                try:
                    self.exec_block(st["body"], loop_env, varargs, filename)
                except _BreakSignal:
                    break
                cur += step
        elif t == "ForIn":
            iter_vals = lua_expand([self.eval_expr(e, env, varargs, filename) for e in st["iters"]])
            fn = iter_vals[0] if len(iter_vals) > 0 else None
            state = iter_vals[1] if len(iter_vals) > 1 else None
            ctrl = iter_vals[2] if len(iter_vals) > 2 else None
            while True:
                res = call_lua(fn, [state, ctrl])
                vals = res.values if isinstance(res, MultiRet) else [res]
                ctrl = vals[0] if vals else None
                if ctrl is None:
                    break
                loop_env = Env(env)
                for i, vname in enumerate(st["vars"]):
                    loop_env.declare(vname, vals[i] if i < len(vals) else None)
                try:
                    self.exec_block(st["body"], loop_env, varargs, filename)
                except _BreakSignal:
                    break

    def eval_expr(self, node: Dict[str, Any], env: Env, varargs: List[Any], filename: str) -> Any:
        t = node["type"]
        if t == "Number":
            return node["value"]
        if t == "String":
            return node["value"]
        if t == "Bool":
            return node["value"]
        if t == "Nil":
            return None
        if t == "Vararg":
            return MultiRet(list(varargs))
        if t == "Paren":
            return lua_single(self.eval_expr(node["expr"], env, varargs, filename))
        if t == "Var":
            cell = env.find_cell(node["name"])
            if cell is not None:
                return cell.value
            return self.globals.get(node["name"])
        if t == "FuncExpr":
            return LuaClosure(
                self,
                node["params"],
                node["is_vararg"],
                node["body"],
                env,
                filename,
                node["line"],
            )
        if t == "Table":
            tbl = LuaTable()
            arr_idx = 1
            entries = node["entries"]
            for idx, (k_node, v_node) in enumerate(entries):
                if k_node is None:
                    val = self.eval_expr(v_node, env, varargs, filename)
                    if idx == len(entries) - 1 and isinstance(val, MultiRet):
                        for mv in val.values:
                            tbl.rawset(arr_idx, mv)
                            arr_idx += 1
                    else:
                        tbl.rawset(arr_idx, lua_single(val))
                        arr_idx += 1
                else:
                    k = lua_single(self.eval_expr(k_node, env, varargs, filename))
                    v = lua_single(self.eval_expr(v_node, env, varargs, filename))
                    tbl.rawset(k, v)
            return tbl
        if t == "Field":
            obj = lua_single(self.eval_expr(node["table"], env, varargs, filename))
            return self._index_get(obj, node["field"], filename, node["line"])
        if t == "Index":
            obj = lua_single(self.eval_expr(node["table"], env, varargs, filename))
            key = lua_single(self.eval_expr(node["index"], env, varargs, filename))
            return self._index_get(obj, key, filename, node["line"])
        if t == "Call":
            fn = lua_single(self.eval_expr(node["func"], env, varargs, filename))
            args = lua_expand([self.eval_expr(a, env, varargs, filename) for a in node["args"]])
            try:
                return call_lua(fn, args)
            except LuaRuntimeError as e:
                if not e.line:
                    raise LuaRuntimeError(e.lua_value, filename, node["line"]) from None
                raise
        if t == "MethodCall":
            obj = lua_single(self.eval_expr(node["obj"], env, varargs, filename))
            fn = self._index_get(obj, node["method"], filename, node["line"])
            args = [obj] + lua_expand([self.eval_expr(a, env, varargs, filename) for a in node["args"]])
            try:
                return call_lua(fn, args)
            except LuaRuntimeError as e:
                if not e.line:
                    raise LuaRuntimeError(e.lua_value, filename, node["line"]) from None
                raise
        if t == "UnOp":
            op = node["op"]
            v = lua_single(self.eval_expr(node["operand"], env, varargs, filename))
            if op == "not":
                return not lua_truthy(v)
            if op == "-":
                nv = lua_tonumber(v)
                if nv is None:
                    raise LuaRuntimeError(f"attempt to perform arithmetic on a {lua_type(v)} value", filename, node["line"])
                return -nv
            if op == "#":
                if isinstance(v, str):
                    return len(v)
                if isinstance(v, LuaTable):
                    return v.length()
                raise LuaRuntimeError(f"attempt to get length of a {lua_type(v)} value", filename, node["line"])
        if t == "BinOp":
            op = node["op"]
            if op == "and":
                lv = lua_single(self.eval_expr(node["left"], env, varargs, filename))
                return lv if not lua_truthy(lv) else lua_single(self.eval_expr(node["right"], env, varargs, filename))
            if op == "or":
                lv = lua_single(self.eval_expr(node["left"], env, varargs, filename))
                return lv if lua_truthy(lv) else lua_single(self.eval_expr(node["right"], env, varargs, filename))
            lv = lua_single(self.eval_expr(node["left"], env, varargs, filename))
            rv = lua_single(self.eval_expr(node["right"], env, varargs, filename))
            if op == "..":
                if not isinstance(lv, (str, int, float)) or isinstance(lv, bool):
                    raise LuaRuntimeError(f"attempt to concatenate a {lua_type(lv)} value", filename, node["line"])
                if not isinstance(rv, (str, int, float)) or isinstance(rv, bool):
                    raise LuaRuntimeError(f"attempt to concatenate a {lua_type(rv)} value", filename, node["line"])
                return lua_tostring(lv) + lua_tostring(rv)
            if op == "==":
                return self._lua_eq(lv, rv)
            if op == "~=":
                return not self._lua_eq(lv, rv)
            if op in ("<", "<=", ">", ">="):
                if isinstance(lv, str) and isinstance(rv, str):
                    return {"<": lv < rv, "<=": lv <= rv, ">": lv > rv, ">=": lv >= rv}[op]
                if isinstance(lv, (int, float)) and not isinstance(lv, bool) and isinstance(rv, (int, float)) and not isinstance(rv, bool):
                    return {"<": lv < rv, "<=": lv <= rv, ">": lv > rv, ">=": lv >= rv}[op]
                raise LuaRuntimeError(f"attempt to compare {lua_type(lv)} with {lua_type(rv)}", filename, node["line"])
            # Arithmetic
            nl = lua_tonumber(lv)
            nr = lua_tonumber(rv)
            if nl is None or nr is None:
                raise LuaRuntimeError(
                    f"attempt to perform arithmetic on {lua_type(lv)} and {lua_type(rv)}",
                    filename,
                    node["line"],
                )
            if op == "+":
                return nl + nr
            if op == "-":
                return nl - nr
            if op == "*":
                return nl * nr
            if op == "/":
                return float(nl) / float(nr)
            if op == "%":
                return nl - math.floor(float(nl) / float(nr)) * nr
            if op == "^":
                return nl ** nr
        raise LuaRuntimeError(f"unhandled AST node {t}", filename, node.get("line", 0))

    def _index_get(self, obj: Any, key: Any, filename: str, line: int) -> Any:
        if isinstance(obj, LuaTable):
            return obj.get(key)
        if isinstance(obj, str):
            return self.string_mt.rawget("__index").get(key)
        raise LuaRuntimeError(f"attempt to index a {lua_type(obj)} value (key={key!r})", filename, line)

    def _lua_eq(self, a: Any, b: Any) -> bool:
        if a is None and b is None:
            return True
        if isinstance(a, bool) or isinstance(b, bool):
            return type(a) is type(b) and a == b
        if isinstance(a, (int, float)) and isinstance(b, (int, float)):
            return a == b
        if isinstance(a, str) and isinstance(b, str):
            return a == b
        return a is b


_UNSET = object()
