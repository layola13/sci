package main

import (
	"fmt"
	"os"
	"runtime"
	"time"
)

// checksum is the fixed field-read set shared with the Zig/sa_std harness:
// walk every object key and array element, accumulate string byte lengths and
// numeric values into one u64 so the compiler cannot elide the reads.
func checksum(v any) uint64 {
	var acc uint64
	switch x := v.(type) {
	case map[string]any:
		for k, child := range x {
			acc += uint64(len(k)) + checksum(child)
		}
	case []any:
		for _, child := range x {
			acc += checksum(child)
		}
	case string:
		acc += uint64(len(x))
	case float64:
		acc += uint64(int64(x))
	case bool:
		if x {
			acc++
		}
	}
	return acc
}

func main() {
	if len(os.Args) != 4 {
		fmt.Fprintln(os.Stderr, "usage: bench <file> <parse|scan> <iters>")
		os.Exit(2)
	}
	path, mode := os.Args[1], os.Args[2]
	var iters int
	if _, err := fmt.Sscanf(os.Args[3], "%d", &iters); err != nil || iters <= 0 {
		fmt.Fprintln(os.Stderr, "bad iters")
		os.Exit(2)
	}
	data, err := os.ReadFile(path)
	if err != nil {
		panic(err)
	}
	runtime.GOMAXPROCS(1)
	// One untimed warm-up so page faults and lazy init are excluded.
	var sink uint64
	if mode == "parse" {
		sink = parseOnce(data)
	} else {
		sink = scanOnce(data)
	}
	t0 := time.Now()
	for i := 0; i < iters; i++ {
		if mode == "parse" {
			sink += parseOnce(data)
		} else {
			sink += scanOnce(data)
		}
	}
	d := time.Since(t0)
	fmt.Printf("%s,%d,%d,%d,%d\n", mode, len(data), iters, d.Nanoseconds(), sink)
}
