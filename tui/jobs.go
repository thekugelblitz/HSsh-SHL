package tui

import (
	"fmt"
	"strings"
	"time"

	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
	"github.com/hostingspell/hssh/internal/ipc"
)

type jobsTickMsg time.Time

func (m *JobsModel) tick() tea.Cmd {
	return tea.Tick(time.Second, func(t time.Time) tea.Msg {
		return jobsTickMsg(t)
	})
}

type JobsModel struct {
	app    *AppModel
	jobs   []map[string]interface{}
	err    error
	width  int
	height int
	cursor int
	state  int
	scroll int // scroll offset for long lists
}

const (
	jobsStateList = iota
	jobsStateMenu
)

func NewJobs(app *AppModel) *JobsModel {
	return &JobsModel{app: app}
}

func (m *JobsModel) Load() tea.Cmd {
	return func() tea.Msg {
		resp, err := m.app.client.ListJobs()
		if err != nil {
			return errMsg{err}
		}
		if !resp.Success {
			return errMsg{fmt.Errorf("%s", resp.Error)}
		}

		jobs := []map[string]interface{}{}
		for _, j := range resp.Data.([]interface{}) {
			jobs = append(jobs, j.(map[string]interface{}))
		}

		return jobsLoadedMsg{jobs}
	}
}

func (m *JobsModel) Init() tea.Cmd { return m.tick() }

func (m *JobsModel) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case jobsLoadedMsg:
		m.jobs = msg.jobs
		m.err = nil
		if m.cursor >= len(m.jobs) {
			m.cursor = len(m.jobs) - 1
			if m.cursor < 0 {
				m.cursor = 0
			}
		}
	case errMsg:
		m.err = msg.err
	case jobsTickMsg:
		return m, tea.Batch(m.Load(), m.tick())
	case tea.KeyMsg:
		if m.state == jobsStateList {
			switch msg.String() {
			case "up", "k":
				if m.cursor > 0 {
					m.cursor--
					// Scroll up if cursor goes above visible area
					if m.cursor < m.scroll {
						m.scroll = m.cursor
					}
				}
			case "down", "j":
				if m.cursor < len(m.jobs)-1 {
					m.cursor++
					// Scroll down if cursor goes below visible area
					visibleRows := m.height - 12
					if visibleRows < 3 {
						visibleRows = 3
					}
					if m.cursor >= m.scroll+visibleRows {
						m.scroll = m.cursor - visibleRows + 1
					}
				}
			case "enter":
				if len(m.jobs) > 0 {
					m.state = jobsStateMenu
				}
			case "r":
				return m, m.Load()
			case "l":
				// Quick view logs
				if len(m.jobs) > 0 {
					jobID := m.jobs[m.cursor]["id"].(string)
					return m, func() tea.Msg { return viewJobLogsMsg{jobID: jobID} }
				}
			}
		} else if m.state == jobsStateMenu {
			switch msg.String() {
			case "esc", "q":
				m.state = jobsStateList
			case "l", "1":
				jobID := m.jobs[m.cursor]["id"].(string)
				m.state = jobsStateList
				return m, func() tea.Msg { return viewJobLogsMsg{jobID: jobID} }
			case "s", "2":
				jobID := m.jobs[m.cursor]["id"].(string)
				m.state = jobsStateList
				return m, m.actionJob(ipc.MsgStopJob, jobID)
			case "p", "3":
				jobID := m.jobs[m.cursor]["id"].(string)
				m.state = jobsStateList
				return m, m.actionJob(ipc.MsgPauseJob, jobID)
			case "c", "4":
				jobID := m.jobs[m.cursor]["id"].(string)
				m.state = jobsStateList
				return m, m.actionJob(ipc.MsgResumeJob, jobID)
			case "x", "5":
				jobID := m.jobs[m.cursor]["id"].(string)
				m.state = jobsStateList
				return m, m.actionRestart(jobID)
			case "d", "6":
				jobID := m.jobs[m.cursor]["id"].(string)
				m.state = jobsStateList
				return m, m.actionDelete(jobID)
			}
		}
	}
	return m, nil
}

func (m *JobsModel) actionJob(typ ipc.MessageType, jobID string) tea.Cmd {
	return func() tea.Msg {
		req := &ipc.Request{
			Type: typ,
			ID:   jobID,
		}
		resp, err := m.app.client.Send(req)
		if err != nil {
			return errMsg{err}
		}
		if !resp.Success {
			return errMsg{fmt.Errorf("Action failed: %s", resp.Error)}
		}
		return m.Load()()
	}
}

func (m *JobsModel) actionRestart(jobID string) tea.Cmd {
	return func() tea.Msg {
		resp, err := m.app.client.RestartJob(jobID)
		if err != nil {
			return errMsg{err}
		}
		if !resp.Success {
			return errMsg{fmt.Errorf("Restart failed: %s", resp.Error)}
		}
		// Navigate to the new job's logs
		if data, ok := resp.Data.(map[string]interface{}); ok {
			if newID, ok := data["job_id"].(string); ok {
				return viewJobLogsMsg{jobID: newID}
			}
		}
		return m.Load()()
	}
}

func (m *JobsModel) actionDelete(jobID string) tea.Cmd {
	return func() tea.Msg {
		resp, err := m.app.client.DeleteJob(jobID)
		if err != nil {
			return errMsg{err}
		}
		if !resp.Success {
			return errMsg{fmt.Errorf("Delete failed: %s", resp.Error)}
		}
		return m.Load()()
	}
}

