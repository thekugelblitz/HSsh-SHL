// Package ipc — client.go provides the CLI-side client for communicating
// with the hsshd daemon over the Unix domain socket.
package ipc

import (
	"bufio"
	"encoding/json"
	"fmt"
	"net"
)

// Client connects to the hsshd daemon via Unix socket.
type Client struct {
	socketPath string
	conn       net.Conn
	scanner    *bufio.Scanner
}

// NewClient creates a new IPC client.
func NewClient(socketPath string) *Client {
	return &Client{socketPath: socketPath}
}

// Connect establishes a connection to the daemon socket.
func (c *Client) Connect() error {
	conn, err := net.Dial("unix", c.socketPath)
	if err != nil {
		return fmt.Errorf("connecting to daemon at %s: %w\n\nIs hsshd running? Try: systemctl status hsshd", c.socketPath, err)
	}
	c.conn = conn
	c.scanner = bufio.NewScanner(conn)
	c.scanner.Buffer(make([]byte, 0, 64*1024), 16*1024*1024)
	return nil
}

// Close closes the connection.
func (c *Client) Close() error {
	if c.conn != nil {
		return c.conn.Close()
	}
	return nil
}

// Send sends a request and waits for a response.
func (c *Client) Send(req *Request) (*Response, error) {
	data, err := json.Marshal(req)
	if err != nil {
		return nil, fmt.Errorf("marshaling request: %w", err)
	}

	data = append(data, '\n')
	if _, err := c.conn.Write(data); err != nil {
		return nil, fmt.Errorf("writing request: %w", err)
	}

	if !c.scanner.Scan() {
		if err := c.scanner.Err(); err != nil {
			return nil, fmt.Errorf("reading response: %w", err)
		}
		return nil, fmt.Errorf("connection closed by daemon")
	}

	var resp Response
	if err := json.Unmarshal(c.scanner.Bytes(), &resp); err != nil {
		return nil, fmt.Errorf("parsing response: %w", err)
	}

	return &resp, nil
}

// Status requests the daemon status.
func (c *Client) Status() (*Response, error) {
	return c.Send(&Request{Type: MsgDaemonStatus})
}

// RunJob submits a new job for execution.
func (c *Client) RunJob(pluginID string, params map[string]string) (*Response, error) {
	return c.Send(&Request{
		Type:   MsgRunJob,
		Plugin: pluginID,
		Params: params,
	})
}

// StopJob stops a running job.
func (c *Client) StopJob(jobID string) (*Response, error) {
	return c.Send(&Request{Type: MsgStopJob, ID: jobID})
}

// ListJobs lists active jobs.
func (c *Client) ListJobs() (*Response, error) {
	return c.Send(&Request{Type: MsgListJobs})
}

// GetJob gets detail for a specific job.
func (c *Client) GetJob(jobID string) (*Response, error) {
	return c.Send(&Request{Type: MsgGetJob, ID: jobID})
}

// GetJobLogs gets the logs for a specific job.
func (c *Client) GetJobLogs(jobID string) (*Response, error) {
	return c.Send(&Request{Type: MsgGetJobLogs, ID: jobID})
}

// ListPlugins lists all available plugins.
func (c *Client) ListPlugins() (*Response, error) {
	return c.Send(&Request{Type: MsgListPlugins})
}

// GetPlugin gets detail for a specific plugin.
func (c *Client) GetPlugin(pluginID string) (*Response, error) {
	return c.Send(&Request{Type: MsgGetPlugin, ID: pluginID})
}

// GetStats retrieves platform statistics.
func (c *Client) GetStats() (*Response, error) {
	return c.Send(&Request{Type: MsgGetStats})
}

// RestartJob restarts a job (stops if running, re-submits with same params).
func (c *Client) RestartJob(jobID string) (*Response, error) {
	return c.Send(&Request{Type: MsgRestartJob, ID: jobID})
}

// DeleteJob removes a terminal job from history/active map.
func (c *Client) DeleteJob(jobID string) (*Response, error) {
	return c.Send(&Request{Type: MsgDeleteJob, ID: jobID})
}

// GetHistory retrieves job history with optional filtering.
func (c *Client) GetHistory(filter *FilterParams) (*Response, error) {
	return c.Send(&Request{Type: MsgGetHistory, Filter: filter})
}
