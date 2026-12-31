// The Mote parser as a command. It reads a program, and reports every mistake it can find in the
// syntax and in the marks of calls. It does not check types or ownership, and it runs nothing.
#include "mote.h"

#include <stdio.h>
#include <string.h>

static const char usage[] =
    "usage: mote-parse [--json] [--syntax-only] [--ampersand] [file]\n"
    "  Reads standard input if no file is given. Exit code: 0 if accepted, 1 if there are errors,\n"
    "  2 if the program could not be read.\n"
    "  --json         print the errors as JSON\n"
    "  --syntax-only  do not compare calls with the functions they name\n"
    "  --ampersand    a borrow is written & and &mut instead of ref and mut ref\n";

int main(int argc, char **argv) {
    bool json = false, syntax_only = false, ampersand = false;
    const char *file = NULL;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--json")) json = true;
        else if (!strcmp(argv[i], "--syntax-only")) syntax_only = true;
        else if (!strcmp(argv[i], "--ampersand")) ampersand = true;
        else if (argv[i][0] == '-' || file) return fputs(usage, stderr), 2;
        else file = argv[i];
    }

    FILE *in = file ? fopen(file, "rb") : stdin;
    if (!in) return fprintf(stderr, "mote: cannot open the file\n"), 2;
    char *source = alloc(MAX_SOURCE + 2); // zeroed, so the text always ends in a zero byte
    size_t length = fread(source, 1, MAX_SOURCE + 1, in);
    bool failed = ferror(in) != 0;
    if (file) fclose(in);
    if (failed || length > MAX_SOURCE) {
        fprintf(stderr, failed ? "mote: cannot read the file\n" : "mote: the file is over 1 MB\n");
        free_all();
        return 2;
    }

    Pos pos;
    if (!valid_source(source, (int)length, &pos)) {
        report(pos, "bad-encoding", "The file is not valid UTF-8 text.", NULL, (Str){0});
    } else {
        Program *program = parse(lex(source, (int)length), ampersand);
        if (!syntax_only) check_calls(program, ampersand);
    }
    print_errors(file ? file : "input", json);
    int code = error_count() ? 1 : 0;
    free_all();
    return code;
}
