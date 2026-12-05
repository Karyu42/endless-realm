package gear

import (
	"encoding/json"
	"fmt"
	"math/big"
	"os"
	"strconv"
)

// DecodeFile opens path and decodes JSON with UseNumber so integers above
// 2^53-1 stay exact. Integers must be json.Number or decimal strings, never
// float64.
func DecodeFile(path string, dest any) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	dec := json.NewDecoder(f)
	dec.UseNumber()
	if err := dec.Decode(dest); err != nil {
		return fmt.Errorf("%s: %w", path, err)
	}
	return nil
}

// Int64 parses a JSON integer from a json.Number or a decimal string.
func Int64(v any) (int64, error) {
	switch x := v.(type) {
	case json.Number:
		return strconv.ParseInt(string(x), 10, 64)
	case string:
		return strconv.ParseInt(x, 10, 64)
	case nil:
		return 0, fmt.Errorf("missing int64")
	default:
		return 0, fmt.Errorf("int64 must be a json.Number or decimal string, got %T", v)
	}
}

// Int64Default is Int64, or def when v is nil or an empty string.
func Int64Default(v any, def int64) (int64, error) {
	if v == nil {
		return def, nil
	}
	if s, ok := v.(string); ok && s == "" {
		return def, nil
	}
	return Int64(v)
}

// HundredthsRounded returns n×100 rounded half away from zero, using
// exact rationals so packed decimal coefficients (1.0, 0.05) stay exact.
func HundredthsRounded(n json.Number) (int64, error) {
	r, ok := new(big.Rat).SetString(n.String())
	if !ok {
		return 0, fmt.Errorf("not a decimal: %s", n)
	}
	r.Mul(r, big.NewRat(100, 1))
	return ratHalfAway(r)
}

func ratHalfAway(r *big.Rat) (int64, error) {
	num := new(big.Int).Set(r.Num())
	den := new(big.Int).Set(r.Denom())
	if den.Sign() == 0 {
		return 0, fmt.Errorf("zero denominator")
	}
	neg := false
	if num.Sign() < 0 {
		neg = true
		num.Neg(num)
	}
	if den.Sign() < 0 {
		den.Neg(den)
	}
	q, rem := new(big.Int), new(big.Int)
	q.QuoRem(num, den, rem)
	// half away from zero: rem*2 >= den
	twice := new(big.Int).Lsh(rem, 1)
	if twice.Cmp(den) >= 0 {
		q.Add(q, big.NewInt(1))
	}
	if !q.IsInt64() {
		return 0, fmt.Errorf("hundredths overflow: %s", q)
	}
	out := q.Int64()
	if neg {
		out = -out
	}
	return out, nil
}
