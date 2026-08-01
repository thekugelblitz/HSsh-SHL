package tui

import (
	"fmt"
	"strings"
	"time"

	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
)

type logsTickMsg time.Time

func (m *LogsModel) tick() tea.Cmd {
	return tea.Tick(time.Second, func(t time.Time) tea.Msg {
		return logsTickMsg(t)
	})
}

type LogsModel struct {
	app    *AppModel
	width  int
	height int

	jobID string
	logs  string
	err   error
}

func NewLogs(app *AppModel) *LogsModel {
	return &LogsModel{app: app}
}

func (m *LogsModel) SetJob(jobID string) tea.Cmd {
	m.jobID = jobID
	return m.Load()
}

func (m *LogsModel) Load() tea.Cmd {
	if m.jobID == "" {
		return nil
	}
	return func() tea.Msg {
		resp, err := m.app.client.GetJobLogs(m.jobID)
		if err != nil {
			return errMsg{err}
		}
		if !resp.Success {
			return errMsg{fmt.Errorf(resp.Error)}
		}
		return logsLoadedMsg{logs: resp.Data.(string)}
	}
}

type logsLoadedMsg struct {
	logs string
}

func (m *LogsModel) Init() tea.Cmd { return m.tick() }

func (m *LogsModel) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case logsLoadedMsg:
		m.logs = msg.logs
		m.err = nil
	case errMsg:
		m.err = msg.err
	case logsTickMsg:
		if m.app.activeView == ViewLogs {
			return m, tea.Batch(m.Load(), m.tick())
		}
		return m, m.tick()
	case tea.KeyMsg:
		if msg.String() == "r" {
			return m, m.Load()
		}
	}
	return m, nil
}

func (m *LogsModel) View() tea.View {
	title := m.app.styles.Title.Render(fmt.Sprintf("Logs: %s", m.jobID))
	
	if m.err != nil {
		return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", m.app.styles.ErrorMsg.Render("Error: " + m.err.Error())))
	}
	
	if m.jobID == "" {
		return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", "No job selected. Start a job from Plugins or select one from Jobs."))
	}

	// Simple tail view
	lines := strings.Split(m.logs, "\n")
	maxLines := m.height - 10
	if maxLines < 5 {
		maxLines = 5
	}
	
	if len(lines) > maxLines {
		lines = lines[len(lines)-maxLines:]
	}
	
	logContent := lipgloss.NewStyle().Foreground(lipgloss.Color("248")).Render(strings.Join(lines, "\n"))
	
	return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", logContent))
}

func (m *LogsModel) Resize(w, h int) {
	m.width = w
	m.height = h
}
