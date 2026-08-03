package tui

import (
	"fmt"
	"time"

	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
	"github.com/hostingspell/hssh/internal/ipc"
)

type dashboardTickMsg time.Time

type DashboardModel struct {
	app    *AppModel
	width  int
	height int

	status      *ipc.DaemonStatusData
	recentJobs  []map[string]interface{}
	err         error
}

func NewDashboard(app *AppModel) *DashboardModel {
	return &DashboardModel{app: app}
}

func (m *DashboardModel) Init() tea.Cmd {
	return tea.Batch(m.Load(), m.tick())
}

func (m *DashboardModel) tick() tea.Cmd {
	return tea.Tick(5*time.Second, func(t time.Time) tea.Msg {
		return dashboardTickMsg(t)
	})
}

func (m *DashboardModel) Load() tea.Cmd {
	return func() tea.Msg {
		resp, err := m.app.client.Status()
		if err != nil {
			return errMsg{err}
		}
		if !resp.Success {
			return errMsg{fmt.Errorf("%s", resp.Error)}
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

func (m *DashboardModel) loadRecentJobs() tea.Cmd {
	return func() tea.Msg {
		resp, err := m.app.client.ListJobs()
		if err != nil {
			return nil
		}
		if !resp.Success {
			return nil
		}

		jobs := []map[string]interface{}{}
		for _, j := range resp.Data.([]interface{}) {
			jobs = append(jobs, j.(map[string]interface{}))
		}

		// Take first 5
		if len(jobs) > 5 {
			jobs = jobs[:5]
		}

		return recentJobsMsg{jobs}
	}
}

type recentJobsMsg struct {
	jobs []map[string]interface{}
}

func (m *DashboardModel) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case statusMsg:
		m.status = msg.status
		m.err = nil
		return m, m.loadRecentJobs()
	case recentJobsMsg:
		m.recentJobs = msg.jobs
	case errMsg:
		m.err = msg.err
	case dashboardTickMsg:
		if m.app.activeView == ViewDashboard {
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

func (m *DashboardModel) View() tea.View {
	if m.err != nil {
		return tea.NewView(m.app.styles.ErrorMsg.Render("Error connecting to daemon: " + m.err.Error()))
	}

	if m.status == nil {
		return tea.NewView("Loading dashboard...")
	}

	title := m.app.styles.Title.Render("🏠 Dashboard")

	// Create stat cards
	cardWidth := 20
	cardStyle := m.app.styles.Bordered.Width(cardWidth).Align(lipgloss.Center)

	// Card: Plugins
	c1Label := m.app.styles.Subtitle.Render("Plugins")
	c1Value := lipgloss.NewStyle().Bold(true).Foreground(m.app.styles.Theme.Secondary).Render(fmt.Sprintf("%d", m.status.PluginCount))
	c1 := cardStyle.Render(fmt.Sprintf("%s\n%s", c1Label, c1Value))

	// Card: Running Jobs
	c2Label := m.app.styles.Subtitle.Render("Running")
	runColor := m.app.styles.Theme.Success
	if m.status.JobsRunning > 0 {
		runColor = m.app.styles.Theme.Secondary
	}
	c2Value := lipgloss.NewStyle().Bold(true).Foreground(runColor).Render(fmt.Sprintf("%d", m.status.JobsRunning))
	c2 := cardStyle.Render(fmt.Sprintf("%s\n%s", c2Label, c2Value))

	// Card: Queued
	c3Label := m.app.styles.Subtitle.Render("Queued")
	queueColor := m.app.styles.Theme.Muted
	if m.status.JobsQueued > 0 {
		queueColor = m.app.styles.Theme.Warning
	}
	c3Value := lipgloss.NewStyle().Bold(true).Foreground(queueColor).Render(fmt.Sprintf("%d", m.status.JobsQueued))
	c3 := cardStyle.Render(fmt.Sprintf("%s\n%s", c3Label, c3Value))

	cards := lipgloss.JoinHorizontal(lipgloss.Top, c1, c2, c3)

	// System info
	info := fmt.Sprintf(`
%s
  Version:  %s
  Uptime:   %s
  PID:      %d
  Updated:  %s
`,
		m.app.styles.Highlight.Render("System Information"),
		m.status.Version,
		m.status.Uptime,
		m.status.PID,
		time.Now().Format("15:04:05"),
	)

	// Recent jobs mini-table
	recentSection := m.app.styles.Highlight.Render("Recent Jobs")
	var recentTable string

	if len(m.recentJobs) == 0 {
		recentTable = m.app.styles.Subtitle.Render("  No recent jobs.")
	} else {
		var sb fmt.Stringer = &recentBuilder{m: m}
		recentTable = sb.String()
	}

	return tea.NewView(lipgloss.JoinVertical(lipgloss.Left,
		title,
		"",
		cards,
		"",
		info,
		recentSection,
		recentTable,
		"",
		m.app.styles.Subtitle.Render("  r: Refresh"),
	))
}

// recentBuilder builds the recent jobs mini-table.
type recentBuilder struct {
	m *DashboardModel
}

func (b *recentBuilder) String() string {
	var sb fmt.Stringer = &recentStringBuilder{m: b.m}
	return sb.String()
}

type recentStringBuilder struct {
	m *DashboardModel
}

func (b *recentStringBuilder) String() string {
	var lines []string
	for _, j := range b.m.recentJobs {
		id := fmt.Sprintf("%v", j["id"])
		if len(id) > 8 {
			id = id[:8]
		}
		pluginID := fmt.Sprintf("%v", j["plugin_id"])
		if len(pluginID) > 18 {
			pluginID = pluginID[:15] + "..."
		}
		state := fmt.Sprintf("%v", j["state"])
		duration := fmt.Sprintf("%v", j["duration"])

		icon := b.m.app.styles.StateIcon(state)
		stateStyled := b.m.app.styles.StateStyle(state).Render(state)

		line := fmt.Sprintf("  %s %-8s %-18s %-12s %s", icon, id, pluginID, stateStyled, duration)
		lines = append(lines, line)
	}
	return lipgloss.JoinVertical(lipgloss.Left, lines...)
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
