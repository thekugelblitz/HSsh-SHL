package tui

import (
	"fmt"
	"time"

	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
	"github.com/hostingspell/hssh/internal/ipc"
)

type DashboardModel struct {
	app    *AppModel
	width  int
	height int

	status *ipc.DaemonStatusData
	err    error
}

func NewDashboard(app *AppModel) *DashboardModel {
	return &DashboardModel{app: app}
}

func (m *DashboardModel) Init() tea.Cmd {
	return m.Load()
}

func (m *DashboardModel) Load() tea.Cmd {
	return func() tea.Msg {
		resp, err := m.app.client.Status()
		if err != nil {
			return errMsg{err}
		}
		if !resp.Success {
			return errMsg{fmt.Errorf(resp.Error)}
		}
		
		data := resp.Data.(map[string]interface{})
		
		// Map the JSON response back to a struct for easy access
		status := &ipc.DaemonStatusData{
			Version:     data["version"].(string),
			Uptime:      data["uptime"].(string),
			PID:         int(data["pid"].(float64)),
			PluginCount: int(data["plugin_count"].(float64)),
			JobsRunning: int(data["jobs_running"].(float64)),
			JobsQueued:  int(data["jobs_queued"].(float64)),
		}
		
		return statusMsg{status}
	}
}

func (m *DashboardModel) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case statusMsg:
		m.status = msg.status
		m.err = nil
	case errMsg:
		m.err = msg.err
	case tea.KeyMsg:
		if msg.String() == "r" {
			return m, m.Load()
		}
	}
	return m, nil
}

func (m *DashboardModel) View() tea.View {
	if m.err != nil {
		return tea.NewView(m.app.styles.ErrorMsg.Render("Error connecting to daemon: " + m.err.Error()))
	}
	
	if m.status == nil {
		return tea.NewView("Loading dashboard...")
	}

	title := m.app.styles.Title.Render("Dashboard")
	
	// Create stat cards
	cardStyle := m.app.styles.Bordered.Width(20).Align(lipgloss.Center)
	
	c1 := cardStyle.Render(fmt.Sprintf("%s\n%d", 
		m.app.styles.Subtitle.Render("Plugins Loaded"), 
		m.status.PluginCount))
		
	c2 := cardStyle.Render(fmt.Sprintf("%s\n%d", 
		m.app.styles.Subtitle.Render("Jobs Running"), 
		m.status.JobsRunning))
		
	c3 := cardStyle.Render(fmt.Sprintf("%s\n%d", 
		m.app.styles.Subtitle.Render("Jobs Queued"), 
		m.status.JobsQueued))

	cards := lipgloss.JoinHorizontal(lipgloss.Top, c1, c2, c3)
	
	// System info
	info := fmt.Sprintf(`
%s
Version: %s
Uptime:  %s
PID:     %d
Last Updated: %s
`, 
		m.app.styles.Highlight.Render("System Information"),
		m.status.Version,
		m.status.Uptime,
		m.status.PID,
		time.Now().Format("15:04:05"),
	)

	return tea.NewView(lipgloss.JoinVertical(lipgloss.Left,
		title,
		"",
		cards,
		"",
		info,
	))
}

func (m *DashboardModel) Resize(w, h int) {
	m.width = w
	m.height = h
}

type statusMsg struct {
	status *ipc.DaemonStatusData
}

type errMsg struct {
	err error
}
