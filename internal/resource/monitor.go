// Package resource provides system resource monitoring for the hssh daemon.
// Collects CPU, memory, disk, and process metrics on Linux systems.
package resource

import (
	"context"
	"runtime"
	"sync"
	"time"

	hsshlog "github.com/hostingspell/hssh/internal/log"
)

// Snapshot holds a point-in-time view of system resources.
type Snapshot struct {
	Timestamp    time.Time `json:"timestamp"`
	CPUPercent   float64   `json:"cpu_percent"`
	MemoryTotal  uint64    `json:"memory_total"`
	MemoryUsed   uint64    `json:"memory_used"`
	MemoryFree   uint64    `json:"memory_free"`
	SwapTotal    uint64    `json:"swap_total"`
	SwapUsed     uint64    `json:"swap_used"`
	LoadAvg1     float64   `json:"load_avg_1"`
	LoadAvg5     float64   `json:"load_avg_5"`
	LoadAvg15    float64   `json:"load_avg_15"`
	DiskTotal    uint64    `json:"disk_total"`
	DiskUsed     uint64    `json:"disk_used"`
	DiskFree     uint64    `json:"disk_free"`
	Goroutines   int       `json:"goroutines"`
	GoMemAlloc   uint64    `json:"go_mem_alloc"`
}

// Monitor collects system resource metrics at regular intervals.
type Monitor struct {
	logger   *hsshlog.Logger
	interval time.Duration

	mu       sync.RWMutex
	current  Snapshot
}

// NewMonitor creates a new resource monitor.
func NewMonitor(logger *hsshlog.Logger, intervalSec int) *Monitor {
	if intervalSec <= 0 {
		intervalSec = 30
	}
	return &Monitor{
		logger:   logger,
		interval: time.Duration(intervalSec) * time.Second,
	}
}

// Run starts the resource collection loop. Blocks until context is cancelled.
func (m *Monitor) Run(ctx context.Context) {
	m.logger.Info("Resource monitor started", "interval", m.interval)
	m.collect() // Collect immediately on start

	ticker := time.NewTicker(m.interval)
	defer ticker.Stop()

	for {
		select {
		case <-ctx.Done():
			m.logger.Info("Resource monitor stopping")
			return
		case <-ticker.C:
			m.collect()
		}
	}
}

// Current returns the latest resource snapshot.
func (m *Monitor) Current() Snapshot {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.current
}

// collect gathers current system metrics.
func (m *Monitor) collect() {
	snap := Snapshot{
		Timestamp:  time.Now(),
		Goroutines: runtime.NumGoroutine(),
	}

	// Go runtime memory stats
	var memStats runtime.MemStats
	runtime.ReadMemStats(&memStats)
	snap.GoMemAlloc = memStats.Alloc

	// System-level metrics are Linux-specific and will use /proc
	// On non-Linux, we only report Go-level metrics
	if runtime.GOOS == "linux" {
		m.collectLinux(&snap)
	}

	m.mu.Lock()
	m.current = snap
	m.mu.Unlock()
}

// collectLinux reads system metrics from /proc (Linux-only).
// On other platforms this is a no-op; the platform-specific implementation
// will be filled in when deploying to the target servers.
func (m *Monitor) collectLinux(snap *Snapshot) {
	// Placeholder: these will read from /proc/stat, /proc/meminfo, /proc/loadavg
	// when running on the actual Linux target. For now, collect what we can
	// from the Go runtime.
}
