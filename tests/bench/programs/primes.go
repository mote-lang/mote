package main

import "fmt"

func main() {
	var n int32 = 20_000_000
	crossed := make([]bool, n)
	var count int32
	var sum int64
	for i := int32(2); i < n; i++ {
		if !crossed[i] {
			count++
			sum += int64(i)
			if i <= n/i {
				for k := i * i; k < n; k += i {
					crossed[k] = true
				}
			}
		}
	}
	fmt.Println(count)
	fmt.Println(sum)
}
