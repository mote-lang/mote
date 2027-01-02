// measure RESULT time|memory COMMAND...: runs a command and writes its nanoseconds and its most memory in KB to RESULT.
// A program inherits the memory figure of whoever starts it, so this small one starts it, and not Python.
// `time` gives the largest of the command and all it started. `memory` stops one program just before it ends and asks
// the system about it alone, which is exact even for a very small program.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <sys/ptrace.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static long value_in(int pid, const char *file, const char *name) {
    char path[64], line[256];
    long kb = 0;
    snprintf(path, sizeof path, "/proc/%d/%s", pid, file);
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    while (fgets(line, sizeof line, f))
        if (!strncmp(line, name, strlen(name))) { kb = atol(line + strlen(name)); break; }
    fclose(f);
    return kb;
}

int main(int argc, char **argv) {
    if (argc < 4) return 99;
    int trace = !strcmp(argv[2], "memory"), status;
    struct timespec a, b;
    long kb = 0;
    clock_gettime(CLOCK_MONOTONIC, &a);
    int pid = fork();
    if (pid == 0) {
        if (trace) ptrace(PTRACE_TRACEME, 0, 0, 0);
        execvp(argv[3], argv + 3);
        _exit(98);
    }
    if (trace) {
        int started = 0;
        while (waitpid(pid, &status, 0) == pid && WIFSTOPPED(status)) {
            int sig = WSTOPSIG(status);
            if (!started) {
                started = 1;
                sig = 0;
                ptrace(PTRACE_SETOPTIONS, pid, 0, PTRACE_O_TRACEEXIT);
            } else if (status >> 16 == PTRACE_EVENT_EXIT) {
                long high = value_in(pid, "status", "VmHWM:"), now = value_in(pid, "smaps_rollup", "Rss:");
                kb = high > now ? high : now;
                sig = 0;
            }
            ptrace(PTRACE_CONT, pid, 0, sig);
        }
    } else waitpid(pid, &status, 0);
    clock_gettime(CLOCK_MONOTONIC, &b);
    if (!kb) {
        struct rusage r;
        getrusage(RUSAGE_CHILDREN, &r);
        kb = r.ru_maxrss;
    }
    FILE *f = fopen(argv[1], "w");
    fprintf(f, "%lld %ld\n", (b.tv_sec - a.tv_sec) * 1000000000LL + b.tv_nsec - a.tv_nsec, kb);
    fclose(f);
    return WIFEXITED(status) ? WEXITSTATUS(status) : 97;
}
