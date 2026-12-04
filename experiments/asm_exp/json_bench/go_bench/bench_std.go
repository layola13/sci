//go:build !sonic

package main

import (
	"bytes"
	"encoding/json"
	"io"
)

// parseOnce mirrors the sa_std DOM workload: unmarshal to a generic value,
// then perform the same fixed recursive field-read set.
func parseOnce(data []byte) uint64 {
	var v any
	if err := json.Unmarshal(data, &v); err != nil {
		panic(err)
	}
	return checksum(v)
}

// scanOnce mirrors the pure-tokenization workload: Decoder.Token stream.
func scanOnce(data []byte) uint64 {
	dec := json.NewDecoder(bytes.NewReader(data))
	var acc uint64
	var n uint64
	for {
		tok, err := dec.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			panic(err)
		}
		if s, ok := tok.(string); ok {
			acc += uint64(len(s))
		}
		n++
	}
	return acc + n
}
