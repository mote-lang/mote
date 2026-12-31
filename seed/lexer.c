// Turns source text into tokens.
#include "mote.h"

#include <string.h>

static const char *const token_text[TOKEN_KINDS] = {
#define X(id, text) text,
    TOKENS(X)
#undef X
};

bool str_is(Str s, const char *text) {
    return (int)strlen(text) == s.n && memcmp(s.p, text, (size_t)s.n) == 0;
}

static bool is_digit(char c) { return c >= '0' && c <= '9'; }
static bool is_small(char c) { return c >= 'a' && c <= 'z'; }
static bool is_capital(char c) { return c >= 'A' && c <= 'Z'; }
static bool is_word(char c) { return is_digit(c) || is_small(c) || is_capital(c) || c == '_'; }
static bool is_continuation(char c) { return ((unsigned char)c & 0xC0) == 0x80; }

// Length of the UTF-8 character at p, or 0 if it is not valid.
static int utf8_length(const unsigned char *p, int left) {
    int n = p[0] < 0x80 ? 1 : p[0] >= 0xC2 && p[0] < 0xE0 ? 2 : (p[0] & 0xF0) == 0xE0 ? 3
          : p[0] >= 0xF0 && p[0] < 0xF5 ? 4 : 0;
    if (n == 0 || n > left) return 0;
    for (int i = 1; i < n; i++)
        if ((p[i] & 0xC0) != 0x80) return 0;
    if (p[0] == 0xE0 && p[1] < 0xA0) return 0;  // longer than needed
    if (p[0] == 0xED && p[1] >= 0xA0) return 0; // surrogates
    if (p[0] == 0xF0 && p[1] < 0x90) return 0;  // longer than needed
    if (p[0] == 0xF4 && p[1] >= 0x90) return 0; // past the last code point
    return n;
}

bool valid_source(const char *source, int length, Pos *pos) {
    *pos = (Pos){1, 1};
    for (int i = 0; i < length;) {
        int n = utf8_length((const unsigned char *)source + i, length - i);
        if (n == 0 || source[i] == 0) return false;
        if (source[i] == '\n') *pos = (Pos){pos->line + 1, 1};
        else pos->col++;
        i += n;
    }
    return true;
}

typedef struct {
    const char *p, *end;
    Pos pos;
} Lexer;

static void advance(Lexer *l, int bytes) {
    for (int i = 0; i < bytes; i++, l->p++) {
        if (*l->p == '\n') l->pos = (Pos){l->pos.line + 1, 1};
        else if (!is_continuation(*l->p)) l->pos.col++;
    }
}

static Str until(const char *start, const char *end) { return (Str){start, (int)(end - start)}; }

static void skip_space_and_comments(Lexer *l) {
    for (;;) {
        while (*l->p == ' ' || *l->p == '\t' || *l->p == '\r' || *l->p == '\n') advance(l, 1);
        if (l->p[0] == '/' && l->p[1] == '/') {
            while (l->p < l->end && *l->p != '\n') advance(l, 1);
        } else if (l->p[0] == '/' && l->p[1] == '*') {
            report(l->pos, "habit-block-comment", "There are no block comments.",
                   "Start each line of the comment with `//`.", until(l->p, l->p + 2));
            advance(l, 2);
            while (l->p < l->end && !(l->p[0] == '*' && l->p[1] == '/')) advance(l, 1);
            if (l->p < l->end) advance(l, 2);
        } else {
            return;
        }
    }
}

static void lex_text(Lexer *l) {
    Pos start = l->pos;
    const char *begin = l->p;
    char quote = *begin;
    advance(l, 1);
    while (l->p < l->end && *l->p != quote && *l->p != '\n') {
        if (*l->p == '\\') {
            if (!l->p[1] || !strchr("ntr\"\\", l->p[1])) {
                if (quote == '"')
                    report(l->pos, "bad-escape", "This escape is not known.",
                           "Use one of \\n \\t \\r \\\" \\\\.", until(l->p, l->p + 1));
            }
            advance(l, 1);
            if (l->p >= l->end || *l->p == '\n') break;
        }
        advance(l, 1);
    }
    if (l->p >= l->end || *l->p == '\n') {
        report(start, "unfinished-text", "This text has no closing quote on the same line.",
               "Close it with `\"`, and write \\n for a new line.", until(begin, l->p));
        return;
    }
    advance(l, 1);
    if (quote == '\'')
        report(start, "habit-single-quote", "Text is written in double quotes.",
               "Write \"...\". One character is also a String.", until(begin, l->p));
}

