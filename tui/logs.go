package tui

import (
	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
)

type LogsModel struct {
	app    *AppModel
	width  int
	height int
}

func NewLogs(app *AppModel) *LogsModel {
	return &LogsModel{app: app}
}

func (m *LogsModel) Load() tea.Cmd {
	return nil
}

func (m *LogsModel) Init() tea.Cmd { return nil }

func (m *LogsModel) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	return m, nil
}

func (m *LogsModel) View() tea.View {
	title := m.app.styles.Title.Render("Log Viewer")
	return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", "Log streaming not yet implemented in Phase 5 stub."))
}

func (m *LogsModel) Resize(w, h int) {
	m.width = w
	m.height = h
}
