# Appendix B: Formal LL(1) + Pratt Grammar

SINC compiles in a single pass directly from tokens to a flat 32-byte IR quad tape (`ctx@[8]`) without building an AST.

---

## Lexical Grammar (`7` Keywords)

Identifiers carry optional `:N` bounds, `:N@` handle markers, and trailing `!` effect suffixes ([lexer.sinc](file:///home/saptak/Projects/SINC/sinc/data/lexer.sinc)):

```ebnf
Digit          ::= [0-9]
Letter         ::= [a-zA-Z] | "_"
IdentStart     ::= Letter
IdentChar      ::= Letter | Digit | "!"
BoundSuffix    ::= ":" Digit+ "@"?
Keyword        ::= "const" | "extern" | "fn" | "if" | "else" | "loop" | "ret"

IntLiteral     ::= Digit+
Identifier     ::= IdentStart IdentChar* BoundSuffix?   (* excluding Keyword *)
```

---

## Syntactic Grammar

### Top-Level Declarations
```ebnf
Program        ::= (Function | Extern | Const)*
Const          ::= "const" Identifier "=" "-"? IntLiteral ";"
Function       ::= "fn" Identifier "(" ParamList ")" Block
Extern         ::= "extern" "fn" Identifier "(" ")" ";"
ParamList      ::= (Identifier ("," Identifier)*)?
```

### Statements
```ebnf
Block          ::= "[" Stmt* "]"
Stmt           ::= ReturnStmt | IfStmt | LoopStmt | AssignOrExprStmt

ReturnStmt     ::= "ret" Expr ";"
IfStmt         ::= "if" Expr Block ("else" (IfStmt | Block))?
LoopStmt       ::= "loop" Identifier ("=" Expr ".." Expr)? Block
AssignOrExprStmt ::= Expr ("=" Expr)? ";"
```
*(In `v0.0.3`, `loop` headers do not take outer parentheses: write `loop i:64 = 0 .. n [ ... ]`.)*

### Expressions
```ebnf
Expr           ::= PrimaryExpr (BinaryOp Expr | PostfixOp)*

PrimaryExpr    ::= IntLiteral
                 | Identifier ("(" (Expr ("," Expr)*)? ")")?
                 | "-" Expr
                 | "!" Expr
                 | "(" Expr ")"

BinaryOp       ::= "==" | "!=" | "<" | ">" | "|" | "&" | "^" | "<<" | ">>" | "+" | "-" | "*" | "/"
PostfixOp      ::= "~"
                 | "@" (IntLiteral? "[" Expr "]")?
                 | "." Identifier
```

---

## Operator Precedence ([parser_pratt.sinc](file:///home/saptak/Projects/SINC/sinc/pure/parser_pratt.sinc))

| Precedence | Operator | Description | Binding Power (Left / Right) |
| :---: | :--- | :--- | :---: |
| **1** | `==`, `!=`, `<`, `>` | Comparisons | 5 / 6 (Lowest) |
| **2** | `\|` | Bitwise OR | 7 / 8 |
| **3** | `&`, `^` | Bitwise AND, XOR | 9 / 10 |
| **4** | `<<`, `>>` | Bitwise Shifts | 11 / 12 |
| **5** | `+`, `-` | Addition / Subtraction | 13 / 14 |
| **6** | `*`, `/` | Multiplication / Division | 15 / 16 |
| **7** | `@`, `@scale[...]`, `.`, `~` | Postfix Deref, Scaled Index, Lens, Override | Loop postfix (Highest) |
