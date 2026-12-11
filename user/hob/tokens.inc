# =============================================================================
# tokens.inc - the kinds of tokens the Hob lexer produces
# =============================================================================
#
# A token is one "word" of the source code: a name, a number, a keyword, a
# symbol like { or <=. Each kind gets a number. The ranges matter: a program
# can test "is it a keyword?" with one comparison.
#
#   0           the end of the file
#   1-4         a name, a number, a character, a string
#   16-31       keywords
#   48-...      symbols
# =============================================================================

.equ T_EOF,             0
.equ T_NAME,            1       # main, i64, _ (type names are names too)
.equ T_NUMBER,          2       # 42, 0x2a, 0b101010, 1_000
.equ T_CHAR,            3       # 'a', '\n'
.equ T_STRING,          4       # "Hello\n"

.equ T_FIRST_KEYWORD,   16
.equ T_FN,              16
.equ T_STRUCT,          17
.equ T_CONST,           18
.equ T_IMPORT,          19
.equ T_IF,              20
.equ T_ELSE,            21
.equ T_WHILE,           22
.equ T_FOR,             23
.equ T_IN,              24
.equ T_RETURN,          25
.equ T_BREAK,           26
.equ T_CONTINUE,        27
.equ T_TRUE,            28
.equ T_FALSE,           29
.equ T_NULL,            30
.equ T_AS,              31
.equ T_LAST_KEYWORD,    31

.equ T_FIRST_SYMBOL,    48
.equ T_LPAREN,          48      # (
.equ T_RPAREN,          49      # )
.equ T_LBRACE,          50      # {
.equ T_RBRACE,          51      # }
.equ T_LBRACKET,        52      # [
.equ T_RBRACKET,        53      # ]
.equ T_COMMA,           54      # ,
.equ T_SEMICOLON,       55      # ;
.equ T_COLON,           56      # :
.equ T_DOT,             57      # .
.equ T_DOTDOT,          58      # ..
.equ T_ARROW,           59      # ->
.equ T_ASSIGN,          60      # =
.equ T_EQ,              61      # ==
.equ T_NE,              62      # !=
.equ T_LT,              63      # <
.equ T_LE,              64      # <=
.equ T_GT,              65      # >
.equ T_GE,              66      # >=
.equ T_PLUS,            67      # +
.equ T_MINUS,           68      # -
.equ T_STAR,            69      # *
.equ T_SLASH,           70      # /
.equ T_PERCENT,         71      # %
.equ T_AMP,             72      # &
.equ T_PIPE,            73      # |
.equ T_CARET,           74      # ^
.equ T_TILDE,           75      # ~
.equ T_BANG,            76      # !
.equ T_ANDAND,          77      # &&
.equ T_OROR,            78      # ||
.equ T_SHL,             79      # <<
.equ T_SHR,             80      # >>
.equ T_PLUS_ASSIGN,     81      # +=
.equ T_MINUS_ASSIGN,    82      # -=
.equ T_STAR_ASSIGN,     83      # *=
.equ T_SLASH_ASSIGN,    84      # /=
.equ T_PERCENT_ASSIGN,  85      # %=
.equ T_AMP_ASSIGN,      86      # &=
.equ T_PIPE_ASSIGN,     87      # |=
.equ T_CARET_ASSIGN,    88      # ^=
.equ T_SHL_ASSIGN,      89      # <<=
.equ T_SHR_ASSIGN,      90      # >>=
