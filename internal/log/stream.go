// Package hsshlog — stream.go provides real-time log streaming for connected CLI/TUI clients.
package hsshlog

import (
	"sync"
	"time"
)

// LogStreamer allows multiple clients to subscribe to live log events.
type LogStreamer struct {
	mu          sync.RWMutex
	subscribers map[chan *StreamEvent]bool
}

// StreamEvent represents a single log line pushed to subscribers.
type StreamEvent struct {
	Timestamp time.Time
	Level     string
	Message   string
	JobID     string
}

// NewStreamer creates a new log streamer.
func NewStreamer() *LogStreamer {
	return &LogStreamer{
		subscribers: make(map[chan *StreamEvent]bool),
	}
}

// Subscribe returns a channel that will receive new log events.
func (s *LogStreamer) Subscribe() chan *StreamEvent {
	s.mu.Lock()
	defer s.mu.Unlock()
	ch := make(chan *StreamEvent, 100)
	s.subscribers[ch] = true
	return ch
}

// Unsubscribe removes a client's subscription.
func (s *LogStreamer) Unsubscribe(ch chan *StreamEvent) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.subscribers[ch] {
		delete(s.subscribers, ch)
		close(ch)
	}
}

// Broadcast sends a log event to all active subscribers.
func (s *LogStreamer) Broadcast(event *StreamEvent) {
	s.mu.RLock()
	defer s.mu.RUnlock()

	for ch := range s.subscribers {
		select {
		case ch <- event:
		default:
			// Drop event if subscriber is too slow to avoid blocking
		}
	}
}
