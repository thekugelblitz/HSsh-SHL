// Package plugin — registry.go provides an in-memory registry of all
// loaded plugins with search, filtering, and runtime stats tracking.
package plugin

import (
	"strings"
	"sync"
	"time"

	hsshlog "github.com/hostingspell/hssh/internal/log"
)

// Registry holds all loaded plugins and provides lookup/search operations.
type Registry struct {
	logger  *hsshlog.Logger
	loader  *Loader

	mu      sync.RWMutex
	plugins map[string]*Plugin // Keyed by plugin ID
}

// NewRegistry creates a new plugin registry.
func NewRegistry(logger *hsshlog.Logger) *Registry {
	return &Registry{
		logger:  logger,
		loader:  NewLoader(logger),
		plugins: make(map[string]*Plugin),
	}
}

// LoadFromDirectory scans a directory and registers all found plugins.
// Returns the number of plugins loaded.
func (r *Registry) LoadFromDirectory(dir string) (int, error) {
	plugins, err := r.loader.LoadDirectory(dir)
	if err != nil {
		return 0, err
	}

	r.mu.Lock()
	defer r.mu.Unlock()

	loaded := 0
	for _, p := range plugins {
		if existing, ok := r.plugins[p.ID]; ok {
			r.logger.Warn("Duplicate plugin ID, overwriting",
				"id", p.ID,
				"old_path", existing.BasePath,
				"new_path", p.BasePath,
			)
		}
		r.plugins[p.ID] = p
		loaded++
	}

	return loaded, nil
}

// Register adds a single plugin to the registry.
func (r *Registry) Register(p *Plugin) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.plugins[p.ID] = p
}

// Get returns a plugin by ID, or nil if not found.
func (r *Registry) Get(id string) *Plugin {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.plugins[id]
}

// List returns all registered plugins.
func (r *Registry) List() []*Plugin {
	r.mu.RLock()
	defer r.mu.RUnlock()

	list := make([]*Plugin, 0, len(r.plugins))
	for _, p := range r.plugins {
		list = append(list, p)
	}
	return list
}

// ListByCategory returns plugins matching the given category.
func (r *Registry) ListByCategory(category Category) []*Plugin {
	r.mu.RLock()
	defer r.mu.RUnlock()

	var list []*Plugin
	for _, p := range r.plugins {
		if p.Category == category {
			list = append(list, p)
		}
	}
	return list
}

// Search returns plugins matching the query in name, description, or tags.
func (r *Registry) Search(query string) []*Plugin {
	r.mu.RLock()
	defer r.mu.RUnlock()

	q := strings.ToLower(query)
	var results []*Plugin
	for _, p := range r.plugins {
		if strings.Contains(strings.ToLower(p.Name), q) ||
			strings.Contains(strings.ToLower(p.Description), q) ||
			strings.Contains(strings.ToLower(p.ID), q) {
			results = append(results, p)
			continue
		}
		for _, tag := range p.Tags {
			if strings.Contains(strings.ToLower(tag), q) {
				results = append(results, p)
				break
			}
		}
	}
	return results
}

// Count returns the total number of registered plugins.
func (r *Registry) Count() int {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return len(r.plugins)
}

// RecordRun updates the runtime statistics for a plugin after a job completes.
func (r *Registry) RecordRun(pluginID string, success bool, duration time.Duration) {
	r.mu.Lock()
	defer r.mu.Unlock()

	p, ok := r.plugins[pluginID]
	if !ok {
		return
	}

	now := time.Now()
	p.LastRun = &now
	p.TotalRuns++

	if success {
		p.SuccessCount++
	} else {
		p.FailureCount++
	}

	// Update running average duration
	if p.TotalRuns == 1 {
		p.AvgDurationSec = duration.Seconds()
	} else {
		p.AvgDurationSec = (p.AvgDurationSec*float64(p.TotalRuns-1) + duration.Seconds()) / float64(p.TotalRuns)
	}
}

// Categories returns all unique categories in the registry.
func (r *Registry) Categories() []Category {
	r.mu.RLock()
	defer r.mu.RUnlock()

	seen := make(map[Category]bool)
	var cats []Category
	for _, p := range r.plugins {
		if !seen[p.Category] {
			seen[p.Category] = true
			cats = append(cats, p.Category)
		}
	}
	return cats
}
