#!/usr/bin/env python3
"""List the places in Lean files where a change could bring in code that runs during the build.

  g/find-code.py BEFORE AFTER     compare two commits
  g/find-code.py FILE...          look at whole files

Macros, tactics, `#eval`, `initialize` and the like run while Lean builds a file or opens it in an
editor, and can do anything a program can do. This looks for the commands, attributes and names that
such code needs. It runs nothing, and only reads the text of the files.

It is meant to rather report too much than too little, but it is not a proof: use g/sandbox.sh to
build code that you don't trust. If a changed file has such places that were there before, they are
listed as well, since a change elsewhere in the file can affect what they do.

It also lists characters that make a line look different from what it is: invisible ones, ones that
change the direction of the text, and letters that look like others, such as a Cyrillic "a".

The exit code is 1 if something was found.
"""
import re
import subprocess
import sys
import unicodedata

# Not preceded or followed by a character that would make it part of a longer name.
START, END = r"(?<![\w.!?'`])", r"(?![\w!?'])"
WORDS = [
    # Commands, tactics and terms that run code directly
    r"#eval!?", r"#guard", r"#test", r"#sample", r"#html", r"#widget",
    r"run_(?:cmd|elab|meta|tac)", r"by_elab",
    r"eval%", r"initialize", r"builtin_\w+", r"include_str", r"include_bytes",
    # Definitions of new macros, tactics and other extensions
    r"macro", r"macro_rules", r"elab", r"elab_rules", r"(?:c?bv_|d)?simproc(?:_decl)?",
    r"declare_\w+", r"register_\w+", r"meta", r"doc_(?:role|code_block|directive|command)\w*",
    r"command_elab", r"term_elab", r"(?:app_)?(?:un)?(?:delab|expander)\w*", r"env_linter",
    # Compiled code that differs from what the definition says
    r"implemented_by", r"extern", r"unsafe\w*", r"native_decide", r"ofReduce\w+",
    r"trustEvalAsAxioms", r"bv_decide",
    # Input, output, and Lean's own programming interface
    r"(?:Base|E)?IO", r"EST", r"ST", r"System", r"Lean", r"Lake", r"Elab", r"Qq",
    r"\w*(?:Core|Meta|Tactic|TermElab|CommandElab|Command|Macro|Simp|Delab|Parser)M",
    r"debug", r"addDecl\w*", r"load_\w+", r"plugin",
]
CODE = re.compile(START + "(?:" + "|".join(WORDS) + ")" + END + r"|\+native\b|\bnative\s*:=")
# As attributes, these say which compiled code to run or to use. Elsewhere, they are harmless.
ATTRIBUTE = re.compile(r"(?:@|\battribute\s*)\[[^\]]*?\b(?:init|export)\b")
# `@[aesop unsafe 50% apply]` and `aesop (add unsafe foo)` are only hints for a tactic.
AESOP = re.compile(r"(\baesop\b[^\n]*?)\bunsafe\b(?!\s+(?:def|instance|theorem|"
                   r"lemma|abbrev|opaque|axiom|inductive|structure|class|example|private|protected|public|"
                   r"noncomputable|partial|meta)\b)")
# Imports are listed by module: importing mathlib's own tactics is fine.
IMPORT = re.compile(r"^\s*(public\s+)?(meta\s+)?import\s+(all\s+)?[\w.«»]+\s*$")

TOKEN = re.compile(
    r"""(?P<raw>\br(?P<h>\#*)".*?"(?P=h))|(?P<char>'(?:\\[^'\n]*|[^\\'\n])')|(?P<word>[\w!?][\w!?']*)
    |(?P<line>--[^\n]*)|(?P<block>/-)|(?P<quote>")|(?P<other>.)""", re.S | re.X)


STRING_END = re.compile(r'(?:\\.|[^"\\])*"?', re.S)


def comment_end(text, i):
    """The end of the (nested) block comment that starts at `i`."""
    depth = 0
    for m in re.compile(r"/-|-/").finditer(text, i):
        depth += 1 if m[0] == "/-" else -1
        if depth == 0:
            return m.end()
    return len(text)


def docstring_code(text):
    """Keep only the code in a docstring, which Lean may run, and blank out everything else."""
    keep = [" " if c != "\n" else c for c in text]
    for m in re.finditer(r"^[ \t]*(`{3,})[^\n]*\n.*?(^[ \t]*\1|\Z)|(`+)[^`]+\3", text, re.S | re.M):
        keep[m.start():m.end()] = text[m.start():m.end()].replace("`", " ")
    return "".join(keep)


