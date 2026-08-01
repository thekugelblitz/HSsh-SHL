package tui

import (
	"fmt"
	"strings"
	"time"

	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
)

type jobsTickMsg time.Time

func (m *JobsModel) tick() tea.Cmd {
	return tea.Tick(time.Second, func(t time.Time) tea.Msg {
		return jobsTickMsg(t)
	})
}

type JobsModel struct {
	app     *AppModel
	jobs    []map[string]interface{}
	err     error
	width   int
	height  int
	cursor  int
	state   int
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
			return errMsg{fmt.Errorf(resp.Error)}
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
				}
			case "down", "j":
				if m.cursor < len(m.jobs)-1 {
					m.cursor++
				}
			case "enter":
				if len(m.jobs) > 0 {
					m.state = jobsStateMenu
				}
			case "r":
				return m, m.Load()
			}
		} else if m.state == jobsStateMenu {
			switch msg.String() {
			case "esc", "q":
				m.state = jobsStateList
			case "1":
				jobID := m.jobs[m.cursor]["id"].(string)
				m.state = jobsStateList
				return m, func() tea.Msg { return viewJobLogsMsg{jobID: jobID} }
			case "2":
				jobID := m.jobs[m.cursor]["id"].(string)
				m.state = jobsStateList
				return m, m.actionJob(ipc.MsgPauseJob, jobID)
			case "3":
				jobID := m.jobs[m.cursor]["id"].(string)
				m.state = jobsStateList
				return m, m.actionJob(ipc.MsgResumeJob, jobID)
			case "4":
				jobID := m.jobs[m.cursor]["id"].(string)
				m.state = jobsStateList
				return m, m.actionJob(ipc.MsgStopJob, jobID)
			}
		}
	}
	return m, nil
}

func (m *JobsModel) actionJob(typ ipc.MessageType, jobID string) tea.Cmd {
	return func() tea.Msg {
		req := ipc.Request{
			Type: typ,
			ID:   jobID,
		}
		var resp ipc.Response
		if err := m.app.client.SendRequest(req, &resp); err != nil {
			return errMsg{err}
		}
		if !resp.Success {
			return errMsg{fmt.Errorf("Action failed: %s", resp.Error)}
		}
		return m.Load()()
	}
}

func (m *JobsModel) View() tea.View {
	if m.err != nil {
		return tea.NewView(m.app.styles.ErrorMsg.Render("Error: " + m.err.Error()))
	}
	
	title := m.app.styles.Title.Render("Active Jobs")
	
	if len(m.jobs) == 0 {
		return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", "No active jobs."))
	}

	var sb strings.Builder
	sb.WriteString(fmt.Sprintf("  %-10s %-20s %-15s %-15s\n", "ID", "PLUGIN", "STATE", "DURATION"))
	sb.WriteString(strings.Repeat("─", 65) + "\n")
	
	for i, j := range m.jobs {
		id := j["id"].(string)[:8]
		plugin := j["plugin_id"].(string)
		state := j["state"].(string)
		duration := j["duration"].(string)
		
		var stateStyled string
		switch state {
		case "running":
			stateStyled = m.app.styles.StatusRunning.Render(state)
		case "queued":
			stateStyled = m.app.styles.StatusPending.Render(state)
		default:
			stateStyled = state
		}
		
		cursor := "  "
		style := lipgloss.NewStyle()
		if i == m.cursor {
			cursor = m.app.styles.ActiveTab.Render("▶ ")
			style = lipgloss.NewStyle().Foreground(m.app.styles.Theme.Primary).Bold(true)
		}
		
		line := fmt.Sprintf("%-10s %-20s %-15s %-15s", id, plugin, stateStyled, duration)
		sb.WriteString(cursor + style.Render(line) + "\n")
	}
	
	if m.state == jobsStateMenu {
		menuBox := lipgloss.NewStyle().
			Border(lipgloss.RoundedBorder()).
			BorderForeground(m.app.styles.Theme.Primary).
			Padding(1, 2).
			Render("Job Actions:\n\n[1] View Logs\n[2] Pause\n[3] Resume\n[4] Kill\n\n[Esc] Cancel")
		sb.WriteString("\n" + menuBox + "\n")
	} else {
		sb.WriteString("\n" + m.app.styles.Subtitle.Render("  ↑/↓: Navigate • Enter: Options • r: Reload"))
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
