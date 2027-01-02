fn main() {
    let n: i32 = 20_000_000;
    let mut crossed = vec![false; n as usize];
    let (mut count, mut sum) = (0i32, 0i64);
    for i in 2..n {
        if !crossed[i as usize] {
            count += 1;
            sum += i as i64;
            if i <= n / i {
                let mut k = i * i;
                while k < n {
                    crossed[k as usize] = true;
                    k += i;
                }
            }
        }
    }
    println!("{count}\n{sum}");
}
