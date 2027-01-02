// Counts and adds the primes below 20 million, with a list of flags.
void main() {
    int n = 20_000_000;
    mut List<boolean> crossed = [];
    for (int i = 0; i < n; i++) { add(mut ref crossed, false); }
    mut int count = 0;
    mut long sum = 0;
    for (int i = 2; i < n; i++) {
        if (!crossed[i]) {
            count += 1;
            sum += i;
            if (i <= n / i) {
                for (int k = i * i; k < n; k += i) { crossed[k] = true; }
            }
        }
    }
    print(count);
    print(sum);
}
