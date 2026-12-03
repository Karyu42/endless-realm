package gear

import "fmt"

func errUnknownFn(fn string) error {
	return fmt.Errorf("unknown fn %s", fn)
}

func errBadVersion(v int) error {
	return fmt.Errorf("cases.json version %d, want 1", v)
}
