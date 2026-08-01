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
	app    *AppModel
	width  int
	height int

	jobs []map[string]interface{}
	err  error
}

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
	case errMsg:
		m.err = msg.err
	case jobsTickMsg:
		return m, tea.Batch(m.Load(), m.tick())
	case tea.KeyMsg:
		if msg.String() == "r" {
			return m, m.Load()
		}
	}
	return m, nil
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
	sb.WriteString(fmt.Sprintf("%-10s %-20s %-15s %-15s\n", "ID", "PLUGIN", "STATE", "DURATION"))
	sb.WriteString(strings.Repeat("─", 65) + "\n")
	
	for _, j := range m.jobs {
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
		
		sb.WriteString(fmt.Sprintf("%-10s %-20s %-15s %-15s\n", id, plugin, stateStyled, duration))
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
