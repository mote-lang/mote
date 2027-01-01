package main

import "fmt"

type Tree struct{ left, right *Tree }

func build(depth int32) *Tree {
	if depth == 0 {
		return nil
	}
	return &Tree{build(depth - 1), build(depth - 1)}
}

func nodes(t *Tree) int32 {
	if t == nil {
		return 0
	}
	return 1 + nodes(t.left) + nodes(t.right)
}

func main() {
	var total int32
	for i := 0; i < 20; i++ {
		total += nodes(build(18))
	}
	fmt.Println(total)
}