def tricky(text):
    """Whether something could make Lean and this script disagree on what is a comment.

    That is a string that may contain code with further strings, s!"{f "/-"}", a string that may
    define a notation with a comment sign in it, or a comment inside a docstring.
    """
    return any(re.search(r"\{|--|/-|-/", piece)
               if kind == "string" else "/-" in piece[2:]
               for kind, piece in pieces(text) if kind in ("string", "doc"))


def code_lines(text, keep_comments=False):
    """The lines of a Lean file, with comments blanked out."""
    if keep_comments:
        return text.split("\n")
    blank = {
        "line": lambda piece: "",
        "comment": lambda piece: "\n" * piece.count("\n") or " ",
        "doc": docstring_code,
    }
    return "".join(blank.get(kind, str)(piece) for kind, piece in pieces(text)).split("\n")


def pieces(text):
    """Split a Lean file into comments, strings, and everything else."""
    i = 0
    while i < len(text):
        m = TOKEN.match(text, i)
        kind, end = m.lastgroup, m.end()
        if kind == "block":
            kind = "doc" if text[i + 2:i + 3] in ("-", "!") else "comment"
            end = comment_end(text, i)
        elif kind == "quote":
            kind, end = "string", STRING_END.match(text, end).end()
        elif kind in ("raw", "h"):
            kind = "string"
        yield kind, text[i:end]
        i = end


# Letters from other alphabets are fine in comments. In code, mathlib uses only these.
LETTERS = re.compile("(LATIN|GREEK|MATHEMATICAL|MODIFIER|SUPERSCRIPT|SUBSCRIPT|DOUBLE-STRUCK|SCRIPT|"
                     "BLACK-LETTER|CANADIAN SYLLABICS CARRIER|PLANCK|MICRO|(ALEF|BET|GIMEL|DALET) SYMBOL)")
GREEK_LOOKALIKES = "ΕΖΗΚΜΝΟΡΤΥΧο"


def misleading(line, code):
    """The misleading characters in a line, given also without its comments."""
    bad = [c for c in line if not c.isprintable() and unicodedata.category(c) != "Cn"]
    bad += [c for c in code if ord(c) > 127 and c.isalpha() and (
        c in GREEK_LOOKALIKES or not LETTERS.match(unicodedata.name(c, "LATIN")))]
    return sorted(set(bad))


def show(line):
    """Make invisible characters visible, and keep the terminal safe from them."""
    return "".join(c if c.isprintable() else f"<U+{ord(c):04X}>" for c in line)


def find(text, keep_comments):
    """All lines with something suspicious, as pairs of line number and line."""
    original = text.split("\n")
    found = []
    lines = code_lines(text, keep_comments)
    code = "\n".join(lines)
    attributes = {code.count("\n", 0, m.end()) + 1 for m in ATTRIBUTE.finditer(code)}
    for n, line in enumerate(lines, 1):
        bad = misleading(original[n - 1], line)
        if bad:
            names = ", ".join(f"U+{ord(c):04X} {unicodedata.name(c, '')}".strip() for c in bad[:3])
            found.append((n, f"[misleading: {names}] {show(original[n - 1].strip())}"))
        elif n in attributes or CODE.search(AESOP.sub(r"\1", line)) and not IMPORT.match(line):
            found.append((n, show(original[n - 1].strip())))
    return found


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, check=True).stdout


def main(args):
    changes = []
    if len(args) == 2 and not args[0].endswith(".lean"):
        before, after = args
        names = git("diff", "--name-only", "--no-renames", "--diff-filter=d", "-z", before, after)
        for name in filter(None, names.decode().split("\0")):
            if name.endswith(".lean"):
                old = subprocess.run(["git", "show", f"{before}:{name}"], capture_output=True).stdout
                changes.append((name, old, git("show", f"{after}:{name}")))
    elif args:
        for name in args:
            with open(name, "rb") as f:
                changes.append((name, b"", f.read()))
    else:
        sys.exit(__doc__.strip())

    changes = [(name, old.decode(errors="replace"), new.decode(errors="replace"))
               for name, old, new in changes]
    # A notation from one file can be used in another, so this counts for all of them.
    keep_comments = any(tricky(new) for _, _, new in changes)
    if keep_comments:
        print("(Comments are searched too, since some strings or comments here are hard to tell apart.)")
    total = 0
    for name, old, new in changes:
        known = {line for _, line in find(old, keep_comments)}
        found = find(new, keep_comments)
        added = [x for x in found if x[1] not in known]
        total += len(found)
        for n, line in added[:8]:
            print(f"{show(name)}:{n}: {line[:150]}")
        if len(added) > 8:
            print(f"{show(name)}: ... and {len(added) - 8} more lines")
        if len(found) > len(added):
            print(f"{show(name)}: was there before: {len(found) - len(added)} lines, such as "
                  + next(f"{n}: {line[:60]}" for n, line in found if line in known))
    return 1 if total else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
