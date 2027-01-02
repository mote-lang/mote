#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    int n = 20000000, count = 0;
    long sum = 0;
    bool *crossed = calloc(n, 1);
    for (int i = 2; i < n; i++) {
        if (!crossed[i]) {
            count++;
            sum += i;
            if (i <= n / i)
                for (int k = i * i; k < n; k += i) crossed[k] = true;
        }
    }
    printf("%d\n%ld\n", count, sum);
    free(crossed);
}
