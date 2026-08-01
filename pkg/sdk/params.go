package sdk

import (
	"fmt"
	"strconv"
)

// Params provides typed access to string-based plugin parameters.
type Params map[string]string

// GetString returns a parameter value or a default.
func (p Params) GetString(key, defaultValue string) string {
	if val, ok := p[key]; ok {
		return val
	}
	return defaultValue
}

// GetBool parses a boolean parameter.
func (p Params) GetBool(key string, defaultValue bool) bool {
	if val, ok := p[key]; ok {
		b, err := strconv.ParseBool(val)
		if err == nil {
			return b
		}
	}
	return defaultValue
}

// GetInt parses an integer parameter.
func (p Params) GetInt(key string, defaultValue int) int {
	if val, ok := p[key]; ok {
		i, err := strconv.Atoi(val)
		if err == nil {
			return i
		}
	}
	return defaultValue
}

// Require checks that all specified keys exist and are non-empty.
func (p Params) Require(keys ...string) error {
	for _, k := range keys {
		if val, ok := p[k]; !ok || val == "" {
			return fmt.Errorf("missing required parameter: %s", k)
		}
	}
	return nil
}
