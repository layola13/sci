"""Pinned physical-line / lexical-token metric; independent of SA2 implementation."""
import re

# Order matters: strip comments, preserve string content as one token, take maximal
# identifier, numeric literal or multicharacter punctuation before single symbols.
LEX = re.compile(r'''(?P<ignored>\s+|//[^\n]*|/\*.*?\*/)|(?P<tok>"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|(?:0[xX][0-9A-Fa-f_]+|0[bB][01_]+|[0-9][0-9_]*(?:\.[0-9][0-9_]*)?(?:[eE][+-]?[0-9]+)?)(?:[uif](?:8|16|32|64|128))?|[A-Za-z_][A-Za-z_0-9]*|\.\.\.|->|=>|==|!=|<=|>=|<<|>>|&&|\|\||::|\.\.|.)''', re.S)

def measure(text):
    # A final newline terminates its own line, not an additional empty line.
    return {"lines": len(text.splitlines()), "tokens": sum(m.lastgroup == "tok" for m in LEX.finditer(text))}

if __name__ == "__main__":
    assert measure("a=1\n\n// note\n") == {"lines":3,"tokens":3}
    assert measure('v="a // b"; x->2u32 /* x */') == {"lines":1,"tokens":7}
    assert measure("") == {"lines":0,"tokens":0}