func (m *JobsModel) View() tea.View {
	if m.err != nil {
		return tea.NewView(m.app.styles.ErrorMsg.Render("Error: " + m.err.Error()))
	}

	title := m.app.styles.Title.Render("⚡ Jobs")

	if len(m.jobs) == 0 {
		emptyMsg := lipgloss.NewStyle().Foreground(m.app.styles.Theme.Muted).Render(
			"\n  No jobs found.\n\n  Run a plugin from the Plugins tab (→) to create a job.\n")
		return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, emptyMsg))
	}

	// Build table
	var sb strings.Builder

	// Column headers
	headerFmt := fmt.Sprintf("  %-3s %-10s %-22s %-12s %-6s %-12s %-8s %-4s",
		"", "ID", "PLUGIN", "STATE", "PID", "DURATION", "PROGRESS", "EXIT")
	sb.WriteString(m.app.styles.TableHeader.Render(headerFmt) + "\n")
	sb.WriteString("  " + m.app.styles.Subtitle.Render(strings.Repeat("─", 82)) + "\n")

	// Determine visible rows
	visibleRows := m.height - 12
	if visibleRows < 3 {
		visibleRows = 3
	}

	// Render visible jobs
	endIdx := m.scroll + visibleRows
	if endIdx > len(m.jobs) {
		endIdx = len(m.jobs)
	}

	for i := m.scroll; i < endIdx; i++ {
		j := m.jobs[i]
		id := j["id"].(string)
		if len(id) > 8 {
			id = id[:8]
		}
		pluginID := j["plugin_id"].(string)
		if len(pluginID) > 20 {
			pluginID = pluginID[:17] + "..."
		}
		state := fmt.Sprintf("%v", j["state"])
		duration := fmt.Sprintf("%v", j["duration"])

		// PID display
		pidStr := ""
		if pid, ok := j["pid"]; ok {
			pidVal := fmt.Sprintf("%v", pid)
			if pidVal != "0" && pidVal != "" {
				pidStr = pidVal
			}
		}

		// Progress
		progressStr := ""
		if prog, ok := j["progress"]; ok {
			progVal := 0.0
			switch v := prog.(type) {
			case float64:
				progVal = v
			}
			if progVal > 0 && state == "running" {
				progressStr = fmt.Sprintf("%3.0f%%", progVal)
			}
		}

		// Exit code
		exitStr := ""
		if exit, ok := j["exit_code"]; ok {
			exitVal := -1
			switch v := exit.(type) {
			case float64:
				exitVal = int(v)
			}
			if exitVal >= 0 {
				exitStr = fmt.Sprintf("%d", exitVal)
			}
		}

		// State icon
		stateIcon := m.app.styles.StateIcon(state)
		stateStyled := m.app.styles.StateStyle(state).Render(state)

		// Build row
		cursor := "  "
		rowStyle := lipgloss.NewStyle()
		if i == m.cursor {
			cursor = m.app.styles.ActiveTab.Render("▶ ")
			rowStyle = lipgloss.NewStyle().Foreground(m.app.styles.Theme.Primary).Bold(true)
		}

		line := fmt.Sprintf("%-10s %-22s %-12s %-6s %-12s %-8s %-4s",
			id, pluginID, stateStyled, pidStr, duration, progressStr, exitStr)

		if i == m.cursor {
			// For selected row, apply highlighting but keep state coloring
			line = fmt.Sprintf("%-10s %-22s %-12s %-6s %-12s %-8s %-4s",
				rowStyle.Render(id), rowStyle.Render(pluginID), stateStyled,
				rowStyle.Render(pidStr), rowStyle.Render(duration),
				rowStyle.Render(progressStr), rowStyle.Render(exitStr))
		}

		sb.WriteString(cursor + stateIcon + " " + line + "\n")
	}

	// Scroll indicator
	if len(m.jobs) > visibleRows {
		scrollInfo := fmt.Sprintf("  %s  %d-%d of %d jobs",
			m.app.styles.Subtitle.Render("│"),
			m.scroll+1, endIdx, len(m.jobs))
		sb.WriteString(m.app.styles.Subtitle.Render(scrollInfo) + "\n")
	}

	// Menu or help bar
	if m.state == jobsStateMenu {
		menuContent := fmt.Sprintf(
			"%s\n\n%s View Logs    %s Stop/Kill\n%s Pause        %s Continue\n%s Restart      %s Delete\n\n%s",
			m.app.styles.MenuTitle.Render("Job Actions"),
			m.app.styles.MenuKey.Render("[L]"),
			m.app.styles.MenuKey.Render("[S]"),
			m.app.styles.MenuKey.Render("[P]"),
			m.app.styles.MenuKey.Render("[C]"),
			m.app.styles.MenuKey.Render("[X]"),
			m.app.styles.MenuKey.Render("[D]"),
			m.app.styles.Subtitle.Render("[Esc] Cancel"),
		)
		menuBox := m.app.styles.MenuBox.Render(menuContent)
		sb.WriteString("\n" + menuBox + "\n")
	} else {
		helpText := "  ↑/↓: Navigate • Enter: Actions • l: Logs • r: Reload"
		sb.WriteString("\n" + m.app.styles.Subtitle.Render(helpText))
	}

	return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", sb.String()))
}

func (m *JobsModel) Resize(w, h int) {
	m.width = w
	m.height = h
}

type jobsLoadedMsg struct {
	jobs []map[string]interface{}
}