static Kind lex_number(Lexer *l) {
    Pos start = l->pos;
    const char *begin = l->p;
    Kind kind = T_INT;
    int digits = 0;
    bool separators_ok = true;
    unsigned long long value = 0;
    bool too_large = false;
    while (is_digit(*l->p) || *l->p == '_') {
        if (*l->p == '_') {
            if (!is_digit(l->p[1])) separators_ok = false;
        } else {
            unsigned digit = (unsigned)(*l->p - '0');
            if (value > (9223372036854775808ull - digit) / 10) too_large = true;
            else value = value * 10 + digit;
            digits++;
        }
        advance(l, 1);
    }
    if (*l->p == '.' && is_digit(l->p[1])) {
        kind = T_DOUBLE;
        advance(l, 1);
        while (is_digit(*l->p) || *l->p == '_') {
            if (*l->p == '_' && !is_digit(l->p[1])) separators_ok = false;
            advance(l, 1);
        }
    }
    if (is_word(*l->p)) {
        while (is_word(*l->p)) advance(l, 1);
        report(start, "bad-number", "A number cannot contain letters.",
               "Write the number in full, without a suffix, an exponent or hexadecimal digits.",
               until(begin, l->p));
    } else if (!separators_ok) {
        report(start, "bad-number", "`_` in a number must have a digit on both sides.", NULL,
               until(begin, l->p));
    } else if (*begin == '0' && digits > 1) {
        report(start, "bad-number", "A number cannot start with an extra 0.",
               "Remove the 0 at the start.", until(begin, l->p));
    } else if (kind == T_INT && too_large) {
        report(start, "bad-number", "This number does not fit in a `long`.", NULL,
               until(begin, l->p));
    }
    return kind;
}

static Kind word_kind(Str word) {
    for (int k = K_STRUCT; k <= R_UNSAFE; k++)
        if (str_is(word, token_text[k])) return (Kind)k;
    return is_capital(word.p[0]) ? T_TYPENAME : T_NAME;
}

Token *lex(const char *source, int length) {
    Lexer l = {source, source + length, {1, 1}};
    // Every token takes at least one byte, so this is always enough.
    Token *tokens = alloc(sizeof(Token) * ((size_t)length + 1));
    int n = 0;
    for (;;) {
        skip_space_and_comments(&l);
        Token t = {T_EOF, l.pos, {l.p, 0}};
        if (l.p >= l.end) {
            tokens[n] = t;
            return tokens;
        }
        const char *begin = l.p;
        if (is_digit(*l.p)) {
            t.kind = lex_number(&l);
        } else if (*l.p == '"' || *l.p == '\'') {
            t.kind = T_TEXT;
            lex_text(&l);
        } else if (is_word(*l.p)) {
            while (is_word(*l.p)) advance(&l, 1);
            t.kind = word_kind(until(begin, l.p));
            if (*begin == '_')
                report(t.pos, "bad-name", "A name must start with a letter.",
                       "Remove the `_` at the start.", until(begin, l.p));
        } else {
            int k = P_EQ3;
            while (k < TOKEN_KINDS && strncmp(l.p, token_text[k], strlen(token_text[k])) != 0) k++;
            if (k == TOKEN_KINDS) {
                int bytes = 1;
                while (is_continuation(l.p[bytes])) bytes++;
                report(t.pos, "bad-character", "This character has no meaning in Mote.",
                       "Names use only the letters a to z, digits and `_`.",
                       until(begin, begin + bytes));
                t.kind = T_BAD; // the parser stops here too, at the same place, so it is reported once
                advance(&l, bytes);
            } else {
                t.kind = (Kind)k;
                advance(&l, (int)strlen(token_text[k]));
            }
        }
        t.text = until(begin, l.p);
        tokens[n++] = t;
    }
}
